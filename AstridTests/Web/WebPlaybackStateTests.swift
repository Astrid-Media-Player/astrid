//
//  WebPlaybackStateTests.swift
//  AstridTests
//
//  The additive playback bridge hook: mapping `PlayerModel`'s published state
//  (PLAYBACK.md §4.1) into the `WebPlaybackStateSnapshot` the frontend receives.
//  No playback file is modified; the mapping lives in Astrid/Web/WebPlaybackState.swift.
//

import Foundation
import Observation
import os
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct WebPlaybackStateTests {
    @Test
    func timingPreferencesRoundTripAndRejectUnknownValues() async throws {
        let name = "astrid.tests.timing.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let container = try ModelContainer(
            for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        controller.playback.timingStore = PlayerTimingStore(defaults: defaults)
        let initial = try await controller.handlePlaybackCommand("playback.getTiming", [:])
        #expect(initial == .object(["controls": .string("normal"), "countdown": .string("standard")]))
        let fields: [String: WebJSON] = ["controls": .string("extended"), "countdown": .string("manual")]
        let saved = try await controller.handlePlaybackCommand("playback.setTiming", fields)
        #expect(saved == .object(fields))
        await #expect(throws: WebBridgeError.self) {
            try await controller.handlePlaybackCommand("playback.setTiming", ["controls": .string("bad"), "countdown": .string("standard")])
        }
        #expect(PlayerTimingStore(defaults: defaults).value == PlayerTiming(controls: .extended, countdown: .manual))
    }

    @Test
    func settingsVolumeWorksWithoutPlayback() async throws {
        let name = "astrid.tests.volume.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let container = try ModelContainer(
            for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        let store = PlayerVolumeStore(defaults: defaults)
        controller.playback.volumeStore = store
        store.save(volume: 0.8, isMuted: true)
        let muted = try await controller.handlePlaybackCommand(WebBridgeCommands.playbackGetVolume, [:])
        #expect(muted == .number(0))
        #expect(store.volume == 0.8)

        let command = WebBridgeCommands.playbackSetVolume
        _ = try await controller.handlePlaybackCommand(command, ["volume": .number(0.42)])
        let level = try await controller.handlePlaybackCommand(WebBridgeCommands.playbackGetVolume, [:])
        #expect(level == .number(0.42))
        #expect(!store.isMuted)
        #expect(PlayerVolumeStore(defaults: defaults).restored().volume == 0.42)
        #expect(throws: WebBridgeError.self) {
            try controller.handlePlaybackTransport(command, payload: ["volume": .number(2)])
        }
        #expect(store.volume == 0.42)
        #expect(controller.playback.session == nil)
    }

    @Test
    func mapsIdentityAndPosition() {
        let model = PlayerModel(
            title: "The Movie",
            subtitle: "S1 E1",
            seriesTitle: "The Series",
            itemID: "item-1",
            seriesID: "series-1"
        )
        model.update(stage: .playing)
        model.update(positionSeconds: 42.5)
        model.update(isPlaying: true)

        let snapshot = WebPlaybackStateSnapshot(model: model, mode: .full)

        #expect(snapshot.schema == "playback.state.v1")
        #expect(snapshot.mode == .full)
        #expect(snapshot.stage == .playing)
        #expect(snapshot.title == "The Movie")
        #expect(snapshot.subtitle == "S1 E1")
        #expect(snapshot.seriesTitle == "The Series")
        #expect(snapshot.itemID == "item-1")
        #expect(snapshot.seriesID == "series-1")
        #expect(snapshot.positionSeconds == 42.5)
        #expect(snapshot.isPlaying == true)
    }

    /// Following the playhead would wake the page several times a second for
    /// values the native player draws itself.
    @Test
    func onlyChangesThePageShowsAreFollowed() {
        let model = PlayerModel(title: "Film", subtitle: nil)
        model.durationSeconds = 120
        #expect(!isFollowed(model) { model.update(positionSeconds: 42) })
        #expect(!isFollowed(model) { model.update(bufferedAheadSeconds: 9) })
        #expect(isFollowed(model) { model.volume = 0.3 })
        #expect(isFollowed(model) { model.isMuted = true })
        #expect(isFollowed(model) { model.update(stage: .paused) })
        #expect(isFollowed(model) { model.update(isPlaying: true) })
        #expect(isFollowed(model) { model.show(.connectionLost) })
    }

    private func isFollowed(_ model: PlayerModel, _ change: () -> Void) -> Bool {
        let changed = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            WebSessionController.trackPageFacts(model)
        } onChange: {
            changed.withLock { $0 = true }
        }
        change()
        return changed.withLock { $0 }
    }

    @Test
    func mapsEveryStageToString() {
        let cases: [(PlayerModel.Stage, WebPlaybackStage)] = [
            (.connecting, .connecting),
            (.preparing, .preparing),
            (.buffering, .buffering),
            (.ready, .ready),
            (.playing, .playing),
            (.paused, .paused),
            (.seeking, .seeking),
            (.rebuffering, .rebuffering),
            (.reconnecting, .reconnecting),
            (.recovering, .recovering),
            (.ended, .ended)
        ]
        for (stage, expected) in cases {
            let model = PlayerModel(title: "T", subtitle: nil)
            model.update(stage: stage)
            #expect(WebPlaybackStateSnapshot(model: model, mode: .full).stage == expected)
        }
    }

    @Test
    func mapsFailedStageAndNotice() {
        let model = PlayerModel(title: "T", subtitle: nil)
        let notice = PlaybackNotice(kind: .warning, message: "Subtitles were turned off.", actionLabel: nil)
        model.update(stage: .failed(notice))
        model.show(notice)

        let snapshot = WebPlaybackStateSnapshot(model: model, mode: .mini)

        #expect(snapshot.stage == .failed)
        #expect(snapshot.notice?.kind == .warning)
        #expect(snapshot.notice?.message == "Subtitles were turned off.")
    }

    @Test
    func mapsVolumeMuteAndPlaybackFlags() {
        let model = PlayerModel(title: "T", subtitle: nil)
        model.volume = 0.6
        model.isMuted = true
        model.update(wantsToPlay: false)
        model.update(canRetry: true)
        model.update(hasVideo: true)
        model.update(bufferedAheadSeconds: 3.5)
        model.update(pictureInPicturePossible: true, active: true)

        let snapshot = WebPlaybackStateSnapshot(model: model, mode: .full)

        #expect(snapshot.volume == 0.6)
        #expect(snapshot.isMuted == true)
        #expect(snapshot.wantsToPlay == false)
        #expect(snapshot.canRetry == true)
        #expect(snapshot.hasVideo == true)
        #expect(snapshot.bufferedAheadSeconds == 3.5)
        #expect(snapshot.isPictureInPicturePossible == true)
        #expect(snapshot.isPictureInPictureActive == true)
    }

    @Test
    func mapsSpeed() {
        let model = PlayerModel(title: "T", subtitle: nil)
        model.update(speed: 1.5)

        let snapshot = WebPlaybackStateSnapshot(model: model, mode: .full)

        #expect(snapshot.speed == 1.5)
        // A fresh model defaults to normal speed.
        #expect(WebPlaybackStateSnapshot(model: PlayerModel(title: "T", subtitle: nil), mode: .full).speed == 1.0)
    }

    @Test
    func mapsAudioOptionsAndSelectedAudio() {
        let model = PlayerModel(title: "T", subtitle: nil)
        model.update(audioOptions: [
            AudioTrackOption(index: 0, id: "audio-0", name: "English 5.1", language: "en", isSelected: true),
            AudioTrackOption(index: 1, id: "audio-1", name: "French", language: "fr", isSelected: false)
        ])

        let snapshot = WebPlaybackStateSnapshot(model: model, mode: .full)

        #expect(snapshot.audioOptions.count == 2)
        #expect(snapshot.audioOptions[0].name == "English 5.1")
        #expect(snapshot.audioOptions[0].isSelected == true)
        #expect(snapshot.selectedAudio?.id == "audio-0")
        #expect(snapshot.selectedAudio?.index == 0)
    }

    @Test
    func finishTimeIsNilWhenDurationIsUnknown() {
        let model = PlayerModel(title: "T", subtitle: nil)
        model.update(stage: .playing)
        model.update(positionSeconds: 10)

        let snapshot = WebPlaybackStateSnapshot(model: model, mode: .full)

        #expect(snapshot.durationSeconds == nil)
        #expect(snapshot.finishTime == nil)
    }
}
