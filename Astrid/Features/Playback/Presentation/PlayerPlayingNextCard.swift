//
//  PlayerPlayingNextCard.swift
//  Astrid
//

import SwiftUI

extension PlayerModel {
    var playingNextHeading: String {
        asksStillWatching ? L10n.string("Still watching?") : L10n.string("Playing Next")
    }

    func countdownLabel(_ seconds: Int) -> String {
        L10n.string("Next episode starts in {seconds} seconds", arguments: ["seconds": L10nFormat.count(seconds)])
    }

    /// Announce the duration once. The current value remains available on the badge.
    func playingNextAnnouncement(_ item: PlayingNextItem) -> String {
        let title = "\(playingNextHeading) \(item.title)"
        guard !asksStillWatching, playingNextCountdownSeconds > 0 else { return title }
        return "\(title). \(countdownLabel(countdownLength))"
    }
}

/// Episode details beside the finishing video.
struct PlayerPlayingNextCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: PlayerModel
    /// The next item to draw.
    let item: PlayingNextItem

    var body: some View {
        let hidesStill = item.hidesImage(model.episodeSpoilers)
        let hidesOverview = item.hidesOverview(model.episodeSpoilers)
        VStack(alignment: .leading, spacing: 12) {
            header
            if item.stillURL != nil {
                thumbnail(hidden: hidesStill)
            }
            metadataLine
            if !item.title.isEmpty {
                Text(item.title)
                    .font(AstridFont.text(.title, weight: .semibold))
                    .foregroundStyle(AstridTokens.textPrimary)
                    .lineLimit(2)
            }
            if !item.overview.isEmpty && !hidesOverview {
                Text(item.overview)
                    .font(AstridFont.text(.caption))
                    .foregroundStyle(AstridTokens.textSecondary)
                    .lineLimit(3)
            }
            PlayingNextActions(model: model, isMini: false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player-playing-next")
        .announces(model.playingNextAnnouncement(item))
    }

    // MARK: - Header (kicker + countdown)

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(model.playingNextHeading)
                .font(AstridFont.text(.badge, weight: .semibold))
                .foregroundStyle(AstridTokens.textSecondary)
            Spacer(minLength: 0)
            if !model.asksStillWatching, model.playingNextCountdownSeconds > 0 {
                countdownBadge
            }
        }
        .frame(height: 36)
        .accessibilityElement(children: .contain)
    }

    /// Remaining time before automatic playback begins.
    private var countdownBadge: some View {
        Text("\(model.playingNextCountdownSeconds)s")
            .font(AstridFont.text(.badge, weight: .medium).monospacedDigit())
            .foregroundStyle(AstridTokens.textSecondary)
            .frame(width: 36, height: 36)
            .overlay {
                Circle().trim(from: 0, to: Double(model.playingNextCountdownSeconds) / Double(max(1, model.countdownLength)))
                    .stroke(AstridTokens.accent, lineWidth: 2)
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .linear(duration: 1), value: model.playingNextCountdownSeconds)
            }
            .background(Circle().fill(AstridTokens.whiteSoft))
            .accessibilityLabel(model.countdownLabel(model.playingNextCountdownSeconds))
            .accessibilityIdentifier("player-playing-next-countdown")
    }

    // MARK: - Thumbnail

    private func thumbnail(hidden: Bool) -> some View {
        Color.clear
            .frame(maxWidth: .infinity, minHeight: 88, maxHeight: 210)
            .layoutPriority(-1)
            .overlay {
                if let url = item.stillURL {
                    ArtworkImageView(
                        request: ArtworkImageRequest(
                            url: url, kind: .still, mediaID: item.id, server: model.artworkServer),
                        content: { image in
                            image.resizable().scaledToFill()
                                .blur(radius: hidden ? 18 : 0)
                                .scaleEffect(hidden ? 1.12 : 1)
                        },
                        placeholder: { placeholder }
                    )
                } else {
                    placeholder
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous)
                    .strokeBorder(AstridTokens.border, lineWidth: 1)
            }
            .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack {
            AstridTokens.surfaceRaised
            PhosphorIcon(name: .playFill)
                .frame(width: 20, height: 20)
                .foregroundStyle(AstridTokens.textSecondary)
        }
    }

    // MARK: - Metadata

    private var metadataLine: some View {
        HStack(spacing: 6) {
            if let show = item.seriesTitle ?? model.playingNextSeriesTitle, !show.isEmpty {
                Text(show)
            }
            if item.isEpisode, item.seasonNumber > 0 || item.episodeNumber > 0,
               let label = EpisodeGroupNaming.episodeLabel(
                   group: nextEpisodeGroupLabel, number: item.episodeNumber, end: item.episodeNumberEnd) {
                Text(label)
                    .help(label)
            }
            if let runtime = runtimeLabel {
                Text(runtime)
            }
        }
        .font(AstridFont.text(.caption2))
        .foregroundStyle(AstridTokens.textSecondary)
        .lineLimit(1)
    }

    private var nextEpisodeGroupLabel: String? {
        let sameSeries = item.seriesID == nil || item.seriesID == model.seriesID
        if sameSeries, let switcher = model.episodeSwitcher { return switcher.groupLabel(for: item.seasonNumber) }
        return EpisodeGroupNaming.label(number: item.seasonNumber)
    }

    private var runtimeLabel: String? {
        guard let seconds = item.runtimeSeconds, seconds > 0 else { return nil }
        let minutes = Int(saturating: (seconds / 60).rounded())
        return L10n.string("{count} min", arguments: ["count": L10nFormat.count(minutes)])
    }
}

