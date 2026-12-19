import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers
import RedshiftCore

/*
  Redshift — frame interpolation for macOS using VideoToolbox's
  VTFrameRateConversion processor.

  One workspace window:
    - left sidebar: source clip, interpolation settings, run button
    - right canvas: preview with wipe, floating transport, result card
*/
@main
struct RedshiftApp: App {
    @StateObject private var model = Model()

    var body: some Scene {
        WindowGroup("Redshift") {
            RootView(model: model)
                .frame(minWidth: 760, minHeight: 520)
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Videos…") { model.openPanel() }
                    .keyboardShortcut("o", modifiers: .command)
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { model.checkForUpdates(manual: true) }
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

/// Collects dropped URLs from concurrent item-provider callbacks.
private final class DropBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [URL] = []

    func append(_ url: URL) {
        lock.lock()
        storage.append(url)
        lock.unlock()
    }

    func take() -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        return storage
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
            guard !providers.isEmpty else { return false }
            let group = DispatchGroup()
            let box = DropBox()
            for provider in providers {
                group.enter()
                _ = provider.loadTransferable(type: URL.self) { result in
                    if case .success(let url) = result {
                        box.append(url)
                    }
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                let found = box.take()
                Task { @MainActor in model.add(found) }
            }
            return true
        }
        .task { model.startup() }
        .alert("Updates", isPresented: Binding(get: { model.updateMessage != nil },
                                         set: { if !$0 { model.updateMessage = nil } })) {
            Button("OK") { model.updateMessage = nil }
            if let update = model.updateAvailable {
                Button("View Release") {
                    NSWorkspace.shared.open(update.url)
                    model.updateMessage = nil
                }
            }
        } message: {
            Text(model.updateMessage ?? "")
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { model.openPanel() } label: {
                    Label("Add", systemImage: "folder")
                }
                .help("Add videos (⌘O)")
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
