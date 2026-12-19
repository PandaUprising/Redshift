import SwiftUI
import AVFoundation

/*
  Keeps the preview UI and the two players on the same clock. The original
  player is the master: its time drives the slider and label, and the result
  player is nudged back when it drifts by more than a frame.
*/
final class PreviewClock: ObservableObject {
    @Published var time: Double = 0
    @Published var loopEnabled = true
    var duration: Double = 0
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

        // Loop: when the clip reaches the end, go back to the start and keep playing.
        if loopEnabled, duration > 0, seconds >= duration - 0.05,
           let original, let result, original.rate != 0 || result.rate != 0 {
            let zero = CMTime.zero
            original.seek(to: zero, toleranceBefore: .zero, toleranceAfter: .zero)
            result.seek(to: zero, toleranceBefore: .zero, toleranceAfter: .zero)
            original.play()
            result.play()
            time = 0
            return
        }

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

struct CanvasView: View {
    @ObservedObject var model: Model
    @StateObject private var clock = PreviewClock()
    @State private var divider = 0.5
    @State private var mode: CompareMode = .wipe
    @State private var playing = false
    @State private var scrubbing = false
    @State private var handleHover = false

    var body: some View {
        ZStack(alignment: .top) {
            if model.input == nil {
                emptyState
                    .padding(18)
            } else {
                stage
                    .padding(18)
            }

            if let error = model.error {
                errorBanner(error)
                    .padding(.top, 26)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.error)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: model.report?.outputFrames)
        .onAppear { attachClock() }
        .onDisappear {
            clock.pause()
            clock.detach()
        }
        .onChange(of: model.originalPlayer) { _, _ in attachClock() }
        .onChange(of: model.resultPlayer) { _, _ in attachClock() }
        .onChange(of: model.analysis?.duration ?? 0) { _, newValue in clock.duration = newValue }
    }

    private func attachClock() {
        clock.duration = model.analysis?.duration ?? 0
        clock.attach(original: model.originalPlayer, result: model.resultPlayer)
    }

    // MARK: - Stage

