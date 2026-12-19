import Foundation
import AVFoundation
import CoreMedia
import CoreVideo
import VideoToolbox

// MARK: - Pixel format attributes

/// Reads pixel formats from a VideoToolbox pixel buffer attributes dictionary.
/// The value may be one number or an array, and arrives as NSNumber/NSArray,
/// so a plain `as? OSType` cast can fail silently.
public enum PixelFormatAttribute {
    public static func formats(from attributes: [String: any Sendable]) -> [OSType] {
        guard let value = attributes[kCVPixelBufferPixelFormatTypeKey as String] else { return [] }
        if let list = value as? [Any] { return list.compactMap { single($0) } }
        return single(value).map { [$0] } ?? []
    }

    public static func single(_ value: Any) -> OSType? {
        if let v = value as? OSType { return v }
        if let n = value as? NSNumber { return n.uint32Value }
        return nil
    }

    /// Human-readable four-character code for logs (for example "420v").
    public static func name(_ code: OSType) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
        if bytes.allSatisfy({ $0 >= 32 && $0 < 127 }), let s = String(bytes: bytes, encoding: .ascii) {
            return s
        }
        return String(format: "0x%08X", code)
    }
}

// MARK: - Frame processor helper

extension VTFrameProcessor {
    /// Runs one `process(parameters:)` call and waits until the processor has
    /// finished writing its destination frame(s). The async overload can return
    /// before the output is written, so the completion-handler form is used.
    func processAndWait(_ parameters: any VTFrameProcessorParameters) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            process(parameters: parameters) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }
}

// MARK: - Pixel sample (diagnostics)

/// Reads the centre pixel of an RGhA frame so pipeline details can show whether
/// a stage produced real image data.
public enum PixelSample {
    public static func rghaCenter(_ buffer: CVPixelBuffer) -> String {
        let fmt = CVPixelBufferGetPixelFormatType(buffer)
        guard fmt == kCVPixelFormatType_64RGBAHalf else {
            return "format \(PixelFormatAttribute.name(fmt))"
        }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        guard w > 0, h > 0, let base = CVPixelBufferGetBaseAddress(buffer) else { return "no base address" }
        let row = CVPixelBufferGetBytesPerRow(buffer)
        let p = base.advanced(by: (h / 2) * row + (w / 2) * 8).assumingMemoryBound(to: UInt16.self)
        let c = (0..<4).map { String(format: "%.3f", halfToFloat(p[$0])) }
        return "RGBA \(c.joined(separator: " "))"
    }

    /// IEEE 754 half-precision bits to Float (avoids Float16, which needs arm64).
    public static func halfToFloat(_ bits: UInt16) -> Float {
        let sign: Float = (bits & 0x8000) != 0 ? -1 : 1
        let exp = Int((bits >> 10) & 0x1F)
        let frac = Int(bits & 0x3FF)
        if exp == 0 { return sign * Float(frac) * powf(2, -24) }
        if exp == 31 { return frac == 0 ? sign * .infinity : .nan }
        return sign * (1 + Float(frac) / 1024) * powf(2, Float(exp - 15))
    }
}

// MARK: - Pixel buffer conversion

/// Converts pixel buffers to another pixel format and/or size with
/// VideoToolbox's pixel transfer session. Used between pipeline stages whose
/// pixel formats differ; avoids Core Image colour-space pitfalls and works on
/// IOSurface-backed buffers from CVPixelBuffer pools.
public final class PixelBufferConverter {
    private let session: VTPixelTransferSession
    private let pool: CVPixelBufferPool

    public init(attributes: [String: any Sendable], width: Int, height: Int,
                pixelFormat: OSType) throws {
        var a: [String: Any] = [:]
        for (key, value) in attributes { a[key] = value }
        a[kCVPixelBufferPixelFormatTypeKey as String] = pixelFormat
        a[kCVPixelBufferWidthKey as String] = width
        a[kCVPixelBufferHeightKey as String] = height
        if a[kCVPixelBufferIOSurfacePropertiesKey as String] == nil {
            a[kCVPixelBufferIOSurfacePropertiesKey as String] = [String: Any]()
        }
        var outPool: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(nil, nil, a as CFDictionary, &outPool) == kCVReturnSuccess,
              let pool = outPool else {
            throw InterpolationError.badConfiguration("Could not create a pixel buffer conversion pool.")
        }
        var newSession: VTPixelTransferSession?
        guard VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &newSession) == noErr,
              let session = newSession else {
            throw InterpolationError.badConfiguration("Could not create a pixel transfer session.")
        }
        self.pool = pool
        self.session = session
    }

    public func convert(_ buffer: CVPixelBuffer) throws -> CVPixelBuffer {
        var out: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess, let out else {
            throw InterpolationError.badConfiguration("Could not allocate a converted frame.")
        }
        let status = VTPixelTransferSessionTransferImage(session, from: buffer, to: out)
        guard status == noErr else {
            throw InterpolationError.badConfiguration("Could not convert a frame's pixel format (error \(status)).")
        }
        return out
    }

    deinit { VTPixelTransferSessionInvalidate(session) }
}

