//
//  PlayerNowPlayingDetails.swift
//  Astrid
//

import SwiftUI

/// The now-playing block at the far left of the player's bottom bar: the show
/// title on the first line and the episode title below it. For a film the first
/// line is the film's title and the second is its release year (plain text,
/// not a link).
///
/// The show title and episode title are links that navigate to the show's and
/// the episode's pages (the shell minimises the player first, so playback keeps
/// its position). The release year comes from `getWatchState` (`WatchDetail.year`)
/// through `PlaybackRequest` → `PlayerModel.year`; a film whose year the server
/// did not send shows just the title.
struct PlayerNowPlayingDetails: View {
    let model: PlayerModel
    /// Navigates to an item's page (the shell minimises the player first).
    var onOpenItem: (String) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            link(primaryTitle, id: primaryID, identifier: "player-now-playing-title")
                .font(AstridFont.primary(size: 16, weight: .semibold))
                .foregroundStyle(AstridTokens.textPrimary)
            if let episode = episodeTitle {
                link(episode, id: model.itemID, identifier: "player-now-playing-episode")
                    .font(AstridFont.primary(size: 13, weight: .regular))
                    .foregroundStyle(AstridTokens.textSecondary)
            } else if let year = model.year {
                Text(String(year))
                    .font(AstridFont.primary(size: 13, weight: .regular))
                    .foregroundStyle(AstridTokens.textSecondary)
                    .accessibilityIdentifier("player-now-playing-year")
            }
        }
        .lineLimit(1)
        .frame(maxWidth: 240, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player-now-playing")
    }

    // MARK: - Identity

    /// Whether the playing item is an episode (has an owning series).
    private var isEpisode: Bool {
        !(model.seriesTitle ?? "").isEmpty || model.seriesID != nil
    }

    /// Line one: the show title (episodes) or the film title (movies).
    private var primaryTitle: String {
        if isEpisode { return model.seriesTitle ?? model.title }
        return model.title
    }

    /// The id line one links to: the show (episodes) or the film (movies).
    private var primaryID: String {
        if isEpisode { return model.seriesID ?? model.itemID }
        return model.itemID
    }

    /// Line two for a series: the episode title. Nil for a film (the release
    /// year is shown on that line instead).
    private var episodeTitle: String? {
        isEpisode ? model.title : nil
    }

    // MARK: - Links

    private func link(_ text: String, id: String, identifier: String) -> some View {
        Button {
            guard !id.isEmpty else { return }
            onOpenItem(id)
        } label: {
            Text(text)
                .lineLimit(1)
                .contentShape(.rect)
        }
        .buttonStyle(PlayerTextLinkButtonStyle())
        .help(id.isEmpty ? "" : "Show \(text)")
        .accessibilityIdentifier(identifier)
    }
}
