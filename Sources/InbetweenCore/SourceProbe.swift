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
    public static func validate(_ a: SourceAnalysis, multiplier: Int, codec: OutputCodec) -> [ValidationIssue] {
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
        if !InterpolationOptions.multiplierRange.contains(multiplier) {
            issues.append(.init(severity: .blocker,
                                message: "Speed-up factor \(multiplier)× is outside the supported range \(InterpolationOptions.multiplierRange.lowerBound)×–\(InterpolationOptions.multiplierRange.upperBound)×."))
        }
        if codec == .proRes422 && a.width * a.height > 3840 * 2160 {
            issues.append(.init(severity: .warning, message: "ProRes 422 at \(a.width)×\(a.height) produces very large files."))
        }

        let out = a.fps * Double(multiplier)
        if out > 120 {
            issues.append(.init(severity: .warning, message: "Output will be \(Int(out.rounded())) fps — most players and editors cap at 60 fps."))
        }
        let ticksPerFrame = Double(writerGrid) / out
        if abs(ticksPerFrame - ticksPerFrame.rounded()) > 0.001 {
            issues.append(.init(severity: .warning,
                                message: "\(Int(out.rounded())) fps does not divide evenly into the file's 600-tick timeline, so frame spacing will be uneven by up to 1.7 ms."))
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
