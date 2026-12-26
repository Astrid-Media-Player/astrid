//
//  SeasonalDecorationTests.swift
//  AstridTests
//
//  The seasonal calendar's boundaries, and when the session controller reports
//  a decoration to the hosted interface: the setting, the changing date and
//  the player.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

@Suite("Seasonal calendar")
struct SeasonalCalendarTests {
    private static let utc = TimeZone.gmt

    private static func date(_ month: Int, _ day: Int, hour: Int = 12, minute: Int = 0) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return try #require(calendar.date(from: DateComponents(
            year: 2026, month: month, day: day, hour: hour, minute: minute)))
    }

    @Test(arguments: [
        ("10-24", nil), ("10-25", .halloween), ("10-31", .halloween), ("11-01", nil),
        ("11-30", nil), ("12-01", .christmas), ("12-26", .christmas), ("12-27", nil),
        ("12-30", nil), ("12-31", .newYear), ("01-01", .newYear), ("01-02", .newYear),
        ("01-03", nil), ("07-01", nil)
    ] as [(String, SeasonalDecoration?)])
    func seasonsIncludeTheirFirstAndLastDays(monthDay: String, expected: SeasonalDecoration?) throws {
        let parts = monthDay.split(separator: "-").compactMap { Int($0) }
        let start = try Self.date(parts[0], parts[1], hour: 0)
        let end = try Self.date(parts[0], parts[1], hour: 23, minute: 59)
        #expect(Season.decoration(on: start, timeZone: Self.utc) == expected)
        #expect(Season.decoration(on: end, timeZone: Self.utc) == expected)
    }

    @Test
    func theLocalDayDecides() throws {
        // Midday in UTC on 30 November is already 1 December in Kiritimati (UTC+14).
        let instant = try Self.date(11, 30)
        let kiritimati = try #require(TimeZone(identifier: "Pacific/Kiritimati"))
        #expect(Season.decoration(on: instant, timeZone: Self.utc) == nil)
        #expect(Season.decoration(on: instant, timeZone: kiritimati) == .christmas)
    }

    @Test
    func seasonsNeverOverlap() {
        for month in 1...12 {
            for day in 1...31 {
                let matches = Season.all.filter { $0.contains(Season.Day(month: month, day: day)) }
                #expect(matches.count <= 1, "\(month)/\(day)")
            }
        }
    }
}

/// Serialized: every controller observes the shared `NotificationCenter`.
@MainActor
@Suite("Seasonal decorations", .serialized)
struct SeasonalDecorationControllerTests {
    @MainActor
    private final class Harness {
        let controller: WebSessionController
        /// The decoration carried by each `app.stateChanged` event.
        private(set) var reported: [SeasonalDecoration?] = []
        var now: Date

        init(defaults: UserDefaults, now: Date) throws {
            let container = try ModelContainer(
                for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            self.now = now
            controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
            controller.localPreferences = defaults
            controller.seasonalDate = { [weak self] in self?.now ?? now }
            controller.emitSnapshotIfChanged()
            controller.emit = { [weak self] event, payload in
                guard event == WebBridgeEvents.stateChanged,
                      let snapshot = try? payload?.decode(WebAppStateSnapshot.self) else { return }
                self?.reported.append(snapshot.seasonalDecoration)
            }
        }
    }

    private func withHarness(on date: Date, _ body: (Harness, UserDefaults) async throws -> Void) async throws {
        let suite = "astrid.tests.seasonal.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let harness = try Harness(defaults: defaults, now: date)
        defer { harness.controller.stop() }
        try await body(harness, defaults)
    }

    private func localDate(_ month: Int, _ day: Int) throws -> Date {
        try #require(Calendar(identifier: .gregorian).date(
            from: DateComponents(year: 2026, month: month, day: day, hour: 12)))
    }

    @Test
    func theSwitchIsLocalAndOnByDefault() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let initial = WebPreferenceItem.seasonalDecorations(defaults: defaults)
        #expect(initial.value == .bool(true))
        #expect(initial.defaultValue == .bool(true))
        #expect(initial.writeScope == "client_local")
        #expect(!initial.isSet)
        #expect(WebPreferenceItem.isLocalKey(initial.key))
        #expect(WebPreferenceItem.localAppearance(defaults: defaults).contains(initial))
        defaults.set(false, forKey: initial.key)
        let disabled = WebPreferenceItem.seasonalDecorations(defaults: defaults)
        #expect(disabled.value == .bool(false))
        #expect(disabled.isSet)
    }

    @Test
    func turningTheSettingOffRemovesTheDecorationAndPersists() async throws {
        try await withHarness(on: localDate(12, 10)) { harness, defaults in
            let controller = harness.controller
            let model = AccountPreferencesModel(client: HomeClient(), scope: { nil })
            let key = WebPreferenceItem.seasonalDecorationsKey
            #expect(controller.currentSnapshot().seasonalDecoration == .christmas)

            _ = try await controller.handleLocalPreferenceSet(
                key: key, fields: ["value": .bool(false)], model: model)
            #expect(harness.reported == [nil])

            // A later launch reads the same saved choice.
            let relaunched = try Harness(defaults: defaults, now: harness.now)
            defer { relaunched.controller.stop() }
            #expect(relaunched.controller.currentSnapshot().seasonalDecoration == nil)

            _ = try controller.handleLocalPreferenceReset(key: key, model: model)
            #expect(harness.reported == [nil, .christmas])
        }
    }

    @Test(arguments: [
        Notification.Name.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange
    ])
    func seasonsStartAndEndWhileAstridStaysOpen(notification: Notification.Name) async throws {
        try await withHarness(on: localDate(11, 30)) { harness, _ in
            for (month, day) in [(12, 1), (12, 2), (12, 27), (12, 31)] {
                harness.now = try localDate(month, day)
                NotificationCenter.default.post(name: notification, object: nil)
                await drainMainQueue()
            }
            // 2 December changes nothing, so it reports nothing.
            #expect(harness.reported == [.christmas, nil, .newYear])

            harness.controller.stop()
            // Stopping the player queues one last playback update.
            await drainMainQueue()
            harness.now = try localDate(1, 3)
            NotificationCenter.default.post(name: notification, object: nil)
            await drainMainQueue()
            #expect(harness.reported.count == 3)
        }
    }

    @Test
    func nothingIsDrawnWhileThePlayerIsOnScreen() async throws {
        try await withHarness(on: localDate(10, 31)) { harness, _ in
            let playback = harness.controller.playback
            #expect(harness.controller.currentSeasonalDecoration == .halloween)

            _ = playback.prepare(watch: try WatchState(data: Data("{}".utf8)), itemID: "movie:1")
            #expect(playback.mode == .full)
            #expect(harness.controller.currentSeasonalDecoration == nil)
            await waitUntil { harness.reported == [nil] }

            playback.minimise()
            #expect(playback.mode == .mini)
            #expect(harness.controller.currentSeasonalDecoration == nil)

            playback.stop()
            await waitUntil { harness.reported == [nil, .halloween] }
            #expect(harness.reported == [nil, .halloween])
        }
    }

    /// Lets the main queue deliver the notification observer's callback.
    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