// MARK: - Target frame rate

/// Turns a target output frame rate into the integer multiplier the engine uses.
public enum FrameRatePlan {
    /// Picks the multiplier (2...8) whose output frame rate is closest to `targetFPS`.
    /// Returns nil when the target is not above the source rate (nothing to add).
    public static func multiplier(sourceFPS: Double, targetFPS: Double) -> Int? {
        guard sourceFPS > 0, targetFPS > sourceFPS * 1.25 else { return nil }
        let lo = InterpolationOptions.multiplierRange.lowerBound
        let hi = InterpolationOptions.multiplierRange.upperBound
        var best = lo
        var bestDiff = Double.greatestFiniteMagnitude
        for m in lo...hi {
            let diff = abs(Double(m) * sourceFPS - targetFPS)
            // On a tie prefer the higher factor (the smoother result).
            if diff <= bestDiff + 0.0001 {
                bestDiff = diff
                best = m
            }
        }
        return best
    }
}

// MARK: - Output size estimate

/// Rough output size before a run, from pixels, frame rate and codec.
public enum OutputSizeEstimate {
    /// Audio bitrate used in the estimate (bits per second).
    public static let audioBitrate: Double = 192_000

    /// Bits per pixel per frame for the codec at the given quality.
    public static func bitsPerPixel(codec: OutputCodec, quality: Double) -> Double {
        let q = min(max(quality, 0.4), 1.0)
        let t = (q - 0.4) / 0.6
        switch codec {
        case .proRes422: return 2.4
        case .hevc: return 0.06 + 0.16 * t
        case .h264: return 0.09 + 0.26 * t
        }
    }

    /// Estimated size in bytes. `fps` and `duration` describe the output frames
    /// (so a 2× interpolation passes the output frame rate).
    public static func estimateBytes(width: Int, height: Int, fps: Double, duration: Double,
                                     codec: OutputCodec, quality: Double,
                                     hasAudio: Bool, copiesAudio: Bool = true) -> Int {
        guard width > 0, height > 0, fps > 0, duration > 0 else { return 0 }
        let videoBits = Double(width) * Double(height) * fps * duration
            * bitsPerPixel(codec: codec, quality: quality)
        let audioBits = (hasAudio && copiesAudio) ? audioBitrate * duration : 0
        // 2% for container overhead.
        return Int(((videoBits + audioBits) / 8.0) * 1.02)
    }
}

// MARK: - Update check helpers

public enum UpdateVersion {
    /// True when `remote` (for example "v1.4.0" or "1.4") is newer than `current`.
    public static func isNewer(_ remote: String, than current: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            let cleaned = s.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            return cleaned.split(separator: ".").map { part in
                Int(part.prefix(while: { $0.isNumber })) ?? 0
            }
        }
        let a = parts(remote)
        let b = parts(current)
        let count = max(a.count, b.count)
        for i in 0..<count {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// The GitHub API URL for the latest release of the app.
    public static let latestReleaseURL = URL(string: "https://api.github.com/repos/PandaUprising/Redshift/releases/latest")!
}

// MARK: - Machine capabilities

/// What this Mac can do, shown to the user before they pick settings.
public struct MachineCapabilities {
    public struct Item {
        public let title: String
        public let available: Bool
        public let detail: String

        public init(title: String, available: Bool, detail: String) {
            self.title = title
            self.available = available
            self.detail = detail
        }
    }

    public let osVersion: String
    public let items: [Item]

    public static func current() -> MachineCapabilities {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let os = "macOS \(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
        let frc = VTFrameRateConversionConfiguration.isSupported
        let sr = UpscaleSupport.isSupported
        let factors = UpscaleSupport.offeredScaleFactors
        let blur = MotionBlurSupport.isSupported
        let factorList = sr && !factors.isEmpty
            ? " (\(factors.map { "\($0)×" }.joined(separator: ", ")))"
            : ""
        let items: [Item] = [
            Item(title: "Frame interpolation", available: frc,
                 detail: frc ? "Smooth at 2×–8×, 60/120 fps targets, slow motion"
                             : "Not supported on this Mac"),
            Item(title: "Super Resolution", available: sr,
                 detail: sr ? "ML upscaling up to 1080p\(factorList)"
                            : "Not supported on this Mac (needs macOS 26 or later with Apple Silicon)"),
            Item(title: "Motion blur", available: blur,
                 detail: blur ? "VideoToolbox motion blur processor"
                              : "Not supported on this Mac (needs the macOS 26 SDK and a supported Mac)"),
            Item(title: "Queue, presets, audio copy, size estimate", available: true,
                 detail: "Always available")
        ]
        return MachineCapabilities(osVersion: os, items: items)
    }
}

// MARK: - Motion blur support

public enum MotionBlurSupport {
    public static var isSupported: Bool {
        #if compiler(>=6.2)
        return VTMotionBlurConfiguration.isSupported
        #else
        return false
        #endif
    }
}

#if compiler(>=6.2)
/// Applies VideoToolbox motion blur to a sequence of equal-sized frames.
///
/// Motion blur needs the frame before and the frame after the one it blurs.
/// Feed frames in order with `enqueue`: each call returns the blurred previous
/// frame once its look-ahead frame has arrived. Call `flush` after the last
/// frame to get the final blurred frame.
public final class MotionBlurStage {
    private let processor: VTFrameProcessor
    private let destPool: CVPixelBufferPool
    private let converter: PixelBufferConverter?
    private let sourceFormat: OSType?
    private let strength: Int
    private var first = true
    private var previous: VTFrameProcessorFrame?
    private var current: VTFrameProcessorFrame?
    private var currentSeconds: Double = 0

