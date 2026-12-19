import SwiftUI
import AppKit
import RedshiftCore

struct SidebarView: View {
    @ObservedObject var model: Model
    let dropTargeted: Bool

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let update = model.updateAvailable { updateBanner(update) }
                    capabilitiesSection
                    sourceSection
                    settingsSection
                    if model.report != nil { resultSection }
                }
                .padding(16)
            }
            Divider().opacity(0.35)
            footer
        }
        .background(.ultraThinMaterial)
        .alert("Save Preset", isPresented: $model.showingSavePreset) {
            TextField("Preset name", text: $model.newPresetName)
            Button("Save") { model.saveCurrentPreset() }
            Button("Cancel", role: .cancel) { model.newPresetName = "" }
        } message: {
            Text("Save the current mode, factor, codec, motion blur and speed for quick reuse.")
        }
    }

    // MARK: - Update banner

    private func updateBanner(_ update: UpdateInfo) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(Color.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("Redshift \(update.version) is available")
                    .font(.caption.weight(.semibold))
                Text("You have \(model.appVersion).")
                    .font(.caption2)
                    .foregroundStyle(Color.muted)
            }
            Spacer(minLength: 4)
            Button("Get") { NSWorkspace.shared.open(update.url) }
                .buttonStyle(.link)
                .font(.caption)
        }
        .padding(10)
        .background(Color.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Color.accent.opacity(0.35), lineWidth: 1))
    }

    // MARK: - This Mac

    private var capabilitiesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                PanelTitle("This Mac")
                Spacer()
                Text(model.capabilities.osVersion)
                    .font(.caption2)
                    .foregroundStyle(Color.muted)
            }
            VStack(alignment: .leading, spacing: 7) {
                ForEach(model.capabilities.items, id: \.title) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: item.available ? "checkmark.circle.fill" : "xmark.circle")
                            .font(.caption)
                            .foregroundStyle(item.available ? Color.good : Color.muted)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                                .font(.caption.weight(.semibold))
                            Text(item.detail)
                                .font(.caption2)
                                .foregroundStyle(Color.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        }
    }

    // MARK: - Source / queue

    @ViewBuilder
    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                PanelTitle(model.items.count > 1 ? "Clips (\(model.items.count))" : "Source")
                Spacer()
                if !model.items.isEmpty {
                    if model.items.contains(where: { $0.status == .done || $0.status == .cancelled }) {
                        Button("Clear finished") { model.clearFinished() }
                            .buttonStyle(.link)
                            .font(.caption2)
                            .disabled(model.running)
                    }
                    Button { model.openPanel() } label: {
                        Image(systemName: "plus.circle")
                            .font(.callout)
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.running)
                    .help("Add clips")
                }
            }

            if model.items.isEmpty {
                dropZone
            } else {
                VStack(spacing: 6) {
                    ForEach(model.items) { item in
                        queueRow(item)
                    }
                }
                if let a = model.analysis {
                    chips(a)
                }
            }
        }
    }

    private func queueRow(_ item: QueueItem) -> some View {
        let selected = model.selectedID == item.id
        return HStack(spacing: 8) {
            Group {
                if let img = item.thumbnail {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        Color.black.opacity(0.3)
                        Image(systemName: "film")
                            .font(.caption)
                            .foregroundStyle(Color.muted)
                    }
                }
            }
            .frame(width: 46, height: 34)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                statusLine(item)
            }
            Spacer(minLength: 4)
            if item.status == .running {
                Text("\(Int(item.progress * 100))%")
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.accent)
            } else {
                Button { model.remove(item.id) } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Color.muted)
                .disabled(model.running)
                .help("Remove from queue")
            }
        }
        .padding(6)
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .background(selected ? Color.accent.opacity(0.18) : Color.white.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(selected ? Color.accent.opacity(0.6) : Color.white.opacity(0.1),
                          lineWidth: selected ? 1.5 : 1))
        .onTapGesture { model.select(item.id) }
    }

    @ViewBuilder
    private func statusLine(_ item: QueueItem) -> some View {
        switch item.status {
        case .analyzing:
            Text("Reading…")
                .font(.caption2)
                .foregroundStyle(Color.muted)
        case .ready:
            if let a = item.analysis {
                Text("\(a.displayWidth) × \(a.displayHeight) · \(formatTime(a.duration))")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(Color.muted)
            } else {
                Text("Ready")
                    .font(.caption2)
                    .foregroundStyle(Color.muted)
            }
        case .running:
            ProgressView(value: item.progress)
                .controlSize(.small)
        case .done:
            if let r = item.report {
                Text("Done · \(r.outputFrames) frames")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(Color.good)
            } else {
                Text("Done")
                    .font(.caption2)
                    .foregroundStyle(Color.good)
            }
        case .failed:
            Text(item.error ?? "Failed")
                .font(.caption2)
                .foregroundStyle(Color.danger)
                .lineLimit(2)
        case .cancelled:
            Text("Cancelled")
                .font(.caption2)
                .foregroundStyle(Color.warn)
        }
    }

    private func chips(_ a: SourceAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Chip("\(a.displayWidth) × \(a.displayHeight)", icon: "aspectratio")
                Chip("\(Int(a.fps.rounded())) fps", icon: "speedometer")
            }
            HStack(spacing: 6) {
                Chip(formatTime(a.duration), icon: "clock")
                Chip(a.codec, icon: "film")
                Chip(a.hasAudio ? "audio" : "silent",
                     icon: a.hasAudio ? "speaker.wave.2" : "speaker.slash")
            }
        }
    }

    private var dropZone: some View {
        VStack(spacing: 8) {
            Image(systemName: "film.stack")
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(dropTargeted ? Color.accent : Color.muted)
            Text(dropTargeted ? "Release to add" : "Drop videos here")
                .font(.headline)
            Text("MP4, MOV or any file QuickTime can read. Drop several to build a queue.")
                .font(.caption)
                .foregroundStyle(Color.muted)
                .multilineTextAlignment(.center)
            Button("Browse…") { model.openPanel() }
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, minHeight: 170)
        .padding(16)
        .background(dropTargeted ? Color.accent.opacity(0.12) : Color.white.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(dropTargeted ? Color.accent : Color.white.opacity(0.2),
                          style: StrokeStyle(lineWidth: 1.5, dash: dropTargeted ? [] : [6, 5])))
        .animation(.easeOut(duration: 0.15), value: dropTargeted)
    }

    // MARK: - Settings

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            presetsRow
            PanelTitle("Mode")
                .padding(.top, 2)

            HStack(spacing: 8) {
                ForEach(EnhanceMode.allCases, id: \.self) { m in
                    ModeTile(title: m.title, icon: m.icon, selected: model.mode == m) {
                        model.setMode(m)
                    }
                }
            }

            if model.mode != .sharpen {
                interpolationSection
            }

            motionBlurSection

            if model.mode != .smooth {
                upscaleSection
            }

            if !model.issues.isEmpty { issueList }

            outputSection
            saveSection
        }
        .onChange(of: model.multiplier) { _, _ in model.refreshValidation() }
    }

    private var presetsRow: some View {
        HStack(spacing: 8) {
            Menu {
                if model.presets.isEmpty {
                    Text("No saved presets")
                } else {
                    ForEach(model.presets) { p in
                        Button {
                            model.applyPreset(p)
                        } label: {
                            Label(p.name, systemImage: model.activePresetID == p.id ? "checkmark" : p.mode.icon)
                        }
                    }
                    Divider()
                    ForEach(model.presets) { p in
                        Button("Delete \(p.name)", role: .destructive) { model.deletePreset(p) }
                    }
                }
                Divider()
                Button("Save Current…") {
                    model.newPresetName = ""
                    model.showingSavePreset = true
                }
            } label: {
                Label("Presets", systemImage: "bookmark")
                    .font(.caption.weight(.semibold))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            if let id = model.activePresetID, let p = model.presets.first(where: { $0.id == id }) {
                Text(p.name)
                    .font(.caption)
                    .foregroundStyle(Color.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private var interpolationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            PanelTitle("Interpolation")

            Picker("Speed", selection: Binding(get: { model.speed }, set: { model.setSpeed($0) })) {
                ForEach(PlaybackSpeed.allCases) { s in
                    Text(s.title).tag(s)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .font(.caption)

            if model.speed.isTimeLapse {
                Text("Time-lapse keeps every \(Int(model.speed.value.rounded()))th frame, shortens the clip and skips audio.")
                    .font(.caption)
                    .foregroundStyle(Color.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                if !model.speed.isSlowMotion {
                    Picker("Frame rate", selection: Binding(get: { model.targetFPS }, set: { model.setTargetFPS($0) })) {
                        Text("Factor").tag(Int?.none)
                        Text("60 fps").tag(Int?.some(60))
                        Text("120 fps").tag(Int?.some(120))
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .font(.caption)
                }

                if let target = model.targetFPS, !model.speed.isSlowMotion {
                    targetLine(target)
                } else {
                    HStack(spacing: 8) {
                        ForEach(InterpolationOptions.presetMultipliers, id: \.self) { value in
                            FactorTile(value: value, selected: model.multiplier == value) {
                                model.setMultiplier(value)
                            }
                        }
                    }

                    HStack {
                        Text("Custom factor").font(.callout).foregroundStyle(Color.muted)
                        Spacer()
                        Stepper(value: Binding(get: { model.multiplier },
                                               set: { model.setMultiplier($0) }),
                                in: InterpolationOptions.multiplierRange) {
                            Text("\(model.multiplier)×")
                                .font(.callout.weight(.semibold))
                                .monospacedDigit()
                        }
                    }
                }

                fpsLine
            }
        }
    }

    @ViewBuilder
    private func targetLine(_ target: Int) -> some View {
        if let a = model.analysis {
            if let m = model.targetMultiplier {
                let out = Int((a.fps * Double(m)).rounded())
                HStack(spacing: 6) {
                    Image(systemName: "speedometer").font(.caption)
                    Text("\(Int(a.fps.rounded())) fps → \(out) fps (\(m)×)")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                }
                .foregroundStyle(Color.accent)
            } else {
                Text("\(target) fps is not above the source rate of \(Int(a.fps.rounded())) fps. Pick a factor instead.")
                    .font(.caption)
                    .foregroundStyle(Color.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var fpsLine: some View {
        let source = model.analysis?.fps ?? 0
        let out = model.fpsOut
        return Group {
            if model.speed.isSlowMotion, let a = model.analysis {
                HStack(spacing: 6) {
                    Image(systemName: "timer").font(.caption)
                    Text("Duration \(formatTime(a.duration)) → \(formatTime(model.durationOut(for: a)))")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                }
                .foregroundStyle(Color.accent)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "speedometer").font(.caption)
                    Text(source > 0 ? "\(Int(source.rounded())) fps → \(out) fps" : "\(out) fps")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                }
                .foregroundStyle(out > 120 ? Color.warn : Color.accent)
            }
        }
    }

    private var motionBlurSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelTitle("Motion Blur")

            Toggle(isOn: Binding(get: { model.motionBlur }, set: { newValue in
                model.motionBlur = newValue
                model.refreshValidation()
            })) {
                HStack(spacing: 6) {
                    Image(systemName: "wind").font(.caption)
                    Text("Add motion blur").font(.callout)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(!MotionBlurSupport.isSupported)

            if model.motionBlur && MotionBlurSupport.isSupported {
                HStack(spacing: 8) {
                    Text("Strength")
                        .font(.caption)
                        .foregroundStyle(Color.muted)
                    Slider(value: Binding(get: { Double(model.motionBlurStrength) },
                                          set: { model.motionBlurStrength = Int($0.rounded()) }),
                           in: 1...100)
                    Text("\(model.motionBlurStrength)")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .frame(minWidth: 24, alignment: .trailing)
                }
            } else if !MotionBlurSupport.isSupported {
                Text("Motion blur isn't supported on this Mac. It needs macOS 26 or later with a Mac that has the VideoToolbox motion blur processor.")
                    .font(.caption)
                    .foregroundStyle(Color.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var upscaleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            PanelTitle("Super Resolution")

            if !UpscaleSupport.offeredScaleFactors.isEmpty {
                HStack(spacing: 8) {
                    ForEach(UpscaleSupport.offeredScaleFactors, id: \.self) { value in
                        FactorTile(value: value, selected: model.upscaleFactor == value) {
                            model.setUpscaleFactor(value)
                        }
                    }
                }
            }

            resolutionLine
            upscaleModelCard
        }
    }

    @ViewBuilder
    private var resolutionLine: some View {
        if let a = model.analysis {
            let up = model.effectiveUpscale
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.caption)
                Text("\(a.displayWidth) × \(a.displayHeight) → \(a.displayWidth * up) × \(a.displayHeight * up)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
            }
            .foregroundStyle(Color.accent)
        }
    }

    @ViewBuilder
    private var upscaleModelCard: some View {
        if model.analysis != nil {
            switch model.upscaleState {
            case .unsupported:
                Text("Upscaling isn't supported on this Mac. It needs macOS 26 or later with Apple Silicon.")
                    .font(.caption)
                    .foregroundStyle(Color.warn)
                    .fixedSize(horizontal: false, vertical: true)
            case .invalid:
                Text("Upscaling works on clips up to 1080p, landscape (1920 × 1080) or portrait (1080 × 1920).")
                    .font(.caption)
                    .foregroundStyle(Color.warn)
                    .fixedSize(horizontal: false, vertical: true)
            case .ready:
                Label("Super Resolution model ready", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(Color.good)
            case .downloadRequired:
                VStack(alignment: .leading, spacing: 6) {
                    Text("Super Resolution needs a one-time model download from Apple.")
                        .font(.caption)
                        .foregroundStyle(Color.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Download model") { model.startUpscaleDownload() }
                        .font(.caption)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            case .downloading(let p):
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Downloading model…").font(.caption).foregroundStyle(Color.muted)
                        Spacer()
                        Text("\(Int(min(max(p, 0), 1) * 100))%")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(Color.muted)
                    }
                    ProgressView(value: min(max(p, 0), 1))
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            }
        }
    }

    private var outputSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                FieldLabel("Output")
                Spacer()
                Picker("Output", selection: $model.codecOverride) {
                    Text("Same as source").tag(OutputCodec?.none)
                    Text("HEVC").tag(OutputCodec?.some(.hevc))
                    Text("H.264").tag(OutputCodec?.some(.h264))
                    Text("ProRes 422").tag(OutputCodec?.some(.proRes422))
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .font(.caption)
                .onChange(of: model.codecOverride) { _, _ in model.refreshValidation() }
            }
            if model.analysis != nil {
                Text(model.codecIsFallback
                     ? "Source codec can't be written — using \(model.outputSummary)"
                     : "Encoded as \(model.outputSummary)")
                    .font(.caption)
                    .foregroundStyle(Color.muted)
                let audioNote = abs(model.effectiveSpeed - 1) < 0.0001
                    ? "audio copied without re-encode"
                    : "audio skipped at this speed"
                Text("Estimated size ≈ \(humanSize(model.estimatedSize)) · \(audioNote)")
                    .font(.caption)
                    .foregroundStyle(Color.muted)
            }
        }
    }

    private var saveSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel("Save to")
            destinationPill
            Label(model.defaultName, systemImage: "doc")
                .font(.caption)
                .foregroundStyle(Color.muted)
                .lineLimit(1)
                .truncationMode(.middle)
            Toggle("Overwrite existing file", isOn: $model.overwrite)
                .font(.caption)
        }
    }

    private var issueList: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(model.issues, id: \.message) { issue in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: issue.severity == .blocker ? "stop.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(issue.severity == .blocker ? Color.danger : Color.warn)
                    Text(issue.message)
                        .font(.caption)
                        .foregroundStyle(Color.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var destinationPill: some View {
        HStack(spacing: 8) {
            Image(systemName: "folder.fill")
                .foregroundStyle(Color.accent)
            Text(abbreviated(model.destinationFolder.path))
                .font(.caption)
                .foregroundStyle(Color.ink)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            Button("Reveal") { model.revealDestination() }
                .buttonStyle(.link)
                .font(.caption)
            Button("Choose…") { model.chooseOutputFolder() }
                .font(.caption)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
    }

    private func abbreviated(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home) ? "~\(path.dropFirst(home.count))" : path
    }

    // MARK: - Result

    private var resultSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelTitle("Result")
            if let r = model.report {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.good)
                    Text(r.headline)
                        .font(.callout.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                }

                VStack(alignment: .leading, spacing: 4) {
                    if r.outputWidth > 0 && r.outputHeight > 0 {
                        factRow("Size", "\(r.outputWidth) × \(r.outputHeight)")
                    }
                    factRow("Frame rate", "\(Int(model.outputFPS.rounded())) fps")
                    factRow("Duration", formatTime(r.durationSeconds))
                    if r.speed != 1 {
                        factRow("Speed", r.speed < 1 ? "\(r.speed)× slow motion" : "\(Int(r.speed.rounded()))× time-lapse")
                    }
                    if r.motionBlurApplied {
                        factRow("Motion blur", "On")
                    }
                    factRow("Audio", audioLabel(r))
                    factRow("Time taken", String(format: "%.1f s", r.elapsedSeconds))
                    factRow("Size", model.resultSize())
                    factRow("Codec", model.codec.rawValue)
                }

                if r.droppedFrames > 0 {
                    Text("\(r.droppedFrames) frames dropped by the processor")
                        .font(.caption).foregroundStyle(Color.warn)
                }
                if r.audioSamples == 0 && model.analysis?.hasAudio == true && abs(r.speed - 1) < 0.0001 {
                    Text("The source has audio, but no audio was written.")
                        .font(.caption).foregroundStyle(Color.warn)
                }
                ForEach(r.warnings, id: \.self) { warning in
                    Text(warning)
                        .font(.caption2)
                        .foregroundStyle(Color.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !r.debugLines.isEmpty {
                    DisclosureGroup("Pipeline details") {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(r.debugLines, id: \.self) { line in
                                Text(line)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(Color.muted)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.top, 2)
                    }
                    .font(.caption2)
                    .foregroundStyle(Color.muted)
                }

                Label(model.resultURL?.lastPathComponent ?? "", systemImage: "doc")
                    .font(.caption)
                    .foregroundStyle(Color.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 8) {
                    Button("Save a copy…") { model.saveCopyPanel() }
                        .font(.caption)
                    Button("Show in Finder") { model.revealInFinder() }
                        .font(.caption)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
    }

    private func audioLabel(_ r: InterpolationReport) -> String {
        guard model.analysis?.hasAudio == true else { return "None" }
        if abs(r.speed - 1) > 0.0001 { return "Skipped (speed change)" }
        return r.audioCopied ? "Copied, no re-encode" : "Not written"
    }

    private func factRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.caption).foregroundStyle(Color.muted)
            Spacer()
            Text(value).font(.caption.weight(.medium)).monospacedDigit()
        }
    }

    // MARK: - Footer

    private var footer: some View {
        VStack(spacing: 10) {
            if model.running {
                VStack(spacing: 6) {
                    ProgressView(value: model.progress)
                    HStack {
                        Text("\(Int(model.progress * 100))%")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(Color.muted)
                        Spacer()
                        Button("Cancel") { model.cancel() }
                    }
                }
            } else {
                Button {
                    model.run()
                } label: {
                    Label(model.runnableCount > 1 ? "Interpolate \(model.runnableCount) clips" : "Interpolate",
                          systemImage: "sparkles")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!model.canRun)
            }
        }
        .padding(16)
    }
}