    private var stage: some View {
        VStack(spacing: 12) {
            GeometryReader { geo in
                let aspect = max(0.1, Double(model.analysis?.displayWidth ?? 16) /
                             Double(model.analysis?.displayHeight ?? 9))
                let w = min(geo.size.width, geo.size.height * aspect)
                let h = w / aspect

                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.black.opacity(0.45))

                    videoLayer
                        .frame(width: max(0, w), height: max(0, h))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    if model.resultPlayer != nil && mode == .wipe && w > 0 {
                        wipeHandle(w: w, h: h)
                    }

                    badges
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .overlay(alignment: .topTrailing) {
                if model.report != nil {
                    ResultCard(model: model)
                        .frame(width: 248)
                        .padding(14)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }

            transport
        }
    }

    @ViewBuilder
    private var videoLayer: some View {
        if mode == .sideBySide, let orig = model.originalPlayer, let res = model.resultPlayer {
            HStack(spacing: 6) {
                PlayerView(player: orig)
                PlayerView(player: res)
            }
        } else if let orig = model.originalPlayer {
            WipeView(original: orig, interpolated: model.resultPlayer, divider: divider)
        } else {
            Color.black
        }
    }

    private var badges: some View {
        VStack {
            HStack {
                Chip("Original · \(Int((model.analysis?.fps ?? 0).rounded())) fps", icon: "play.rectangle")
                Spacer()
                if model.resultPlayer != nil && model.report == nil {
                    Chip("Interpolated · \(Int(model.outputFPS.rounded())) fps", icon: "sparkles")
                }
            }
            .padding(12)
            Spacer()
        }
    }

    private func wipeHandle(w: CGFloat, h: CGFloat) -> some View {
        let x = w * divider
        return ZStack {
            Rectangle()
                .fill(Color.white.opacity(handleHover ? 0.95 : 0.75))
                .frame(width: 2, height: h)
                .position(x: x, y: h / 2)
            Circle()
                .fill(.ultraThinMaterial)
                .frame(width: 30, height: 30)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.7), lineWidth: 1))
                .overlay(
                    Image(systemName: "arrow.left.and.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                )
                .scaleEffect(handleHover ? 1.12 : 1)
                .position(x: x, y: h / 2)
        }
        .frame(width: w, height: h)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            guard w > 0 else { return }
            divider = min(1, max(0, value.location.x / w))
        })
        .onHover { handleHover = $0 }
        .animation(.easeOut(duration: 0.15), value: handleHover)
    }

    // MARK: - Transport

    private var transport: some View {
        HStack(spacing: 10) {
            Button { step(-1) } label: { Image(systemName: "backward.frame.fill") }
                .buttonStyle(TransportButton())
                .help("Previous frame")

            Button { togglePlayback() } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
            }
            .buttonStyle(TransportButton())
            .keyboardShortcut(.space, modifiers: [])
            .help("Play or pause (Space)")

            Button { step(1) } label: { Image(systemName: "forward.frame.fill") }
                .buttonStyle(TransportButton())
                .help("Next frame")

            Slider(value: $clock.time, in: 0...max(0.1, model.analysis?.duration ?? 0),
                   onEditingChanged: { editing in
                       scrubbing = editing
                       if !editing { seek(clock.time) }
                   })
                .frame(minWidth: 100, maxWidth: 280)
                .onChange(of: clock.time) { _, newValue in
                    if scrubbing { seek(newValue) }
                }

            Text(formatTime(clock.time))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(Color.muted)
                .frame(minWidth: 40, alignment: .trailing)

            if model.resultPlayer != nil {
                Divider().frame(height: 18)

                Button {
                    mode = mode == .wipe ? .sideBySide : .wipe
                } label: {
                    Label(mode == .wipe ? "Wipe" : "Split", systemImage: mode.icon)
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("Switch comparison mode")

                if mode == .wipe {
                    HStack(spacing: 6) {
                        Text("Before").font(.caption2).foregroundStyle(Color.muted)
                        Slider(value: $divider, in: 0...1).frame(width: 80)
                        Text("After").font(.caption2).foregroundStyle(Color.muted)
                    }
                }
            }

            Toggle(isOn: $clock.loopEnabled) {
                Image(systemName: "repeat")
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .help("Loop playback")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "film.stack")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(Color.muted)
            Text("No video yet")
                .font(.title3.weight(.semibold))
            Text("Choose a clip in the sidebar, or drop one anywhere in this window.")
                .font(.callout)
                .foregroundStyle(Color.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
            Button("Choose a video…") { model.openPanel() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Error banner

    private func errorBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.warn)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button {
                model.error = nil
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Color.muted)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 460)
        .glassCard(cornerRadius: 14)
    }

    // MARK: - Actions

    private func togglePlayback() {
        playing = !playing
        if playing { clock.play() } else { clock.pause() }
    }

    private func seek(_ seconds: Double) {
        let t = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        model.originalPlayer?.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
        model.resultPlayer?.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func step(_ frames: Int) {
        if playing { togglePlayback() }
        let fps = max(1, model.analysis?.fps ?? 30)
        let maxTime = model.analysis?.duration ?? Double.greatestFiniteMagnitude
        let next = min(max(0, clock.time + Double(frames) / fps), maxTime)
        clock.time = next
        seek(next)
    }
}

struct TransportButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .frame(width: 30, height: 30)
            .contentShape(Circle())
            .background(Color.white.opacity(configuration.isPressed ? 0.18 : 0.08), in: Circle())
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

// MARK: - Result card

struct ResultCard: View {
    @ObservedObject var model: Model

    var body: some View {
        if let r = model.report {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.good)
                    Text("Finished").font(.headline)
                    Spacer()
                }
                Text(r.headline)
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)

                VStack(alignment: .leading, spacing: 4) {
                    factRow("Output", "\(Int(model.outputFPS.rounded())) fps")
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

                Divider().opacity(0.4)

                Text(model.resultURL?.lastPathComponent ?? "")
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
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(cornerRadius: 18)
        }
    }

    private func factRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.caption).foregroundStyle(Color.muted)
            Spacer()
            Text(value).font(.caption.weight(.medium)).monospacedDigit()
        }
    }
}
