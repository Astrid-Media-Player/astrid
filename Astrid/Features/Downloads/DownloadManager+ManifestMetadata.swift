//
//  DownloadManager+ManifestMetadata.swift
//  Astrid
//
//  Descriptive manifest metadata application, kept apart so the transfer file
//  stays focused and episode titles never fall back to a season label.
//

import Foundation

@MainActor
extension DownloadManager {
    /// Applies only the descriptive fields from a manifest. Uses the manifest's
    /// episode identity when it has one, while never replacing an episode title
    /// with a season label or its parent show name.
    @discardableResult
    func applyManifestMetadata(_ manifest: DownloadManifest, to record: OfflineDownloadRecord) -> Bool {
        let manifestIsEpisode = manifest.type == "episode" || manifest.episodeID != nil
        let isEpisode = manifestIsEpisode || record.kind == "episode" || record.episodeID != nil
        var changed = isEpisode
            ? applyEpisodeManifestMetadata(manifest, to: record)
            : applyNonEpisodeManifestMetadata(manifest, to: record)
        if !manifest.type.isEmpty, record.kind != manifest.type {
            record.kind = manifest.type
            changed = true
        }
        return changed
    }

    private func applyEpisodeManifestMetadata(
        _ manifest: DownloadManifest, to record: OfflineDownloadRecord
    ) -> Bool {
        var changed = applyEpisodeIdentity(manifest, to: record)
        changed = applyEpisodeTitle(manifest, to: record) || changed
        changed = applyEpisodeSubtitle(manifest, to: record) || changed
        return changed
    }

    private func applyEpisodeIdentity(
        _ manifest: DownloadManifest, to record: OfflineDownloadRecord
    ) -> Bool {
        var changed = false
        if let seriesID = manifest.seriesID, !seriesID.isEmpty, record.seriesID != seriesID {
            record.seriesID = seriesID
            changed = true
        }
        if let season = manifest.seasonNumber, record.seasonNumber != season {
            record.seasonNumber = season
            changed = true
        }
        if let episode = manifest.episodeNumber, record.episodeNumber != episode {
            record.episodeNumber = episode
            changed = true
        }
        if let episodeID = manifest.episodeID, !episodeID.isEmpty, record.episodeID != episodeID {
            record.episodeID = episodeID
            changed = true
        }
        return changed
    }

    private func applyEpisodeTitle(_ manifest: DownloadManifest, to record: OfflineDownloadRecord) -> Bool {
        let manifestTitle = manifest.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleIsUsable = !manifestTitle.isEmpty
            && !DownloadManager.isSeasonLabel(manifestTitle)
            && manifestTitle != manifest.seriesTitle
        let manifestHasNumbering = manifest.seasonNumber != nil || manifest.episodeNumber != nil
        let canApply = manifestHasNumbering || record.episodeNumber == nil
            || record.title.isEmpty || DownloadManager.isSeasonLabel(record.title)
        if titleIsUsable && canApply {
            guard record.title != manifestTitle else { return false }
            record.title = manifestTitle
            return true
        }
        let isFallbackNeeded = record.title.isEmpty || DownloadManager.isSeasonLabel(record.title)
            || (manifest.seriesTitle != nil && record.title == manifest.seriesTitle)
        guard isFallbackNeeded else { return false }
        let fallback = DownloadManager.fallbackEpisodeTitle()
        guard record.title != fallback else { return false }
        record.title = fallback
        return true
    }

    private func applyEpisodeSubtitle(
        _ manifest: DownloadManifest, to record: OfflineDownloadRecord
    ) -> Bool {
        let seriesTitle = manifest.seriesTitle.flatMap { $0.isEmpty ? nil : $0 }
            ?? DownloadManager.seriesTitle(fromSubtitle: record.subtitle)
        let hasNumbering = record.seasonNumber != nil && record.episodeNumber != nil
        let subtitleIsUsable = record.subtitle != nil
            && !DownloadManager.isSeasonLabel(record.subtitle ?? "")
        guard hasNumbering || !subtitleIsUsable else { return false }
        let line = DownloadManager.episodeSubtitleLine(
            seriesTitle: seriesTitle, seasonNumber: record.seasonNumber,
            episodeNumber: record.episodeNumber)
        guard record.subtitle != line else { return false }
        record.subtitle = line
        return true
    }

    private func applyNonEpisodeManifestMetadata(
        _ manifest: DownloadManifest, to record: OfflineDownloadRecord
    ) -> Bool {
        guard !manifest.title.isEmpty, record.title != manifest.title else { return false }
        record.title = manifest.title
        return true
    }
}
