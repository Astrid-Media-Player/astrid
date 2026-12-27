//
//  PlaybackSourceResolver.swift
//  Astrid
//
//  One native place that decides whether a media identity plays from a valid
//  local download or from Silo. Initial playback, Continue Watching, title
//  Play actions, previous/next transitions and automatic episode continuation
//  all pass through this resolver, so source selection never lives in the
//  frontend and each episode in a mixed season resolves independently.
//

import Foundation
import SwiftData

/// What the caller asked the source resolver to prefer.
nonisolated enum PlaybackSourcePreference: Equatable, Sendable {
    /// Downloaded copy when available, otherwise Silo.
    case automatic
    /// A downloaded copy is required.
    case local
    /// Explicit "Play from Server" override.
    case server
}

nonisolated enum PlaybackSourceError: Error, Equatable {
    case downloadUnavailable
    case localDownloadMissing
    case serverUnavailable
    case scopeUnavailable
    case episodeUnavailable

    var message: String {
        switch self {
        case .downloadUnavailable:
            L10n.string("The downloaded file could not be played.")
        case .localDownloadMissing:
            L10n.string("The downloaded file is missing. Download it again.")
        case .serverUnavailable:
            L10n.string("This episode isn't downloaded and the server isn't reachable.")
        case .scopeUnavailable:
            L10n.string("Playback could not start.")
        case .episodeUnavailable:
            L10n.string("This episode is not available.")
        }
    }
}

/// A validated local copy plus the metadata needed to build its request.
@MainActor
struct LocalDownloadPlayback {
    let downloadID: String
    let record: OfflineDownloadRecord
    let data: OfflinePlaybackData
    let manager: DownloadManager
    let scope: ProfileScope
    let preferences: OfflinePlaybackPreferences?
}

/// The source resolved for a playback start, before choosing Resume or Start
/// over. Server origins merge a pending local progress row that has not yet
/// reconciled, so both sources resume from the same position.
@MainActor
enum ResolvedPlaybackOrigin {
    case local(LocalDownloadPlayback, resumePosition: Double?)
    case server(
        scope: ProfileScope,
        watch: WatchState,
        resumePosition: Double?,
        localProgressAuthoritative: Bool,
        /// The file `resumePosition` is inside, when it is not a position in
        /// the whole title.
        positionFileID: Int? = nil)

    var scope: ProfileScope {
        switch self {
        case .local(let local, _): local.scope
        case .server(let scope, _, _, _, _): scope
        }
    }

    var watch: WatchState {
        switch self {
        case .local(let local, _): OfflinePlaybackBuilder.offlineWatch(data: local.data)
        case .server(_, let watch, _, _, _): watch
        }
    }

    var resumePosition: Double? {
        switch self {
        case .local(_, let position): position
        case .server(_, _, let position, _, _): position
        }
    }
}

@MainActor
final class PlaybackSourceResolver {
    var downloadManager: @MainActor () -> DownloadManager? = { nil }
    var preferencesStore = OfflinePlaybackPreferencesStore()
    var streamClient: @MainActor () -> any PlaybackStarting = { HomeClient() }
    var capabilityProbe: @MainActor () -> PlaybackCapabilityProbe? = { nil }
    var modelContainer: @MainActor () -> ModelContainer? = { nil }
    var serverUnavailable: @MainActor () -> Bool = { false }
    var navigationReader: @MainActor () -> any PlayingNextReading = { HomeClient() }
    var scopeProvider: @MainActor () async -> ProfileScope? = { nil }

    // MARK: - Local lookup

    private func matchingRecord(for itemID: String, in manager: DownloadManager) -> OfflineDownloadRecord? {
        if let episode = manager.records.first(where: { $0.episodeID == itemID && $0.isPlayable }) {
            return episode
        }
        if let movie = manager.records.first(where: {
            $0.episodeID == nil && $0.contentID == itemID && $0.isPlayable
        }) {
            return movie
        }
        // A local row created before its manifest arrived may only know the
        // episode identity inside the manifest itself.
        return manager.records.first(where: { record in
            guard record.isPlayable, record.episodeID == nil,
                  let data = manager.offlinePlaybackData(downloadID: record.downloadID)
            else { return false }
            return data.mediaItemID == itemID
        })
    }

    func localDownload(forItemID itemID: String) -> LocalDownloadPlayback? {
        guard let manager = downloadManager(), let record = matchingRecord(for: itemID, in: manager) else {
            return nil
        }
        return localDownload(for: record, in: manager)
    }

    func localDownload(downloadID: String) -> LocalDownloadPlayback? {
        guard let manager = downloadManager(), let record = manager.storedRecord(downloadID) else {
            return nil
        }
        return localDownload(for: record, in: manager)
    }

