//
//  PlayerLoadingBackdrop.swift
//  Astrid
//

import SwiftUI

/// One wait spans all the engine stages for an item. Changing stages must
/// neither restart the delay nor replace a spinner that's already visible.
enum PlayerLoadingPhase: Equatable {
    case startup
    case waiting

    var delay: Duration {
        switch self {
        case .startup: .milliseconds(250)
        case .waiting: .milliseconds(500)
        }
    }
}

extension PlayerModel {
    var loadingPhase: PlayerLoadingPhase? {
        guard wantsToPlay, channel?.message == nil, !isServerUnavailable else { return nil }
        if case .failed = stage { return nil }
        if isWaitingForPlayback { return .startup }
        guard openMenu == nil, !showsPlayingNext else { return nil }
        if isChangingEpisode || isStartingNext { return .waiting }
        return stage.showsActivity || stage == .seeking ? .waiting : nil
    }
}

/// Only the startup surface owns artwork. Once the card appears, keep the
/// warm fallback if the artwork missed its window, even on a slow connection.
struct PlayerLoadingBackdrop: View {
    let model: PlayerModel
    @State private var artworkReady = false
    @State private var settled = false

    var body: some View {
        AstridTokens.background
            .overlay {
                if let url = model.backdropURL, !settled || artworkReady {
                    ArtworkImageView(
                        request: ArtworkImageRequest(
                            url: url, kind: .backdrop, mediaID: model.itemID, server: model.artworkServer),
                        content: { image in
                            image.resizable().scaledToFill()
                                .blur(radius: 10)
                                .scaleEffect(1.08)
                                .overlay {
                                    LinearGradient(colors: [AstridTokens.playerOverlay.opacity(0.65),
                                                            AstridTokens.playerOverlay],
                                                   startPoint: .top, endPoint: .bottom)
                                }
                                .onAppear { artworkReady = true }
                        },
                        placeholder: { Color.clear }
                    )
                }
            }
            .clipped()
            .accessibilityHidden(true)
            .task {
                do { try await Task.sleep(for: PlayerLoadingPhase.startup.delay) } catch { return }
                settled = true
            }
            .overlay {
                if settled, model.loadingPhase == .startup {
                    PlayerStatusCard(title: model.title, context: model.subtitle)
                        .padding(.bottom, 48)
                }
            }
            .contentShape(.rect)
    }
}

private struct PlayerStatusCard: View {
    let title: String
    let context: String?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(spacing: 10) {
            LoadingSpinner(size: .page, delay: .zero)
                .foregroundStyle(AstridTokens.textPrimary)
            VStack(spacing: 2) {
                if let context, !context.isEmpty {
                    Text(context)
                        .font(AstridFont.text(.caption2))
                        .foregroundStyle(AstridTokens.textSecondary)
                        .lineLimit(1)
                }
                Text(title)
                    .font(AstridFont.text(.headline, weight: .semibold))
                    .foregroundStyle(AstridTokens.textPrimary)
                    .lineLimit(2)
            }
            .multilineTextAlignment(.center)
            .frame(minWidth: 136, maxWidth: 320)
            .fixedSize(horizontal: true, vertical: true)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
        .background {
            let shape = RoundedRectangle(cornerRadius: AstridTokens.radiusLg, style: .continuous)
            shape.fill(AstridTokens.surfaceOverlay.opacity(reduceTransparency ? 1 : 0.92))
                .overlay(shape.strokeBorder(AstridTokens.border, lineWidth: 1))
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("player-status-card")
        .announces(L10n.string("Getting ready to play…"))
    }
}

struct PlayerBufferingIndicator: View {
    var body: some View {
        LoadingSpinner(size: .page, delay: PlayerLoadingPhase.waiting.delay, label: L10n.string("Waiting for video"))
            .foregroundStyle(AstridTokens.textPrimary)
            .shadow(color: .black.opacity(0.65), radius: 4)
            .accessibilityIdentifier("player-buffering-indicator")
            .allowsHitTesting(false)
    }
}
