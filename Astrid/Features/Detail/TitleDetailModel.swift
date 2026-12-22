//
//  TitleDetailModel.swift
//  Astrid
//

import Foundation
import Observation

/// One film or series page: its artwork, its facts, its cast and — for a series
/// — its seasons and every episode's playback state.
///
/// The page reads documented operations: `getCatalogItem` for the title
/// itself, `listSeriesSeasons` for a series, `listSeasonEpisodes` for each
/// season's episodes, and `listProgress` (in-progress entries, newest first)
/// for ranking several incomplete episodes. All playback decisions come from
/// the shared `PlaybackResolver`; this model only supplies its inputs.
@MainActor
@Observable
final class TitleDetailModel {
    enum Loading: Equatable {
        case idle
        case loading
        case loaded
        case failed(LoadFailure)
    }

    /// What an action told the person it did, shown as a toast.
    enum Toast: Equatable, Identifiable {
        case watched
        case unwatched
        case favoriteAdded
        case favoriteRemoved
        case watchlistAdded
        case watchlistRemoved
        case failed(LoadFailure)

        var id: String {
            switch self {
            case .watched: "watched"
            case .unwatched: "unwatched"
            case .favoriteAdded: "favoriteAdded"
            case .favoriteRemoved: "favoriteRemoved"
            case .watchlistAdded: "watchlistAdded"
            case .watchlistRemoved: "watchlistRemoved"
            case .failed(let failure): "failed:\(failure.title)"
            }
        }
    }

    private(set) var loading: Loading = .idle
    internal(set) var detail: TitleDetail?
    internal(set) var seasons: [SeasonSummary] = []
    /// Every episode of a series, in season and episode order, with each
    /// episode's own playback state, so series and season Play use the same
    /// facts.
    internal(set) var episodes: [TitleEpisode] = []
    /// Each season's episodes as the season listing shows them, keyed by
    /// season number. A season that failed to read leaves no entry.
    internal(set) var episodesBySeason: [Int: [EpisodeSummary]] = [:]
    /// Per-episode personal-list membership. The season listing's `user_data`
    /// is the watch rollup only, so favourite and watchlist flags are read
    /// per episode (`getFavoriteMembership` / `getWatchlistMembership`).
    internal(set) var episodeFavorites: [String: Bool] = [:]
    internal(set) var episodeWatchlist: [String: Bool] = [:]
    /// When the profile last changed progress for each item (`listProgress`),
    /// so several incomplete episodes resume the most recently watched one.
    private(set) var activity: PlaybackActivity = .unknown
    /// Watched writes in flight per episode, and whether a title-level write is in flight.
    internal(set) var pendingWatchedEpisodeIDs: Set<String> = []
    internal(set) var isApplyingTitleAction = false
    /// Titles like this one; a failure leaves the row out rather than taking the page down.
    private(set) var similar: [CatalogCard] = []
    private(set) var isLoadingSimilar = false
    /// The last thing an action reported, cleared by the view once shown.
    var toast: Toast?
    /// True while a series' seasons are being read, so the listing can say so.
    private(set) var isLoadingSeasons = false
    /// True while a series' episodes are being read, so Play can wait rather
    /// than guess.
    internal(set) var isLoadingEpisodes = false
    /// True while the title is up but a separate read of its cast is still in
    /// flight. The documented item read carries the cast with the title, so
    /// this is false as soon as the title lands; the page draws the cast
    /// skeleton while it is on — or when a title with facts has not yet had
    /// its cast settled, so the cast section never blinks out of existence.
    private(set) var isLoadingCast = false
    /// Whether the cast has been read, even when the answer was an empty
    /// list, so an empty cast is not mistaken for a pending one.
    private(set) var hasLoadedCast = false
    let itemID: String

    /// Reads and writes both: the page's facts and the buttons that change them.
    @ObservationIgnored let client: any TitlePageClient
    @ObservationIgnored let scope: @MainActor () async -> ProfileScope?
    @ObservationIgnored private let artworkWidths: @MainActor () -> ArtworkWidths
    /// The read in flight, so a second caller waits for it rather than seeing
    /// an idle placeholder.
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    /// Shared `items_batch` capability and in-flight batch read state.
    @ObservationIgnored let catalogBatchState = CatalogBatchReadState()
    /// What the server should size artwork to for this page.
    struct ArtworkWidths: Sendable {
        let poster: Int?
        let backdrop: Int?
    }

    init(
        client: any TitlePageClient,
        itemID: String,
        scope: @escaping @MainActor () async -> ProfileScope?,
        artworkWidths: @escaping @MainActor () -> ArtworkWidths
    ) {
        self.client = client
        self.itemID = itemID
        self.scope = scope
        self.artworkWidths = artworkWidths
    }

