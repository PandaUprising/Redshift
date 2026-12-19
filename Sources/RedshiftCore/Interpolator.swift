import AVFoundation
import CoreMedia
import VideoToolbox

// MARK: - Options

public enum OutputCodec: String, CaseIterable, Codable {
    case hevc = "HEVC"
    case h264 = "H.264"
    case proRes422 = "ProRes 422"

    public var avCodec: AVVideoCodecType {
        switch self {
        case .hevc: return AVVideoCodecType.hevc
        case .h264: return AVVideoCodecType.h264
        case .proRes422: return AVVideoCodecType.proRes422
        }
    }
    public var acceptsQuality: Bool { self != .proRes422 }
    /// Default file extension for an output written with this codec.
    public var fileExtension: String { self == .h264 ? "mp4" : "mov" }
}

public struct InterpolationOptions {
    public var multiplier: Int = 2
    public var prioritizeQuality: Bool = true
    public var codec: OutputCodec = .hevc
    public var quality: Double = 0.85          // 0.4 ... 1.0, ignored for ProRes
    public var overwrite: Bool = false
    /// Super Resolution scale factor. 1 turns upscaling off.
    public var upscaleFactor: Int = 1
    /// VideoToolbox motion blur on the output frames (macOS 26 SDK+).
    public var motionBlur: Bool = false
    /// Motion blur strength, 1...100.
    public var motionBlurStrength: Int = 50
    /// Playback speed. 1 is normal; 0.5 and 0.25 are slow motion (needs
    /// interpolation); 2, 4 and 8 are time-lapse (drops frames, no interpolation).
    public var speed: Double = 1.0

    public init(multiplier: Int = 2, prioritizeQuality: Bool = true,
                codec: OutputCodec = .hevc, quality: Double = 0.85,
                overwrite: Bool = false, upscaleFactor: Int = 1,
                motionBlur: Bool = false, motionBlurStrength: Int = 50,
                speed: Double = 1.0) {
        // The multiplier is checked by SourceProbe.validate; quality is clamped
        // here so an out-of-range AVQualityKey can never reach the writer.
        self.multiplier = multiplier
        self.prioritizeQuality = prioritizeQuality
        self.codec = codec
        self.quality = min(max(quality, Self.qualityRange.lowerBound), Self.qualityRange.upperBound)
        self.overwrite = overwrite
        self.upscaleFactor = upscaleFactor
        self.motionBlur = motionBlur
        self.motionBlurStrength = min(max(motionBlurStrength, 1), 100)
        self.speed = speed
    }

    /// The advertised presets; any integer in this range is accepted, so a
    /// custom factor such as 3× or 6× still works.
    public static let presetMultipliers = [2, 4, 8]
    public static let multiplierRange = 2...8
    public static let qualityRange = 0.4...1.0
    /// Playback speeds the engine accepts.
    public static let speeds: [Double] = [0.25, 0.5, 1.0, 2.0, 4.0, 8.0]

    public var isPreset: Bool { Self.presetMultipliers.contains(multiplier) }
}

// MARK: - Report

public struct InterpolationReport {
    public init() {}
    public var sourceFrames: Int = 0
    public var outputFrames: Int = 0
    public var generatedFrames: Int = 0
    public var expectedFrames: Int = 0
    public var droppedFrames: Int = 0
    public var audioSamples: Int = 0
    /// True when the audio track was copied as-is, without re-encoding.
    public var audioCopied: Bool = false
    public var outputSizeBytes: Int = 0
    public var outputWidth: Int = 0
    public var outputHeight: Int = 0
    public var durationSeconds: Double = 0
    public var elapsedSeconds: Double = 0
    public var speed: Double = 1.0
    public var motionBlurApplied: Bool = false
    public var warnings: [String] = []
    /// Pipeline details: pixel formats and conversions. Shown in the app's
    /// Result card and by `redshift-cli --debug`.
    public var debugLines: [String] = []

    public var isClean: Bool { droppedFrames == 0 }
    public var headline: String {
        "\(sourceFrames) → \(outputFrames) frames" + (isClean ? "" : " · \(droppedFrames) dropped")
    }
}

// MARK: - Errors

