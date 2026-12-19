import Foundation
import CoreMedia
import CoreImage
import VideoToolbox

/// State of the machine-learning Super Resolution model for a given configuration.
public enum UpscaleModelState: Equatable {
    case unsupported          // OS, compiler or hardware cannot upscale
    case invalid              // clip size or scale factor not accepted
    case ready
    case downloadRequired
    case downloading(Double)  // 0.0 ... 1.0
}

/// Availability checks and model status for VideoToolbox Super Resolution (macOS 26+).
public enum UpscaleSupport {
    public static var isSupported: Bool {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            return VTSuperResolutionScalerConfiguration.isSupported
        }
        #endif
        return false
    }

    /// Scale factors the hardware does natively.
    public static var availableScaleFactors: [Int] {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            return VTSuperResolutionScalerConfiguration.supportedScaleFactors
        }
        #endif
        return []
    }

    /// Scale factors the app offers: always 2× and 4× when upscaling works,
    /// plus anything else the hardware supports natively.
    public static var offeredScaleFactors: [Int] {
        guard isSupported else { return [] }
        return Array(Set([2, 4]).union(availableScaleFactors)).sorted()
    }

    /// True when the clip fits the model input limit in landscape or portrait.
    public static func fits(width: Int, height: Int) -> Bool {
        let normal = width <= SourceProbe.maxUpscaleWidth && height <= SourceProbe.maxUpscaleHeight
        let tall = width <= SourceProbe.maxUpscaleHeight && height <= SourceProbe.maxUpscaleWidth
        return normal || tall
    }

    /// The factor for the first Super Resolution pass. Returns nil when the
    /// requested factor cannot be reached on this Mac.
    public static func firstPassFactor(scaleFactor: Int) -> Int? {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            guard isSupported, scaleFactor > 1 else { return nil }
            let native = VTSuperResolutionScalerConfiguration.supportedScaleFactors
            if native.contains(scaleFactor) { return scaleFactor }
            if scaleFactor == 2, native.contains(4) { return 4 }
            if scaleFactor == 4, native.contains(2) { return 2 }
            return nil
        }
        #endif
        return nil
    }

    public static func modelState(width: Int, height: Int, scaleFactor: Int) -> UpscaleModelState {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            guard isSupported, let first = firstPassFactor(scaleFactor: scaleFactor) else { return .unsupported }
            guard width > 0, height > 0, fits(width: width, height: height) else { return .invalid }
            // Portrait clips encoded as tall frames are rotated to landscape for the model.
            let workW = height > SourceProbe.maxUpscaleHeight ? height : width
            let workH = height > SourceProbe.maxUpscaleHeight ? width : height
            guard let config = VTSuperResolutionScalerConfiguration(
                frameWidth: workW,
                frameHeight: workH,
                scaleFactor: first,
                inputType: .video,
                usePrecomputedFlow: false,
                qualityPrioritization: .normal,
                revision: VTSuperResolutionScalerConfiguration.defaultRevision
            ) else { return .invalid }
            switch config.configurationModelStatus {
            case .ready: return .ready
            case .downloading: return .downloading(Double(config.configurationModelPercentageAvailable))
            case .downloadRequired: return .downloadRequired
            @unknown default: return .downloadRequired
            }
        }
        #endif
        return .unsupported
    }
}

#if compiler(>=6.2)
/// Keeps a super-resolution configuration alive while its model downloads.
@available(macOS 26.0, *)
public final class UpscaleModelDownload: @unchecked Sendable {
    private let config: VTSuperResolutionScalerConfiguration

    public init?(width: Int, height: Int, scaleFactor: Int) {
        guard let first = UpscaleSupport.firstPassFactor(scaleFactor: scaleFactor),
              UpscaleSupport.fits(width: width, height: height) else { return nil }
        let workW = height > SourceProbe.maxUpscaleHeight ? height : width
        let workH = height > SourceProbe.maxUpscaleHeight ? width : height
        guard let c = VTSuperResolutionScalerConfiguration(
            frameWidth: workW,
            frameHeight: workH,
            scaleFactor: first,
            inputType: .video,
            usePrecomputedFlow: false,
            qualityPrioritization: .normal,
            revision: VTSuperResolutionScalerConfiguration.defaultRevision
        ) else { return nil }
        config = c
    }

