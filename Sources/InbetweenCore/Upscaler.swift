import Foundation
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

    public static var availableScaleFactors: [Int] {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            return VTSuperResolutionScalerConfiguration.supportedScaleFactors
        }
        #endif
        return []
    }

    public static func modelState(width: Int, height: Int, scaleFactor: Int) -> UpscaleModelState {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            guard isSupported, availableScaleFactors.contains(scaleFactor) else { return .unsupported }
            guard width > 0, height > 0,
                  width <= SourceProbe.maxUpscaleWidth,
                  height <= SourceProbe.maxUpscaleHeight else { return .invalid }
            guard let config = VTSuperResolutionScalerConfiguration(
                frameWidth: width,
                frameHeight: height,
                scaleFactor: scaleFactor,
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
        guard let c = VTSuperResolutionScalerConfiguration(
            frameWidth: width,
            frameHeight: height,
            scaleFactor: scaleFactor,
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
#endif