public enum InterpolationError: LocalizedError {
    case unsupported
    case noVideoTrack
    case badConfiguration(String)
    case invalidInput(String)
    case writerFailed(String)
    case appendFailed(String)
    case cancelled
    case unsupportedUpscale
    case upscaleModelMissing
    case unsupportedMotionBlur

    public var message: String { errorDescription ?? "unknown error" }

    public var errorDescription: String? {
        switch self {
        case .unsupported: return "Frame-rate conversion isn't supported on this Mac."
        case .noVideoTrack: return "That file has no video track."
        case .badConfiguration(let m): return "Couldn't configure the processor: \(m)"
        case .invalidInput(let m): return "Can't process this file: \(m)"
        case .writerFailed(let m): return "Export failed: \(m)"
        case .appendFailed(let m): return "A frame was rejected by the writer: \(m)"
        case .cancelled: return "Interpolation cancelled."
        case .unsupportedUpscale: return "Super Resolution upscaling isn't supported on this Mac."
        case .upscaleModelMissing: return "The Super Resolution model isn't downloaded. Download it in the app first."
        case .unsupportedMotionBlur: return "Motion blur isn't supported on this Mac."
        }
    }
}

// MARK: - Engine

public final class Interpolator {
    public init() {}

    /// AVAssetWriter quantises presentation timestamps onto this grid; see
    /// SourceProbe.writerGrid. Emitting on the same grid avoids the writer
    /// re-rounding our timestamps independently.
    private let grid: CMTimeScale = 600

    public func run(input: URL,
                    output: URL,
                    options: InterpolationOptions,
                    analysis knownAnalysis: SourceAnalysis? = nil,
                    progress: @escaping (Double) -> Void) async throws -> InterpolationReport {
        let started = Date()
        var debugLines: [String] = []
        var samples: [String] = []
        var convertedForFRC = 0

        let speed = options.speed > 0 ? options.speed : 1.0
        let timeLapse = speed > 1.0001
        let timeLapseStride = timeLapse ? max(1, Int(speed.rounded())) : 1
        let doUpscale = options.upscaleFactor > 1
        // Time-lapse drops frames, so it never interpolates.
        let mult = timeLapse ? 1 : (options.multiplier >= 2 ? options.multiplier : 1)
        let doFRC = mult >= 2

        if doFRC {
            guard VTFrameRateConversionConfiguration.isSupported else { throw InterpolationError.unsupported }
        }
        if options.motionBlur {
            guard MotionBlurSupport.isSupported else { throw InterpolationError.unsupportedMotionBlur }
        }
        if !doFRC && !doUpscale && !timeLapse {
            throw InterpolationError.invalidInput("Nothing to do: turn on interpolation or upscaling.")
        }

        // MARK: Source
        let asset = AVURLAsset(url: input)
        guard let vTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw InterpolationError.noVideoTrack
        }
        let aTrack = try await asset.loadTracks(withMediaType: .audio).first
        let size = try await vTrack.load(.naturalSize)
        let transform = try await vTrack.load(.preferredTransform)
        let duration = try await asset.load(.duration)
        let startTime = try await vTrack.load(.timeRange).start.seconds
        // Clips can start at a non-zero time. Shift the video timeline back to
        // zero so the writer session (which starts at zero) has no gap at the front.
        let offset = startTime.isFinite ? startTime : 0
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        let scale = doUpscale ? options.upscaleFactor : 1
        let outputWidth = width * scale
        let outputHeight = height * scale
        // Report sizes the way the clip is shown on screen (rotation applied).
        let displayW = Int((abs(size.width * transform.a) + abs(size.height * transform.c)).rounded())
        let displayH = Int((abs(size.width * transform.b) + abs(size.height * transform.d)).rounded())

        // MARK: Validate before doing any work
        let analysis: SourceAnalysis
        if let knownAnalysis {
            analysis = knownAnalysis
        } else {
            analysis = try await SourceProbe.analyse(input)
        }
        let issues = SourceProbe.validate(analysis, multiplier: options.multiplier,
                                          codec: options.codec, upscaleFactor: options.upscaleFactor,
                                          speed: speed, motionBlur: options.motionBlur)
        let blockers = issues.filter { $0.severity == .blocker }.map { $0.message }
        if !blockers.isEmpty { throw InterpolationError.invalidInput(blockers.joined(separator: "\n")) }

