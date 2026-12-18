import AVFoundation
import AppKit
import InbetweenCore
import SwiftUI

/*
  The application state. Everything the tabs read lives here, so the Setup,
  Preview and Output tabs stay thin views over one source of truth.
*/
enum Tab: String, CaseIterable {
    case setup = "Setup"
    case preview = "Preview"
    case output = "Output"
}

enum CompareMode: String, CaseIterable {
    case wipe = "Wipe"
    case split = "Side by side"
}

@MainActor
final class Model: ObservableObject {
    // MARK: Source
    @Published var input: URL?
    @Published var analysis: SourceAnalysis?
    @Published var issues: [ValidationIssue] = []

    // MARK: Settings
    @Published var multiplier = 2
    @Published var prioritizeQuality = true
    @Published var codec: OutputCodec = .hevc
    @Published var quality = 0.85
    @Published var overwrite = false
    @Published var outputDirectory: URL?
    @Published var outputName: String?

    // MARK: Players (created once per source/result, reused by every tab)
    @Published var originalPlayer: AVPlayer?
    @Published var resultPlayer: AVPlayer?

    // MARK: Run state
    @Published var tab: Tab = .setup
    @Published var running = false
    @Published var progress = 0.0
    @Published var report: InterpolationReport?
    @Published var error: String?
    @Published var resultURL: URL?

    private var runTask: Task<Void, Never>?

    // MARK: - Naming

    /// Where the finished file will be written: the chosen folder if there is
    /// one, otherwise the folder holding the source clip.
    var destinationFolder: URL {
        if let dir = outputDirectory { return dir }
        return input?.deletingLastPathComponent()
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    }

    var defaultName: String {
        let stem = input?.deletingPathExtension().lastPathComponent ?? "clip"
        let ext = codec == .h264 ? "mp4" : "mov"
        return (outputName?.isEmpty == false ? outputName! : "\(stem)x\(multiplier)").appending(".\(ext)")
    }

    var outputURL: URL? {
        guard input != nil else { return nil }
        return destinationFolder.appendingPathComponent(defaultName)
    }

    var outputFPS: Double {
        guard let r = report, r.durationSeconds > 0 else { return 0 }
        return Double(r.outputFrames) / r.durationSeconds
    }

    var estimatedSize: String {
        guard let a = analysis else { return "—" }
        return humanSize(a.estimatedFrames * multiplier * 220_000)
    }

    // MARK: - Loading

    func load(_ url: URL) {
        originalPlayer?.pause()
        input = url
        resultPlayer = nil
        resultURL = nil
        report = nil
        error = nil
        progress = 0
        originalPlayer = AVPlayer(url: url)
        Task {
            do {
                analysis = try await SourceProbe.analyse(url)
                issues = SourceProbe.validate(analysis!, multiplier: multiplier, codec: codec)
            } catch let e {
                analysis = nil
                issues = []
                error = "Could not read that file: \(errorText(e))"
            }
        }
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
                                          prioritizeQuality: prioritizeQuality,
                                          codec: codec,
                                          quality: quality,
                                          overwrite: overwrite)
        let engine = Interpolator()

        runTask = Task {
            defer { running = false; runTask = nil }
            do {
                let r = try await engine.run(input: input, output: out, options: options) { p in
                    progress = p
                }
                report = r
                resultURL = out
                resultPlayer = AVPlayer(url: out)
                tab = .preview
            } catch let e {
                error = errorText(e)
            }
        }
    }

    func cancel() { runTask?.cancel() }

    // MARK: - Output helpers

    func copyResult(to directory: URL) {
        guard let src = resultURL else { return }
        let dest = directory.appendingPathComponent(src.lastPathComponent)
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

    func revealInFinder() {
        guard let url = resultURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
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
