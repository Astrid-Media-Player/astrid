//
//  PlayerLoadingBackdrop.swift
//  Astrid
//

import SwiftUI

/// The player's waiting surface: the title's backdrop from Silo, dimmed and
/// softened, with a spinner and the title over it.
///
/// It covers the player only until the media's first frame arrives. Showing
/// the film's or show's own artwork while the server plans and the player
/// buffers makes the wait say what is being loaded, where an empty black
/// surface would say nothing.
struct PlayerLoadingBackdrop: View {
    let url: URL?
    let server: ArtworkServerContext?
    let mediaID: String?
    let title: String
    /// What the player is doing, in the player's own words ("Getting ready to play…"),
    /// or nil while it is simply buffering: buffering has no text.
    let status: String?
    let progress: Double?

    init(
        url: URL?, server: ArtworkServerContext? = nil, mediaID: String? = nil,
        title: String, status: String?, progress: Double?
    ) {
        self.url = url
        self.server = server
        self.mediaID = mediaID
        self.title = title
        self.status = status
        self.progress = progress
    }

    var body: some View {
        ZStack {
            // Full-bleed artwork, scaled to fill and slightly softened so the
            // spinner and title read cleanly over any image.
            //
            // The image is drawn in an overlay over a flexible `Color.clear`
            // rather than as a ZStack child of its own: a `scaledToFill()`
            // image reports a size larger than the proposal for its aspect
            // ratio, and as a direct ZStack child it stretched the backdrop's
            // height while the player was buffering. The overlay never sizes
            // the parent — it only draws within the space the backdrop has.
            Color.clear
                .overlay {
                    ArtworkImageView(
                        request: ArtworkImageRequest(
                            url: url, kind: .backdrop, mediaID: mediaID, server: server),
                        content: { image in
                            image
                                .resizable()
                                .scaledToFill()
                                .blur(radius: 14)
                                .scaleEffect(1.08)
                        },
                        placeholder: {
                            // No image yet, or it failed: a calm dark ground,
                            // never a broken-image icon over a title that is
                            // about to play.
                            Color.black
                        }
                    )
                }
                .clipped()
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            // A dark scrim keeps the spinner and title legible over bright art
            // and anchors the surface to the player's black. Astrid's warm
            // player-overlay token, not a pure black.
            AstridTokens.playerOverlay
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            PlayerSpinner(status: status)
                .overlay(alignment: .bottom) {
                    if let progress, progress > 0 {
                        ProgressView(value: progress)
                            .progressViewStyle(.linear)
                            .tint(AstridTokens.accent)
                            .frame(width: 144)
                            .offset(y: 18)
                    }
                }
                .padding(.bottom, 48)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(status.map { "\(title). \($0)" } ?? title)
        .accessibilityIdentifier("player-loading-backdrop")
    }
}

/// The spinner shown while the player waits for a picture: a restrained
/// circular indicator with the current step under it. Used over the artwork
/// backdrop and, with no artwork, centred on the black surface.
struct PlayerSpinner: View {
    let status: String?

    var body: some View {
        VStack(spacing: 14) {
            PhosphorSpinner(size: 26)
                .foregroundStyle(.white)
            if let status {
                Text(status)
                    .font(AstridFont.primary(size: 15, weight: .medium))
                    .foregroundStyle(AstridTokens.textPrimary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .background {
            // While buffering there is no capsule to draw: just the spinner.
            if status != nil {
                RoundedRectangle(cornerRadius: AstridTokens.radiusMd).fill(AstridTokens.surfaceOverlay.opacity(0.85))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("player-spinner")
    }
}

@MainActor
extension PlayerModel.Stage {
    /// The word the spinner shows for this stage. Only waiting states have
    /// one; the rest return nil so the spinner is never shown while playing,
    /// paused, ended or failed.
    var spinnerLabel: String? {
        switch self {
        case .connecting, .preparing, .ready: L10n.string("Getting ready to play…")
        case .buffering, .rebuffering: nil
        case .seeking: L10n.string("Finding your place…")
        case .reconnecting: L10n.string("Reconnecting…")
        case .recovering: L10n.string("Trying again…")
        default: nil
        }
    }
}
