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
        private(set) var reported: [WebAppStateSnapshot] = []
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
                self?.reported.append(snapshot)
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
    func preAuthenticationChangesUseTheSamePreferenceAsSettings() async throws {
        try await withHarness(on: localDate(12, 10)) { harness, defaults in
            let controller = harness.controller
            let model = AccountPreferencesModel(client: HomeClient(), scope: { nil })
            let key = WebPreferenceItem.seasonalDecorationsKey
            let enabled = WebSeasonalEffectsState(decoration: .christmas, enabled: true, canDraw: true)
            let disabled = WebSeasonalEffectsState(decoration: .christmas, enabled: false, canDraw: true)
            #expect(controller.currentSnapshot().seasonalEffects == enabled)

            _ = try await controller.handle(
                command: WebBridgeCommands.setSeasonalDecorations, payload: ["value": .bool(false)])
            #expect(harness.reported.map(\.seasonalEffects) == [disabled])
            #expect(harness.reported.last?.stage == .connection)
            #expect(WebPreferenceItem.seasonalDecorations(defaults: defaults).value == .bool(false))

            // A fresh controller reads the same saved choice.
            let relaunched = try Harness(defaults: defaults, now: harness.now)
            defer { relaunched.controller.stop() }
            #expect(relaunched.controller.currentSnapshot().seasonalEffects == disabled)

            _ = try await controller.handleLocalPreferenceSet(
                key: key, fields: ["value": .bool(true)], model: model)
            _ = try await controller.handle(
                command: WebBridgeCommands.setSeasonalDecorations, payload: ["value": .bool(false)])
            _ = try controller.handleLocalPreferenceReset(key: key, model: model)
            #expect(harness.reported.map(\.seasonalEffects) == [disabled, enabled, disabled, enabled])
        }
    }

    @Test
    func theSavedChoiceSurvivesServerAndAuthenticationChanges() async throws {
        try await withHarness(on: localDate(12, 10)) { harness, defaults in
            let controller = harness.controller
            let other = try Harness(defaults: defaults, now: harness.now)
            defer { other.controller.stop() }
            _ = try await controller.handle(
                command: WebBridgeCommands.setSeasonalDecorations, payload: ["value": .bool(false)])
            let store = StubCredentialStore()
            let url = try #require(URL(string: "https://other.test"))
            let signIn = SignInModel(
                flow: SignInFlow(client: StubAuthenticator(), openBrowser: { _ in }),
                baseURL: url, serverID: "other", store: store
            )
            other.controller.signInModel = signIn
            #expect(other.controller.currentSnapshot().stage == .signIn)
            #expect(other.controller.currentSnapshot().seasonalEffects?.enabled == false)
            try store.save(
                StoredCredentials(
                    accessToken: "token", refreshToken: "refresh",
                    account: SignedInAccount(
                        id: "a1", username: "sam", email: "", role: .user, permissions: [],
                        downloadAllowed: true, passwordChangeRequired: false
                    )
                ),
                for: CredentialKey.forServer(at: url)
            )
            await signIn.loadOffer()
            #expect(other.controller.currentSnapshot().stage == .profilePicker)
            #expect(other.controller.currentSnapshot().seasonalEffects?.enabled == false)
            await other.controller.signOut()
            #expect(other.controller.currentSnapshot().stage == .signIn)
            #expect(other.controller.currentSnapshot().seasonalEffects?.enabled == false)
        }
    }

    @Test
    func thePreAuthenticationCommandRejectsInvalidValuesAndScope() async throws {
        try await withHarness(on: localDate(12, 10)) { harness, defaults in
            let invalidPayloads: [[String: WebJSON]] = [
                [:], ["value": .string("false")], ["value": .bool(false), "allDevices": .bool(true)]
            ]
            for payload in invalidPayloads {
                await #expect(throws: WebBridgeError.self) {
                    try await harness.controller.handle(
                        command: WebBridgeCommands.setSeasonalDecorations, payload: payload)
                }
            }
            #expect(WebPreferenceItem.seasonalDecorationsEnabled(in: defaults))
            #expect(harness.reported.isEmpty)
        }
    }

    @Test(arguments: [
        Notification.Name.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange
    ])
    func seasonsStartAndEndWhileAstridStaysOpen(notification: Notification.Name) async throws {
        try await withHarness(on: localDate(11, 30)) { harness, defaults in
            defaults.set(false, forKey: WebPreferenceItem.seasonalDecorationsKey)
            for (month, day) in [(12, 1), (12, 2), (12, 27), (12, 31)] {
                harness.now = try localDate(month, day)
                NotificationCenter.default.post(name: notification, object: nil)
                await drainMainQueue()
            }
            // 2 December changes nothing, so it reports nothing.
            #expect(harness.reported.map { $0.seasonalEffects?.decoration } == [.christmas, nil, .newYear])
            #expect(harness.reported.compactMap { $0.seasonalEffects?.enabled } == [false, false])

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
            #expect(harness.controller.currentSeasonalEffects?.decoration == .halloween)
            #expect(harness.controller.currentSeasonalEffects?.canDraw == true)

            _ = playback.prepare(watch: try WatchState(data: Data("{}".utf8)), itemID: "movie:1")
            #expect(playback.mode == .full)
            #expect(harness.controller.currentSeasonalEffects?.canDraw == false)
            await waitUntil { harness.reported.map { $0.seasonalEffects?.canDraw } == [false] }

            playback.minimise()
            #expect(playback.mode == .mini)
            #expect(harness.controller.currentSeasonalEffects?.canDraw == false)

            playback.stop()
            await waitUntil { harness.reported.last?.seasonalEffects?.canDraw == true }
            #expect(harness.reported.map { $0.seasonalEffects?.canDraw } == [false, true])
        }
    }

    /// Lets the main queue deliver the notification observer's callback.
    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
