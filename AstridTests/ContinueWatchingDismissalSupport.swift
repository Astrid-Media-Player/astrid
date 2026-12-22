//
//  ContinueWatchingDismissalSupport.swift
//  AstridTests
//
//  Shared fixtures and the HomeReading stub for the Continue Watching
//  dismissal tests.
//

import Foundation
import Testing

@testable import Astrid

let standardScopeProfile = AccountProfile(
    id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
)

/// One recorded dismissal call.
struct DismissCall: Equatable, Sendable {
    let surface: String
    let itemID: String
    let body: HomeDismissal
}

/// Configurable Home reads for the dismissal flow. A lock-protected class so
/// the stub is `Sendable` without default-actor-isolation ambiguity.
final class DismissHomeStub: HomeReading, @unchecked Sendable {
    private let lock = NSLock()
    private let layoutValue: HomeLayout?
    private var _sectionCalls: [String] = []
    private var _lastScope: ProfileScope?
    private var _dismissed: [DismissCall] = []
    private var dismissalError: Error?
    private var sections: [String: HomeSection] = [:]
    private var sectionError: Error?
    private var dismissalGateClosed = false
    private var dismissalGateWaiters: [CheckedContinuation<Void, Never>] = []
    private var dismissalRequestStarted = false
    private var dismissalStartWaiters: [CheckedContinuation<Void, Never>] = []

    init(layout: HomeLayout?) { layoutValue = layout }

    var sectionCalls: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _sectionCalls
    }

    var lastScope: ProfileScope? {
        lock.lock()
        defer { lock.unlock() }
        return _lastScope
    }

    var dismissed: [DismissCall] {
        lock.lock()
        defer { lock.unlock() }
        return _dismissed
    }

    func setSection(_ id: String, to section: HomeSection) {
        lock.lock()
        defer { lock.unlock() }
        sections[id] = section
    }

    func setDismissalError(_ error: Error?) {
        lock.lock()
        defer { lock.unlock() }
        dismissalError = error
    }

    func setSectionError(_ error: Error?) {
        lock.lock()
        defer { lock.unlock() }
        sectionError = error
    }

    /// Holds every dismissal request until `releaseDismissals()` is called, so
    /// a test can overlap a second click while the first PUT is in flight.
    func holdDismissals() {
        lock.lock()
        dismissalGateClosed = true
        dismissalRequestStarted = false
        lock.unlock()
    }

    /// Waits until a dismissal request has reached the client.
    func waitForDismissalRequest() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if dismissalRequestStarted {
                lock.unlock()
                continuation.resume()
            } else {
                dismissalStartWaiters.append(continuation)
                lock.unlock()
            }
        }
    }

    /// Releases every dismissal request held by `holdDismissals()`.
    func releaseDismissals() {
        lock.lock()
        dismissalGateClosed = false
        let pending = dismissalGateWaiters
        dismissalGateWaiters.removeAll()
        lock.unlock()
        pending.forEach { $0.resume() }
    }

    func layout(_ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?) async throws -> HomeLayout {
        lock.lock()
        _lastScope = scope
        let layout = layoutValue
        lock.unlock()
        guard let layout else { throw SiloAPIError.network(URLError(.cannotConnectToHost)) }
        return layout
    }

    func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection {
        lock.lock()
        _sectionCalls.append(sectionID)
        let error = sectionError
        let section = sections[sectionID]
        lock.unlock()
        if let error { throw error }
        guard let section else {
            throw SiloAPIError.malformedProblem(statusCode: 500)
        }
        return section
    }

    func libraries(_ scope: ProfileScope) async throws -> [Library] {
        [Library(id: "1", name: "Movies", kind: .movies)]
    }

    func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws {
        lock.lock()
        let error = dismissalError
        if error == nil {
            _dismissed.append(DismissCall(surface: surface, itemID: itemID, body: body))
        }
        let shouldWait = dismissalGateClosed
        if shouldWait {
            dismissalRequestStarted = true
            let started = dismissalStartWaiters
            dismissalStartWaiters.removeAll()
            lock.unlock()
            started.forEach { $0.resume() }
            await withCheckedContinuation { continuation in
                lock.lock()
                if dismissalGateClosed {
                    dismissalGateWaiters.append(continuation)
                    lock.unlock()
                } else {
                    lock.unlock()
                    continuation.resume()
                }
            }
        } else {
            lock.unlock()
        }
        if let error { throw error }
    }

    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}
}