        var report = InterpolationReport()
        report.durationSeconds = duration.seconds / speed
        report.speed = speed
        report.outputWidth = displayW * scale
        report.outputHeight = displayH * scale
        report.warnings = issues.filter { $0.severity == .warning }.map { $0.message }

        var pixelFormat: OSType = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange

        // MARK: Super Resolution (optional, macOS 26+)
        var upscaleFrame: ((CVPixelBuffer, CMTime) async throws -> CVPixelBuffer)?
        var upscaleSample: (() -> String?)?
        var srStage: AnyObject?
        #if compiler(>=6.2)
        if doUpscale {
            guard #available(macOS 26.0, *) else { throw InterpolationError.unsupportedUpscale }
            let stage = try SuperResolutionStage(width: width, height: height,
                                                 scaleFactor: options.upscaleFactor)
            srStage = stage
            pixelFormat = stage.inputPixelFormat
            debugLines.append("super resolution: input \(PixelFormatAttribute.name(stage.inputPixelFormat)), output \(PixelFormatAttribute.name(stage.outputPixelFormat)); \(stage.planDescription)")
            upscaleFrame = { buffer, time in
                try await stage.process(buffer: buffer, time: time)
            }
            upscaleSample = { stage.firstRawSample }
        }
        #else
        if doUpscale { throw InterpolationError.unsupportedUpscale }
        #endif
        // Keep the stage alive until the run ends.
        defer { _ = srStage }

        // MARK: Frame Rate Conversion (optional)
        var frcProcessor: VTFrameProcessor?
        var frcPool: CVPixelBufferPool?
        var frcSourceFormat: OSType?
        var frcConverter: PixelBufferConverter?
        if doFRC {
            guard let config = VTFrameRateConversionConfiguration(
                frameWidth: outputWidth,
                frameHeight: outputHeight,
                usePrecomputedFlow: false,
                qualityPrioritization: options.prioritizeQuality ? .quality : .normal,
                revision: VTFrameRateConversionConfiguration.defaultRevision
            ) else {
                throw InterpolationError.badConfiguration("\(outputWidth)×\(outputHeight) is outside the supported frame size range.")
            }
            let processor = VTFrameProcessor()
            try processor.startSession(configuration: config)
            frcProcessor = processor
            let attrs = config.sourcePixelBufferAttributes
            let sourceFormats = PixelFormatAttribute.formats(from: attrs)
            // If the configuration leaves the source format open (or the
            // attribute cannot be read), fall back to the 8-bit 4:2:0 format
            // that frame-rate conversion is known to accept.
            frcSourceFormat = sourceFormats.first
                ?? (doUpscale ? kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange : nil)
            if !doUpscale {
                pixelFormat = sourceFormats.first ?? pixelFormat
            }
            var poolAttrs: [String: Any] = [:]
            for (key, value) in config.destinationPixelBufferAttributes { poolAttrs[key] = value }
            if poolAttrs[kCVPixelBufferIOSurfacePropertiesKey as String] == nil {
                poolAttrs[kCVPixelBufferIOSurfacePropertiesKey as String] = [String: Any]()
            }
            let destFormats = PixelFormatAttribute.formats(from: config.destinationPixelBufferAttributes)
            var poolOut: CVPixelBufferPool?
            let poolStatus = CVPixelBufferPoolCreate(nil, nil, poolAttrs as CFDictionary, &poolOut)
            guard poolStatus == kCVReturnSuccess, let pool = poolOut else {
                throw InterpolationError.badConfiguration("Could not create a destination pixel buffer pool.")
            }
            frcPool = pool
            // Super Resolution and frame-rate conversion have separate buffer
            // requirements, even when both name the same pixel format. Upscaled
            // frames are always copied into a pool that matches the frame-rate
            // converter's source attributes; handing it buffers from another
            // pool gives garbled green/black frames.
            if doUpscale, let fmt = frcSourceFormat {
                frcConverter = try PixelBufferConverter(attributes: attrs,
                                                        width: outputWidth, height: outputHeight,
                                                        pixelFormat: fmt)
            }
            let expected = sourceFormats.map { PixelFormatAttribute.name($0) }.joined(separator: ",")
            let produced = destFormats.map { PixelFormatAttribute.name($0) }.joined(separator: ",")
            let target = frcSourceFormat.map { PixelFormatAttribute.name($0) } ?? "none"
            debugLines.append("interpolation: FRC source formats [\(expected)], destination formats [\(produced)], conversion target \(target)")
        }
        debugLines.insert("reader: \(PixelFormatAttribute.name(pixelFormat))", at: 0)
        defer { frcProcessor?.endSession() }

