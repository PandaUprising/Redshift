import AVFoundation
import AppKit
import UniformTypeIdentifiers
import InbetweenCore
import SwiftUI

/*
  The application state. The sidebar and the canvas read from this one source
  of truth, so the views stay thin.
*/
enum CompareMode: String, CaseIterable {
    case wipe = "Wipe"
    case sideBySide = "Side by side"

    var icon: String { self == .wipe ? "rectangle.split.2x1" : "rectangle.split.2x2" }
}

/// What the run does: smooth frames, sharpen resolution, or both.
enum EnhanceMode: String, CaseIterable {
    case smooth
    case sharpen
    case both

    var title: String {
        switch self {
        case .smooth: return "Smooth"
        case .sharpen: return "Sharpen"
        case .both: return "Both"
        }
    }

    var icon: String {
        switch self {
        case .smooth: return "speedometer"
        case .sharpen: return "wand.and.stars"
        case .both: return "sparkles"
        }
    }
}

@MainActor
final class Model: ObservableObject {
    // MARK: Source
    @Published var input: URL?
    @Published var analysis: SourceAnalysis?
    @Published var issues: [ValidationIssue] = []
    @Published var thumbnail: NSImage?

    // MARK: Settings
    @Published var mode: EnhanceMode = .smooth
    @Published var multiplier = 2
    @Published var upscaleFactor = 2
    @Published var overwrite = false
    @Published var outputDirectory: URL?
    @Published var outputName: String?
    /// nil means "same as the input file".
    @Published var codecOverride: OutputCodec?

    // MARK: Upscale model
    @Published var upscaleState: UpscaleModelState = .unsupported

    // MARK: Players (created once per source/result, reused by the canvas)
    @Published var originalPlayer: AVPlayer?
    @Published var resultPlayer: AVPlayer?

    // MARK: Run state
    @Published var running = false
    @Published var progress = 0.0
    @Published var report: InterpolationReport?
    @Published var error: String?
    @Published var resultURL: URL?

    private var runTask: Task<Void, Never>?
    private var modelDownload: AnyObject?

    // Security-scoped URLs keep access after the picker or drop closes.
    private var scopedInput: URL?
    private var scopedOutput: URL?

    // MARK: - Codec

    /// High fixed quality for HEVC and H.264; ProRes ignores it.
    static let fixedQuality = 0.85

    /// The codec the output will use when there is no manual override.
    var autoCodec: OutputCodec {
        switch analysis?.codec {
        case "HEVC": return .hevc
        case "H.264": return .h264
        case "ProRes": return .proRes422
        default: return .hevc
        }
    }

    var codec: OutputCodec { codecOverride ?? autoCodec }

    /// True when the source codec cannot be written and HEVC is used instead.
    var codecIsFallback: Bool {
        guard codecOverride == nil, let a = analysis else { return false }
        return !["HEVC", "H.264", "ProRes"].contains(a.codec)
    }

    var outputSummary: String {
        codec == .proRes422 ? codec.rawValue : "\(codec.rawValue) · high quality"
    }

    // MARK: - Effective settings

    /// Multiplier actually sent to the engine (1 for sharpen-only runs).
    var effectiveMultiplier: Int { mode == .sharpen ? 1 : multiplier }

    /// Upscale factor actually sent to the engine (1 for smooth-only runs).
    var effectiveUpscale: Int { mode == .smooth ? 1 : upscaleFactor }

    var outputWidth: Int { (analysis?.displayWidth ?? 0) * effectiveUpscale }
    var outputHeight: Int { (analysis?.displayHeight ?? 0) * effectiveUpscale }

    var fpsOut: Int {
        Int(((analysis?.fps ?? 0) * Double(effectiveMultiplier)).rounded())
    }

    // MARK: - Naming

    /// Where the finished file will be written: the chosen folder if there is
    /// one, otherwise the folder holding the source clip.
    var destinationFolder: URL {
        if let dir = outputDirectory { return dir }
        return input?.deletingLastPathComponent()
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    }

    /// Keep the source container (.mp4 or .mov) when the codec follows the source.
    var outputExtension: String {
        if codecOverride == nil, let ext = input?.pathExtension.lowercased(),
           ext == "mp4" || ext == "mov" {
            return ext
        }
        return codec.fileExtension
    }

