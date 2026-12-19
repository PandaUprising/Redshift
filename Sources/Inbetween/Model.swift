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

@MainActor
final class Model: ObservableObject {
    // MARK: Source
    @Published var input: URL?
    @Published var analysis: SourceAnalysis?
    @Published var issues: [ValidationIssue] = []
    @Published var thumbnail: NSImage?

    // MARK: Settings
    @Published var multiplier = 2
    @Published var overwrite = false
    @Published var outputDirectory: URL?
    @Published var outputName: String?
    /// nil means "same as the input file".
    @Published var codecOverride: OutputCodec?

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
        let stem = input?.deletingPathExtension().lastPathComponent ?? "clip"
        return (outputName?.isEmpty == false ? outputName! : "\(stem)x\(multiplier)").appending(".\(outputExtension)")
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
        input != nil && !running && !issues.contains { $0.severity == .blocker }
    }

    var fpsOut: Int {
        Int(((analysis?.fps ?? 0) * Double(multiplier)).rounded())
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
        originalPlayer = AVPlayer(url: url)
        Task {
            do {
                let a = try await SourceProbe.analyse(url)
                analysis = a
                issues = SourceProbe.validate(a, multiplier: multiplier, codec: codec)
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

    func setMultiplier(_ value: Int) {
        let clamped = min(max(value, InterpolationOptions.multiplierRange.lowerBound),
                          InterpolationOptions.multiplierRange.upperBound)
        multiplier = clamped
        refreshValidation()
    }

    func refreshValidation() {
        guard let a = analysis else { return }
        issues = SourceProbe.validate(a, multiplier: multiplier, codec: codec)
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

        let options = InterpolationOptions(multiplier: multiplier,
                                          prioritizeQuality: true,
                                          codec: codec,
                                          quality: Self.fixedQuality,
                                          overwrite: overwrite)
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