        // MARK: Motion Blur (optional)
        var blurStage: AnyObject?
        var blurEnqueue: ((CVPixelBuffer, Double) async throws -> (buffer: CVPixelBuffer, seconds: Double)?)?
        var blurFlush: (() async throws -> (buffer: CVPixelBuffer, seconds: Double)?)?
        #if compiler(>=6.2)
        if options.motionBlur {
            let stage = try MotionBlurStage(width: outputWidth, height: outputHeight,
                                            strength: options.motionBlurStrength)
            blurStage = stage
            blurEnqueue = { buffer, seconds in try await stage.enqueue(buffer, seconds: seconds) }
            blurFlush = { try await stage.flush() }
        }
        #else
        if options.motionBlur { throw InterpolationError.unsupportedMotionBlur }
        #endif
        defer { _ = blurStage }
        let copiesAudio = abs(speed - 1) < 0.0001

        // MARK: Output location
        if FileManager.default.fileExists(atPath: output.path) {
            if options.overwrite {
                try FileManager.default.removeItem(at: output)
            } else {
                throw InterpolationError.invalidInput("Output \(output.lastPathComponent) already exists. Delete it or choose another name.")
            }
        }
        let fileType: AVFileType = output.pathExtension.lowercased() == "mp4" ? .mp4 : .mov

        var activeWriter: AVAssetWriter?
        do {
            // MARK: Reader
            let reader = try AVAssetReader(asset: asset)
            let vOut = AVAssetReaderTrackOutput(track: vTrack, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
                kCVPixelBufferMetalCompatibilityKey as String: true
            ])
            reader.add(vOut)

            var aOut: AVAssetReaderTrackOutput?
            if let aTrack, copiesAudio {
                // outputSettings nil = compressed samples pass through untouched.
                let o = AVAssetReaderTrackOutput(track: aTrack, outputSettings: nil)
                reader.add(o)
                aOut = o
            }

            // MARK: Writer
            let writer = try AVAssetWriter(outputURL: output, fileType: fileType)
            activeWriter = writer

            var videoSettings: [String: Any] = [
                AVVideoCodecKey: options.codec.avCodec,
                AVVideoWidthKey: outputWidth,
                AVVideoHeightKey: outputHeight
            ]
            if options.codec.acceptsQuality {
                videoSettings[AVVideoCompressionPropertiesKey] = [AVVideoQualityKey: options.quality]
            }