    /// Starts the system download. Progress and completion are called on the main queue.
    public func start(progress: @escaping (Double) -> Void, completion: @escaping (Error?) -> Void) {
        config.downloadConfigurationModel { error in
            completion(error)
        }
        Task.detached { [config] in
            while config.configurationModelStatus == .downloading {
                let p = Double(config.configurationModelPercentageAvailable)
                await MainActor.run { progress(p) }
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
            let p = Double(config.configurationModelPercentageAvailable)
            await MainActor.run { progress(p) }
        }
    }
}

/// Runs one or more Super Resolution passes on each frame, plus any rotation
/// and resize needed for portrait clips or unsupported scale factors.
@available(macOS 26.0, *)
public final class SuperResolutionStage {
    private final class Step {
        let processor: VTFrameProcessor
        let pool: CVPixelBufferPool
        let factor: Int
        let inputConverter: PixelBufferConverter
        var prevSrc: VTFrameProcessorFrame?
        var prevOut: VTFrameProcessorFrame?

        init(processor: VTFrameProcessor, pool: CVPixelBufferPool, factor: Int,
             inputConverter: PixelBufferConverter) {
            self.processor = processor
            self.pool = pool
            self.factor = factor
            self.inputConverter = inputConverter
        }

        func run(_ buffer: CVPixelBuffer, time: CMTime) async throws -> CVPixelBuffer {
            // The scaler expects its input in the buffer layout it advertises.
            // A reader frame can have another stride, padding or backing, and
            // then the model reads garbage and returns NaN pixels.
            let source = try inputConverter.convert(buffer)
            guard let src = VTFrameProcessorFrame(buffer: source, presentationTimeStamp: time) else {
                throw InterpolationError.badConfiguration("Could not describe a source frame for upscaling.")
            }
            var pb: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb) == kCVReturnSuccess, let outPB = pb,
                  let dst = VTFrameProcessorFrame(buffer: outPB, presentationTimeStamp: time),
                  let params = VTSuperResolutionScalerParameters(
                    sourceFrame: src,
                    previousFrame: prevSrc,
                    previousOutputFrame: prevOut,
                    opticalFlow: nil,
                    submissionMode: prevSrc == nil ? .random : .sequential,
                    destinationFrame: dst
                  ) else {
                throw InterpolationError.badConfiguration("Could not build upscale parameters.")
            }
            try await processor.processAndWait(params)
            prevSrc = src
            prevOut = dst
            return outPB
        }

        deinit { processor.endSession() }
    }

    private enum Op {
        case sr(Step)
        case lanczos(pool: CVPixelBufferPool, width: Int, height: Int)
        case rotate(pool: CVPixelBufferPool, degrees: Double)
    }

    public private(set) var inputPixelFormat: OSType = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    /// Pixel format of the frames this stage returns.
    public private(set) var outputPixelFormat: OSType = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    /// Centre pixel of the first raw scaler output, before rotation or resize.
    public private(set) var firstRawSample: String?
    /// Short text form of the steps this stage runs, for pipeline details.
    public let planDescription: String
    private let ops: [Op]
    private let context = CIContext(options: nil)

