//
//  HomeModel.swift
//  Astrid
//

import Foundation
import Observation

/// Drives the Home page for the profile that is watching.
///
/// The server decides which rows exist and in what order, and answers the first
/// few with their cards. The rest arrive as they are needed: a row is fetched
/// when the view asks for it, once, and kept. That keeps the first paint fast on
/// a page with many rows and never asks the server to rebuild a row twice.
@MainActor
@Observable
final class HomeModel {
    enum Loading: Equatable {
        case idle
        case loading
        /// The page is drawn; individual rows may still be arriving.
        case loaded
        case failed(LoadFailure)
    }

    private(set) var loading: Loading = .idle
    /// Rows in display order. A row without cards yet is a placeholder.
    var rows: [HomeSection] = []
    /// Sidebar libraries, read with the page.
    private(set) var libraries: [Library] = []
    /// Whether `libraries` is the server's current list for the profile: true
    /// once the library read has succeeded. False while the list has not been
    /// read or the last read failed (the previous list, if any, is kept) — a
    /// client must not treat an unread or failed list as "the profile has no
    /// libraries", or local state keyed to libraries (the sidebar arrangement)
    /// would be forgotten. Mirrored as `librariesLoaded` on the home payload.
    private(set) var librariesLoaded = false
    /// The library names row titles follow ("Recently Added Films" for a
    /// movies library called "Films"). Rebuilt when the libraries load.
    var terminology = LibraryTerminology()
    /// The profile this page belongs to.
    private(set) var profile: AccountProfile
    /// The account that owns the profile.
    let accountName: String
    /// The saved server, for resolving profile photo paths.
    let baseURL: URL

    @ObservationIgnored let client: any HomeReading
    @ObservationIgnored let scopeProvider: @MainActor () async -> ProfileScope?
    @ObservationIgnored private let posterWidthProvider: @MainActor () -> Int?
    @ObservationIgnored private var loadingSections: Set<String> = []
    /// The read in flight, so a second caller waits for the first instead of
    /// starting a duplicate or seeing an intermediate empty page.
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    /// Confirmed card and show IDs since the last authoritative layout read.
    @ObservationIgnored var dismissedAt: [String: Int] = [:]
    @ObservationIgnored var layoutRevision = 0
    /// Bumped on every confirmed dismissal; reads capture it before they start
    /// so a stale answer can be told from a fresh one.
    @ObservationIgnored var dismissalEpoch = 0
    /// A dismissal in flight per card, so a repeated click joins the first
    /// request instead of starting a second one.
    @ObservationIgnored var activeDismissals: [String: Task<HomeDismissResult, Never>] = [:]
    /// How many calls joined an in-flight dismissal instead of starting a
    /// request, so tests can wait for a repeated click to coalesce.
    @ObservationIgnored var dismissalJoinCount = 0
    /// Why a card's favourite or watchlist write failed, until it is read.
    @ObservationIgnored private var cardFailures: [String: LoadFailure] = [:]

    /// How many rows the contract lets the layout include cards for.
    static let maximumIncludedRows = 4
    /// Cards per row.
    static let rowItemLimit = 20

    init(
        client: any HomeReading,
        baseURL: URL,
        profile: AccountProfile,
        accountName: String,
        scope: @escaping @MainActor () async -> ProfileScope?,
        posterWidth: @escaping @MainActor () -> Int?
    ) {
        self.client = client
        self.baseURL = baseURL
        self.profile = profile
        self.accountName = accountName
        scopeProvider = scope
        posterWidthProvider = posterWidth
    }

    /// Adopts the details the server confirmed for the profile this page
    /// belongs to (the Settings page writes the same record).
    func updateProfile(_ profile: AccountProfile) {
        guard profile.id == self.profile.id else { return }
        self.profile = profile
    }

    /// The scope the page is read with, for another page that browses the same
    /// profile's rows.
    func scope() async -> ProfileScope? {
        await scopeProvider()
    }

    /// The poster width the rows draw at, in device pixels.
    func posterWidth() -> Int? {
        posterWidthProvider()
    }

