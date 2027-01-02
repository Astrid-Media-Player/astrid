//
//  PlayerVolumeControl.swift
//  Astrid
//

import SwiftUI

/// The speaker button that mutes, and the track for the player's own volume,
/// under the system volume — as the official macOS player lays it out.
///
/// The speaker is a two-state Phosphor glyph (`SpeakerHigh` / `SpeakerX`); the
/// volume track is the same custom capsule/thumb as the scrubber, smaller and
/// horizontal, and sets the level live as it is dragged (volume is continuous,
/// unlike a seek).
struct PlayerVolumeControl: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Bindable var model: PlayerModel
    let controls: PlayerControlsVisibility
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let muteLabel = L10n.string(model.audibleVolume == 0 ? "Unmute" : "Mute")
        HStack(spacing: 6) {
            Button {
                model.toggleMute()
                controls.reveal()
            } label: {
                PhosphorIcon(name: model.audibleVolume == 0 ? .speakerX : .speakerHigh)
                    .frame(width: 26, height: 26)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(PlayerIconButtonStyle())
            .help("\(muteLabel) (M)")
            .accessibilityLabel(muteLabel)
            .accessibilityIdentifier("player-mute-button")

            volumeTrack
        }
    }

    private var volumeTrack: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let level = min(max(model.audibleVolume, 0), 1)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(AstridTokens.playbackTrack)
                    .frame(height: 3)
                    .background {
                        Capsule().inset(by: -1)
                            .fill(AstridTokens.volumeTrackEdge(contrast))
                            .allowsHitTesting(false)
                    }
                Capsule()
                    .fill(AstridTokens.playbackProgress(contrast))
                    .frame(width: max(0, width * level), height: 3)
                Circle()
                    .fill(.white)
                    .frame(width: 10, height: 10)
                    .scaleEffect(isHovered && !reduceMotion ? 1.4 : 1)
                    .offset(x: thumbOffset(level: level, width: width))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(volumeGesture(width: width))
            .onHover { isHovered = $0 }
            .animation(.easeInOut(duration: 0.12), value: isHovered)
        }
        .frame(width: 84, height: 16)
        .pointingHand()
        .help(L10n.string("Volume (↑ ↓)"))
        .accessibilityElement()
        .accessibilityLabel(L10n.string("Volume"))
        .accessibilityValue(model.spokenVolume)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: model.stepVolume(by: 0.1)
            case .decrement: model.stepVolume(by: -0.1)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("player-volume-slider")
    }

    /// The thumb's leading-edge offset, clamped so it never leaves the track.
    private func thumbOffset(level: Double, width: CGFloat) -> CGFloat {
        let diameter: CGFloat = 10
        guard width > diameter else { return 0 }
        return min(max(width * level - diameter / 2, 0), width - diameter)
    }

    private func volumeGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard width > 0 else { return }
                let level = min(max(value.location.x / width, 0), 1)
                model.setVolume(level)
                controls.setScrubbing(true)
                controls.reveal()
            }
            .onEnded { _ in
                controls.setScrubbing(false)
            }
    }
}