    var defaultName: String {
        let base = outputName?.isEmpty == false ? outputName! : nil
        let stem = input?.deletingPathExtension().lastPathComponent ?? "clip"
        let name: String
        switch mode {
        case .smooth:
            name = base ?? "\(stem)x\(multiplier)"
        case .sharpen:
            name = base ?? "\(stem)-up\(upscaleFactor)x"
        case .both:
            name = base ?? "\(stem)-up\(upscaleFactor)x-\(multiplier)x"
        }
        return name.appending(".\(outputExtension)")
    }

    var outputURL: URL? {
        guard input != nil else { return nil }
        return destinationFolder.appendingPathComponent(defaultName)
    }

    var outputFPS: Double {
        guard let r = report, r.durationSeconds > 0 else { return 0 }
        return Double(r.outputFrames) / r.durationSeconds
    }

    var canRun: Bool {
        guard input != nil, !running, !issues.contains(where: { $0.severity == .blocker }) else {
            return false
        }
        if mode != .smooth {
            return upscaleState == .ready
        }
        return true
    }

    // MARK: - Access

    private func beginAccess(_ url: URL) -> URL? {
        url.startAccessingSecurityScopedResource() ? url : nil
    }

    private func endAccess(_ url: URL?) {
        url?.stopAccessingSecurityScopedResource()
    }

    // MARK: - Loading

    func load(_ url: URL) {
        originalPlayer?.pause()
        endAccess(scopedInput)
        scopedInput = beginAccess(url)
        input = url
        analysis = nil
        issues = []
        thumbnail = nil
        resultPlayer = nil
        resultURL = nil
        report = nil
        error = nil
        progress = 0
        upscaleState = .unsupported
        originalPlayer = AVPlayer(url: url)
        Task {
            do {
                let a = try await SourceProbe.analyse(url)
                analysis = a
                issues = SourceProbe.validate(a, multiplier: effectiveMultiplier, codec: codec,
                                              upscaleFactor: effectiveUpscale)
                refreshUpscaleState()
                thumbnail = await Self.posterFrame(for: url)
            } catch let e {
                analysis = nil
                issues = []
                error = "Could not read that file: \(errorText(e))"
            }
        }
    }