    private func localDownload(
        for record: OfflineDownloadRecord, in manager: DownloadManager
    ) -> LocalDownloadPlayback? {
        guard manager.isStorageAvailable,
              let data = manager.offlinePlaybackData(downloadID: record.downloadID) else { return nil }
        let base = URL(string: manager.serverURL) ?? URL(fileURLWithPath: "/")
        let scope = ProfileScope(
            baseURL: base, accessToken: "", profileID: manager.profileID, profileToken: nil)
        let preferences = preferencesStore.load(
            serverURL: manager.serverURL, profileID: manager.profileID)
        return LocalDownloadPlayback(
            downloadID: record.downloadID, record: record, data: data,
            manager: manager, scope: scope, preferences: preferences)
    }

    func localDownloadMissingMessage(downloadID: String) -> String {
        if let manager = downloadManager(), manager.storedRecord(downloadID)?.phase == .missing {
            return L10n.string(
                "The downloaded file was removed from this Mac. Download it again to watch offline.")
        }
        return L10n.string("The downloaded file is missing. Download it again.")
    }

    /// Local episodes of a season, in canonical episode order, validated as
    /// actually playable. Used when Silo cannot be reached and for immediate
    /// offline previous/next and automatic continuation.
    func localEpisodes(seriesID: String, season: Int) -> [EpisodeSummary] {
        guard let manager = downloadManager() else { return [] }
        return manager.records.compactMap { record -> EpisodeSummary? in
            guard record.isPlayable,
                  let data = manager.offlinePlaybackData(downloadID: record.downloadID) else { return nil }
            let manifest = data.manifest
            let candidateSeries = record.seriesID ?? manifest.seriesID ?? data.contentID
            let candidateSeason = record.seasonNumber ?? manifest.seasonNumber
            guard candidateSeries == seriesID,
                  candidateSeason == season,
                  let episodeID = record.episodeID ?? data.episodeID,
                  let episodeNumber = record.episodeNumber ?? manifest.episodeNumber else { return nil }
            let runtimeMinutes = manifest.runtime
                ?? Int(saturating: (manifest.durationSeconds / 60).rounded())
            return EpisodeSummary(
                id: episodeID, seasonNumber: season, episodeNumber: episodeNumber,
                episodeNumberEnd: nil, title: record.title,
                overview: manifest.overview ?? "",
                runtimeMinutes: max(0, runtimeMinutes), airDate: "",
                stillURL: data.backdropURL ?? data.posterURL,
                hasReadableFile: true, progress: nil,
                seriesTitle: manifest.seriesTitle ?? "",
                stillIsEpisodeStill: false)
        }.sorted { left, right in
            if left.episodeNumber != right.episodeNumber {
                return left.episodeNumber < right.episodeNumber
            }
            return left.id < right.id
        }
    }

    /// Chooses a locally available episode for a series card when Silo is
    /// unreachable: the most recently updated meaningful in-progress local
    /// episode, otherwise the first downloaded episode not yet completed.
    func localSeriesEpisodeID(seriesID: String) -> String? {
        guard let manager = downloadManager() else { return nil }
        struct LocalEpisode {
            let id: String
            let season: Int
            let number: Int
            let downloadID: String
        }
        let episodes = manager.records.compactMap { record -> LocalEpisode? in
            guard record.isPlayable,
                  let data = manager.offlinePlaybackData(downloadID: record.downloadID) else { return nil }
            let manifest = data.manifest
            let candidateSeries = record.seriesID ?? manifest.seriesID ?? data.contentID
            guard candidateSeries == seriesID,
                  let episodeID = record.episodeID ?? data.episodeID,
                  let season = record.seasonNumber ?? manifest.seasonNumber,
                  let number = record.episodeNumber ?? manifest.episodeNumber else { return nil }
            return LocalEpisode(
                id: episodeID, season: season, number: number, downloadID: record.downloadID)
        }.sorted { left, right in
            if left.season != right.season { return left.season < right.season }
            if left.number != right.number { return left.number < right.number }
            return left.downloadID < right.downloadID
        }
        let progress = episodes.compactMap { episode -> (String, LocalPlaybackProgress)? in
            guard let row = manager.localProgress(for: episode.id) else { return nil }
            return (episode.id, row)
        }
        if let inProgress = progress
            .filter({ $0.1.savedResumePosition != nil })
            .max(by: { $0.1.updatedAt < $1.1.updatedAt }) {
            return inProgress.0
        }
        let firstIncomplete = episodes.first { episode in
            let row = progress.first(where: { $0.0 == episode.id })?.1
            return row.map { !$0.isComplete } ?? true
        }
        return firstIncomplete?.id ?? episodes.first?.id
    }

