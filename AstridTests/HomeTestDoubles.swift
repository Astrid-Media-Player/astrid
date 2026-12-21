//
//  HomeTestDoubles.swift
//  AstridTests
//

import Foundation

@testable import Astrid

/// A stand-in for the Home reads. A lock-protected class so the stub is
/// `Sendable` without default-actor-isolation ambiguity.
nonisolated final class HomeStub: HomeReading, EpisodePersonalListActing, @unchecked Sendable {
    private let lock = NSLock()
    private let layoutValue: HomeLayout?
    private var _layoutCalls = 0
    private var _fetchedSections: [String] = []
    private var _lastScope: ProfileScope?
    private var sections: [String: Data] = [:]
    private var failing: Set<String> = []
    private var captureLayout: ((Int, Int) -> Void)?

    init(layout: HomeLayout?) {
        layoutValue = layout
    }

    var layoutCalls: Int {
        lock.lock()
        defer { lock.unlock() }
        return _layoutCalls
    }

    var fetchedSections: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _fetchedSections
    }

    var lastScope: ProfileScope? {
        lock.lock()
        defer { lock.unlock() }
        return _lastScope
    }

    func setSection(_ id: String, to data: Data) {
        lock.lock()
        defer { lock.unlock() }
        sections[id] = data
    }

    func setSectionFailure(_ id: String) {
        lock.lock()
        defer { lock.unlock() }
        failing.insert(id)
    }

    func setCaptureLayout(_ body: @escaping (Int, Int) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        captureLayout = body
    }

    func layout(
        _ scope: ProfileScope,
        includeCards: Int,
        itemLimit: Int,
        posterWidth: Int?
    ) async throws -> HomeLayout {
        let capture: ((Int, Int) -> Void)?
        lock.lock()
        _layoutCalls += 1
        _lastScope = scope
        capture = captureLayout
        lock.unlock()
        capture?(includeCards, itemLimit)
        guard let layoutValue else { throw SiloAPIError.network(URLError(.cannotConnectToHost)) }
        return layoutValue
    }

    func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection {
        let data: Data?
        let isFailing: Bool
        lock.lock()
        _fetchedSections.append(sectionID)
        isFailing = failing.contains(sectionID)
        data = sections[sectionID]
        lock.unlock()
        if isFailing { throw SiloAPIError.network(URLError(.timedOut)) }
        guard let data else {
            throw SiloAPIError.malformedProblem(statusCode: 500)
        }
        return try JSONDecoder().decode(HomeSection.self, from: data)
    }

    private var librariesFail = false
    private var librariesValue: [Library] = [Library(id: "1", name: "Movies", kind: .movies)]

    func setLibraries(_ libraries: [Library]) {
        lock.lock()
        defer { lock.unlock() }
        librariesValue = libraries
    }

    func setLibrariesFailure(_ fails: Bool) {
        lock.lock()
        defer { lock.unlock() }
        librariesFail = fails
    }

    func libraries(_ scope: ProfileScope) async throws -> [Library] {
        lock.lock()
        let fails = librariesFail
        let value = librariesValue
        lock.unlock()
        if fails { throw SiloAPIError.network(URLError(.cannotConnectToHost)) }
        return value
    }

    struct Dismissal: Equatable, Sendable {
        let surface: String
        let itemID: String
        let body: HomeDismissal
    }

    private var _dismissed: [Dismissal] = []
    private var _lastDismissalJSON: String?
    private var dismissalError: Error?

    var lastDismissalJSON: String? {
        lock.lock()
        defer { lock.unlock() }
        return _lastDismissalJSON
    }

    var dismissed: [Dismissal] {
        lock.lock()
        defer { lock.unlock() }
        return _dismissed
    }

    /// Personal-list flags by item id for the acting profile, as the
    /// membership reads answer them; the watchlist/favourite writes update
    /// it so later reads agree.
    private var favoriteFlags: [String: Bool] = [:]
    private var _watchlistFlags: [String: Bool] = [:]
    private var _favoriteWrites: [(String, Bool)] = []
    private var _watchlistWrites: [(String, Bool)] = []
    private var _membershipReads: [(Bool, String)] = []
    private var favoriteWriteError: Error?
    private var watchlistWriteError: Error?

    var watchlistFlags: [String: Bool] {
        lock.lock()
        defer { lock.unlock() }
        return _watchlistFlags
    }

    var favoriteWrites: [(String, Bool)] {
        lock.lock()
        defer { lock.unlock() }
        return _favoriteWrites
    }

    var watchlistWrites: [(String, Bool)] {
        lock.lock()
        defer { lock.unlock() }
        return _watchlistWrites
    }

    var membershipReads: [(Bool, String)] {
        lock.lock()
        defer { lock.unlock() }
        return _membershipReads
    }

    func setFavoriteFlag(_ id: String, _ value: Bool) {
        lock.lock()
        defer { lock.unlock() }
        favoriteFlags[id] = value
    }

    func setWatchlistFlag(_ id: String, _ value: Bool) {
        lock.lock()
        defer { lock.unlock() }
        _watchlistFlags[id] = value
    }

    func failFavoriteWrites(_ error: Error) {
        lock.lock()
        defer { lock.unlock() }
        favoriteWriteError = error
    }

    func failWatchlistWrites(_ error: Error) {
        lock.lock()
        defer { lock.unlock() }
        watchlistWriteError = error
    }

    func setDismissalError(_ error: Error) {
        lock.lock()
        defer { lock.unlock() }
        dismissalError = error
    }

    func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws {
        // The wire body must omit absent fields: the contract types them as
        // strings and refuses null.
        let encoded = String(data: try JSONEncoder().encode(body), encoding: .utf8)
        lock.lock()
        defer { lock.unlock() }
        _lastDismissalJSON = encoded
        if let dismissalError { throw dismissalError }
        _dismissed.append(Dismissal(surface: surface, itemID: itemID, body: body))
    }

    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {
        lock.lock()
        defer { lock.unlock() }
        _favoriteWrites.append((itemID, favorite))
        if let favoriteWriteError { throw favoriteWriteError }
        favoriteFlags[itemID] = favorite
    }

    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {
        lock.lock()
        defer { lock.unlock() }
        _watchlistWrites.append((itemID, inWatchlist))
        if let watchlistWriteError { throw watchlistWriteError }
        _watchlistFlags[itemID] = inWatchlist
    }

    func personalListMembership(
        favorites: Bool, itemID: String, _ scope: ProfileScope
    ) async throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        _membershipReads.append((favorites, itemID))
        return favorites ? favoriteFlags[itemID] ?? false : _watchlistFlags[itemID] ?? false
    }
}
