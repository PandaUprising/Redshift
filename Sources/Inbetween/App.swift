import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import InbetweenCore

/*
  Inbetween — frame interpolation for macOS using VideoToolbox's
  VTFrameRateConversion processor.

  Three tabs:
    Setup   - pick a clip, choose factor/codec/quality and where to write
    Preview - before/after wipe or side-by-side comparison
    Output  - the finished file, its stats, and a copy-to location
*/
@main
struct InbetweenApp: App {
    @StateObject private var model = Model()

    var body: some Scene {
        WindowGroup("Inbetween") {
            RootView(model: model)
                .frame(minWidth: 760, minHeight: 520)
        }
        .windowResizability(.contentMinSize)
    }
}

struct RootView: View {
    @ObservedObject var model: Model
    @State private var importing = false

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider().opacity(0.4)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Backdrop())
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie]) { result in
            if case .success(let url) = result {
                Task { @MainActor in model.load(url) }
            }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            guard let item = providers.first else { return false }
            _ = item.loadTransferable(type: URL.self) { result in
                if case .success(let url) = result {
                    Task { @MainActor in model.load(url) }
                }
            }
            return true
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Text("Inbetween").font(.title2).fontWeight(.semibold)
            Picker("View", selection: $model.tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 320)
            Spacer(minLength: 8)
            if let a = model.analysis {
                Text(a.name)
                    .font(.caption)
                    .foregroundStyle(Color.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var content: some View {
        switch model.tab {
        case .setup: SetupTab(model: model, importing: $importing)
        case .preview: PreviewTab(model: model)
        case .output: OutputTab(model: model)
        }
    }
}
