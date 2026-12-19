import SwiftUI
import UniformTypeIdentifiers
import InbetweenCore

struct SetupTab: View {
    @ObservedObject var model: Model
    @Binding var importing: Bool
    @State private var folderPicker = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                DropZone(model: model, importing: $importing)

                if let a = model.analysis {
                    section("Source", sourceCard(a))
                }

                section("Interpolation", settings)

                if !model.issues.isEmpty { issues }

                HStack(spacing: 12) {
                    if model.running {
                        ProgressView(value: model.progress)
                            .frame(maxWidth: 220)
                        Text("\(Int(model.progress * 100))%")
                            .font(.caption)
                            .foregroundStyle(Color.muted)
                            .monospacedDigit()
                    }
                    Spacer(minLength: 8)
                    Button {
                        model.run()
                    } label: {
                        Label(model.running ? "Working…" : "Interpolate",
                              systemImage: model.running ? "hourglass" : "arrow.right.circle")
                    }
                    .disabled(model.input == nil || model.running)
                    .buttonStyle(.borderedProminent)

                    if model.running {
                        Button("Cancel") { model.cancel() }
                    }
                }

                if let error = model.error {
                    Text(error).foregroundStyle(Color.danger).font(.callout)
                }
            }
            .padding(20)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .fileImporter(isPresented: $folderPicker,
                      allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                model.setOutputDirectory(url)
            }
        }
    }

    private func sourceCard(_ a: SourceAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(a.name).font(.title3).lineLimit(1).truncationMode(.middle)
            Text(a.summary).font(.caption).foregroundStyle(Color.muted)
            Text("\(a.estimatedFrames) frames · \(a.hasAudio ? "with audio" : "no audio")")
                .font(.caption).foregroundStyle(Color.faint)
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Picker("Factor", selection: $model.multiplier) {
                    ForEach(InterpolationOptions.presetMultipliers, id: \.self) { Text("\($0)×").tag($0) }
                }
                .pickerStyle(.segmented)

                TextField("custom", text: Binding(
                    get: { String(model.multiplier) },
                    set: { model.setMultiplier(Int($0) ?? model.multiplier) }
                ))
                .frame(width: 70)

                Text("2–8 · presets 2× 4× 8×")
                    .font(.caption).foregroundStyle(Color.faint)
                    .lineLimit(1)
            }

            Picker("Priority", selection: $model.prioritizeQuality) {
                Text("Quality").tag(true)
                Text("Speed").tag(false)
            }
            .pickerStyle(.segmented)

            Picker("Codec", selection: $model.codec) {
                ForEach(OutputCodec.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            if model.codec.acceptsQuality {
                HStack {
                    FieldLabel("Quality")
                    Slider(value: $model.quality, in: InterpolationOptions.qualityRange)
                    Text("\(Int(model.quality * 100))%")
                        .font(.caption).foregroundStyle(Color.muted).monospacedDigit()
                }
            }

            FieldLabel("Save to")
            HStack(spacing: 8) {
                Text(model.destinationFolder.path)
                    .font(.caption)
                    .foregroundStyle(Color.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                Button(model.outputDirectory == nil ? "Choose folder…" : "Change…") {
                    folderPicker = true
                }
            }
            TextField("File name (optional)", text: Binding(
                get: { model.outputName ?? "" },
                set: { model.outputName = $0.isEmpty ? nil : $0 }
            ))

            HStack {
                Toggle("Overwrite existing file", isOn: $model.overwrite)
                Spacer(minLength: 8)
                Text("Estimated \(model.estimatedSize)").font(.caption).foregroundStyle(Color.faint)
            }
        }
        .onChange(of: model.multiplier) { _, _ in model.refreshValidation() }
        .onChange(of: model.codec) { _, _ in model.refreshValidation() }
    }

    private var issues: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(model.issues, id: \.message) { issue in
                HStack(spacing: 8) {
                    Image(systemName: issue.severity == .blocker ? "stop.sign" : "exclamationmark.triangle")
                        .foregroundStyle(issue.severity == .blocker ? Color.danger : Color.warn)
                    Text(issue.message).font(.caption)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 14)
    }
}

struct DropZone: View {
    @ObservedObject var model: Model
    @Binding var importing: Bool

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "film")
                .font(.title)
                .foregroundStyle(Color.muted)
            Text(model.input == nil ? "Drop a video here" : "Choose a different video")
                .font(.headline)
            Text("MP4, MOV or any file QuickTime can read")
                .font(.caption)
                .foregroundStyle(Color.muted)
            Button("Browse…") { importing = true }
        }
        .frame(maxWidth: .infinity, minHeight: 120)
        .padding(20)
        .glassCard()
    }
}