    // MARK: - Initial start origin

    /// Resolves the source for a user-initiated play of a media identity.
    /// Automatic prefers a valid downloaded copy without contacting Silo;
    /// explicit `.server` always skips local and uses the server watch state.
    func resolveOrigin(
        itemID: String, preference: PlaybackSourcePreference,
        requiredDownloadID: String? = nil
    ) async throws -> ResolvedPlaybackOrigin {
        if preference != .server {
            let local: LocalDownloadPlayback?
            if let requiredDownloadID {
                local = localDownload(downloadID: requiredDownloadID)
            } else {
                local = localDownload(forItemID: itemID)
            }
            if let local {
                return .local(local, resumePosition: local.data.savedResumePosition)
            }
            if preference == .local {
                throw PlaybackSourceError.localDownloadMissing
            }
            if requiredDownloadID != nil {
                throw PlaybackSourceError.downloadUnavailable
            }
        }
        if serverUnavailable() {
            throw PlaybackSourceError.serverUnavailable
        }
        guard let scope = await scopeProvider() else { throw PlaybackSourceError.scopeUnavailable }
        let watch = try await streamClient().watchState(itemID: itemID, scope: scope)
        let progress = downloadManager()?.localProgress(for: itemID)
        let serverResume = watch.savedResumePosition
        // Explicit server playback keeps the server's resume point when it has
        // one. When Silo has no saved point, an unsynced local position is
        // still shared across sources instead of being lost.
        var useLocal = progress?.pending == true
            && (preference != .server || serverResume == nil)
        var positionFileID: Int?
        if useLocal, watch.hasVideoParts {
            // The row's position is inside the downloaded part. Without a point
            // in a known file, the whole title's saved point stands.
            positionFileID = localDownload(forItemID: itemID).flatMap { Int($0.data.manifest.mediaFileID) }
            useLocal = positionFileID != nil && progress?.savedResumePosition != nil
            if !useLocal { positionFileID = nil }
        }
        let resume: Double?
        if let progress, useLocal {
            let duration = progress.durationSeconds > 0
                ? progress.durationSeconds
                : watch.userData?.durationSeconds
            resume = PlaybackResumePoint.position(
                progress.positionSeconds, duration: duration)
        } else {
            resume = serverResume
        }
        return .server(
            scope: scope, watch: watch, resumePosition: resume,
            localProgressAuthoritative: useLocal, positionFileID: positionFileID)
    }

    func makeLocalRequest(
        _ local: LocalDownloadPlayback, startPosition: Double?, queue: [String]? = nil
    ) -> PlaybackRequest {
        OfflinePlaybackBuilder.makeRequest(
            data: local.data, manager: local.manager, scope: local.scope,
            preferences: local.preferences, startPosition: startPosition,
            queue: queue ?? localQueue(for: local))
    }

    /// Offline playback queues downloaded neighbours immediately. Online, the
    /// queue starts with the current item so the source-aware Next Up lookup
    /// resolves the authoritative season successor (which may be streamed)
    /// instead of skipping over undownloaded episodes.
    func localQueue(for local: LocalDownloadPlayback) -> [String] {
        if serverUnavailable() {
            return localQueue(for: local.data, manager: local.manager)
        }
        return [local.data.mediaItemID]
    }

    private func localQueue(for data: OfflinePlaybackData, manager: DownloadManager) -> [String] {
        guard data.isEpisode, let season = data.manifest.seasonNumber else {
            return [data.mediaItemID]
        }
        let seriesID = data.manifest.seriesID ?? data.contentID
        let ids = localEpisodes(seriesID: seriesID, season: season).map(\.id)
        guard let index = ids.firstIndex(of: data.mediaItemID) else { return [data.mediaItemID] }
        return Array(ids[index...])
    }

    struct StreamRequestSpec {
        let itemID: String
        let scope: ProfileScope
        let watch: WatchState
        let startPosition: Double?
        var positionFileID: Int?
        let queue: [String]?
        let tracks: TitleTrackChoice?
    }

    func makeStreamRequest(_ spec: StreamRequestSpec) async throws -> PlaybackRequest {
        try await PlaybackStarter(client: streamClient())
            .prepare(
                itemID: spec.itemID, scope: spec.scope, attemptID: UUID().uuidString,
                capabilitiesProbe: capabilityProbe(), watch: spec.watch,
                startPosition: spec.startPosition, positionFileID: spec.positionFileID,
                queue: spec.queue, tracks: spec.tracks,
                container: modelContainer())
    }

    // MARK: - Episode transitions

