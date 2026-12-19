import AVFoundation
import AppKit
import UniformTypeIdentifiers
import RedshiftCore
import SwiftUI
import UserNotifications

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
enum EnhanceMode: String, CaseIterable, Codable {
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

/// Playback speed choices shown in the sidebar.
enum PlaybackSpeed: String, CaseIterable, Identifiable {
    case normal = "1"
    case slowHalf = "0.5"
    case slowQuarter = "0.25"
    case lapse2 = "2"
    case lapse4 = "4"
    case lapse8 = "8"

    var id: String { rawValue }
    var value: Double { Double(rawValue) ?? 1 }
    var isTimeLapse: Bool { value > 1.0001 }
    var isSlowMotion: Bool { value < 0.9999 }

    var title: String {
        switch self {
        case .normal: return "Normal"
        case .slowHalf: return "Slow motion 0.5×"
        case .slowQuarter: return "Slow motion 0.25×"
        case .lapse2: return "Time-lapse 2×"
        case .lapse4: return "Time-lapse 4×"
        case .lapse8: return "Time-lapse 8×"
        }
    }

    static func match(_ value: Double) -> PlaybackSpeed {
        allCases.first { abs($0.value - value) < 0.001 } ?? .normal
    }
}

/// One clip in the batch queue.
struct QueueItem: Identifiable {
    enum Status: Equatable { case analyzing, ready, running, done, failed, cancelled }

    let id = UUID()
    let url: URL
    var analysis: SourceAnalysis?
    var thumbnail: NSImage?
    var status: Status = .analyzing
    var progress: Double = 0
    var report: InterpolationReport?
    var outputURL: URL?
    var error: String?

    var name: String { url.lastPathComponent }
}

/// A saved recipe: mode, factor, upscaling, codec, blur and speed.
struct RedshiftPreset: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var mode: EnhanceMode
    var multiplier: Int
    var targetFPS: Int?
    var upscaleFactor: Int
    var codecOverride: OutputCodec?
    var motionBlur: Bool
    var motionBlurStrength: Int
    var speed: Double
}

struct UpdateInfo: Equatable {
    let version: String
    let url: URL
}

private struct ReleasePayload: Decodable {
    let tag_name: String
    let html_url: String
    let draft: Bool?
    let prerelease: Bool?
}

/// Throttles engine progress callbacks to whole percents before hopping to the
/// main actor.
private final class ProgressGate: @unchecked Sendable {
    private let lock = NSLock()
    private var last = -1

    func shouldSend(_ percent: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard percent != last else { return false }
        last = percent
        return true
    }
}

@MainActor
final class Model: ObservableObject {
    // MARK: Queue
    @Published var items: [QueueItem] = []
    @Published var selectedID: UUID?
    @Published var issues: [ValidationIssue] = []

    // MARK: Settings
    @Published var mode: EnhanceMode = .smooth
    @Published var multiplier = 2
    /// nil = use the factor tiles; 60 or 120 = aim for that output frame rate.
    @Published var targetFPS: Int?
    @Published var upscaleFactor = 2
    @Published var overwrite = false
    @Published var outputDirectory: URL?
    @Published var outputName: String?
    /// nil means "same as the input file".
    @Published var codecOverride: OutputCodec?
    @Published var motionBlur = false
    @Published var motionBlurStrength = 50
    @Published var speed: PlaybackSpeed = .normal

    // MARK: Presets
    @Published var presets: [RedshiftPreset] = []
    @Published var activePresetID: UUID?
    @Published var showingSavePreset = false
    @Published var newPresetName = ""

    // MARK: Upscale model
    @Published var upscaleState: UpscaleModelState = .unsupported

    // MARK: Players (created once per selected source/result, reused by the canvas)
    @Published var originalPlayer: AVPlayer?
    @Published var resultPlayer: AVPlayer?

    // MARK: Run state
    @Published var running = false
    @Published var progress = 0.0
    @Published var error: String?

    // MARK: Updates
    @Published var updateAvailable: UpdateInfo?
    @Published var updateMessage: String?

    /// What this Mac supports (interpolation, Super Resolution, motion blur).
    let capabilities = MachineCapabilities.current()

    private var runTask: Task<Void, Never>?
    private var modelDownload: AnyObject?

    // Security-scoped URLs keep access after the picker or drop closes.
    private var scopedInputs: [UUID: URL] = [:]
    private var scopedOutput: URL?

