import AVFoundation
import CoreMedia
import Foundation

/// Everything Tween needs to know about a candidate input file before it
/// decides whether interpolation is possible, and what caveats to tell the user.
public struct SourceAnalysis {
    public init(url: URL, name: String, width: Int, height: Int, displayWidth: Int,
                displayHeight: Int, fps: Double, duration: Double, codec: String, hasAudio: Bool) {
        self.url = url; self.name = name; self.width = width; self.height = height
        self.displayWidth = displayWidth; self.displayHeight = displayHeight
        self.fps = fps; self.duration = duration; self.codec = codec; self.hasAudio = hasAudio
    }

    public var url: URL
    public var name: String
    public var width: Int          // encoded (natural) size
    public var height: Int
    public var displayWidth: Int   // size after preferredTransform is applied
    public var displayHeight: Int
    public var fps: Double
    public var duration: Double
    public var codec: String
    public var hasAudio: Bool

    public var estimatedFrames: Int { max(0, Int((duration * fps).rounded())) }

    public var summary: String {
        let m = Int(duration) / 60, s = Int(duration) % 60
        return "\(width) × \(height) · \(Int(fps.rounded())) fps · \(m):\(String(format: "%02d", s)) · \(codec)"
    }
}

public enum ValidationSeverity { case blocker, warning }

public struct ValidationIssue {
    public var severity: ValidationSeverity
    public var message: String

    public init(severity: ValidationSeverity, message: String) {
        self.severity = severity
        self.message = message
    }
}

public enum SourceProbe {

    static let maxSupportedDimension = 7680   // measured: 7680x4320 accepted, 10000x10000 rejected
    public static let maxUpscaleWidth = 1920  // VideoToolbox Super Resolution input limit (video)
    public static let maxUpscaleHeight = 1080
    static let writerGrid = 600               // AVAssetWriter quantises timestamps to 1/600 s

    public static func analyse(_ url: URL) async throws -> SourceAnalysis {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw InterpolationError.noVideoTrack
        }
        let audio = try await asset.loadTracks(withMediaType: .audio).first
        let size = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let duration = try await asset.load(.duration)
        let fps = try await track.load(.nominalFrameRate)
        let format = try await track.load(.formatDescriptions).first

        // A 90° phone clip has a natural size of 1920x1080 but displays as 1080x1920.
        let display = CGSize(width: abs(size.width * transform.a) + abs(size.height * transform.c),
                             height: abs(size.width * transform.b) + abs(size.height * transform.d))