    /// Reads the page. A read already in flight is awaited rather than
    /// duplicated, and a loaded page is left alone.
    func load() async {
        if let loadTask {
            await loadTask.value
            return
        }
        guard loading != .loaded else { return }
        loading = .loading
        let task = Task { [weak self] in
            guard let self else { return }
            await self.fetch()
        }
        loadTask = task
        await task.value
        if loadTask == task {
            loadTask = nil
        }
    }

    func reload() async {
        loadTask?.cancel()
        loadTask = nil
        loading = .idle
        detail = nil
        seasons = []
        episodes = []
        episodesBySeason = [:]
        activity = .unknown
        isLoadingCast = false
        hasLoadedCast = false
        await fetch()
    }

    /// Re-reads the page after a curation write (metadata saved, a match
    /// applied or a refresh queued) changed a title on the server, keeping the
    /// page on screen while the fresh facts arrive. Series re-read their
    /// seasons and episodes; a film re-reads its own item; the similar row is
    /// refreshed so poster and title edits follow through.
    func refreshDetails() async {
        guard loading == .loaded, let scope = await scope() else { return }
        if detail?.isSeries == true {
            if let refreshed = try? await client.item(
                itemID: itemID, scope,
                posterWidth: artworkWidths().poster, backdropWidth: artworkWidths().backdrop
            ) {
                detail = refreshed
            }
            await loadSeasons(scope: scope)
            await loadEpisodes(scope: scope)
        } else if let refreshed = try? await client.item(
            itemID: itemID, scope,
            posterWidth: artworkWidths().poster, backdropWidth: artworkWidths().backdrop
        ) {
            // The item read carries the server's own state for the item, but
            // not the episode list the page built from its season reads.
            var merged = refreshed
            merged.episodes = detail?.episodes ?? []
            if merged.isEpisode, merged.contentRating.isEmpty {
                merged.contentRating = detail?.contentRating ?? ""
            }
            detail = merged
            await refreshEpisodeParentDetails(scope: scope)
        }
        await loadSimilar(scope: scope)
    }

    /// Re-reads the page's playback state after playback finished or the
    /// viewer changed watched state elsewhere, keeping the page on screen
    /// while the fresh facts arrive. The episodes and seasons are re-read so
    /// the Play label follows the server's state.
    func refreshPlaybackState() async {
        guard loading == .loaded, let scope = await scope() else { return }
        if detail?.isSeries == true {
            await loadSeasons(scope: scope)
            await loadEpisodes(scope: scope)
        } else if let refreshed = try? await client.item(
            itemID: itemID, scope,
            posterWidth: artworkWidths().poster, backdropWidth: artworkWidths().backdrop
        ) {
            // The item read carries the server's own state for the item, but
            // not the episode list the page built from its season reads.
            var merged = refreshed
            merged.episodes = detail?.episodes ?? []
            detail = merged
            await refreshEpisodeParentDetails(scope: scope)
        }
    }

    private func fetch() async {
        guard let scope = await scope() else {
            loading = .failed(LoadFailure(kind: .signedOut))
            return
        }
        let widths = artworkWidths()
        do {
            let detail = try await client.item(
                itemID: itemID, scope, posterWidth: widths.poster, backdropWidth: widths.backdrop
            )
            self.detail = detail
            loading = .loaded
            // The documented item read carries the cast, so the cast section
            // is settled the moment the title lands.
            hasLoadedCast = true
            isLoadingCast = false
            // A series' seasons and episodes are separate reads, so the page is
            // already usable when they arrive.
            if detail.isSeries {
                await loadSeasons(scope: scope)
                await loadEpisodes(scope: scope)
            }
            await loadEpisodeSeason(scope: scope)
            await inheritParentSeriesContentRating(scope: scope)
            await loadSimilar(scope: scope)
        } catch {
            guard !Self.isCancellation(error) else {
                loading = .idle
                detail = nil
                return
            }
            loading = .failed(Self.failure(for: error))
        }
    }

    /// Whether the page draws the cast skeleton: the title is up and its cast
    /// is still on its way. A title whose cast has been read and came back
    /// empty has nothing pending and draws no skeleton.
    var isCastPending: Bool {
        guard loading == .loaded, let detail else { return false }
        return isLoadingCast || (!hasLoadedCast && detail.cast.isEmpty && !detail.title.isEmpty)
    }