    private static let presetsKey = "redshift.presets"

    init() {
        loadPresets()
    }

    // MARK: - Selection helpers

    var selectedItem: QueueItem? {
        guard let selectedID else { return nil }
        return items.first { $0.id == selectedID }
    }

    var input: URL? { selectedItem?.url }
    var analysis: SourceAnalysis? { selectedItem?.analysis }
    var thumbnail: NSImage? { selectedItem?.thumbnail }
    var report: InterpolationReport? { selectedItem?.report }
    var resultURL: URL? { selectedItem?.outputURL }

    // MARK: - Codec

    /// High fixed quality for HEVC and H.264; ProRes ignores it.
    static let fixedQuality = 0.85

    /// The codec an output follows when there is no manual override. Resolved
    /// per clip, so a mixed-codec queue keeps each source codec.
    func autoCodec(for a: SourceAnalysis) -> OutputCodec {
        switch a.codec {
        case "HEVC": return .hevc
        case "H.264": return .h264
        case "ProRes": return .proRes422
        default: return .hevc
        }
    }

    func codec(for a: SourceAnalysis) -> OutputCodec { codecOverride ?? autoCodec(for: a) }

    /// True when a clip's source codec cannot be written and HEVC is used instead.
    func codecIsFallback(for a: SourceAnalysis) -> Bool {
        guard codecOverride == nil else { return false }
        return !["HEVC", "H.264", "ProRes"].contains(a.codec)
    }

    var autoCodec: OutputCodec {
        guard let a = analysis else { return .hevc }
        return autoCodec(for: a)
    }

    var codec: OutputCodec { codecOverride ?? autoCodec }

    var codecIsFallback: Bool {
        guard let a = analysis else { return false }
        return codecIsFallback(for: a)
    }

    var outputSummary: String {
        codec == .proRes422 ? codec.rawValue : "\(codec.rawValue) · high quality"
    }

    // MARK: - Effective settings

    var effectiveSpeed: Double { speed.value }

    /// Upscale factor actually sent to the engine (1 for smooth-only runs).
    var effectiveUpscale: Int { mode == .smooth ? 1 : upscaleFactor }

    /// Interpolation factor for one clip: target fps beats the tiles, time-lapse
    /// and sharpen-only skip interpolation.
    func resolvedMultiplier(for a: SourceAnalysis) -> Int {
        if mode == .sharpen { return 1 }
        if speed.isTimeLapse { return 1 }
        if let t = targetFPS, let m = FrameRatePlan.multiplier(sourceFPS: a.fps, targetFPS: Double(t)) {
            return m
        }
        return multiplier
    }

    var outputWidth: Int { (analysis?.displayWidth ?? 0) * effectiveUpscale }
    var outputHeight: Int { (analysis?.displayHeight ?? 0) * effectiveUpscale }

    /// Output frame rate on the final timeline for one clip.
    func fpsOut(for a: SourceAnalysis) -> Int {
        let s = effectiveSpeed
        let stride = s > 1.0001 ? max(1.0, s.rounded()) : 1.0
        let m = s > 1.0001 ? 1.0 : Double(resolvedMultiplier(for: a))
        return Int((a.fps * m * s / stride).rounded())
    }

    var fpsOut: Int {
        guard let a = analysis else { return 0 }
        return fpsOut(for: a)
    }

    /// Multiplier a target frame rate resolves to for the selected clip.
    var targetMultiplier: Int? {
        guard let a = analysis, let t = targetFPS else { return nil }
        return FrameRatePlan.multiplier(sourceFPS: a.fps, targetFPS: Double(t))
    }

    /// Output duration in seconds (slow motion stretches, time-lapse shortens).
    func durationOut(for a: SourceAnalysis) -> Double {
        let s = effectiveSpeed
        return abs(s - 1) < 0.0001 ? a.duration : a.duration / s
    }

    // MARK: - Naming

    /// Where the finished file will be written: the chosen folder if there is
    /// one, otherwise the folder holding the clip.
    var destinationFolder: URL {
        if let dir = outputDirectory { return dir }
        if let url = input { return url.deletingLastPathComponent() }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    }

