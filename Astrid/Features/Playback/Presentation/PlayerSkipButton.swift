//
//  PlayerSkipButton.swift
//  Astrid
//

import SwiftUI

/// Skip Back and Skip Forward: a curved Phosphor arrow around the interval
/// Silo has configured for that direction, so the control says how far it
/// moves without relying on the tooltip.
struct PlayerSkipButton: View {
    enum Direction {
        case back
        case forward
    }

    let model: PlayerModel
    let direction: Direction
    var appearance: MiniPlayerIconStyle.Appearance?

    var body: some View {
        Button(action: skip) {
            ZStack {
                PhosphorIcon(name: isBack ? .arrowCounterClockwise : .arrowClockwise)
                Text(PlayerModel.skipSecondsText(isBack ? model.skipBackSeconds : model.skipForwardSeconds))
                    .font(AstridFont.fitted(size: 8, weight: .semibold))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
            }
            .accessibilityHidden(true)
            .frame(width: 28, height: 28)
            .frame(width: 48, height: 48)
            .contentShape(.rect)
        }
        .playerIconStyle(mini: appearance)
        .disabled(!(isBack ? model.canSkipBack : model.canSkipForward))
        .help("\(label) (\(isBack ? "←" : "→"))")
        .accessibilityLabel(label)
        .accessibilityIdentifier(isBack ? "player-skip-back-button" : "player-skip-forward-button")
    }

    private var isBack: Bool { direction == .back }
    private var label: String { isBack ? model.skipBackLabel : model.skipForwardLabel }

    private func skip() {
        if isBack { model.skipBack() } else { model.skipForward() }
    }
}