    /// Toggles a card's favourite flag for the acting profile and updates the
    /// card in place (every row showing it), rolling back if the server refuses.
    /// Returns the new flag, or nil when the write failed.
    ///
    /// The card may come from any screen, not only a Home row: the watchlist
    /// grid, a library listing and search all offer the same card menu, and
    /// their cards are not on Home. A card that is not on a Home row has no
    /// local flag to flip, so its current flag is read from the profile's own
    /// membership (`getFavoriteMembership`) before the opposite is written.
    func toggleFavorite(cardID: String) async -> Bool? {
        guard let scope = await scopeProvider() else { return nil }
        if let current = card(cardID: cardID) {
            return await writeFavorite(!(current.userState?.isFavorite ?? false), cardID: cardID, scope: scope)
        }
        guard let isFavorite = await membership(favorites: true, cardID: cardID, scope: scope) else {
            return nil
        }
        return await writeFavorite(!isFavorite, cardID: cardID, scope: scope)
    }

    /// Sets a card's favourite flag to a value the caller already knows
    /// (add or remove), updating the card in place on Home rows. Works for
    /// any item id, on Home or not.
    func setFavorite(_ favorite: Bool, cardID: String) async -> Bool? {
        guard let scope = await scopeProvider() else { return nil }
        return await writeFavorite(favorite, cardID: cardID, scope: scope)
    }

    /// Toggles a card's watchlist flag for the acting profile and updates the
    /// card in place, rolling back if the server refuses. Returns the new
    /// flag, or nil when the write failed.
    ///
    /// As with favourites, a card shown on the watchlist grid (or any other
    /// listing) is not on a Home row: its current flag comes from the
    /// profile's own membership (`getWatchlistMembership`) so the toggle
    /// removes what the grid is showing.
    func toggleWatchlist(cardID: String) async -> Bool? {
        guard let scope = await scopeProvider() else { return nil }
        if let current = card(cardID: cardID) {
            return await writeWatchlist(!(current.userState?.inWatchlist ?? false), cardID: cardID, scope: scope)
        }
        guard let isListed = await membership(favorites: false, cardID: cardID, scope: scope) else {
            return nil
        }
        return await writeWatchlist(!isListed, cardID: cardID, scope: scope)
    }

    /// Sets a card's watchlist flag to a value the caller already knows (add
    /// or remove), updating the card in place on Home rows. Works for any item
    /// id, on Home or not.
    func setWatchlist(_ inWatchlist: Bool, cardID: String) async -> Bool? {
        guard let scope = await scopeProvider() else { return nil }
        return await writeWatchlist(inWatchlist, cardID: cardID, scope: scope)
    }

    /// `addFavorite` / `deleteFavorite` for one item, applying the confirmed
    /// flag to every Home row showing it and rolling the row back on refusal.
    private func writeFavorite(_ favorite: Bool, cardID: String, scope: ProfileScope) async -> Bool? {
        let onHome = card(cardID: cardID) != nil
        if onHome {
            updateCard(cardID: cardID) { $0.settingFavorite(favorite) }
        }
        do {
            try await client.setFavorite(favorite, itemID: cardID, scope)
            return favorite
        } catch {
            HomeLog.sectionFailed("favorites", reason: Self.failure(for: error).title)
            cardFailures[cardID] = Self.failure(for: error)
            if onHome {
                updateCard(cardID: cardID) { $0.settingFavorite(!favorite) }
            }
            return nil
        }
    }

    /// `addWatchlistItem` / `removeWatchlistItem` for one item, applying the
    /// confirmed flag to every Home row showing it and rolling the row back on
    /// refusal.
    private func writeWatchlist(_ inWatchlist: Bool, cardID: String, scope: ProfileScope) async -> Bool? {
        let onHome = card(cardID: cardID) != nil
        if onHome {
            updateCard(cardID: cardID) { $0.settingInWatchlist(inWatchlist) }
        }
        do {
            try await client.setWatchlist(inWatchlist, itemID: cardID, scope)
            return inWatchlist
        } catch {
            HomeLog.sectionFailed("watchlist", reason: Self.failure(for: error).title)
            cardFailures[cardID] = Self.failure(for: error)
            if onHome {
                updateCard(cardID: cardID) { $0.settingInWatchlist(!inWatchlist) }
            }
            return nil
        }
    }

    /// A card by id, wherever it appears on the page.
    private func card(cardID: String) -> CatalogCard? {
        rows.flatMap(\.items).first { $0.id == cardID }
    }

    /// Replaces a card in every row that shows it with the updated copy.
    private func updateCard(cardID: String, _ transform: (CatalogCard) -> CatalogCard) {
        rows = rows.map { row in
            guard row.items.contains(where: { $0.id == cardID }) else { return row }
            let items = row.items.map { $0.id == cardID ? transform($0) : $0 }
            return HomeSection(
                id: row.id,
                sectionType: row.sectionType,
                title: row.title,
                titleKey: row.titleKey,
                titleArgs: row.titleArgs,
                isFeatured: row.isFeatured,
                isCustom: row.isCustom,
                items: items,
                collections: row.collections,
                hasMore: row.hasMore,
                libraryID: row.libraryID
            )
        }
    }

