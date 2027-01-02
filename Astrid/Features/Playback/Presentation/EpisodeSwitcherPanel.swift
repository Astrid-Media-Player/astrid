//
//  EpisodeSwitcherPanel.swift
//  Astrid
//

import SwiftUI

/// Places the episode panel in the space between the player's header and
/// controls, so it always sits just above the bar however tall that is.
struct EpisodeSwitcherLayer: View {
    let model: PlayerModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if model.openMenu == .episodes, let switcher = model.episodeSwitcher {
                EpisodeSwitcherPanel(model: model, switcher: switcher)
                    .frame(maxWidth: 440, maxHeight: 560)
                    .padding(.trailing, 16)
                    .padding(.bottom, 8)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 10)))
            }
        }
        .animation(.easeOut(duration: 0.16), value: model.openMenu == .episodes)
    }
}

/// The series' seasons and episodes, over the picture while it plays on.
private struct EpisodeSwitcherPanel: View {
    let model: PlayerModel
    let switcher: EpisodeSwitcherModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AstridTokens.radiusLg, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            header
            if switcher.isChoosingSeason {
                seasonList
            } else {
                episodes
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            if reduceTransparency {
                shape.fill(AstridTokens.surfaceOverlay)
            } else {
                shape.fill(.ultraThinMaterial).overlay(shape.fill(AstridTokens.playerOverlay))
            }
        }
        .clipShape(shape)
        .shadow(color: .black.opacity(0.4), radius: 20, y: 6)
        // A click between rows is not a click outside.
        .contentShape(shape)
        .onTapGesture {}
        .onChange(of: switcher.isServerUnavailable) { switcher.reload() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.string("Episodes"))
        .accessibilityIdentifier("player-episodes")
    }

    // MARK: - Seasons

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let title = model.seriesTitle, !title.isEmpty {
                Text(title)
                    .font(AstridFont.text(.headline, weight: .semibold))
                    .foregroundStyle(AstridTokens.textPrimary)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
            }
            if switcher.seasons.count > 1 {
                Button { switcher.toggleSeasonChoice() } label: {
                    HStack(spacing: 6) {
                        seasonTitle
                        PhosphorIcon(name: .caretDown)
                            .frame(width: 12, height: 12)
                            .rotationEffect(.degrees(switcher.isChoosingSeason ? 180 : 0))
                            .accessibilityHidden(true)
                    }
                    .padding(.vertical, 4)
                    .contentShape(.rect)
                }
                .buttonStyle(PlayerTextLinkButtonStyle())
                .help(switcher.selectedSeasonTitle)
                .accessibilityHint(L10n.string("Choose an episode group"))
                .accessibilityIdentifier("player-episodes-season")
            } else {
                seasonTitle.padding(.vertical, 4)
            }
        }
        .foregroundStyle(AstridTokens.textSecondary)
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    private var seasonTitle: some View {
        Text(switcher.selectedSeasonTitle)
            .font(AstridFont.text(.caption, weight: .medium))
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var seasonList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(switcher.seasons) { season in
                        AstridMenuDialogRow(row: AstridMenuRowModel(
                            id: String(season.number), title: season.title, detail: nil,
                            isSelected: season.number == switcher.selectedSeason, isEnabled: true,
                            titleLineLimit: 2,
                            action: { switcher.select(season: season.number) }))
                            .help(season.title)
                            .background(
                                season.number == switcher.highlightedSeason ? AstridTokens.hoverWash : .clear,
                                in: RoundedRectangle(cornerRadius: AstridTokens.radiusSm, style: .continuous))
                            .id(season.number)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .onAppear { proxy.scrollTo(switcher.selectedSeason, anchor: .center) }
            .onChange(of: switcher.highlightedSeason) { _, season in
                if let season { proxy.scrollTo(season) }
            }
        }
    }

    // MARK: - Episodes

    @ViewBuilder
    private var episodes: some View {
        switch switcher.phase {
        case .loading:
            LoadingSpinner(label: L10n.string("Loading episodes"))
                .foregroundStyle(AstridTokens.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded where switcher.episodes.isEmpty:
            message(L10n.string("No episodes yet."))
        case .loaded:
            // A new season starts its own scroll position.
            episodeList.id(switcher.selectedSeason)
        case .offline:
            message(L10n.string("Your server can't be reached, and none of these episodes are downloaded."))
        case .failed:
            message(L10n.string("The episodes could not be loaded."), retries: true)
        }
    }

    private var episodeList: some View {
        let current = switcher.currentRowID
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(switcher.episodes) { episode in
                        EpisodeSwitcherRow(
                            model: model, episode: episode,
                            availability: switcher.availability(of: episode),
                            isCurrent: episode.id == current,
                            isHighlighted: episode.id == switcher.highlightedEpisodeID,
                            isStarting: model.isChangingEpisode && episode.id == switcher.requestedEpisodeID)
                            .id(episode.id)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .onAppear {
                if let current { proxy.scrollTo(current, anchor: .center) }
            }
            .onChange(of: switcher.highlightedEpisodeID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    private func message(_ text: String, retries: Bool = false) -> some View {
        VStack(spacing: 14) {
            Text(text)
                .font(AstridFont.text(.caption))
                .foregroundStyle(AstridTokens.textSecondary)
                .multilineTextAlignment(.center)
            if retries {
                AstridDialogButton(label: L10n.string("Try Again")) { switcher.reload() }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One episode. The row has a fixed height so a long season scrolls straight
/// to the episode that is playing.
private struct EpisodeSwitcherRow: View {
    let model: PlayerModel
    let episode: EpisodeSummary
    let availability: EpisodeSwitcherModel.Availability
    let isCurrent: Bool
    let isHighlighted: Bool
    let isStarting: Bool
    @State private var isHovered = false

    private static let stillSize = CGSize(width: 128, height: 72)

    private var isEnabled: Bool { isCurrent || availability == .available }

    /// What is playing is no spoiler.
    private var isUnwatched: Bool {
        !isCurrent && EpisodeSpoilerSettings.isUnwatched(
            played: episode.progress?.played, isInProgress: episode.progress?.isInProgress,
            positionSeconds: episode.progress?.positionSeconds)
    }

    var body: some View {
        Button { model.playEpisode(episode.id) } label: {
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 5) {
                    still
                    progress
                }
                .frame(width: Self.stillSize.width)
                details
            }
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 96, alignment: .topLeading)
            .opacity(isEnabled ? 1 : 0.5)
            .background(background, in: RoundedRectangle(cornerRadius: AstridTokens.radiusMd, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { isHovered = $0 }
        .pointingHand(isEnabled)
        .animation(.easeInOut(duration: 0.12), value: isHovered)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .accessibilityIdentifier("player-episode-\(episode.seasonNumber)-\(episode.episodeNumber)")
    }

    private var background: Color {
        if isCurrent { return AstridTokens.accentSoft }
        return isEnabled && (isHovered || isHighlighted) ? AstridTokens.hoverWash : .clear
    }

    // MARK: - Picture

    private var still: some View {
        let isHidden = model.episodeSpoilers.hidesImage(
            unwatched: isUnwatched, isEpisodeStill: episode.stillIsEpisodeStill)
        return ZStack {
            AstridTokens.surfaceRaised
            if let url = episode.stillURL {
                ArtworkImageView(
                    request: ArtworkImageRequest(
                        url: url, kind: .still, mediaID: episode.id, server: model.artworkServer),
                    content: { image in
                        image.resizable().scaledToFill().blur(radius: isHidden ? 14 : 0)
                    },
                    placeholder: { Color.clear })
            }
            if isStarting {
                AstridTokens.playerOverlay
                LoadingSpinner(size: .page).foregroundStyle(AstridTokens.textPrimary)
            }
        }
        .frame(width: Self.stillSize.width, height: Self.stillSize.height)
        .clipShape(RoundedRectangle(cornerRadius: AstridTokens.radiusSm, style: .continuous))
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var progress: some View {
        if isCurrent {
            EpisodePlayheadBar(model: model)
        } else if let fraction = episode.isPlayed ? 1 : episode.progress?.fraction {
            EpisodeProgressBar(fraction: fraction)
        }
    }

    // MARK: - Text

    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(AstridFont.text(.callout, weight: .semibold))
                .foregroundStyle(AstridTokens.textPrimary)
                .lineLimit(1)
            HStack(spacing: 8) {
                if episode.runtimeMinutes > 0 { Text(episode.runtimeLabel) }
                if let status { Text(status).foregroundStyle(isCurrent ? AstridTokens.textPrimary : AstridTokens.textSecondary) }
            }
            .font(AstridFont.text(.caption2))
            .foregroundStyle(AstridTokens.textSecondary)
            .lineLimit(1)
            if !episode.overview.isEmpty, !model.episodeSpoilers.hidesOverview(unwatched: isUnwatched) {
                Text(episode.overview)
                    .font(AstridFont.text(.caption2))
                    .foregroundStyle(AstridTokens.textTertiary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var title: String {
        let label = EpisodeGroupNaming.episodeLabel(number: episode.episodeNumber, end: episode.episodeNumberEnd)
            ?? L10n.string("Episode")
        return episode.title.isEmpty ? label : "\(label). \(episode.title)"
    }

    private var status: String? {
        if isCurrent { return L10n.string("Now playing") }
        return switch availability {
        case .unavailable: L10n.string("Unavailable")
        case .notDownloaded: L10n.string("Not downloaded")
        case .available: episode.isPlayed ? L10n.string("Watched") : nil
        }
    }
}

/// Follows the playhead on its own, so the rest of the list is not redrawn.
private struct EpisodePlayheadBar: View {
    let model: PlayerModel

    var body: some View {
        if let duration = model.scrubbableDuration, duration > 0 {
            EpisodeProgressBar(fraction: min(max(model.positionSeconds / duration, 0), 1))
        }
    }
}

private struct EpisodeProgressBar: View {
    @Environment(\.colorSchemeContrast) private var contrast
    let fraction: Double

    var body: some View {
        Capsule()
            .fill(AstridTokens.playbackTrack)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(AstridTokens.playbackProgress(contrast))
                    .scaleEffect(x: fraction, anchor: .leading)
            }
            .clipShape(Capsule())
            .frame(height: 3)
            .accessibilityElement()
            .accessibilityLabel(L10n.string("Watched"))
            .accessibilityValue(fraction.formatted(.percent.precision(.fractionLength(0)).locale(L10nFormat.locale)))
    }
}

extension PlayerModel {
    /// The panel's keys. False leaves the key to the player.
    func handleEpisodeKey(_ key: KeyEquivalent) -> Bool {
        guard let switcher = episodeSwitcher else { return false }
        switch key {
        case .upArrow: switcher.moveHighlight(by: -1)
        case .downArrow: switcher.moveHighlight(by: 1)
        case .pageUp: switcher.moveHighlight(by: -5)
        case .pageDown: switcher.moveHighlight(by: 5)
        case .leftArrow: switcher.stepSeason(by: -1)
        case .rightArrow: switcher.stepSeason(by: 1)
        case .return: chooseHighlighted(in: switcher)
        case .escape: stepBackFromEpisodes()
        default: return false
        }
        return true
    }

    private func chooseHighlighted(in switcher: EpisodeSwitcherModel) {
        if switcher.isChoosingSeason {
            switcher.select(season: switcher.highlightedSeason ?? switcher.selectedSeason)
        } else if let id = switcher.highlightedEpisodeID {
            playEpisode(id)
        }
    }
}