struct PlayingNextActions: View {
    let model: PlayerModel
    let isMini: Bool

    var body: some View {
        HStack(spacing: 8) {
            playNowButton
            dismissButton
            Spacer(minLength: 0)
        }
    }

    private var playNowButton: some View {
        Button(
            action: { model.playNext() },
            label: {
                HStack(spacing: 6) {
                    PhosphorIcon(name: .playFill)
                        .frame(width: 14, height: 14)
                        .accessibilityHidden(true)
                    Text(playNowLabel)
                        .font(AstridFont.text(.caption2, weight: .medium))
                }
                .foregroundStyle(AstridTokens.accentContrast)
                .frame(height: 38)
                .padding(.horizontal, 14)
                .contentShape(Rectangle())
            })
        .buttonStyle(PlayerPromptButtonStyle(hoverFill: AstridTokens.accentHover,
                                            baseFill: AstridTokens.accent))
        .help(L10n.string("Play now"))
        // An open menu needs Return for its own rows.
        .keyboardShortcut(!isMini && model.openMenu == nil ? .defaultAction : nil)
        .accessibilityIdentifier("player-playing-next-play")
    }

    private var playNowLabel: String {
        L10n.string("Play Now")
    }

    private var dismissButton: some View {
        Button(
            action: { model.dismissPlayingNext() },
            label: {
                Text(L10n.string("Dismiss"))
                    .font(AstridFont.text(.caption2, weight: .medium))
                    .foregroundStyle(AstridTokens.textSecondary)
                    .frame(height: 38)
                    .padding(.horizontal, 12)
                    .contentShape(Rectangle())
            })
        .buttonStyle(PlayerPromptButtonStyle(hoverFill: AstridTokens.surfaceActive,
                                            baseFill: AstridTokens.surfaceRaised))
        .accessibilityHint(L10n.string("Keep watching this item"))
        .accessibilityIdentifier("player-playing-next-dismiss")
    }
}

/// The card's button press/hover behaviour: matches `AstridDialogButton` —
/// the fill brightens on hover and the label dips slightly while pressed.
struct PlayerPromptButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let hoverFill: Color
    let baseFill: Color
    var padded = false
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, padded ? 12 : 0)
            .frame(minHeight: padded ? 30 : nil)
            .background(
                RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous)
                    .fill(isHovered ? hoverFill : baseFill))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .onHover { isHovered = $0 }
            .pointingHand()
            .animation(.easeInOut(duration: 0.1), value: isHovered)
            .animation(.easeInOut(duration: 0.08), value: configuration.isPressed)
    }
}

struct PlayingNextBackdrop: View {
    let model: PlayerModel

    var body: some View {
        GeometryReader { proxy in
            ArtworkImageView(
                request: ArtworkImageRequest(
                    url: model.playingNext?.stillURL ?? model.backdropURL,
                    kind: model.playingNext?.stillURL == nil ? .backdrop : .still,
                    mediaID: model.playingNext?.id ?? model.itemID,
                    server: model.artworkServer),
                content: { image in
                    image.resizable().scaledToFill()
                },
                placeholder: { AstridTokens.surfaceRaised }
            )
            .frame(width: proxy.size.width, height: proxy.size.height)
            .blur(radius: 48)
            .overlay(.black.opacity(0.76))
            .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Keep the engine at the window's full resolution throughout the transition.
struct PlayingNextPictureLayout {
    let surfaceSize: CGSize
    let scale: CGFloat
    let center: CGPoint

    init(size: CGSize, compact: Bool) {
        surfaceSize = size
        scale = compact ? 0.43 : 1
        center = CGPoint(x: size.width * (compact ? 0.27 : 0.5), y: size.height / 2)
    }
}