    /// `width` and `height` are the size of the frames the stage receives.
    public init(width: Int, height: Int, strength: Int) throws {
        guard MotionBlurSupport.isSupported,
              let config = VTMotionBlurConfiguration(
                frameWidth: width,
                frameHeight: height,
                usePrecomputedFlow: false,
                qualityPrioritization: .quality,
                revision: VTMotionBlurConfiguration.defaultRevision
              ) else {
            throw InterpolationError.unsupportedMotionBlur
        }
        let dst = Self.toAny(config.destinationPixelBufferAttributes)
        var fmt = PixelFormatAttribute.formats(from: config.sourcePixelBufferAttributes).first
        if fmt == 0 { fmt = nil }
        sourceFormat = fmt

        var poolOut: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(nil, nil, dst as CFDictionary, &poolOut) == kCVReturnSuccess,
              let pool = poolOut else {
            throw InterpolationError.badConfiguration("Could not create a motion blur pixel buffer pool.")
        }
        destPool = pool

        if let fmt {
            converter = try PixelBufferConverter(attributes: config.sourcePixelBufferAttributes,
                                                 width: width, height: height, pixelFormat: fmt)
        } else {
            converter = nil
        }

        let p = VTFrameProcessor()
        try p.startSession(configuration: config)
        processor = p
        self.strength = min(max(strength, 1), 100)
    }

    /// Adds the next frame of the sequence. Returns the blurred previous frame
    /// (with its output time), once one is ready.
    public func enqueue(_ buffer: CVPixelBuffer, seconds: Double) async throws -> (buffer: CVPixelBuffer, seconds: Double)? {
        let frame = try makeFrame(buffer, seconds: seconds)
        if let cur = current {
            let outSeconds = currentSeconds
            let out = try await blur(source: cur, previous: previous, next: frame, seconds: outSeconds)
            previous = cur
            current = frame
            currentSeconds = seconds
            return (out, outSeconds)
        }
        current = frame
        currentSeconds = seconds
        return nil
    }

    /// Blurs and returns the last frame of the sequence.
    public func flush() async throws -> (buffer: CVPixelBuffer, seconds: Double)? {
        guard let cur = current else { return nil }
        let outSeconds = currentSeconds
        let out = try await blur(source: cur, previous: previous, next: nil, seconds: outSeconds)
        current = nil
        previous = nil
        return (out, outSeconds)
    }

    private func makeFrame(_ buffer: CVPixelBuffer, seconds: Double) throws -> VTFrameProcessorFrame {
        var b = buffer
        if let fmt = sourceFormat, CVPixelBufferGetPixelFormatType(buffer) != fmt, let converter {
            b = try converter.convert(buffer)
        }
        guard let f = VTFrameProcessorFrame(buffer: b,
                                            presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 600)) else {
            throw InterpolationError.badConfiguration("Could not describe a motion blur frame.")
        }
        return f
    }

    private func blur(source: VTFrameProcessorFrame, previous: VTFrameProcessorFrame?,
                      next: VTFrameProcessorFrame?, seconds: Double) async throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, destPool, &pb) == kCVReturnSuccess,
              let outPB = pb,
              let dst = VTFrameProcessorFrame(buffer: outPB,
                                              presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 600)) else {
            throw InterpolationError.badConfiguration("Could not allocate a motion blurred frame.")
        }
        guard let params = VTMotionBlurParameters(
            sourceFrame: source,
            nextFrame: next,
            previousFrame: previous,
            nextOpticalFlow: nil,
            previousOpticalFlow: nil,
            motionBlurStrength: strength,
            submissionMode: first ? .random : .sequential,
            destinationFrame: dst
        ) else {
            throw InterpolationError.badConfiguration("Could not build motion blur parameters.")
        }
        first = false
        try await processor.processAndWait(params)
        return outPB
    }

    private static func toAny(_ attrs: [String: any Sendable]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (key, value) in attrs { out[key] = value }
        return out
    }

    deinit { processor.endSession() }
}
#endif