    /// Builds the adjacent/automatic target independently of the current
    /// source: a downloaded target plays locally even while streaming, and a
    /// streamed target plays from Silo while the current source is local.
    func prepareEpisodeTransition(
        targetID: String, currentScope: ProfileScope, startPosition: Double?,
        queue: [String]?, part: NextPart? = nil
    ) async throws -> PlaybackRequest {
        // A download holds one file, so the next part always streams.
        if part == nil, let local = localDownload(forItemID: targetID) {
            return makeLocalRequest(local, startPosition: startPosition, queue: queue)
        }
        if serverUnavailable() {
            throw PlaybackSourceError.episodeUnavailable
        }
        guard let scope = await scopeProvider(),
              scope.addressesSameProfile(as: currentScope) else {
            throw PlaybackSourceError.scopeUnavailable
        }
        return try await makeStreamRequest(StreamRequestSpec(
            itemID: targetID, scope: scope,
            watch: try await streamClient().watchState(itemID: targetID, scope: scope),
            startPosition: startPosition, positionFileID: part?.fileID, queue: queue, tracks: part?.tracks))
    }

    /// Current season previous/next for the controls. Online mixes server
    /// ordering with per-episode source resolution; offline falls back to the
    /// downloaded episodes without touching Silo.
    func episodeNavigation(for request: PlaybackRequest) async -> EpisodeNavigation {
        guard let seriesID = request.seriesID, !seriesID.isEmpty,
              let season = request.seasonNumber else { return .none }
        let plannerInput: [EpisodeSummary]
        let serverScope: ProfileScope?
        if request.isOfflinePlayback {
            // A local request carries a credential-free synthetic scope, so an
            // online lookup uses the profile's live scope instead; offline it
            // skips the network completely and uses downloaded episodes.
            serverScope = serverUnavailable() ? nil : await scopeProvider()
        } else {
            serverScope = request.scope
        }
        if let serverScope, let episodes = try? await navigationReader().seasonEpisodes(
            seriesID: seriesID, season: season, scope: serverScope),
            !episodes.isEmpty {
            plannerInput = episodes
        } else {
            plannerInput = localEpisodes(seriesID: seriesID, season: season)
        }
        return EpisodeNavigationPlanner.navigation(
            currentEpisodeID: request.itemID, seasonNumber: season,
            episodeNumber: request.episodeNumber, episodes: plannerInput)
    }

    func playingNextReader(for request: PlaybackRequest) -> any PlayingNextReading {
        let local = request.seriesID.map {
            localEpisodes(seriesID: $0, season: request.seasonNumber ?? 0)
        } ?? []
        let useServer = !(request.isOfflinePlayback && serverUnavailable())
        return SourceAwarePlayingNextReader(
            server: useServer ? navigationReader() : nil, localEpisodes: local,
            scopeProvider: request.isOfflinePlayback ? scopeProvider : nil)
    }
}

/// A PlayingNextReading that prefers Silo when reachable and falls back to
/// downloaded episode metadata, keeping offline Next Up independent of the
/// network. Progress suggestions are only meaningful online; offline follows
/// the local episode queue.
nonisolated struct SourceAwarePlayingNextReader: PlayingNextReading, @unchecked Sendable {
    let server: (any PlayingNextReading)?
    let localEpisodes: [EpisodeSummary]
    /// Only invoked on the main actor by the resolver's stored provider; the
    /// struct itself is immutable and safe to pass across isolation domains.
    let scopeProvider: (@MainActor () async -> ProfileScope?)?

    private func serverScope(_ fallback: ProfileScope) async -> ProfileScope {
        guard let scopeProvider else { return fallback }
        return await scopeProvider() ?? fallback
    }

    func item(
        itemID: String, _ scope: ProfileScope, posterWidth: Int?, backdropWidth: Int?
    ) async throws -> TitleDetail {
        guard let server else { throw PlaybackSourceError.episodeUnavailable }
        let scope = await serverScope(scope)
        return try await server.item(
            itemID: itemID, scope, posterWidth: posterWidth, backdropWidth: backdropWidth)
    }

    func seasonEpisodes(seriesID: String, season: Int, scope: ProfileScope) async throws -> [EpisodeSummary] {
        let scope = await serverScope(scope)
        if let server, let episodes = try? await server.seasonEpisodes(
            seriesID: seriesID, season: season, scope: scope), !episodes.isEmpty {
            return episodes
        }
        let local = localEpisodes.filter { $0.seasonNumber == season }
        if local.isEmpty && server != nil {
            return try await server?.seasonEpisodes(seriesID: seriesID, season: season, scope: scope) ?? []
        }
        return local
    }

    func inProgress(scope: ProfileScope) async throws -> [ProgressEntry] {
        guard let server else { return [] }
        let scope = await serverScope(scope)
        return try await server.inProgress(scope: scope)
    }
}
