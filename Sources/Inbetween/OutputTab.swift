import SwiftUI
import AVFoundation

struct OutputTab: View {
    @ObservedObject var model: Model
    @State private var pickingSaveFolder = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.report == nil {
                VStack(spacing: 8) {
                    Image(systemName: "tray.empty")
                        .font(.title)
                        .foregroundStyle(Color.muted)
                    Text("No finished video yet")
                        .font(.headline)
                    Text("Run an interpolation in the Setup tab and the result lands here.")
                        .font(.caption)
                        .foregroundStyle(Color.muted)
                }
                .frame(maxWidth: .infinity, minHeight: 160)
                .padding(24)
                .background(Color.card)
                .border(Color.hairline)
            } else {
                PlayerView(player: model.resultPlayer)
                    .frame(minHeight: 320)

                section("Result", facts)
                section("Save location", saveRow)
            }
        }
        .padding(20)
        .fileImporter(isPresented: $pickingSaveFolder,
                      allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { model.copyResult(to: url) }
        }
    }

    private var facts: some View {
        let r = model.report!
        return VStack(alignment: .leading, spacing: 6) {
            Text(r.headline).font(.title3)
            Text("\(Int(model.outputFPS.rounded())) fps · \(formatTime(r.durationSeconds)) · \(model.resultSize()) · \(model.codec.rawValue)")
                .font(.caption)
                .foregroundStyle(Color.muted)
            if r.droppedFrames > 0 {
                Text("\(r.droppedFrames) frames dropped by the processor")
                    .font(.caption).foregroundStyle(Color.warn)
            }
        }
    }

    private var saveRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.resultURL?.path ?? "")
                .font(.caption)
                .foregroundStyle(Color.muted)
            HStack {
                Button("Save a copy to…") { pickingSaveFolder = true }
                Button("Show in Finder") { model.revealInFinder() }
                Spacer()
                Text(model.resultSize()).font(.caption).foregroundStyle(Color.faint)
            }
        }
    }
}
