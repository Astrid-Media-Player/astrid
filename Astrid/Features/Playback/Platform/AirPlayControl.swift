import AetherEngine
import AVKit
import SwiftUI

/// Route the player that owns the current stream. Software playback has no
/// AVPlayer, so it must never offer a picker bound to an earlier stream.
struct AirPlayControl: View {
    let stage: PlaybackStage
    let controls: PlayerControlsVisibility

    static func eligiblePlayer(_ player: AVPlayer?) -> AVPlayer? {
        guard let player, player.allowsExternalPlayback else { return nil }
        return player
    }

    var body: some View {
        switch stage.playerSurface {
        case .avPlayer:
            if let player = Self.eligiblePlayer(stage.playerLayer.player) {
                AirPlayPicker(player: player, controls: controls)
                    .frame(width: 36, height: 36)
            }
        case .aether:
            if let engine = stage.aetherEngine {
                AetherAirPlayControl(engine: engine, controls: controls)
            }
        }
    }
}

private struct AetherAirPlayControl: View {
    @ObservedObject var engine: AetherEngine
    let controls: PlayerControlsVisibility

    var body: some View {
        if let player = AirPlayControl.eligiblePlayer(engine.currentAVPlayer) {
            AirPlayPicker(player: player, controls: controls)
                .frame(width: 36, height: 36)
        }
    }
}

private struct AirPlayPicker: NSViewRepresentable {
    let player: AVPlayer
    let controls: PlayerControlsVisibility

    func makeCoordinator() -> Coordinator { Coordinator(controls: controls) }

    func makeNSView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.delegate = context.coordinator
        picker.isRoutePickerButtonBordered = false
        picker.setRoutePickerButtonColor(.white, for: .normal)
        picker.setRoutePickerButtonColor(NSColor(AstridTokens.accent), for: .active)
        picker.toolTip = L10n.string("AirPlay")
        picker.setAccessibilityLabel(L10n.string("AirPlay"))
        return picker
    }

    func updateNSView(_ picker: AVRoutePickerView, context: Context) {
        if picker.player !== player { picker.player = player }
    }

    static func dismantleNSView(_ picker: AVRoutePickerView, coordinator: Coordinator) {
        picker.delegate = nil
        picker.player = nil
        coordinator.dismiss()
    }

    final class Coordinator: NSObject, AVRoutePickerViewDelegate {
        private let controls: PlayerControlsVisibility
        private var presenting = false

        init(controls: PlayerControlsVisibility) {
            self.controls = controls
        }

        func routePickerViewWillBeginPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            presenting = true
            controls.setMenuOpen(true)
        }

        func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            dismiss()
        }

        func dismiss() {
            guard presenting else { return }
            presenting = false
            controls.setMenuOpen(false)
            controls.reveal()
        }
    }
}