    private func loadSeasons(scope: ProfileScope) async {
        isLoadingSeasons = true
        defer { isLoadingSeasons = false }
        do {
            seasons = try await client.seasons(seriesID: itemID, scope)
            let count = seasons.librarySeasonCount
            detail?.seasonCount = count > 0 ? count : nil
        } catch {
            // The title is still worth showing: only the listing is missing.
            HomeLog.seasonsFailed(itemID: itemID, reason: Self.failure(for: error).title)
        }
    }

    /// Reads every season's episodes and the profile's incomplete-activity
    /// recency, so the series and each season resolve from the same facts.
    private func loadEpisodes(scope: ProfileScope) async {
        isLoadingEpisodes = true
        defer { isLoadingEpisodes = false }
        async let activityRead = try? client.incompleteActivity(scope: scope)
        var bySeason: [Int: [EpisodeSummary]] = [:]
        for season in seasons {
            guard let list = try? await client.episodes(
                seriesID: itemID, season: season.seasonNumber, scope
            ) else { continue }
            var stamped = list
            for index in stamped.indices {
                stamped[index].seriesTitle = detail?.title ?? ""
            }
            if let cached = episodesBySeason[season.seasonNumber], !cached.isEmpty, cached == stamped {
                bySeason[season.seasonNumber] = cached
            } else {
                bySeason[season.seasonNumber] = stamped
            }
        }
        let activity = (await activityRead) ?? .unknown
        self.activity = activity
        // Keep the last-known season's list when a re-read failed, so the
        // open season does not empty out under the viewer.
        for season in seasons where bySeason[season.seasonNumber] == nil {
            bySeason[season.seasonNumber] = episodesBySeason[season.seasonNumber]
        }
        episodesBySeason = bySeason
        rebuildEpisodes()
        await loadEpisodePersonalLists(bySeason.flatMap(\.value), scope: scope)
    }

    private func loadSimilar(scope: ProfileScope) async {
        isLoadingSimilar = true
        defer { isLoadingSimilar = false }
        do {
            similar = try await client.similar(
                itemID: itemID, scope, limit: Self.similarLimit, posterWidth: artworkWidths().poster
            )
        } catch {
            HomeLog.sectionFailed("More like this", reason: Self.failure(for: error).title)
        }
    }

    /// How many titles the similar row asks for: one row, not a page.
    static let similarLimit = 20

    /// The state for the open season's episodes, sharing this page's reads and
    /// scope so a season is not read with a different profile than the series.
    /// Seasons the page already read are handed over, so opening one costs no
    /// second request.
    func episodeState(seriesID: String, seasons: [SeasonSummary]) -> SeasonEpisodesModel {
        SeasonEpisodesModel(
            client: client,
            seriesID: seriesID,
            seriesTitle: detail?.title ?? "",
            seasons: seasons,
            scope: scope,
            prefetched: { [weak self] in self?.episodesBySeason ?? [:] },
            watchedWriter: client as? any WatchedWriting
        )
    }

    /// Brings the series page in line after the season listing marked one
    /// episode watched or unwatched on the server.
    ///
    /// The fresh state is applied locally at once so the season cards, the
    /// page's Play button and the title's watched flag follow the episode
    /// without a reload, then the page re-reads the server's own rollups in
    /// the background so its counts are exact.
    func episodeWatchedChanged(_ episodeID: String, watched: Bool) {
        for (number, list) in episodesBySeason {
            guard let index = list.firstIndex(where: { $0.id == episodeID }) else { continue }
            var updated = list
            let progress = EpisodeProgress(
                played: watched,
                isInProgress: false,
                positionSeconds: nil,
                durationSeconds: updated[index].progress?.durationSeconds)
            updated[index] = updated[index].replacingProgress(progress)
            episodesBySeason[number] = updated
        }
        for index in seasons.indices {
            let list = episodesBySeason[seasons[index].seasonNumber] ?? []
            guard !list.isEmpty else { continue }
            applySeasonProgress(at: index, episodes: list)
        }
        rebuildEpisodes()
        if detail?.isSeries == true {
            Task { [weak self] in await self?.refreshPlaybackState() }
        }
    }

    /// Brings the series page in line after a whole season was marked watched
    /// or unwatched on the server (`markWatched` / `unmarkWatched` on the
    /// season expands to its episodes).
    ///
    /// The season's loaded episodes and the season card are updated at once,
    /// then the page re-reads the server's own rollups in the background so
    /// its counts are exact.
    func seasonWatchedChanged(_ seasonID: String, watched: Bool) {
        guard let index = seasons.firstIndex(where: { $0.id == seasonID }) else { return }
        let number = seasons[index].seasonNumber
        if var list = episodesBySeason[number] {
            for position in list.indices {
                let progress = EpisodeProgress(
                    played: watched,
                    isInProgress: false,
                    positionSeconds: nil,
                    durationSeconds: list[position].progress?.durationSeconds)
                list[position] = list[position].replacingProgress(progress)
            }
            episodesBySeason[number] = list
            applySeasonProgress(at: index, episodes: list)
        } else {
            let count = seasons[index].episodeCount
            seasons[index].isPlayed = watched
            seasons[index].rollup = WatchRollup(
                played: watched,
                watchedCount: watched ? count : 0,
                unplayedCount: watched ? 0 : count,
                inProgressCount: 0)
        }
        rebuildEpisodes()
        if detail?.isSeries == true {
            Task { [weak self] in await self?.refreshPlaybackState() }
        }
    }