    /// `width` and `height` are the clip's natural frame size.
    public init(width: Int, height: Int, scaleFactor: Int) throws {
        guard UpscaleSupport.isSupported,
              let first = UpscaleSupport.firstPassFactor(scaleFactor: scaleFactor),
              UpscaleSupport.fits(width: width, height: height) else {
            throw InterpolationError.unsupportedUpscale
        }

        // Portrait clips encoded as tall frames are rotated to landscape for
        // the model, then rotated back afterwards.
        let rotate = height > SourceProbe.maxUpscaleHeight
        let workW = rotate ? height : width
        let workH = rotate ? width : height

        let native = UpscaleSupport.availableScaleFactors
        var passFactors: [Int] = []
        var resizeTarget: (Int, Int)? = nil

        if native.contains(scaleFactor) {
            passFactors = [scaleFactor]
        } else if first == 4 && scaleFactor == 2 {
            // The Mac can do 4× only: run 4×, then shrink to the 2× size.
            passFactors = [4]
            resizeTarget = (workW * scaleFactor, workH * scaleFactor)
        } else if first == 2 && scaleFactor == 4 {
            // The Mac can do 2× only: chain a second 2× pass when the intermediate
            // frame still fits the model input limit; otherwise scale up the rest.
            if workW * 2 <= SourceProbe.maxUpscaleWidth && workH * 2 <= SourceProbe.maxUpscaleHeight {
                passFactors = [2, 2]
            } else {
                passFactors = [2]
                resizeTarget = (workW * scaleFactor, workH * scaleFactor)
            }
        } else {
            throw InterpolationError.unsupportedUpscale
        }

        var sourceAttrs: [String: Any]? = nil
        var destAttrs: [String: Any]? = nil
        var currentW = workW
        var currentH = workH
        var previousFormat: OSType? = nil
        var ops: [Op] = []

        for (i, factor) in passFactors.enumerated() {
            guard let config = VTSuperResolutionScalerConfiguration(
                frameWidth: currentW,
                frameHeight: currentH,
                scaleFactor: factor,
                inputType: .video,
                usePrecomputedFlow: false,
                qualityPrioritization: .normal,
                revision: VTSuperResolutionScalerConfiguration.defaultRevision
            ) else {
                throw InterpolationError.badConfiguration("\(currentW)×\(currentH) can't be upscaled by \(factor)×.")
            }
            guard config.configurationModelStatus == .ready else {
                throw InterpolationError.upscaleModelMissing
            }
            let src = Self.toAny(config.sourcePixelBufferAttributes)
            let dst = Self.toAny(config.destinationPixelBufferAttributes)
            if i == 0 {
                sourceAttrs = src
                inputPixelFormat = PixelFormatAttribute.formats(from: config.sourcePixelBufferAttributes).first
                    ?? inputPixelFormat
            }
            destAttrs = dst
            if let f = PixelFormatAttribute.formats(from: config.destinationPixelBufferAttributes).first {
                outputPixelFormat = f
            }
            // The scaler writes into this pool; frames must be IOSurface-backed
            // so later stages and the encoder can read them.
            var poolAttrs = dst
            if poolAttrs[kCVPixelBufferIOSurfacePropertiesKey as String] == nil {
                poolAttrs[kCVPixelBufferIOSurfacePropertiesKey as String] = [String: Any]()
            }
            var poolOut: CVPixelBufferPool?
            guard CVPixelBufferPoolCreate(nil, nil, poolAttrs as CFDictionary, &poolOut) == kCVReturnSuccess,
                  let pool = poolOut else {
                throw InterpolationError.badConfiguration("Could not create an upscale pixel buffer pool.")
            }
            let processor = VTFrameProcessor()
            try processor.startSession(configuration: config)
            // Copy each input frame into this pass's own source layout first.
            let srcFormat = PixelFormatAttribute.formats(from: config.sourcePixelBufferAttributes).first
                ?? previousFormat
            guard let srcFormat else {
                throw InterpolationError.badConfiguration("Could not read the upscale input pixel format.")
            }
            let inputConverter = try PixelBufferConverter(attributes: config.sourcePixelBufferAttributes,
                                                         width: currentW, height: currentH,
                                                         pixelFormat: srcFormat)
            ops.append(.sr(Step(processor: processor, pool: pool, factor: factor, inputConverter: inputConverter)))
            previousFormat = PixelFormatAttribute.formats(from: config.destinationPixelBufferAttributes).first ?? srcFormat
            currentW *= factor
            currentH *= factor
        }

        // Rotate the source frame into landscape for the model.
        if rotate, let attrs = sourceAttrs {
            guard let pool = Self.makePool(attrs: attrs, width: workW, height: workH) else {
                throw InterpolationError.badConfiguration("Could not create a rotation pixel buffer pool.")
            }
            ops.insert(.rotate(pool: pool, degrees: 90), at: 0)
        }

        // Resize after the last pass when the requested factor needs a fallback.
        if let target = resizeTarget {
            guard let pool = Self.makePool(attrs: destAttrs ?? [:], width: target.0, height: target.1) else {
                throw InterpolationError.badConfiguration("Could not create a resize pixel buffer pool.")
            }
            ops.append(.lanczos(pool: pool, width: target.0, height: target.1))
            currentW = target.0
            currentH = target.1
        }

        // Rotate back to the original portrait orientation.
        if rotate, let attrs = destAttrs {
            guard let pool = Self.makePool(attrs: attrs, width: currentH, height: currentW) else {
                throw InterpolationError.badConfiguration("Could not create a rotation pixel buffer pool.")
            }
            ops.append(.rotate(pool: pool, degrees: -90))
        }

        self.ops = ops
        var plan = "passes [\(passFactors.map { "\($0)×" }.joined(separator: ", "))]"
        if let target = resizeTarget { plan += ", resize to \(target.0)×\(target.1)" }
        if rotate { plan += ", rotate" }
        self.planDescription = plan
    }

