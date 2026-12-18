import SwiftUI
import AVFoundation

struct PreviewTab: View {
    @ObservedObject var model: Model
    @State private var divider = 0.5
    @State private var mode: CompareMode = .wipe
    @State private var playing = false
    @State private var time = 0.0

    var body: some View {
        VStack(spacing: 12) {
            stage
            transport
        }
        .padding(20)
    }

    private var stage: some View {
        GeometryReader { geo in
            let aspect = Double(model.analysis?.displayWidth ?? 16) /
                         Double(model.analysis?.displayHeight ?? 9)
            let w = min(geo.size.width, geo.size.height * aspect)
            let h = w / aspect

            ZStack {
                Color.card

                ZStack {
                    if mode == .split, model.resultPlayer != nil, model.originalPlayer != nil {
                        HStack(spacing: 12) {
                            PlayerView(player: model.originalPlayer)
                            PlayerView(player: model.resultPlayer)
                        }
                    } else if model.originalPlayer != nil {
                        WipeView(original: model.originalPlayer!,
                                 interpolated: model.resultPlayer,
                                 divider: divider)
                    } else {
                        Text("Open a video in the Setup tab first.")
                            .foregroundStyle(Color.muted)
                    }

                    if model.resultPlayer != nil && mode == .wipe {
                        dividerHandle(w: w, h: h)
                        labels(w: w, h: h)
                    }
                }
                .frame(width: w, height: h)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func dividerHandle(w: CGFloat, h: CGFloat) -> some View {
        ZStack {
            Rectangle()
                .fill(Color.white.opacity(0.9))
                .frame(width: 2, height: h)
                .position(x: w * divider, y: h / 2)
            Circle()
                .fill(Color.white)
                .frame(width: 22, height: 22)
                .position(x: w * divider, y: h / 2)
        }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { value in divider = min(1, max(0, value.location.x / w)) })
    }

    private func labels(w: CGFloat, h: CGFloat) -> some View {
        ZStack {
            badge("Original · \(Int((model.analysis?.fps ?? 0).rounded())) fps", x: w * 0.16)
            badge("Interpolated · \(Int(model.outputFPS.rounded())) fps", x: w * 0.84)
        }
    }

    private func badge(_ text: String, x: CGFloat) -> some View {
        Text(text)
            .font(.caption)
            .padding(6)
            .background(Color.black.opacity(0.55))
            .foregroundStyle(.white)
            .position(x: x, y: 16)
    }

    private var transport: some View {
        HStack(spacing: 12) {
            Button {
                togglePlayback()
            } label: {
                Label(playing ? "Pause" : "Play",
                      systemImage: playing ? "pause" : "play")
            }

            Slider(value: $time, in: 0...max(0.1, model.analysis?.duration ?? 0))
                .frame(maxWidth: 320)
                .onChange(of: time) { _, newValue in seek(newValue) }

            if model.resultPlayer != nil {
                Picker("", selection: $mode) {
                    ForEach(CompareMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 170)

                if mode == .wipe {
                    HStack(spacing: 6) {
                        Text("Before").font(.caption).foregroundStyle(Color.muted)
                        Slider(value: $divider, in: 0...1).frame(width: 110)
                        Text("After").font(.caption).foregroundStyle(Color.muted)
                    }
                }
            }

            Spacer()
            Text(formatTime(time)).font(.caption).foregroundStyle(Color.muted)
        }
    }

    private func togglePlayback() {
        playing = !playing
        if playing {
            model.originalPlayer?.play()
            model.resultPlayer?.play()
        } else {
            model.originalPlayer?.pause()
            model.resultPlayer?.pause()
        }
    }

    private func seek(_ seconds: Double) {
        let t = CMTime(seconds: seconds, preferredTimescale: 600)
        model.originalPlayer?.seek(to: t)
        model.resultPlayer?.seek(to: t)
    }
}