    /// Drops the settled read so the next `load()` reads the page again: a
    /// curation write, a playback stop or a catalog event changed titles the
    /// page may show. The page keeps its last rows until the fresh read lands.
    func invalidate() {
        // A read already running may have started before the change.
        isStale = true
        if loading == .loaded { loading = .idle }
    }

    /// A layout already in flight may still reflect the previous profile settings.
    func invalidateAfterCurrentLoad() async {
        if let task = loadTask {
            await task.value
            if loadTask == task { loadTask = nil }
        }
        invalidate()
    }

    /// Reads the page, for a "Try again" after a failure.
    func reload() async {
        loadTask?.cancel()
        loadTask = nil
        loading = .idle
        isStale = false
        rows = []
        libraries = []
        librariesLoaded = false
        terminology = LibraryTerminology()
        loadingSections = []
        await load()
    }

    /// Whether something changed since the read behind `rows` started.
    @ObservationIgnored private var isStale = false
    /// Why the last re-read failed, while the rows it could not replace stay.
    @ObservationIgnored private(set) var refreshFailure: LoadFailure?

    /// Reads the page. Safe to call again after a failure.
    ///
    /// One read runs at a time: while a read is in flight, a second caller
    /// waits for it rather than starting another, unless the page went stale
    /// meanwhile. A read that was cancelled leaves the page idle so the screen
    /// that comes next can start its own.
    func load() async {
        while let loadTask {
            await loadTask.value
            guard isStale else { return }
        }
        guard loading != .loaded || !librariesLoaded || isStale else { return }
        loading = .loading
        let task = Task { [weak self] in
            guard let self else { return }
            await self.performLoad()
            // Read once more for a change that landed meanwhile, but not for
            // ever: during a scan the page may go stale faster than it loads.
            if self.isStale, self.refreshFailure == nil, !Task.isCancelled { await self.performLoad() }
            if !Task.isCancelled { self.loadTask = nil }
        }
        loadTask = task
        await task.value
    }

    private func performLoad() async {
        isStale = false
        let epoch = dismissalEpoch
        // A page already on screen is replaced whole, once every row is in, so
        // a re-read never shows placeholders or loses rows to a failure.
        let isRefresh = layoutRevision > 0 && !rows.isEmpty
        guard let scope = await scopeProvider() else {
            loading = .failed(LoadFailure(kind: .signedOut))
            return
        }
        do {
            let layout = try await client.layout(
                scope,
                includeCards: Self.maximumIncludedRows,
                itemLimit: Self.rowItemLimit,
                posterWidth: posterWidthProvider()
            )
            let sections = isRefresh ? await filled(layout.orderedRows, scope) : layout.orderedRows
            try Task.checkCancellation()
            layoutRevision += 1
            dismissedAt = dismissedAt.filter { $0.value > epoch }
            rows = filteringStaleDismissals(in: sections, startedAt: epoch)
                .map { $0.withDisplayTitle(terminology) }
            HomeLog.layoutLoaded(rows: rows.count)
            loading = .loaded
            refreshFailure = nil
            // The sidebar is independent of the rows: a library list that fails
            // must not take the page with it. A failed read keeps the previous
            // list (if any) and clears `librariesLoaded` so the sidebar
            // arrangement is not reconciled against an unread list.
            do {
                libraries = try await client.libraries(scope)
                librariesLoaded = true
            } catch {
                librariesLoaded = false
            }
            // Row titles that name a library type ("Recently Added Movies")
            // follow the profile's own library names ("Recently Added Films").
            terminology = LibraryTerminology(libraries: libraries)
            rows = rows.map { $0.withDisplayTitle(terminology) }
            // The layout includes only the first rows' cards; ask for the rest
            // so the page fills without waiting for a scroll.
            if !isRefresh { await loadOutstandingRows() }
        } catch {
            loadFailed(error, isRefresh: isRefresh)
        }
    }

    private func loadFailed(_ error: Error, isRefresh: Bool) {
        // A cancelled read is the view going away, not a server that cannot
        // be reached: the screen that comes next starts its own.
        guard !Self.isCancellation(error), !Task.isCancelled else {
            loading = .idle
            guard !isRefresh else { return }
            rows = []
            libraries = []
            librariesLoaded = false
            return
        }
        let failure = Self.failure(for: error)
        if isRefresh, !failure.revokesAccess {
            // Yesterday's rows are better than none. The next read tries again.
            loading = .loaded
            isStale = true
            refreshFailure = failure
            return
        }
        librariesLoaded = false
        loading = .failed(failure)
    }

