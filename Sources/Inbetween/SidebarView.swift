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
                Chip("\(a.width) × \(a.height)", icon: "aspectratio")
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
            PanelTitle("Interpolation")
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 10) {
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

                if !model.issues.isEmpty { issueList }
            }

            VStack(alignment: .leading, spacing: 8) {
                FieldLabel("Codec")
                Picker("Codec", selection: $model.codec) {
                    Label("HEVC", systemImage: "film").tag(OutputCodec.hevc)
                    Label("H.264", systemImage: "film.stack").tag(OutputCodec.h264)
                    Label("ProRes 422", systemImage: "rectangle.3.group").tag(OutputCodec.proRes422)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .onChange(of: model.codec) { _, _ in model.refreshValidation() }
            }

            if model.codec.acceptsQuality {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        FieldLabel("Quality")
                        Spacer()
                        Text("\(qualityLabel) · \(Int(model.quality * 100))%")
                            .font(.caption)
                            .foregroundStyle(Color.muted)
                            .monospacedDigit()
                    }
                    Slider(value: $model.quality, in: InterpolationOptions.qualityRange)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                FieldLabel("Priority")
                Picker("Priority", selection: $model.prioritizeQuality) {
                    Text("Quality").tag(true)
                    Text("Speed").tag(false)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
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

    private var qualityLabel: String {
        if model.quality < 0.6 { return "Good" }
        if model.quality < 0.85 { return "High" }
        return "Max"
    }

    private func abbreviated(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home) ? "~\(path.dropFirst(home.count))" : path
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
