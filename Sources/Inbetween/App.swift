import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import InbetweenCore

/*
  Inbetween — frame interpolation for macOS using VideoToolbox's
  VTFrameRateConversion processor.

  One workspace window:
    - left sidebar: source clip, interpolation settings, run button
    - right canvas: preview with wipe, floating transport, result card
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
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Video…") { model.openPanel() }
                    .keyboardShortcut("o", modifiers: .command)
            }
            CommandMenu("Run") {
                Button("Interpolate") { model.run() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(!model.canRun)
                Button("Cancel") { model.cancel() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(!model.running)
                Divider()
                Button("Show Result in Finder") { model.revealInFinder() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(model.resultURL == nil)
            }
        }
    }
}

struct RootView: View {
    @ObservedObject var model: Model
    @State private var dropTargeted = false

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(model: model, dropTargeted: dropTargeted)
                .frame(width: 320)
            Divider().opacity(0.35)
            CanvasView(model: model)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Backdrop())
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted) { providers in
            guard let item = providers.first else { return false }
            _ = item.loadTransferable(type: URL.self) { result in
                if case .success(let url) = result {
                    Task { @MainActor in model.load(url) }
                }
            }
            return true
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { model.openPanel() } label: {
                    Label("Open", systemImage: "folder")
                }
                .help("Open a video (⌘O)")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { model.run() } label: {
                    Label("Interpolate", systemImage: "sparkles")
                }
                .disabled(!model.canRun)
                .help("Interpolate (⌘R)")
            }
        }
    }
}