    /// The layout's rows with the cards it left out read as well. A row that
    /// cannot be read keeps the cards it already shows.
    private func filled(_ layout: [HomeSection], _ scope: ProfileScope) async -> [HomeSection] {
        var filled: [HomeSection] = []
        for row in layout {
            guard row.isEmpty else {
                filled.append(row)
                continue
            }
            do {
                let section = try await client.sectionItems(
                    sectionID: row.id, scope, itemLimit: Self.rowItemLimit
                )
                if !section.isEmpty { filled.append(section) }
            } catch {
                HomeLog.sectionFailed(row.id, reason: Self.failure(for: error).title)
                if let shown = rows.first(where: { $0.id == row.id }), !shown.isEmpty { filled.append(shown) }
            }
        }
        return filled
    }

    /// Whether a read was stopped rather than refused (`URLError(.cancelled)`).
    static func isCancellation(_ error: Error) -> Bool {
        guard case .network(let urlError)? = error as? SiloAPIError else { return error is CancellationError }
        return urlError.code == .cancelled
    }

    /// Fetches a row's cards if they have not arrived yet.
    ///
    /// Called for a placeholder as it reaches the screen. A row already
    /// loading, already loaded, or empty in the server's answer is not asked
    /// for again.
    func loadSectionIfNeeded(_ sectionID: String) async {
        guard let index = rows.firstIndex(where: { $0.id == sectionID }),
              rows[index].isEmpty,
              !loadingSections.contains(sectionID),
              let scope = await scope() else { return }
        loadingSections.insert(sectionID)
        defer { loadingSections.remove(sectionID) }
        let epoch = dismissalEpoch

        do {
            let section = try await client.sectionItems(
                sectionID: sectionID, scope, itemLimit: Self.rowItemLimit
            )
            guard let current = rows.firstIndex(where: { $0.id == sectionID }) else { return }
            if let filtered = filteringStaleDismissals(in: [section], startedAt: epoch).first,
               !filtered.isEmpty {
                rows[current] = filtered.withDisplayTitle(terminology)
            } else {
                // Nothing to draw: the contract says to leave such a row out.
                rows.remove(at: current)
            }
        } catch {
            // A row that cannot load must not spoil the page: the rest stays.
            HomeLog.sectionFailed(sectionID, reason: Self.failure(for: error).title)
            if let current = rows.firstIndex(where: { $0.id == sectionID }) {
                rows.remove(at: current)
            }
        }
    }

    private func loadOutstandingRows() async {
        for row in rows where row.isEmpty {
            await loadSectionIfNeeded(row.id)
        }
    }

    /// A failure in the terms the screen shows it: one classifier for every
    /// page, so two screens never word the same fault differently.
    static func failure(for error: Error) -> LoadFailure {
        LoadFailure.describe(error)
    }
}

extension HomeModel {
    /// Shows flags a multi-title write already confirmed on the Home rows.
    func applyConfirmedFlags(favorite: Bool?, inWatchlist: Bool?, cardIDs: Set<String>) {
        for cardID in cardIDs where card(cardID: cardID) != nil {
            updateCard(cardID: cardID) { card in
                var updated = card
                if let favorite { updated = updated.settingFavorite(favorite) }
                if let inWatchlist { updated = updated.settingInWatchlist(inWatchlist) }
                return updated
            }
        }
    }

    /// `getFavoriteMembership` / `getWatchlistMembership` for one item: the
    /// profile's current flag, read before toggling a card that is not on a
    /// Home row. The reading client is the same `HomeClient` that makes the
    /// writes; a test client without the membership read cannot toggle an
    /// off-Home card.
    private func membership(favorites: Bool, cardID: String, scope: ProfileScope) async -> Bool? {
        guard let reader = client as? any EpisodePersonalListActing else { return nil }
        do {
            return try await reader.personalListMembership(favorites: favorites, itemID: cardID, scope)
        } catch {
            HomeLog.sectionFailed(
                favorites ? "favorites" : "watchlist",
                reason: Self.failure(for: error).title)
            cardFailures[cardID] = Self.failure(for: error)
            return nil
        }
    }

    /// Why the last favourite or watchlist write for a card failed. Read once.
    func takeCardFailure(cardID: String) -> LoadFailure? {
        cardFailures.removeValue(forKey: cardID)
    }
}
