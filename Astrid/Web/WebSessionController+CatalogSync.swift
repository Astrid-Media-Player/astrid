//
//  WebSessionController+CatalogSync.swift
//  Astrid
//
//  Keeps the browsing pages in step with the server's catalog. Every sign that
//  the catalog moved (an event, a reconnect, the server coming back, waking
//  from sleep) becomes a `CatalogChange`. Bursts are folded by
//  `CatalogChangeCoalescer`; each delivery then
//
//  1. marks the cached pages the change can affect as stale, and
//  2. emits `catalog.changed`, on which the screens on show ask for their page
//     again with `refresh: true`.
//
//  Only pages on show are read. The rest stay stale until they are opened. A
//  page is re-read into a new model that replaces the cached one whole, so a
//  failed or superseded read never costs the viewer what is on screen.
//

import AppKit
import Foundation

/// A cached browsing page, as the catalog sync tracks it.
nonisolated enum CachedPage: Hashable, Sendable {
    case library(String)
    case collections(String)
    case grid(String)
    case section(String)
    case browse(String)
    case forYou
}

/// The catalog sync's bookkeeping for the acting profile.
@MainActor
final class CatalogSyncState {
    var changes: CatalogChangeCoalescer?
    /// Pages that may be out of date, by the revision that last marked them.
    var stalePages: [CachedPage: Int] = [:]
    var revision = 0
    /// The re-read in flight for each page.
    var rereads: [CachedPage: Task<Void, Never>] = [:]
    /// Title pages whose own facts may be out of date.
    var staleTitles: Set<String> = []
    /// Checks for changes on a timer when the server offers no events socket.
    var fallbackTask: Task<Void, Never>?
    var wakeObserver: NSObjectProtocol?
    /// The refresh waiting on a burst of watched changes from the server.
    var watchedRefreshTask: Task<Void, Never>?
    /// Playback moved on without stopping since the pages were last read.
    var hasUnseenProgress = false
    /// Settings changed elsewhere, and the refresh waiting on them.
    var changedSettings: Set<String> = []
    var settingsRefreshTask: Task<Void, Never>?
    /// The shuffle being played, until something else is chosen.
    var shuffle: Shuffle?

    /// How often the catalog is checked without an events socket.
    static let fallbackInterval = Duration.seconds(300)
    /// How long watched changes are gathered before the pages are re-read.
    static let watchedRefreshDelay = Duration.milliseconds(500)

    func reset() {
        changes?.reset()
        stalePages = [:]
        for task in rereads.values { task.cancel() }
        rereads = [:]
        staleTitles = []
        fallbackTask?.cancel()
        fallbackTask = nil
        watchedRefreshTask?.cancel()
        watchedRefreshTask = nil
        hasUnseenProgress = false
        changedSettings = []
        settingsRefreshTask?.cancel()
        settingsRefreshTask = nil
        shuffle = nil
    }
}

extension WebSessionController {

    // MARK: - Changes

    /// Something on the server's catalog changed, or may have.
    func catalogDidChange(_ change: CatalogChange) {
        guard homeModel != nil else { return }
        let changes = catalogSync.changes ?? CatalogChangeCoalescer(
            deliver: { [weak self] in self?.applyCatalogChange($0, pass: $1) },
            report: { [weak self] in
                self?.emitEvent(WebBridgeEvents.catalogActivity, WebCatalogActivityPayload(libraryIDs: $0))
            }
        )
        catalogSync.changes = changes
        changes.note(change)
    }

    func applyCatalogChange(_ change: CatalogChange, pass: CatalogChangeCoalescer.Pass) {
        // Everything is noted again when the server comes back.
        guard homeModel != nil, !isServerUnavailable else { return }
        homeModel?.invalidate()
        catalogSync.revision += 1
        for page in cachedPages(affectedBy: change, pass: pass) {
            catalogSync.stalePages[page] = catalogSync.revision
        }
        for id in libraryFilterOptions.keys where change.affects(libraryID: id) {
            libraryFilterOptions[id] = nil
        }
        if pass == .changed { libraryLetterIndexes = [:] }
        markStaleTitles(change, pass: pass)
        emitEvent(WebBridgeEvents.catalogChanged, WebCatalogChangedPayload(change))
    }

    /// The cached pages a change can show up on. A settled pass covers only
    /// the pages built from the server's cached rows; the paged lists were
    /// answered from the catalog itself the first time.
    private func cachedPages(
        affectedBy change: CatalogChange, pass: CatalogChangeCoalescer.Pass
    ) -> [CachedPage] {
        var pages = libraryModels.keys.filter { change.affects(libraryID: $0) }.map(CachedPage.library)
        pages += sectionModels.filter { change.affects(libraryID: $0.value.location.libraryID) }
            .map { .section($0.key) }
        if forYouModel != nil { pages.append(.forYou) }
        guard pass == .changed else { return pages }
        pages += libraryCollectionsModels.keys.filter { change.affects(libraryID: $0) }.map(CachedPage.collections)
        pages += catalogGridModels.filter { change.affects(libraryID: $0.value.source.libraryID) }
            .map { .grid($0.key) }
        pages += browseModels.keys.map(CachedPage.browse)
        return pages
    }