    /// Keep the source container (.mp4 or .mov) when the codec follows the source.
    func outputExtension(for a: SourceAnalysis) -> String {
        if codecOverride == nil {
            let ext = a.url.pathExtension.lowercased()
            if ext == "mp4" || ext == "mov" { return ext }
        }
        return codec(for: a).fileExtension
    }

    var outputExtension: String {
        guard let a = analysis else { return codec.fileExtension }
        return outputExtension(for: a)
    }

    private func speedLabel(_ s: Double) -> String {
        s == s.rounded() ? "\(Int(s))" : "\(s)"
    }

    func outputFileName(for a: SourceAnalysis) -> String {
        let base = outputName?.isEmpty == false ? outputName! : nil
        let stem = a.url.deletingPathExtension().lastPathComponent
        let s = effectiveSpeed
        var parts: [String] = []
        if mode == .sharpen {
            parts.append("up\(upscaleFactor)x")
        } else {
            if effectiveUpscale > 1 { parts.append("up\(upscaleFactor)x") }
            if s > 1.0001 {
                parts.append("lapse\(Int(s.rounded()))x")
            } else if s < 0.9999 {
                parts.append("slow\(speedLabel(s))x")
            } else if let t = targetFPS,
                      FrameRatePlan.multiplier(sourceFPS: a.fps, targetFPS: Double(t)) != nil {
                parts.append("\(t)fps")
            } else {
                parts.append("\(multiplier)x")
            }
        }
        let name = base ?? ([stem] + parts).joined(separator: "-")
        return name.appending(".\(outputExtension(for: a))")
    }

    var defaultName: String {
        guard let a = analysis else {
            return (outputName?.isEmpty == false ? outputName! : "clip").appending(".\(outputExtension)")
        }
        return outputFileName(for: a)
    }

    func outputURL(for a: SourceAnalysis) -> URL {
        let dir = outputDirectory ?? a.url.deletingLastPathComponent()
        return dir.appendingPathComponent(outputFileName(for: a))
    }

    var outputFPS: Double {
        guard let r = report, r.durationSeconds > 0 else { return 0 }
        return Double(r.outputFrames) / r.durationSeconds
    }

    /// Rough output size before the run.
    func estimatedSize(for a: SourceAnalysis) -> Int {
        guard a.duration > 0 else { return 0 }
        let s = effectiveSpeed
        let stride = s > 1.0001 ? max(1.0, s.rounded()) : 1.0
        let m = mode == .sharpen ? 1 : resolvedMultiplier(for: a)
        let frames = Double(a.estimatedFrames) * Double(m) / stride
        let outW = a.displayWidth * effectiveUpscale
        let outH = a.displayHeight * effectiveUpscale
        return OutputSizeEstimate.estimateBytes(
            width: outW, height: outH,
            fps: frames / a.duration, duration: a.duration,
            codec: codec(for: a), quality: Self.fixedQuality,
            hasAudio: a.hasAudio, copiesAudio: abs(s - 1) < 0.0001)
    }

    var estimatedSize: Int {
        guard let a = analysis else { return 0 }
        return estimatedSize(for: a)
    }

    var canRun: Bool {
        guard !running else { return false }
        if mode != .smooth && upscaleState != .ready { return false }
        if let item = selectedItem, item.analysis != nil,
           item.status != .done && item.status != .analyzing {
            return !issues.contains(where: { $0.severity == .blocker })
        }
        return runnableCount > 0
    }

    var runnableCount: Int {
        items.filter { $0.analysis != nil && $0.status != .done && $0.status != .analyzing }.count
    }

    // MARK: - Access

    private func beginAccess(_ url: URL) -> URL? {
        url.startAccessingSecurityScopedResource() ? url : nil
    }

    private func endAccess(_ url: URL?) {
        url?.stopAccessingSecurityScopedResource()
    }

    // MARK: - Queue

    func add(_ urls: [URL]) {
        guard !running else { return }
        var added: [UUID] = []
        for url in urls {
            let clean = url.standardizedFileURL
            guard !items.contains(where: { $0.url.standardizedFileURL == clean }) else { continue }
            let item = QueueItem(url: clean)
            items.append(item)
            added.append(item.id)
            if let scoped = beginAccess(clean) { scopedInputs[item.id] = scoped }
            analyze(id: item.id, url: clean)
        }
        if let first = added.first, selectedID == nil || !items.contains(where: { $0.id == selectedID }) {
            select(first)
        }
        error = nil
        refreshValidation()
    }