/// The Continue Watching layout a real Silo server sends: the row's `id` is
/// `default-continue-watching` while its `section_type` is `continue_watching`.
enum DismissFixture {
    static let layout = Data(#"""
    {
      "sections": [
        {"id": "default-continue-watching", "section_type": "continue_watching", "title": "Continue Watching",
         "featured": false, "item_limit": 20, "is_custom": false, "customized": false},
        {"id": "system-next-up", "section_type": "next_up", "title": "Next Up",
         "featured": false, "item_limit": 20, "is_custom": false, "customized": false}
      ],
      "included_sections": [
        {
          "id": "default-continue-watching", "section_type": "continue_watching", "title": "Continue Watching",
          "featured": false, "item_limit": 20, "total_count": 2, "is_custom": false, "customized": false,
          "items": [
            {"content_id": "movie:heat-1995", "type": "movie", "title": "Heat", "year": 1995,
             "position_seconds": 1200.5, "duration_seconds": 10200,
             "progress_updated_at": "2026-01-02T03:04:05.000Z", "item_source": "in_progress",
             "user_state": {"played": false, "is_favorite": false, "in_watchlist": false, "not_interested": false}},
            {"content_id": "episode:severance-s01e02", "type": "episode", "title": "Half Loop",
             "series_title": "Severance", "series_id": "series:severance", "season_number": 1, "episode_number": 2,
             "position_seconds": 300, "duration_seconds": 3240,
             "progress_updated_at": "2026-01-03T04:05:06.000Z", "item_source": "in_progress"}
          ]
        }
      ]
    }
    """#.utf8)

    /// The Continue Watching row after Silo confirmed the movie's dismissal.
    static let refreshedWithoutHeat = Data(#"""
    {"id": "default-continue-watching", "section_type": "continue_watching", "title": "Continue Watching",
     "featured": false, "is_custom": false, "total_count": 1,
     "items": [
       {"content_id": "episode:severance-s01e02", "type": "episode", "title": "Half Loop",
        "series_title": "Severance", "series_id": "series:severance", "season_number": 1, "episode_number": 2,
        "position_seconds": 300, "duration_seconds": 3240,
        "progress_updated_at": "2026-01-03T04:05:06.000Z", "item_source": "in_progress"}
     ]}
    """#.utf8)

    /// A server read that is behind its own write: still lists the movie.
    static let staleStillHasHeat = Data(#"""
    {"id": "default-continue-watching", "section_type": "continue_watching", "title": "Continue Watching",
     "featured": false, "is_custom": false, "total_count": 2,
     "items": [
       {"content_id": "movie:heat-1995", "type": "movie", "title": "Heat", "year": 1995,
        "position_seconds": 1200.5, "duration_seconds": 10200,
        "progress_updated_at": "2026-01-02T03:04:05.000Z", "item_source": "in_progress"},
       {"content_id": "episode:severance-s01e02", "type": "episode", "title": "Half Loop",
        "series_title": "Severance", "series_id": "series:severance", "season_number": 1, "episode_number": 2,
        "position_seconds": 300, "duration_seconds": 3240,
        "progress_updated_at": "2026-01-03T04:05:06.000Z", "item_source": "in_progress"}
     ]}
    """#.utf8)

    static let nextUpOneCard = Data(#"""
    {"id": "system-next-up", "section_type": "next_up", "title": "Next Up", "total_count": 1,
     "items": [{"content_id": "episode:severance-s02e01", "type": "episode", "title": "Hello, Ms. Cobel",
                "series_title": "Severance", "series_id": "series:severance", "season_number": 1, "episode_number": 1}]}
    """#.utf8)

    /// The combined Continue Watching row a real server sends with
    /// `ui.next_up_mode: combined`: besides the in-progress movie and
    /// episode, it carries a Next Up episode with `item_source: next_up`,
    /// its `series_id`, and **no** `progress_updated_at` (Next Up episodes have
    /// no progress row).
    static let combinedLayoutWithNextUp = Data(#"""
    {
      "sections": [
        {"id": "default-continue-watching", "section_type": "continue_watching", "title": "Continue Watching",
         "featured": false, "item_limit": 20, "is_custom": false, "customized": false}
      ],
      "included_sections": [
        {
          "id": "default-continue-watching", "section_type": "continue_watching", "title": "Continue Watching",
          "featured": false, "item_limit": 20, "total_count": 3, "is_custom": false, "customized": false,
          "items": [
            {"content_id": "movie:heat-1995", "type": "movie", "title": "Heat", "year": 1995,
             "position_seconds": 1200.5, "duration_seconds": 10200,
             "progress_updated_at": "2026-01-02T03:04:05.000Z", "item_source": "in_progress"},
            {"content_id": "episode:severance-s01e02", "type": "episode", "title": "Half Loop",
             "series_title": "Severance", "series_id": "series:severance", "season_number": 1, "episode_number": 2,
             "position_seconds": 300, "duration_seconds": 3240,
             "progress_updated_at": "2026-01-03T04:05:06.000Z", "item_source": "in_progress"},
            {"content_id": "episode:andor-s02e01", "type": "episode", "title": "One Year Later",
             "series_title": "Andor", "series_id": "series:andor", "season_number": 2, "episode_number": 1,
             "item_source": "next_up"}
          ]
        }
      ]
    }
    """#.utf8)

    /// The combined row after the Next Up episode's show was dropped: Silo
    /// removes every card of the series from both rows.
    static let combinedRefreshedWithoutNextUp = Data(#"""
    {"id": "default-continue-watching", "section_type": "continue_watching", "title": "Continue Watching",
     "featured": false, "is_custom": false, "total_count": 2,
     "items": [
       {"content_id": "movie:heat-1995", "type": "movie", "title": "Heat", "year": 1995,
        "position_seconds": 1200.5, "duration_seconds": 10200,
        "progress_updated_at": "2026-01-02T03:04:05.000Z", "item_source": "in_progress"},
       {"content_id": "episode:severance-s01e02", "type": "episode", "title": "Half Loop",
        "series_title": "Severance", "series_id": "series:severance", "season_number": 1, "episode_number": 2,
        "position_seconds": 300, "duration_seconds": 3240,
        "progress_updated_at": "2026-01-03T04:05:06.000Z", "item_source": "in_progress"}
     ]}
    """#.utf8)

    /// A card carrying neither a progress stamp nor a series id: neither
    /// dismissal surface can represent it.
    static let layoutWithUnrepresentableCard = Data(#"""
    {"sections": [
       {"id": "default-continue-watching", "section_type": "continue_watching", "title": "Continue Watching",
        "featured": false, "item_limit": 20, "is_custom": false, "customized": false}
     ],
     "included_sections": [
       {"id": "default-continue-watching", "section_type": "continue_watching", "title": "Continue Watching",
        "featured": false, "item_limit": 20, "total_count": 1, "is_custom": false, "customized": false,
        "items": [{"content_id": "movie:mystery", "type": "movie", "title": "Mystery",
                   "item_source": "in_progress"}]}
     ]}
    """#.utf8)

    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) -> T {
        // swiftlint:disable:next force_try
        try! JSONDecoder().decode(type, from: data)
    }
}
