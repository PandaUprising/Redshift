import AVKit
import SwiftUI

/*
  A plain AVPlayerView with the standard macOS controls. Used where the user
  should just watch a file.
*/
struct PlayerView: NSViewRepresentable {
    let player: AVPlayer?

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.videoGravity = .resizeAspect
        view.player = player
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player { nsView.player = player }
    }
}

/*
  Before/after wipe. Two players occupy the same rectangle, each clipped by an
  opaque mask, so dragging the handle reveals one or the other.
*/
struct WipeView: NSViewRepresentable {
    let original: AVPlayer
    let interpolated: AVPlayer?
    let divider: Double

    func makeNSView(context: Context) -> WipeNSView {
        WipeNSView(original: original, interpolated: interpolated)
    }

    func updateNSView(_ nsView: WipeNSView, context: Context) {
        nsView.setOriginal(original)
        nsView.setInterpolated(interpolated)
        nsView.setDivider(divider)
    }
}

final class WipeNSView: NSView {
    private let leftView = AVPlayerView()
    private let rightView = AVPlayerView()
    private let leftMask = CALayer()
    private let rightMask = CALayer()
    private var divider = 0.5

    init(original: AVPlayer, interpolated: AVPlayer?) {
        super.init(frame: .zero)
        layer = CALayer()
        layer!.backgroundColor = NSColor.black.cgColor

        for (view, mask) in [(leftView, leftMask), (rightView, rightMask)] {
            // A CALayer mask uses its own alpha: an empty mask is transparent and
            // would hide the layer it masks entirely.
            mask.backgroundColor = NSColor.white.cgColor
            view.layer?.mask = mask
            view.controlsStyle = .none
            view.videoGravity = .resizeAspect
            addSubview(view)
        }
        setOriginal(original)
        setInterpolated(interpolated)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        leftView.frame = bounds
        rightView.frame = bounds
        reclip()
    }

    func setOriginal(_ player: AVPlayer) {
        if leftView.player !== player { leftView.player = player }
    }

    func setInterpolated(_ player: AVPlayer?) {
        if rightView.player !== player { rightView.player = player }
        rightView.isHidden = player == nil
        reclip()
    }

    func setDivider(_ value: Double) {
        divider = min(1, max(0, value))
        reclip()
    }

    private func reclip() {
        // Nothing to wipe against yet, so the original fills the whole stage.
        if rightView.isHidden {
            leftMask.frame = bounds
            rightMask.frame = .zero
        } else {
            let x = (bounds.width * divider).rounded()
            leftMask.frame = NSRect(x: 0, y: 0, width: x, height: bounds.height)
            rightMask.frame = NSRect(x: x, y: 0, width: bounds.width - x, height: bounds.height)
        }
        leftView.layer?.mask = leftMask
        rightView.layer?.mask = rightMask
    }
}
