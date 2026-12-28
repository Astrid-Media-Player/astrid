//
//  PlayerHeader.swift
//  Astrid
//

import SwiftUI

struct PlayerFullScreenButton: View {
    let isFullScreen: Bool
    let onToggleFullScreen: () -> Void

    var body: some View {
        Button(action: onToggleFullScreen) {
            PhosphorIcon(name: isFullScreen ? .arrowsIn : .arrowsOut)
                .frame(width: 26, height: 26)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(PlayerIconButtonStyle())
        .help(isFullScreen ? L10n.string("Exit Full Screen (F)") : L10n.string("Full Screen (F)"))
        .accessibilityLabel(isFullScreen ? L10n.string("Exit Full Screen") : L10n.string("Full Screen"))
        .accessibilityIdentifier("player-fullscreen-button")
    }
}

/// The player's header has a back chevron at top-left and full screen at top-right.
/// What is playing now lives in the bottom bar's now-playing block.
struct PlayerHeader: View {
    let model: PlayerModel
    let stage: PlaybackStage
    let isFullScreen: Bool
    let onToggleFullScreen: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Button {
                stage.minimise()
            } label: {
                PhosphorIcon(name: .caretLeft)
                    .frame(width: 26, height: 26)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(PlayerIconButtonStyle())
            .help(L10n.string("Browse while this keeps playing"))
            .accessibilityLabel(L10n.string("Back to browsing"))
            .accessibilityIdentifier("player-back")
            .onHover { model.controls.setPointerOverControls($0) }

            Spacer(minLength: 0)

            PlayerFullScreenButton(isFullScreen: isFullScreen, onToggleFullScreen: onToggleFullScreen)
                .onHover { model.controls.setPointerOverControls($0) }
        }
        .foregroundStyle(.white)
        .padding(20)
        .background {
            LinearGradient(colors: [AstridTokens.playerOverlay, .clear],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
        }
        .simultaneousGesture(TapGesture().onEnded { model.controls.reveal() })
    }
}