            let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            vIn.transform = transform
            vIn.expectsMediaDataInRealTime = false
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: nil)
            writer.add(vIn)

            var aIn: AVAssetWriterInput?
            if let aTrack, copiesAudio {
                // outputSettings nil = no re-encode; the source audio is copied.
                let fd = try await aTrack.load(.formatDescriptions).first
                let i = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: fd)
                i.expectsMediaDataInRealTime = false
                writer.add(i)
                aIn = i
            }

            guard reader.startReading() else { throw InterpolationError.writerFailed(reader.error?.localizedDescription ?? "reader") }
            guard writer.startWriting() else { throw InterpolationError.writerFailed(writer.error?.localizedDescription ?? "writer") }
            writer.startSession(atSourceTime: .zero)

            var lastTick: Int64 = -1

            /// Pure grid conversion - no side effects. Used for the frames handed to
            /// VideoToolbox, which only needs an accurate time, not an ordered one.
            func gridTime(_ seconds: Double) -> CMTime {
                CMTimeMake(value: Int64((seconds * Double(grid)).rounded(.toNearestOrAwayFromZero)), timescale: grid)
            }

            /// Writer timestamps: rounded to the grid *and* forced strictly increasing.
            /// Only the frames we actually append advance the cursor.
            func stamp(_ seconds: Double) -> CMTime {
                var tick = Int64((seconds * Double(grid)).rounded(.toNearestOrAwayFromZero))
                if tick < 0 { tick = 0 }
                if tick <= lastTick { tick = lastTick + 1 }
                lastTick = tick
                return CMTimeMake(value: tick, timescale: grid)
            }

            // The writer's queue fills up; readiness comes back once it drains. Without
            // a ceiling here a stalled writer would hang the job forever instead of
            // reporting a failure.
            func waitForSpace(on input: AVAssetWriterInput) throws {
                var waited = 0.0
                while !input.isReadyForMoreMediaData {
                    if Task.isCancelled { throw InterpolationError.cancelled }
                    Thread.sleep(forTimeInterval: 0.005)
                    waited += 0.005
                    if waited > 30 {
                        throw InterpolationError.writerFailed("the writer stopped accepting frames after 30 s")
                    }
                }
            }

            func append(_ buffer: CVPixelBuffer, at seconds: Double) throws {
                try waitForSpace(on: vIn)
                if !adaptor.append(buffer, withPresentationTime: stamp(seconds)) {
                    throw InterpolationError.appendFailed("the writer rejected a frame at \(seconds)s")
                }
                report.outputFrames += 1
            }

            /// Sends a finished output frame through motion blur when it is on.
            func emit(_ buffer: CVPixelBuffer, at seconds: Double) async throws {
                if let enqueue = blurEnqueue {
                    if let done = try await enqueue(buffer, seconds) {
                        try append(done.buffer, at: done.seconds)
                    }
                } else {
                    try append(buffer, at: seconds)
                }
            }

            // MARK: Audio
            // Audio is written first and marked finished before video starts. The
            // writer then accepts video without waiting for audio to interleave.
            // (Pumping audio and video together deadlocked the writer on some clips.)
            if let aOut, let aIn {
                var copied = true
                while let sb = aOut.copyNextSampleBuffer() {
                    if Task.isCancelled { throw InterpolationError.cancelled }
                    try waitForSpace(on: aIn)
                    if aIn.append(sb) {
                        report.audioSamples += 1
                    } else {
                        report.warnings.append("Audio track could not be written; it was skipped.")
                        copied = false
                        break
                    }
                }
                aIn.markAsFinished()
                report.audioCopied = copied && report.audioSamples > 0
            }

            // MARK: Video
            let phases: [Double] = doFRC ? (1..<mult).map { Double($0) / Double(mult) } : []
            var previous: (buffer: CVPixelBuffer, seconds: Double)?
            var sourceFrames = 0
            let expectedSource = max(1, analysis.estimatedFrames / timeLapseStride)
            var sourceIndex = 0

            while let sb = vOut.copyNextSampleBuffer() {
                if Task.isCancelled { throw InterpolationError.cancelled }
                guard let current = CMSampleBufferGetImageBuffer(sb) else { continue }
                sourceIndex += 1
                // Time-lapse keeps every Nth source frame and throws the rest away.
                if timeLapse && (sourceIndex - 1) % timeLapseStride != 0 { continue }
                // Output time runs at 1/speed of source time: slow motion stretches
                // the clip, time-lapse shortens it.
                let rawSeconds = max(0, CMSampleBufferGetPresentationTimeStamp(sb).seconds - offset)
                let seconds = rawSeconds / speed
                sourceFrames += 1

                // Stage 1: super resolution turns the source frame into a bigger one.
                var frameBuffer = current
                if sourceFrames == 1 { samples.append("first reader frame pixel: \(PixelSample.rghaCenter(current))") }
                if let upscaleFrame {
                    frameBuffer = try await upscaleFrame(frameBuffer, gridTime(seconds))
                    if sourceFrames == 1 {
                        samples.append("first raw upscaled frame pixel: \(upscaleSample?() ?? "none")")
                        samples.append("first upscaled frame pixel: \(PixelSample.rghaCenter(frameBuffer))")
                    }
                }
                // Frame-rate conversion needs source frames in its own buffer
                // layout (pixel format, padding and IOSurface backing). Copy
                // every upscaled frame into that layout before handing it on.
                if doFRC, doUpscale, let converter = frcConverter {
                    frameBuffer = try converter.convert(frameBuffer)
                    convertedForFRC += 1
                    if sourceFrames == 1 { samples.append("first converted frame pixel: \(PixelSample.rghaCenter(frameBuffer))") }
                }

                // Stage 2: frame-rate conversion (or just emit the frame).
                if let prev = previous, doFRC, let oc = frcProcessor, let opool = frcPool {
                    try await emit(prev.buffer, at: prev.seconds)

                    let delta = max(0, seconds - prev.seconds)
                    var destFrames: [VTFrameProcessorFrame] = []
                    for phase in phases {
                        var pb: CVPixelBuffer?
                        let status = CVPixelBufferPoolCreatePixelBuffer(nil, opool, &pb)
                        guard status == kCVReturnSuccess, let pb,
                              let f = VTFrameProcessorFrame(buffer: pb,
                                                            presentationTimeStamp: gridTime(prev.seconds + delta * phase)) else {
                            throw InterpolationError.badConfiguration("Could not allocate an interpolated frame.")
                        }
                        destFrames.append(f)
                    }

                    guard let srcFrame = VTFrameProcessorFrame(buffer: prev.buffer, presentationTimeStamp: gridTime(prev.seconds)),
                          let nextFrame = VTFrameProcessorFrame(buffer: frameBuffer, presentationTimeStamp: gridTime(seconds)) else {
                        throw InterpolationError.badConfiguration("Could not describe a source frame.")
                    }

                    guard let params = VTFrameRateConversionParameters(
                        sourceFrame: srcFrame,
                        nextFrame: nextFrame,
                        opticalFlow: nil,
                        interpolationPhase: phases.map { Float($0) },
                        submissionMode: .sequential,
                        destinationFrames: destFrames
                    ) else {
                        throw InterpolationError.badConfiguration("Could not build conversion parameters.")
                    }

                    try await oc.processAndWait(params)
                    if sourceFrames == 2, let first = destFrames.first {
                        samples.append("first interpolated frame pixel: \(PixelSample.rghaCenter(first.buffer))")
                    }

                    for (i, f) in destFrames.enumerated() {
                        try await emit(f.buffer, at: prev.seconds + delta * phases[i])
                    }
                } else if let prev = previous {
                    try await emit(prev.buffer, at: prev.seconds)
                }

                previous = (frameBuffer, seconds)
                progress(min(1, Double(sourceFrames) / Double(expectedSource)))
            }

            if let last = previous { try await emit(last.buffer, at: last.seconds) }
            if let flush = blurFlush, let done = try await flush() {
                try append(done.buffer, at: done.seconds)
            }
            vIn.markAsFinished()
            report.motionBlurApplied = options.motionBlur
            if doFRC { debugLines.append("interpolated input frames converted: \(convertedForFRC)") }
            debugLines.append(contentsOf: samples)
            report.debugLines = debugLines
            report.sourceFrames = sourceFrames
            report.expectedFrames = sourceFrames + (mult - 1) * max(0, sourceFrames - 1)
            report.generatedFrames = report.outputFrames - sourceFrames
            report.droppedFrames = max(0, report.expectedFrames - report.outputFrames)

            await writer.finishWriting()
            if writer.status != .completed {
                throw InterpolationError.writerFailed(writer.error?.localizedDescription ?? "unknown")
            }

            // Look at the first output frames: garbled green or blank black
            // frames mean a stage produced bad buffers.
            let bad = (try? await OutputCheck.badFrames(url: output, limit: 16)) ?? []
            if !bad.isEmpty {
                let shown = bad.prefix(10).map { "\($0.index)" }.joined(separator: ", ")
                let more = bad.count > 10 ? ", …" : ""
                report.warnings.append("Output check: \(bad.count) of the first 16 output frames look blank or garbled (frames \(shown)\(more)).")
            }
        } catch {
            // Cancelled or failed: stop the writer and remove the partial file.
            activeWriter?.cancelWriting()
            try? FileManager.default.removeItem(at: output)
            throw error
        }

        report.elapsedSeconds = Date().timeIntervalSince(started)
        report.outputSizeBytes = (try? FileManager.default.attributesOfItem(atPath: output.path)[.size] as? Int) ?? 0
        progress(1)
        return report
    }
}