    /// Sets one season's watched rollup from its episode list.
    private func applySeasonProgress(at index: Int, episodes list: [EpisodeSummary]) {
        let played = list.filter(\.isPlayed).count
        let unfinished = list.filter { !$0.isPlayed && ($0.progress?.isUnfinished ?? false) }.count
        seasons[index].isPlayed = played == list.count
        seasons[index].rollup = WatchRollup(
            played: played == list.count,
            watchedCount: played,
            unplayedCount: max(list.count - played - unfinished, 0),
            inProgressCount: unfinished)
    }

    /// Whether the title has been watched, as the page reads it after any write.
    var isWatched: Bool {
        detail?.isFullyWatched ?? false
    }

    /// Whether the series-level watched flag is set: a rewatch from Play
    /// starts at episode 1 and ignores old episode resume positions.
    var isSeriesWatched: Bool {
        detail?.isSeriesWatched ?? false
    }

    var isFavorite: Bool {
        detail?.viewerState.isFavorite ?? false
    }

}

/// Everything a title page asks of the server: its reads, and the writes its
/// buttons make.
nonisolated protocol TitlePageClient: TitleReading, TitleActing, PlaybackActivityReading {}

/// The reads a title page makes.
nonisolated protocol TitleReading: Sendable {
    /// `getCatalogItem`: the title's own page of facts.
    func item(
        itemID: String,
        _ scope: ProfileScope,
        posterWidth: Int?,
        backdropWidth: Int?
    ) async throws -> TitleDetail
    /// `listSeriesSeasons`: a series' seasons.
    func seasons(seriesID: String, _ scope: ProfileScope) async throws -> [SeasonSummary]
    /// `listSeasonEpisodes`: one season's episodes.
    func episodes(seriesID: String, season: Int, _ scope: ProfileScope) async throws -> [EpisodeSummary]
    /// `listSimilar`: titles like this one, for the row under the credits.
    func similar(
        itemID: String,
        _ scope: ProfileScope,
        limit: Int,
        posterWidth: Int?
    ) async throws -> [CatalogCard]
}

extension HomeClient: TitlePageClient {
    func item(
        itemID: String,
        _ scope: ProfileScope,
        posterWidth: Int?,
        backdropWidth: Int?
    ) async throws -> TitleDetail {
        var components = URLComponents(
            url: TitleRequestURL.item(itemID: itemID, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = Self.sizing(posterWidth: posterWidth, backdropWidth: backdropWidth)
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        return try await get(url, scope: scope, decoding: TitleDetail.self)
    }

    func seasons(seriesID: String, _ scope: ProfileScope) async throws -> [SeasonSummary] {
        let list = try await get(
            TitleRequestURL.seasons(seriesID: seriesID, baseURL: scope.baseURL),
            scope: scope,
            decoding: SeasonList.self
        )
        return list.items
    }

    func episodes(seriesID: String, season: Int, _ scope: ProfileScope) async throws -> [EpisodeSummary] {
        var components = URLComponents(
            url: TitleRequestURL.episodes(seriesID: seriesID, season: season, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        if let width = Self.episodeStillWidth {
            components?.queryItems = [URLQueryItem(name: "still_width", value: String(width))]
        }
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        let list = try await get(url, scope: scope, decoding: EpisodeList.self)
        return list.items
    }

    /// The still width an episode row draws at, in device pixels, so the server
    /// returns a cached size rather than rescaling a larger one. Supplied by
    /// the view layer, which alone knows the display.
    static var episodeStillWidth: Int?

    /// The artwork widths the page draws at, in device pixels, so the server
    /// returns a cached size instead of rescaling a larger one.
    private static func sizing(posterWidth: Int?, backdropWidth: Int?) -> [URLQueryItem] {
        var items: [URLQueryItem] = []
        if let posterWidth { items.append(URLQueryItem(name: "poster_width", value: String(posterWidth))) }
        if let backdropWidth { items.append(URLQueryItem(name: "backdrop_width", value: String(backdropWidth))) }
        return items.isEmpty ? [] : items
    }
}