        return SourceAnalysis(url: url,
                              name: url.lastPathComponent,
                              width: Int(size.width.rounded()),
                              height: Int(size.height.rounded()),
                              displayWidth: Int(abs(display.width).rounded()),
                              displayHeight: Int(abs(display.height).rounded()),
                              fps: Double(fps),
                              duration: duration.seconds,
                              codec: format.map { codecName(CMFormatDescriptionGetMediaSubType($0)) } ?? "unknown",
                              hasAudio: audio != nil)
    }

    /// Blockers stop the job; warnings are shown but do not.
    /// `upscaleFactor` of 1 means no upscaling. A multiplier of 1 is allowed only
    /// when upscaling is on (upscale-only runs).
    public static func validate(_ a: SourceAnalysis, multiplier: Int, codec: OutputCodec,
                                upscaleFactor: Int = 1, speed: Double = 1.0,
                                motionBlur: Bool = false) -> [ValidationIssue] {
        var issues: [ValidationIssue] = []

        if a.duration <= 0 {
            issues.append(.init(severity: .blocker, message: "The file reports a duration of zero."))
        }
        if a.fps <= 0 {
            issues.append(.init(severity: .blocker, message: "The video track has no usable frame rate."))
        }
        if a.width < 16 || a.height < 16 {
            issues.append(.init(severity: .blocker, message: "Frame size \(a.width)×\(a.height) is too small for the frame-rate processor."))
        }
        if a.width > maxSupportedDimension || a.height > maxSupportedDimension {
            issues.append(.init(severity: .blocker,
                                message: "Frame size \(a.width)×\(a.height) exceeds the processor's limit of \(maxSupportedDimension) pixels on either axis."))
        }

        let upscaling = upscaleFactor > 1
        if upscaling {
            if !UpscaleSupport.isSupported {
                issues.append(.init(severity: .blocker,
                                    message: "Super Resolution upscaling isn't supported on this Mac."))
            } else if UpscaleSupport.firstPassFactor(scaleFactor: upscaleFactor) == nil {
                issues.append(.init(severity: .blocker,
                                    message: "\(upscaleFactor)× upscaling isn't supported on this Mac."))
            }
            if !UpscaleSupport.fits(width: a.width, height: a.height) {
                issues.append(.init(severity: .blocker,
                                    message: "Upscaling works on clips up to 1080p, landscape (1920 × 1080) or portrait (1080 × 1920); this clip is \(a.width) × \(a.height)."))
            } else {
                let outW = a.width * upscaleFactor, outH = a.height * upscaleFactor
                if outW > maxSupportedDimension || outH > maxSupportedDimension {
                    issues.append(.init(severity: .blocker,
                                        message: "Upscaled size \(outW) × \(outH) exceeds the limit of \(maxSupportedDimension) pixels on either axis."))
                }
                issues.append(.init(severity: .warning,
                                    message: "Upscaling with the ML model takes longer than interpolation alone."))
            }
        }

        let speedOK = InterpolationOptions.speeds.contains { abs($0 - speed) < 0.0001 }
        if !speedOK {
            issues.append(.init(severity: .blocker,
                                message: "Speed \(speed)× isn't supported. Use 0.5× or 0.25× for slow motion, 2×, 4× or 8× for time-lapse, or 1×."))
        }
        // Time-lapse drops frames, so it ignores the interpolation multiplier.
        let timeLapse = speed > 1.0001
        let slowMotion = speed < 0.9999
        let engineMultiplier = timeLapse ? 1 : multiplier
        let multiplierOK = timeLapse
            || (multiplier == 1 && upscaling)
            || InterpolationOptions.multiplierRange.contains(multiplier)
        if !multiplierOK {
            issues.append(.init(severity: .blocker,
                                message: "Speed-up factor \(multiplier)× is outside the supported range \(InterpolationOptions.multiplierRange.lowerBound)×–\(InterpolationOptions.multiplierRange.upperBound)×."))
        }
        if slowMotion && multiplier < 2 {
            issues.append(.init(severity: .blocker,
                                message: "Slow motion needs interpolation: use 2× or more."))
        }
        if motionBlur && !MotionBlurSupport.isSupported {
            issues.append(.init(severity: .blocker,
                                message: "Motion blur isn't supported on this Mac."))
        }
        if abs(speed - 1) > 0.0001 && a.hasAudio {
            issues.append(.init(severity: .warning,
                                message: timeLapse ? "Time-lapse drops frames and skips audio." : "Slow motion skips audio."))
        }

        let outW = a.width * (upscaling ? upscaleFactor : 1)
        let outH = a.height * (upscaling ? upscaleFactor : 1)
        if codec == .proRes422 && outW * outH > 3840 * 2160 {
            issues.append(.init(severity: .warning, message: "ProRes 422 at \(outW)×\(outH) produces very large files."))
        }

        // Output frame rate on the stretched (slow motion) or shortened
        // (time-lapse) timeline.
        let stride = timeLapse ? max(1, speed.rounded()) : 1.0
        let outFPS = a.fps * Double(engineMultiplier) * speed / stride
        if outFPS > 120 {
            issues.append(.init(severity: .warning, message: "Output will be \(Int(outFPS.rounded())) fps — most players and editors cap at 60 fps."))
        }
        if engineMultiplier > 1 || slowMotion {
            let ticksPerFrame = Double(writerGrid) / max(outFPS, 0.001)
            if abs(ticksPerFrame - ticksPerFrame.rounded()) > 0.001 {
                issues.append(.init(severity: .warning,
                                    message: "\(Int(outFPS.rounded())) fps does not divide evenly into the file's 600-tick timeline, so frame spacing will be uneven by up to 1.7 ms."))
            }
        }
        if a.duration > 1800 {
            issues.append(.init(severity: .warning, message: "This clip is \(Int(a.duration / 60)) minutes long; expect a long run and a large output."))
        }
        return issues
    }

    public static func codecName(_ code: FourCharCode) -> String {
        let s = String(bytes: [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }, encoding: .ascii) ?? "?"
        switch s {
        case "hvc1", "hev1": return "HEVC"
        case "avc1", "avc3": return "H.264"
        case "apcn", "apch", "apcs", "apco", "ap4h", "ap4x": return "ProRes"
        case "mp4v": return "MPEG-4"
        default: return s
        }
    }
}

// MARK: - Output check

/// Looks at decoded output frames for the failure Both mode showed: garbled
/// green frames and blank black frames. Used after a run to warn the user, and
/// by the tests.
public enum OutputCheck {
    public struct FrameStat {
        public var index: Int
        public var greenShare: Double
        public var variance: Double
        public var mean: Double

        public var looksBad: Bool {
            mean < 2.0 || (greenShare > 0.6 && variance < 500)
        }
    }

    /// Decodes the output and returns the frames that look bad. `limit` only
    /// checks the first frames (nil checks every frame).
    public static func badFrames(url: URL, limit: Int? = nil) async throws -> [FrameStat] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return [] }
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track,
                                           outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(out)
        guard reader.startReading() else { return [] }
        var bad: [FrameStat] = []
        var index = 0
        while let sb = out.copyNextSampleBuffer() {
            if let limit, index >= limit { break }
            defer { index += 1 }
            guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
            let w = CVPixelBufferGetWidth(pb)
            let h = CVPixelBufferGetHeight(pb)
            let bytesPerRow = CVPixelBufferGetBytesPerRow(pb)
            guard let raw = CVPixelBufferGetBaseAddress(pb), w > 0, h > 0 else { continue }
            let base = raw.assumingMemoryBound(to: UInt8.self)
            let stepX = max(1, w / 48)
            let stepY = max(1, h / 48)
            var green = 0
            var total = 0
            var sum = 0.0
            var sumSq = 0.0
            for y in stride(from: 0, to: h, by: stepY) {
                for x in stride(from: 0, to: w, by: stepX) {
                    let p = base + y * bytesPerRow + x * 4
                    let b = Double(p[0]), g = Double(p[1]), r = Double(p[2])
                    total += 1
                    if g > 60 && g > r * 2 && g > b * 2 { green += 1 }
                    let lum = 0.114 * b + 0.587 * g + 0.299 * r
                    sum += lum
                    sumSq += lum * lum
                }
            }
            guard total > 0 else { continue }
            let mean = sum / Double(total)
            let variance = max(0, sumSq / Double(total) - mean * mean)
            let stat = FrameStat(index: index, greenShare: Double(green) / Double(total),
                                 variance: variance, mean: mean)
            if stat.looksBad { bad.append(stat) }
        }
        reader.cancelReading()
        return bad
    }
}
