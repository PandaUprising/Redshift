import SwiftUI
import AppKit
import InbetweenCore

struct SidebarView: View {
    @ObservedObject var model: Model
    let dropTargeted: Bool

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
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
    }

    // MARK: - Source

    @ViewBuilder
    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            PanelTitle("Source")

            if let a = model.analysis {
                VStack(alignment: .leading, spacing: 8) {
                    thumbnailView(a)
                    chips(a)
                    Button("Change…") { model.openPanel() }
                        .font(.caption)
                }
            } else if model.input != nil {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 150)
            } else {
                dropZone
            }
        }
    }

    @ViewBuilder
    private func thumbnailView(_ a: SourceAnalysis) -> some View {
        ZStack(alignment: .bottomLeading) {
            if let img = model.thumbnail {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Color.black.opacity(0.35)
            }
            LinearGradient(colors: [Color.clear, Color.black.opacity(0.65)],
                           startPoint: .center, endPoint: .bottom)
            Text(a.name)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(8)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 140)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Color.white.opacity(0.15), lineWidth: 1))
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
            Text(dropTargeted ? "Release to open" : "Drop a video here")
                .font(.headline)
            Text("MP4, MOV or any file QuickTime can read")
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
                VStack(alignment: .leading, spacing: 10) {
                    PanelTitle("Interpolation")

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

                    fpsLine
                }
            }

            if model.mode != .smooth {
                upscaleSection
            }

            if !model.issues.isEmpty { issueList }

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
                }
            }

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
        .onChange(of: model.multiplier) { _, _ in model.refreshValidation() }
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

    private var fpsLine: some View {
        let source = model.analysis?.fps ?? 0
        let out = model.fpsOut
        return HStack(spacing: 6) {
            Image(systemName: "speedometer").font(.caption)
            Text(source > 0 ? "\(Int(source.rounded())) fps → \(out) fps" : "\(out) fps")
                .font(.caption.weight(.semibold))
                .monospacedDigit()
        }
        .foregroundStyle(out > 120 ? Color.warn : Color.accent)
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
                    factRow("Time taken", String(format: "%.1f s", r.elapsedSeconds))
                    factRow("Size", model.resultSize())
                    factRow("Codec", model.codec.rawValue)
                }

                if r.droppedFrames > 0 {
                    Text("\(r.droppedFrames) frames dropped by the processor")
                        .font(.caption).foregroundStyle(Color.warn)
                }
                if r.audioSamples == 0 && model.analysis?.hasAudio == true {
                    Text("The source has audio, but no audio was written.")
                        .font(.caption).foregroundStyle(Color.warn)
                }
                ForEach(r.warnings, id: \.self) { warning in
                    Text(warning)
                        .font(.caption2)
                        .foregroundStyle(Color.warn)
                        .fixedSize(horizontal: false, vertical: true)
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
                    Label("Interpolate", systemImage: "sparkles")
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
