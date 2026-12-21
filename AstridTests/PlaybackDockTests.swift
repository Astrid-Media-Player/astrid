import AVFoundation
import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct PlaybackDockTests {
    @Test func dockPreferenceMigratesAndPersistsWithoutChangingRemoteDiscovery() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = ModelConfiguration(url: directory.appending(path: "dock.store"))
        do {
            let old = try ModelContainer(for: Schema(versionedSchema: AstridSchemaV3.self), configurations: [config])
            try PhoneRemoteStore(container: old).save(true)
        }
        func open() throws -> WebSessionController {
            let container = try ModelContainer(for: Schema(versionedSchema: AstridSchemaV4.self),
                                               migrationPlan: AstridMigration.self, configurations: [config])
            return WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        }
        let read = WebBridgeCommands.playbackGetDockProgress
        let write = WebBridgeCommands.playbackSetDockProgress
        do {
            let controller = try open()
            defer { controller.stop() }
            let initial = try await controller.handlePlaybackCommand(read, [:])
            #expect(initial == .object(["enabled": .bool(true)]))
            #expect(throws: WebBridgeError.self) {
                try controller.handleDockProgress(write, ["enabled": .string("false")])
            }
            let disabled = try await controller.handlePlaybackCommand(write, ["enabled": .bool(false)])
            #expect(disabled == .object(["enabled": .bool(false)]))
        }
        let reopened = try open()
        defer { reopened.stop() }
        let saved = try await reopened.handlePlaybackCommand(read, [:])
        #expect(saved == .object(["enabled": .bool(false)]))
        let restored = try await reopened.handlePlaybackCommand(write, ["enabled": .bool(true)])
        #expect(restored == .object(["enabled": .bool(true)]))
        #expect(try reopened.modelContext.fetchCount(FetchDescriptor<DockProgressPreference>()) == 1)
        #expect(try PhoneRemoteStore(container: reopened.modelContext.container).load())
    }

    @Test func dockOnlyShowsKnownProgressForAnOpenTitle() {
        let model = PlayerModel(title: "Film", subtitle: nil)
        #expect(PlaybackDock.percent(for: nil) == nil)
        model.stage = .playing
        model.positionSeconds = 30
        #expect(PlaybackDock.percent(for: model) == nil)
        model.durationSeconds = 120
        #expect(PlaybackDock.percent(for: model) == 25)
        model.stage = .paused
        #expect(PlaybackDock.percent(for: model) == 25)
        model.positionSeconds = 145
        #expect(PlaybackDock.percent(for: model) == 100)
        model.positionSeconds = -1
        #expect(PlaybackDock.percent(for: model) == 0)
        model.positionSeconds = .nan
        #expect(PlaybackDock.percent(for: model) == nil)
        model.positionSeconds = 120
        model.stage = .ended
        #expect(PlaybackDock.percent(for: model) == nil)
    }

    @Test func dockResumeUsesTheProfilesContinueWatchingRow() throws {
        let rows = try JSONDecoder().decode(HomeLayout.self, from: HomeFixture.layoutWithItems).orderedRows
        #expect(PlaybackDock.resumeCard(in: rows)?.id == "movie:heat-1995")
        #expect(PlaybackDock.resumeCard(in: rows.filter { $0.sectionType != "continue_watching" }) == nil)
    }

    @Test func airPlayNeedsAnEligibleNativePlayer() {
        #expect(AirPlayControl.eligiblePlayer(nil) == nil)
        let player = AVPlayer()
        player.allowsExternalPlayback = false
        #expect(AirPlayControl.eligiblePlayer(player) == nil)
        player.allowsExternalPlayback = true
        #expect(AirPlayControl.eligiblePlayer(player) === player)
    }
}
