import SwiftUI
import AVFoundation

/*
  Keeps the preview UI and the two players on the same clock. The original
  player is the master: its time drives the slider and label, and the result
  player is nudged back when it drifts by more than a frame.
*/
final class PreviewClock: ObservableObject {
    @Published var time: Double = 0
    private var observer: Any?
    private var original: AVPlayer?
    private var result: AVPlayer?
    private var attachedKey = ""

    func attach(original: AVPlayer?, result: AVPlayer?) {
        let key = "\(original.map { ObjectIdentifier($0).hashValue } ?? 0)-\(result.map { ObjectIdentifier($0).hashValue } ?? 0)"
        guard key != attachedKey else { return }
        detach()
        attachedKey = key
        self.original = original
        self.result = result
        guard let original else { return }
        observer = original.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 30), queue: .main
        ) { [weak self] t in
            self?.tick(t)
        }
    }

    private func tick(_ t: CMTime) {
        let seconds = t.seconds
        guard seconds.isFinite else { return }
        time = max(0, seconds)
        guard let original, let result, original.rate != 0 else { return }
        if result.rate == 0 { result.play() }
        let drift = result.currentTime().seconds - seconds
        if abs(drift) > 0.04 {
            result.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    func play() {
        original?.play()
        result?.play()
    }

    func pause() {
        original?.pause()
        result?.pause()
    }

    func detach() {
        if let observer, let original { original.removeTimeObserver(observer) }
        observer = nil
        original = nil
        result = nil
        attachedKey = ""
    }
}

struct PreviewTab: View {
    @ObservedObject var model: Model
    @StateObject private var clock = PreviewClock()
    @State private var divider = 0.5
    @State private var mode: CompareMode = .wipe
    @State private var playing = false
    @State private var scrubbing = false

    var body: some View {
        VStack(spacing: 12) {
            stage
            transport
        }
        .padding(20)
        .onAppear { attachClock() }
        .onDisappear {
            clock.pause()
            clock.detach()
        }
        .onChange(of: model.originalPlayer) { _, _ in attachClock() }
        .onChange(of: model.resultPlayer) { _, _ in attachClock() }
    }

    private func attachClock() {
        clock.attach(original: model.originalPlayer, result: model.resultPlayer)
    }

    private var stage: some View {
        GeometryReader { geo in
            let aspect = max(0.1, Double(model.analysis?.displayWidth ?? 16) /
                         Double(model.analysis?.displayHeight ?? 9))
            let w = min(geo.size.width, geo.size.height * aspect)
            let h = w / aspect

            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.black.opacity(0.35))

                ZStack {
                    if mode == .sideBySide, model.resultPlayer != nil, model.originalPlayer != nil {
                        HStack(spacing: 8) {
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
                            .padding(20)
                    }

                    if model.resultPlayer != nil && mode == .wipe {
                        dividerHandle(w: w, h: h)
                        labels(w: w, h: h)
                    }
                }
                .frame(width: max(0, w), height: max(0, h))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard w > 0 else { return }
                divider = min(1, max(0, value.location.x / w))
            })
    }

    private func labels(w: CGFloat, h: CGFloat) -> some View {
        let edge = min(90, w * 0.2)
        return ZStack {
            badge("Original · \(Int((model.analysis?.fps ?? 0).rounded())) fps", x: edge)
            badge("Interpolated · \(Int(model.outputFPS.rounded())) fps", x: w - edge)
        }
    }

    private func badge(_ text: String, x: CGFloat) -> some View {
        Text(text)
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())
            .foregroundStyle(.primary)
            .position(x: x, y: 20)
    }

    private var transport: some View {
        ViewThatFits(in: .horizontal) {
            transportRow
            VStack(spacing: 8) {
                transportRow
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassCard(cornerRadius: 16)
    }

    private var transportRow: some View {
        HStack(spacing: 12) {
            Button {
                togglePlayback()
            } label: {
                Label(playing ? "Pause" : "Play",
                      systemImage: playing ? "pause.fill" : "play.fill")
            }

            Slider(value: $clock.time, in: 0...max(0.1, model.analysis?.duration ?? 0),
                   onEditingChanged: { editing in
                       scrubbing = editing
                       if !editing { seek(clock.time) }
                   })
                .frame(minWidth: 120, maxWidth: 340)
                .onChange(of: clock.time) { _, newValue in
                    if scrubbing { seek(newValue) }
                }

            if model.resultPlayer != nil {
                Picker("", selection: $mode) {
                    ForEach(CompareMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 170)

                if mode == .wipe {
                    HStack(spacing: 6) {
                        Text("Before").font(.caption).foregroundStyle(Color.muted)
                        Slider(value: $divider, in: 0...1).frame(width: 90)
                        Text("After").font(.caption).foregroundStyle(Color.muted)
                    }
                }
            }

            Spacer(minLength: 4)
            Text(formatTime(clock.time))
                .font(.caption)
                .foregroundStyle(Color.muted)
                .monospacedDigit()
        }
    }

    private func togglePlayback() {
        playing = !playing
        if playing { clock.play() } else { clock.pause() }
    }

    private func seek(_ seconds: Double) {
        let t = CMTime(seconds: seconds, preferredTimescale: 600)
        model.originalPlayer?.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
        model.resultPlayer?.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
    }
}