    private func analyze(id: UUID, url: URL) {
        Task {
            do {
                let a = try await SourceProbe.analyse(url)
                let thumb = await Self.posterFrame(for: url)
                guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
                items[idx].analysis = a
                items[idx].thumbnail = thumb
                items[idx].status = .ready
                if selectedID == id {
                    refreshValidation()
                    refreshPlayers()
                }
            } catch let e {
                guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
                items[idx].status = .failed
                items[idx].error = "Could not read that file: \(errorText(e))"
            }
        }
    }

    func select(_ id: UUID?) {
        guard id != selectedID else { return }
        selectedID = id
        error = nil
        refreshPlayers()
        refreshValidation()
    }

    func remove(_ id: UUID) {
        guard !running else { return }
        endAccess(scopedInputs.removeValue(forKey: id))
        let wasSelected = selectedID == id
        let index = items.firstIndex { $0.id == id }
        items.removeAll { $0.id == id }
        if wasSelected {
            if let i = index {
                let next = items.indices.contains(i) ? items[i].id : items.last?.id
                selectedID = next
            } else {
                selectedID = items.last?.id
            }
            refreshPlayers()
            refreshValidation()
        }
    }

    func clearFinished() {
        guard !running else { return }
        let ids = items.filter { $0.status == .done || $0.status == .cancelled }.map(\.id)
        for id in ids { remove(id) }
    }

