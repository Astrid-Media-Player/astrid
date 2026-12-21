//
//  PlayerLayerHost.swift
//  Astrid
//

import AppKit
import AVFoundation
import SwiftUI

/// Hosts the app's single player layer inside SwiftUI.
///
/// The layer is owned by `PlaybackStage`, so the same picture follows the
/// player between the full view and the mini bar instead of being recreated.
struct PlayerLayerHost: NSViewRepresentable {
    let layer: AVPlayerLayer

    func makeNSView(context: Context) -> PlayerLayerHostView {
        PlayerLayerHostView(layer: layer)
    }

    func updateNSView(_ view: PlayerLayerHostView, context: Context) {
        view.attach(layer)
    }
}

/// A view whose own layer is the player's, so the system resizes the video with
/// the view and Picture in Picture has a layer to work with.
final class PlayerLayerHostView: NSView {
    private var hostedLayer: AVPlayerLayer?

    init(layer: AVPlayerLayer) {
        super.init(frame: .zero)
        wantsLayer = true
        self.layer?.backgroundColor = NSColor.black.cgColor
        attach(layer)
    }

    required init?(coder: NSCoder) {
        fatalError("PlayerLayerHostView is created in code")
    }

    /// Puts the layer under this view's own layer.
    ///
    /// One layer serves the whole app, and both the full player and the mini
    /// bar can hold a host at once. Whichever is on screen claims it: the other
    /// detaches when it goes away, so the picture is never left attached to a
    /// view the person cannot see — which is how it appeared only in the
    /// minimised view.
    func attach(_ layer: AVPlayerLayer) {
        guard hostedLayer !== layer else {
            layer.frame = bounds
            return
        }
        hostedLayer?.removeFromSuperlayer()
        hostedLayer = layer
        layer.frame = bounds
        self.layer?.addSublayer(layer)
        // A layer that is added while the player is paused keeps its last
        // frame only if it is redrawn; without this the picture came back
        // black until playback produced a new one.
        layer.setNeedsDisplay()
    }

    /// Releases the layer so another host may take it.
    ///
    /// Only if this host still owns it. Moving between the full player and the
    /// mini bar can create the arriving host before the leaving one is torn
    /// down, so an unconditional removal here would strip a layer the arriving
    /// host had just attached — leaving the picture attached to nothing, which
    /// shows as a black window and video only in Picture in Picture.
    func detach() {
        guard let hostedLayer, hostedLayer.superlayer === self.layer else {
            self.hostedLayer = nil
            return
        }
        hostedLayer.removeFromSuperlayer()
        self.hostedLayer = nil
    }

    override func layout() {
        super.layout()
        hostedLayer?.frame = bounds
    }

    /// A host that leaves the window gives the layer up, so the shape arriving
    /// in its place can take it. Without this the picture stayed attached to
    /// the view that had gone, which is why it appeared only in the minimised
    /// player.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window == nil else { return }
        detach()
    }
}
