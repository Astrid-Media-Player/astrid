//
//  WebSessionController+DownloadMetadata.swift
//  Astrid
//
//  Episode metadata for downloads is resolved from the loaded native title
//  model and handed to the download manager before the server row exists
//  locally. This keeps queued, paused and completed rows consistent without a
//  manifest and without presenting a season label as an episode title.
//

import Foundation

extension WebSessionController {
    /// Builds the create command's single facts plus a per-episode lookup for
    /// batch responses. The loaded title model is authoritative; the server
    /// create response carries only identifiers.
    static func downloadCreateFacts(
        subject: DownloadSubject, detail: TitleDetail, title: TitleDetailModel
    ) -> (facts: DownloadItemFacts, episodeFacts: [String: DownloadItemFacts]) {
        let seriesID = subject.target.seriesIDForCreate
        let seriesTitle = downloadSeriesTitle(detail: detail)
        let episodes = title.episodesBySeason.values.flatMap { $0 }
        var episodeFacts: [String: DownloadItemFacts] = [:]
        if subject.target.isBatch {
            for episode in episodes {
                let resolvedSeriesTitle = episode.seriesTitle.isEmpty
                    ? seriesTitle : episode.seriesTitle
                episodeFacts[episode.id] = downloadEpisodeFacts(
                    episode: episode, seriesTitle: resolvedSeriesTitle, seriesID: seriesID)
            }
        }
        let facts: DownloadItemFacts
        switch subject.target {
        case .movie:
            facts = DownloadItemFacts(
                title: detail.title, subtitle: nil, kind: "movie",
                seriesID: nil, seasonNumber: nil, episodeNumber: nil)
        case .episode(_, let episodeID):
            if let episode = episodes.first(where: { $0.id == episodeID }) {
                let resolvedSeriesTitle = episode.seriesTitle.isEmpty
                    ? seriesTitle : episode.seriesTitle
                facts = downloadEpisodeFacts(
                    episode: episode, seriesTitle: resolvedSeriesTitle, seriesID: seriesID)
            } else {
                let fallbackTitle = detail.isEpisode && !detail.title.isEmpty
                    ? detail.title : DownloadManager.fallbackEpisodeTitle()
                facts = DownloadItemFacts(
                    title: fallbackTitle,
                    subtitle: DownloadManager.episodeSubtitleLine(
                        seriesTitle: seriesTitle, seasonNumber: detail.seasonNumber,
                        episodeNumber: detail.episodeNumber),
                    kind: "episode", seriesID: seriesID,
                    seasonNumber: detail.seasonNumber, episodeNumber: detail.episodeNumber)
            }
        case .season(_, let seasonNumber):
            facts = DownloadItemFacts(
                title: detail.isSeries
                    ? detail.title
                    : (detail.seriesTitle.isEmpty ? detail.title : detail.seriesTitle),
                subtitle: title.seasons.first { $0.seasonNumber == seasonNumber }?.label
                    ?? EpisodeGroupNaming.label(number: seasonNumber),
                kind: "season", seriesID: seriesID,
                seasonNumber: seasonNumber, episodeNumber: nil)
        case .series:
            facts = DownloadItemFacts(
                title: detail.title, subtitle: nil, kind: "series",
                seriesID: seriesID, seasonNumber: nil, episodeNumber: nil)
        }
        return (facts, episodeFacts)
    }

    /// Resolves a single episode row's metadata for registry reconciliation
    /// (for example a monitor-created download whose title page is not open).
    func downloadEpisodeFacts(episodeID: String, seriesID: String) async -> DownloadItemFacts? {
        if let cached = loadedEpisodeFacts(episodeID: episodeID) { return cached }
        guard let scope = await homeModel?.scope(),
              let reader = homeModel?.client as? any TitleReading,
              let detail = try? await reader.item(
                  itemID: episodeID, scope, posterWidth: nil, backdropWidth: nil),
              detail.isEpisode else { return nil }
        return Self.downloadEpisodeFacts(detail: detail, fallbackSeriesID: seriesID)
    }

    private func loadedEpisodeFacts(episodeID: String) -> DownloadItemFacts? {
        for model in titleModels.values where model.loading == .loaded {
            guard let detail = model.detail else { continue }
            let targetSeriesID: String
            if detail.isSeries {
                targetSeriesID = detail.id
            } else if let seriesID = detail.seriesID, !seriesID.isEmpty {
                targetSeriesID = seriesID
            } else {
                continue
            }
            let episodes = model.episodesBySeason.values.flatMap { $0 }
            guard let episode = episodes.first(where: { $0.id == episodeID }) else { continue }
            let seriesTitle = episode.seriesTitle.isEmpty
                ? Self.downloadSeriesTitle(detail: detail) : episode.seriesTitle
            return Self.downloadEpisodeFacts(
                episode: episode, seriesTitle: seriesTitle, seriesID: targetSeriesID)
        }
        return nil
    }

    private static func downloadSeriesTitle(detail: TitleDetail) -> String {
        if !detail.seriesTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return detail.seriesTitle
        }
        return detail.isSeries ? detail.title : ""
    }

    private static func downloadEpisodeFacts(
        episode: EpisodeSummary, seriesTitle: String, seriesID: String
    ) -> DownloadItemFacts {
        let rawTitle = episode.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = rawTitle.isEmpty || DownloadManager.isSeasonLabel(rawTitle)
            ? DownloadManager.fallbackEpisodeTitle() : rawTitle
        return DownloadItemFacts(
            title: title,
            subtitle: DownloadManager.episodeSubtitleLine(
                seriesTitle: seriesTitle, seasonNumber: episode.seasonNumber,
                episodeNumber: episode.episodeNumber),
            kind: "episode", seriesID: seriesID,
            seasonNumber: episode.seasonNumber, episodeNumber: episode.episodeNumber)
    }

    private static func downloadEpisodeFacts(
        detail: TitleDetail, fallbackSeriesID: String
    ) -> DownloadItemFacts {
        let rawTitle = detail.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = rawTitle.isEmpty || DownloadManager.isSeasonLabel(rawTitle)
            ? DownloadManager.fallbackEpisodeTitle() : rawTitle
        let seriesID: String
        if let parent = detail.seriesID, !parent.isEmpty {
            seriesID = parent
        } else {
            seriesID = fallbackSeriesID
        }
        return DownloadItemFacts(
            title: title,
            subtitle: DownloadManager.episodeSubtitleLine(
                seriesTitle: detail.seriesTitle, seasonNumber: detail.seasonNumber,
                episodeNumber: detail.episodeNumber),
            kind: "episode", seriesID: seriesID,
            seasonNumber: detail.seasonNumber, episodeNumber: detail.episodeNumber)
    }
}