    /// Named items mark their own title page, and a series page listing them.
    /// When only a library was named, which titles gained or lost files is
    /// unknown, so open titles are read once, after the events stop.
    private func markStaleTitles(_ change: CatalogChange, pass: CatalogChangeCoalescer.Pass) {
        for (id, model) in titleModels {
            let isNamed = change.itemIDs.contains(id) || model.episodesBySeason.values.contains { episodes in
                episodes.contains { change.itemIDs.contains($0.id) }
            }
            if pass == .changed ? isNamed : change.hasUnnamedItems { catalogSync.staleTitles.insert(id) }
        }
    }

    // MARK: - Pages

    /// Answers a screen's `refresh: true`: the cached page, read again first
    /// when it is stale. Nil when nothing loaded is cached, so the caller
    /// reads the page as it would for a first visit.
    func refreshedPage<Page: CatalogPage>(
        _ page: CachedPage, at path: ReferenceWritableKeyPath<WebSessionController, Page?>
    ) async -> Page? {
        while let running = catalogSync.rereads[page] { await running.value }
        guard let shown = self[keyPath: path], shown.isLoaded else { return nil }
        guard let revision = catalogSync.stalePages[page] else { return shown }
        let task = Task { [weak self] in
            let fresh = await shown.reread()
            guard let self, !Task.isCancelled else { return }
            self.catalogSync.rereads[page] = nil
            // The page was dropped or replaced meanwhile: this copy is not newer.
            guard let fresh, self[keyPath: path] === shown else { return }
            if let failure = fresh.failure {
                self.notePageFailure(failure)
                guard failure.revokesAccess else { return }
            } else if !fresh.isLoaded {
                return
            }
            self[keyPath: path] = fresh
            // A change that arrived during the read may not be in it.
            if self.catalogSync.stalePages[page] == revision { self.catalogSync.stalePages[page] = nil }
        }
        catalogSync.rereads[page] = task
        await task.value
        return self[keyPath: path]
    }

    /// The profile's library with this id. A refresh that does not find it
    /// reads the list again first, as access may just have been granted.
    func visibleLibrary(_ id: String, in home: HomeModel, refresh: Bool) async -> Library? {
        if let library = home.libraries.first(where: { $0.id == id }) { return library }
        guard refresh else { return nil }
        await home.load()
        return home.libraries.first { $0.id == id }
    }

    /// A library on show that the profile can no longer see. A thrown error
    /// would leave its titles on screen.
    static func revokedLibraryState() -> WebLibraryState {
        WebLibraryState(
            loading: .failed, failure: WebLoadFailure(LoadFailure(kind: .noAccess)), library: nil, groups: [])
    }

    static func revokedGridState() -> WebCatalogGridState {
        WebCatalogGridState(
            loading: .failed, failure: WebLoadFailure(LoadFailure(kind: .noAccess)), items: [], total: 0,
            totalExact: false, hasMore: false, isLoadingMore: false, windowStart: 0, hasEarlier: false)
    }

    /// A cached page is about to be shown as it was left. When it has gone
    /// stale, tell the screen, which then refreshes it in place.
    func announceIfStale(_ page: CachedPage, libraryID: String? = nil) {
        guard catalogSync.stalePages[page] != nil else { return }
        emitEvent(
            WebBridgeEvents.catalogChanged,
            WebCatalogChangedPayload(CatalogChange(libraryID: libraryID, itemID: nil))
        )
    }

    // MARK: - Absence

    /// The Mac woke. The socket may have died without a close, and changes
    /// made meanwhile sent nothing.
    func catalogDidWake() {
        guard homeModel != nil else { return }
        realtimeEvents?.reconnect()
        playback.channel?.recheck()
        liveTVMayHaveMoved()
        reconcileUnwatchedCatalog()
    }

    /// Checks for changes when no events socket is watching for them.
    func reconcileUnwatchedCatalog() {
        guard homeModel != nil, !isServerUnavailable, realtimeEvents?.isUnavailable == true else { return }
        catalogDidChange(.everything)
    }

    /// The server offers this session no events socket: check now and then
    /// instead, while Astrid is in front.
    func startCatalogFallback() {
        catalogSync.fallbackTask?.cancel()
        catalogSync.fallbackTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: CatalogSyncState.fallbackInterval) } catch { return }
                guard let self else { return }
                if NSApp?.isActive == true { self.reconcileUnwatchedCatalog() }
            }
        }
    }

    func observeWake() {
        guard catalogSync.wakeObserver == nil else { return }
        catalogSync.wakeObserver = workspaceNotifications.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.catalogDidWake() }
        }
    }

    func stopObservingWake() {
        if let observer = catalogSync.wakeObserver {
            workspaceNotifications.removeObserver(observer)
        }
        catalogSync.wakeObserver = nil
    }
}