    public func process(buffer: CVPixelBuffer, time: CMTime) async throws -> CVPixelBuffer {
        var buf = buffer
        for op in ops {
            switch op {
            case .sr(let step):
                buf = try await step.run(buf, time: time)
                if firstRawSample == nil { firstRawSample = PixelSample.rghaCenter(buf) }
            case .lanczos(let pool, let w, let h):
                buf = try resize(buf, pool: pool, width: w, height: h)
            case .rotate(let pool, let degrees):
                buf = try rotate(buf, pool: pool, degrees: degrees)
            }
        }
        return buf
    }

    // MARK: - Core Image helpers

    private func resize(_ buffer: CVPixelBuffer, pool: CVPixelBufferPool, width: Int, height: Int) throws -> CVPixelBuffer {
        let image = CIImage(cvPixelBuffer: buffer)
        let scaleX = CGFloat(width) / image.extent.width
        let scaleY = CGFloat(height) / image.extent.height
        let scaled: CIImage
        if let filter = CIFilter(name: "CILanczosScaleTransform") {
            filter.setValue(image, forKey: kCIInputImageKey)
            filter.setValue(scaleY, forKey: kCIInputScaleKey)
            filter.setValue(scaleX / scaleY, forKey: kCIInputAspectRatioKey)
            scaled = (filter.outputImage ?? image).cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
        } else {
            scaled = image.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
        }
        var out: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess, let out else {
            throw InterpolationError.badConfiguration("Could not allocate a resized frame.")
        }
        context.render(scaled, to: out, bounds: CGRect(x: 0, y: 0, width: width, height: height),
                       colorSpace: CGColorSpaceCreateDeviceRGB())
        return out
    }

    private func rotate(_ buffer: CVPixelBuffer, pool: CVPixelBufferPool, degrees: Double) throws -> CVPixelBuffer {
        var image = CIImage(cvPixelBuffer: buffer)
            .transformed(by: CGAffineTransform(rotationAngle: CGFloat(degrees * .pi / 180)))
        let e = image.extent
        image = image.transformed(by: CGAffineTransform(translationX: -e.origin.x, y: -e.origin.y))
        let w = Int(e.width.rounded())
        let h = Int(e.height.rounded())
        var out: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess, let out else {
            throw InterpolationError.badConfiguration("Could not allocate a rotated frame.")
        }
        context.render(image, to: out, bounds: CGRect(x: 0, y: 0, width: w, height: h),
                       colorSpace: CGColorSpaceCreateDeviceRGB())
        return out
    }

    // MARK: - Pool helpers

    private static func toAny(_ attrs: [String: any Sendable]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (key, value) in attrs { out[key] = value }
        return out
    }

    private static func makePool(attrs: [String: Any], width: Int, height: Int) -> CVPixelBufferPool? {
        var a = attrs
        a[kCVPixelBufferWidthKey as String] = width
        a[kCVPixelBufferHeightKey as String] = height
        if a[kCVPixelBufferIOSurfacePropertiesKey as String] == nil {
            a[kCVPixelBufferIOSurfacePropertiesKey as String] = [String: Any]()
        }
        var poolOut: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(nil, nil, a as CFDictionary, &poolOut) == kCVReturnSuccess else { return nil }
        return poolOut
    }
}
#endif
