//
//  PlayerMarkerButton.swift
//  Astrid
//

import SwiftUI

/// Skip Intro, Skip Recap and Skip Credits, or the undo after a skip that
/// nobody pressed.
struct PlayerMarkerButton: View {
    let model: PlayerModel
    let offer: MarkerSkipper.Offer
    @State private var isHovered = false

    var body: some View {
        Button { model.takeMarkerOffer() } label: {
            Text(label)
                .font(AstridFont.text(.caption, weight: .semibold))
                .foregroundStyle(AstridTokens.textPrimary)
                .padding(.horizontal, 18)
                .frame(height: 40)
                .background(Capsule().fill(isHovered ? AstridTokens.surfaceActive : AstridTokens.playerOverlay.opacity(0.85)))
                .overlay { Capsule().strokeBorder(AstridTokens.border, lineWidth: 1) }
                .contentShape(Capsule())
        }
        .buttonStyle(PlayerTrackStyle())
        .onHover { isHovered = $0 }
        .pointingHand()
        .animation(.easeInOut(duration: 0.12), value: isHovered)
        // An open menu needs Return for its own rows.
        .keyboardShortcut(model.openMenu == nil ? .defaultAction : nil)
        .announces(label)
        .accessibilityIdentifier("player-skip-marker")
    }

    private var label: String {
        if offer.undoes {
            return offer.kind == .recap ? L10n.string("Watch recap") : L10n.string("Watch intro")
        }
        return switch offer.kind {
        case .intro: L10n.string("Skip intro")
        case .recap: L10n.string("Skip recap")
        case .credits, .preview: L10n.string("Skip credits")
        }
    }
}

extension PlayerModel {
    /// The skip button, while there is something to skip and room to show it.
    var markerOffer: MarkerSkipper.Offer? {
        guard let offer = skipper.offer, !showsPlayingNext, !isWaitingForPlayback, openMenu != .episodes,
              controls.isShown || offer.isProminent(at: positionSeconds) else { return nil }
        return offer
    }

    /// The settings menu's chapter list.
    var chapterRows: [AstridMenuRowModel] {
        chapters.map { chapter in
            AstridMenuRowModel(
                id: "chapter-\(chapter.id)",
                title: chapter.title.isEmpty
                    ? L10n.string("Chapter {number}", arguments: ["number": L10nFormat.count(chapter.id + 1)]) : chapter.title,
                detail: PlayerControls.clock(chapter.start),
                isSelected: chapter == currentChapter,
                isEnabled: true,
                action: { [weak self] in
                    self?.seek(toSourcePosition: chapter.start)
                    self?.closeMenu()
                }
            )
        }
    }
}