    /// Grab one frame from the clip to show in the source card.
    nonisolated static func posterFrame(for url: URL) async -> NSImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 720, height: 720)
        let duration = (try? await asset.load(.duration))?.seconds ?? 0
        let time = CMTime(seconds: min(0.5, max(0, duration / 2)), preferredTimescale: 600)
        do {
            let result = try await generator.image(at: time)
            return NSImage(cgImage: result.image, size: .zero)
        } catch {
            return nil
        }
    }

    // MARK: - Pickers

    func openPanel() {
        originalPlayer?.pause()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.title = "Choose a video"
        if panel.runModal() == .OK, let url = panel.url {
            load(url)
        }
    }

    func chooseOutputFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = destinationFolder
        panel.prompt = "Choose"
        panel.title = "Where should the result go?"
        if panel.runModal() == .OK, let url = panel.url {
            setOutputDirectory(url)
        }
    }

    func setOutputDirectory(_ url: URL) {
        endAccess(scopedOutput)
        scopedOutput = beginAccess(url)
        outputDirectory = url
    }

    // MARK: - Settings

    func setMode(_ value: EnhanceMode) {
        mode = value
        refreshValidation()
    }

    func setMultiplier(_ value: Int) {
        let clamped = min(max(value, InterpolationOptions.multiplierRange.lowerBound),
                          InterpolationOptions.multiplierRange.upperBound)
        multiplier = clamped
        refreshValidation()
    }

    func setUpscaleFactor(_ value: Int) {
        upscaleFactor = value
        refreshValidation()
    }

    func refreshValidation() {
        refreshUpscaleState()
        guard let a = analysis else { return }
        issues = SourceProbe.validate(a, multiplier: effectiveMultiplier, codec: codec,
                                      upscaleFactor: effectiveUpscale)
    }

    func refreshUpscaleState() {
        guard mode != .smooth else {
            if !running { upscaleState = .unsupported }
            return
        }
        let factors = UpscaleSupport.offeredScaleFactors
        if !factors.isEmpty && !factors.contains(upscaleFactor) {
            upscaleFactor = factors.contains(2) ? 2 : factors[0]
        }
        guard let a = analysis else { return }
        let state = UpscaleSupport.modelState(width: a.width, height: a.height, scaleFactor: upscaleFactor)
        // Keep an active download's progress while the model is still downloading.
        if case .downloading(let current) = upscaleState, case .downloading(let fresh) = state {
            upscaleState = .downloading(max(current, fresh))
        } else {
            upscaleState = state
        }
    }

    // MARK: - Model download

    func startUpscaleDownload() {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), let a = analysis {
            guard let dl = UpscaleModelDownload(width: a.width, height: a.height,
                                                scaleFactor: upscaleFactor) else {
                upscaleState = .invalid
                return
            }
            modelDownload = dl
            upscaleState = .downloading(0)
            dl.start(progress: { [weak self] p in
                guard let self else { return }
                if case .downloading = self.upscaleState {
                    self.upscaleState = .downloading(p)
                }
            }, completion: { [weak self] error in
                guard let self else { return }
                if let error {
                    self.error = "Model download failed: \(error.localizedDescription)"
                    self.upscaleState = .downloadRequired
                } else {
                    self.upscaleState = .ready
                }
                self.modelDownload = nil
                self.refreshValidation()
            })
        }
        #endif
    }

    // MARK: - Running

    func run() {
        guard let input = input, let out = outputURL, !running else { return }
        if !overwrite && FileManager.default.fileExists(atPath: out.path) {
            error = "\(out.lastPathComponent) already exists. Turn on Overwrite or change the name."
            return
        }

        running = true
        progress = 0
        error = nil
        report = nil
        resultPlayer = nil
        resultURL = nil

        let options = InterpolationOptions(multiplier: effectiveMultiplier,
                                          prioritizeQuality: true,
                                          codec: codec,
                                          quality: Self.fixedQuality,
                                          overwrite: overwrite,
                                          upscaleFactor: effectiveUpscale)
        let engine = Interpolator()
        let known = analysis

        runTask = Task {
            defer { running = false; runTask = nil }
            do {
                let r = try await engine.run(input: input, output: out, options: options,
                                             analysis: known) { [weak self] p in
                    self?.progress = p
                }
                report = r
                resultURL = out
                resultPlayer = AVPlayer(url: out)
            } catch let e {
                error = errorText(e)
            }
        }
    }

    func cancel() { runTask?.cancel() }

    // MARK: - Output helpers

    func revealInFinder() {
        guard let url = resultURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func revealDestination() {
        NSWorkspace.shared.activateFileViewerSelecting([destinationFolder])
    }

    /// Ask where to save a copy, then copy the result there.
    func saveCopyPanel() {
        guard let src = resultURL else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = src.lastPathComponent
        panel.canCreateDirectories = true
        panel.directoryURL = destinationFolder
        panel.title = "Save a copy"
        if panel.runModal() == .OK, let dest = panel.url {
            saveCopy(to: dest)
        }
    }

    func saveCopy(to dest: URL) {
        guard let src = resultURL else { return }
        if dest.standardizedFileURL == src.standardizedFileURL { return }
        let folder = dest.deletingLastPathComponent()
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: src, to: dest)
            resultURL = dest
            resultPlayer = AVPlayer(url: dest)
            error = nil
        } catch let e {
            error = "Could not save the file: \(errorText(e))"
        }
    }

    func resultSize() -> String {
        guard let url = resultURL,
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let bytes = attrs[.size] as? Int else { return "—" }
        return humanSize(bytes)
    }
}

func errorText(_ error: Error) -> String {
    if let e = error as? InterpolationError { return e.message }
    return error.localizedDescription
}

func humanSize(_ bytes: Int) -> String {
    let mb = Double(bytes) / 1_048_576.0
    return mb >= 1024 ? String(format: "%.2f GB", mb / 1024.0) : String(format: "%.1f MB", mb)
}

func formatTime(_ seconds: Double) -> String {
    let t = max(0, Int(seconds.rounded()))
    return "\(t / 60):\(String(format: "%02d", t % 60))"
}