    private func update(_ id: UUID, _ body: (inout QueueItem) -> Void) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        body(&items[idx])
    }

    private func refreshPlayers() {
        originalPlayer?.pause()
        guard let item = selectedItem else {
            originalPlayer = nil
            resultPlayer = nil
            return
        }
        let sameSource = (originalPlayer?.currentItem?.asset as? AVURLAsset)?.url == item.url
        if !sameSource {
            originalPlayer = AVPlayer(url: item.url)
        }
        if item.status == .done, let out = item.outputURL {
            if (resultPlayer?.currentItem?.asset as? AVURLAsset)?.url != out {
                resultPlayer = AVPlayer(url: out)
            }
        } else {
            resultPlayer = nil
        }
    }

    // MARK: - Pickers

    func openPanel() {
        originalPlayer?.pause()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.title = "Choose videos"
        if panel.runModal() == .OK {
            add(panel.urls)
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
        panel.title = "Where should the results go?"
        if panel.runModal() == .OK, let url = panel.url {
            setOutputDirectory(url)
        }
    }

    func setOutputDirectory(_ url: URL) {
        endAccess(scopedOutput)
        scopedOutput = beginAccess(url)
        outputDirectory = url
    }

    // MARK: - Grab a poster frame for the source list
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

    // MARK: - Settings

    func setMode(_ value: EnhanceMode) {
        mode = value
        if value == .sharpen {
            speed = .normal
            targetFPS = nil
        }
        refreshValidation()
    }

    func setMultiplier(_ value: Int) {
        let clamped = min(max(value, InterpolationOptions.multiplierRange.lowerBound),
                          InterpolationOptions.multiplierRange.upperBound)
        multiplier = clamped
        targetFPS = nil
        refreshValidation()
    }

    func setTargetFPS(_ value: Int?) {
        targetFPS = value
        refreshValidation()
    }

    func setSpeed(_ value: PlaybackSpeed) {
        speed = value
        targetFPS = nil
        if value.isSlowMotion {
            let base = Int((1.0 / value.value).rounded())
            multiplier = min(max(base, InterpolationOptions.multiplierRange.lowerBound),
                             InterpolationOptions.multiplierRange.upperBound)
        }
        refreshValidation()
    }

    func setUpscaleFactor(_ value: Int) {
        upscaleFactor = value
        refreshValidation()
    }

    private func validation(for a: SourceAnalysis) -> [ValidationIssue] {
        SourceProbe.validate(a, multiplier: resolvedMultiplier(for: a), codec: codec(for: a),
                             upscaleFactor: effectiveUpscale, speed: effectiveSpeed,
                             motionBlur: motionBlur)
    }

    func refreshValidation() {
        refreshUpscaleState()
        guard let a = analysis else {
            issues = []
            return
        }
        issues = validation(for: a)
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
        guard let a = analysis else {
            if !running { upscaleState = .unsupported }
            return
        }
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

    // MARK: - Presets

    private func loadPresets() {
        guard let data = UserDefaults.standard.data(forKey: Self.presetsKey),
              let list = try? JSONDecoder().decode([RedshiftPreset].self, from: data) else { return }
        presets = list
    }

    private func savePresets() {
        if let data = try? JSONEncoder().encode(presets) {
            UserDefaults.standard.set(data, forKey: Self.presetsKey)
        }
    }

    func applyPreset(_ p: RedshiftPreset) {
        mode = p.mode
        multiplier = p.multiplier
        targetFPS = p.targetFPS
        upscaleFactor = p.upscaleFactor
        codecOverride = p.codecOverride
        motionBlur = p.motionBlur && MotionBlurSupport.isSupported
        motionBlurStrength = p.motionBlurStrength
        speed = PlaybackSpeed.match(p.speed)
        activePresetID = p.id
        refreshValidation()
    }

    func saveCurrentPreset() {
        let trimmed = newPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? "Preset \(presets.count + 1)" : trimmed
        let preset = RedshiftPreset(name: name, mode: mode, multiplier: multiplier,
                                    targetFPS: targetFPS, upscaleFactor: upscaleFactor,
                                    codecOverride: codecOverride, motionBlur: motionBlur,
                                    motionBlurStrength: motionBlurStrength, speed: effectiveSpeed)
        if let idx = presets.firstIndex(where: { $0.name == name }) {
            var updated = preset
            updated.id = presets[idx].id
            presets[idx] = updated
            activePresetID = updated.id
        } else {
            presets.append(preset)
            activePresetID = preset.id
        }
        newPresetName = ""
        savePresets()
    }

    func deletePreset(_ p: RedshiftPreset) {
        presets.removeAll { $0.id == p.id }
        if activePresetID == p.id { activePresetID = nil }
        savePresets()
    }

    // MARK: - Running

    private func options(for a: SourceAnalysis) -> InterpolationOptions {
        InterpolationOptions(multiplier: resolvedMultiplier(for: a),
                             prioritizeQuality: true,
                             codec: codec(for: a),
                             quality: Self.fixedQuality,
                             overwrite: overwrite,
                             upscaleFactor: effectiveUpscale,
                             motionBlur: motionBlur,
                             motionBlurStrength: motionBlurStrength,
                             speed: effectiveSpeed)
    }

    func run() {
        guard !running, !items.isEmpty else { return }
        running = true
        progress = 0
        error = nil

        let queue = items.filter { $0.analysis != nil && $0.status != .done && $0.status != .analyzing }
        guard !queue.isEmpty else {
            running = false
            return
        }
        let total = queue.count

        runTask = Task {
            var completed = 0
            var failed = 0
            for (offset, queued) in queue.enumerated() {
                if Task.isCancelled { break }
                let id = queued.id
                guard let idx = items.firstIndex(where: { $0.id == id }),
                      let a = items[idx].analysis else { continue }
                let url = items[idx].url

                let blockers = validation(for: a).filter { $0.severity == .blocker }
                if let blocker = blockers.first {
                    update(id) { $0.status = .failed; $0.progress = 0; $0.error = blocker.message }
                    failed += 1
                    let overall = Double(offset + 1) / Double(max(1, total))
                    progress = overall
                    updateDock(overall)
                    continue
                }

                let out = outputURL(for: a)
                if !overwrite && FileManager.default.fileExists(atPath: out.path) {
                    update(id) {
                        $0.status = .failed
                        $0.progress = 0
                        $0.error = "\(out.lastPathComponent) already exists. Turn on Overwrite or change the name."
                    }
                    failed += 1
                    let overall = Double(offset + 1) / Double(max(1, total))
                    progress = overall
                    updateDock(overall)
                    continue
                }

                update(id) {
                    $0.status = .running
                    $0.progress = 0
                    $0.error = nil
                    $0.report = nil
                    $0.outputURL = nil
                }
                if selectedID == id {
                    resultPlayer = nil
                    refreshPlayers()
                }

                let opts = options(for: a)
                let gate = ProgressGate()
                do {
                    let r = try await Interpolator().run(input: url, output: out, options: opts,
                                                         analysis: a) { [weak self] p in
                        // Coalesce to whole percents so a long clip does not queue
                        // thousands of main-actor updates.
                        let pct = min(100, max(0, Int(p * 100)))
                        guard gate.shouldSend(pct) else { return }
                        let base = Double(offset) / Double(max(1, total))
                        let overall = base + p / Double(max(1, total))
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            self.progress = overall
                            self.update(id) { $0.progress = p }
                            if self.running { self.updateDock(overall) }
                        }
                    }
                    update(id) { $0.status = .done; $0.progress = 1; $0.report = r; $0.outputURL = out }
                    completed += 1
                    if selectedID == id { refreshPlayers() }
                } catch let e as InterpolationError {
                    if case .cancelled = e {
                        update(id) { $0.status = .cancelled; $0.progress = 0; $0.error = nil }
                        break
                    }
                    update(id) { $0.status = .failed; $0.progress = 0; $0.error = e.message }
                    failed += 1
                } catch {
                    if Task.isCancelled {
                        update(id) { $0.status = .cancelled; $0.progress = 0; $0.error = nil }
                        break
                    }
                    update(id) { $0.status = .failed; $0.progress = 0; $0.error = errorText(error) }
                    failed += 1
                }
                let overall = Double(offset + 1) / Double(max(1, total))
                progress = overall
                updateDock(overall)
            }

            let wasCancelled = Task.isCancelled
            running = false
            runTask = nil
            clearDock()
            if wasCancelled {
                progress = 0
                sendNotification(title: "Redshift run cancelled",
                                 body: "The queue stopped. Finished clips are kept.")
            } else {
                progress = 1
                let body: String
                if failed == 0 {
                    body = completed == 1 ? "1 clip finished." : "\(completed) clips finished."
                } else if completed == 0 {
                    body = "No clips finished. Check the errors in Redshift."
                } else {
                    body = "\(completed) finished, \(failed) failed."
                }
                sendNotification(title: "Redshift finished", body: body)
            }
        }
    }

    func cancel() { runTask?.cancel() }

    // MARK: - Dock + notifications

    private func updateDock(_ p: Double) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let clamped = max(0, min(1, p))
        NSApp.dockTile.badgeLabel = clamped >= 0.999 ? nil : "\(Int((clamped * 100).rounded()))%"
        NSApp.dockTile.display()
    }

    private func clearDock() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        NSApp.dockTile.badgeLabel = nil
        NSApp.dockTile.display()
    }

    private func sendNotification(title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                Self.deliverNotification(title: title, body: body)
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted { Self.deliverNotification(title: title, body: body) }
                }
            default:
                break
            }
        }
    }

    nonisolated private static func deliverNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    // MARK: - Update check

    var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0"
    }

    func startup() {
        checkForUpdates(manual: false)
    }

    func checkForUpdates(manual: Bool) {
        let current = appVersion
        Task {
            var request = URLRequest(url: UpdateVersion.latestReleaseURL)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.timeoutInterval = 10
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    if manual { updateMessage = "Could not check for updates. Try again later." }
                    return
                }
                let r = try JSONDecoder().decode(ReleasePayload.self, from: data)
                if r.draft == true || r.prerelease == true {
                    if manual { updateMessage = "Redshift \(current) is up to date." }
                    return
                }
                let remote = r.tag_name.hasPrefix("v") ? String(r.tag_name.dropFirst()) : r.tag_name
                if UpdateVersion.isNewer(remote, than: current), let link = URL(string: r.html_url) {
                    updateAvailable = UpdateInfo(version: remote, url: link)
                    if manual { updateMessage = "Redshift \(remote) is available." }
                } else {
                    updateAvailable = nil
                    if manual { updateMessage = "Redshift \(current) is up to date." }
                }
            } catch {
                if manual { updateMessage = "Could not check for updates. Try again later." }
            }
        }
    }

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
        guard let src = resultURL, let id = selectedID else { return }
        if dest.standardizedFileURL == src.standardizedFileURL { return }
        let folder = dest.deletingLastPathComponent()
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: src, to: dest)
            update(id) { $0.outputURL = dest }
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
    if mb < 0.1 && bytes > 0 { return "< 0.1 MB" }
    return mb >= 1024 ? String(format: "%.2f GB", mb / 1024.0) : String(format: "%.1f MB", mb)
}

func formatTime(_ seconds: Double) -> String {
    let t = max(0, Int(seconds.rounded()))
    return "\(t / 60):\(String(format: "%02d", t % 60))"
}
