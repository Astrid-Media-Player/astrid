//
//  BroadcastTests.swift
//  AstridTests
//
//  Which version of a scheduled programme plays, and where the channel is in it.
//

import Foundation
import Testing

@testable import Astrid

@Suite("Broadcast versions") @MainActor
struct BroadcastTests {
    private struct File {
        let id: Int
        var resolution = "1080p"
        var seconds = 7200
        var edition = ""
        var parts = 1
    }

    private static let uhd = File(id: 41, resolution: "2160p")

    private func watch(_ files: File...) throws -> WatchState {
        let versions = files.map { file -> [String: Any] in
            ["file_id": String(file.id), "resolution": file.resolution, "duration_seconds": file.seconds,
             "edition_key": file.edition, "presentation_part_total": file.parts,
             "marker_segments": [["start_seconds": file.id, "end_seconds": file.id + 1]]]
        }
        return try WatchState(data: JSONSerialization.data(withJSONObject: [
            "content_id": "movie-1", "type": "movie", "title": "A Title", "versions": versions
        ]))
    }

    private func broadcast(_ file: Int = 41, _ selection: Broadcast.Selection = .preferred, at position: Double = 600) -> Broadcast {
        Broadcast(scheduledFileID: file, selection: selection, livePosition: { position })
    }

    private func plan(_ file: Int, startingAt position: Double) -> PlaybackPlan {
        let base = ReacquireTransport.plan(position: position)
        return PlaybackPlan(
            planID: base.planID, planAttemptKey: base.planAttemptKey, sessionID: base.sessionID,
            expiresAt: base.expiresAt, delivery: base.delivery, stream: base.stream, timeline: base.timeline,
            selectedTracks: base.selectedTracks, effectiveRecipe: base.effectiveRecipe, claims: base.claims,
            subtitle: base.subtitle, subtitleFidelityPolicy: base.subtitleFidelityPolicy,
            availableQualities: base.availableQualities, activeQuality: base.activeQuality,
            degradationWarnings: base.degradationWarnings, decisionReason: base.decisionReason,
            requestedMediaFileID: 41, effectiveMediaFileID: file, source: nil,
            bandwidthLimit: base.bandwidthLimit, mediaTransport: base.mediaTransport,
            playbackMethod: base.playbackMethod, adaptationReasons: base.adaptationReasons)
    }

    // MARK: - The version asked for

    @Test(arguments: [
        (nil, 41), ("original", 41), ("2160p", 41), ("1080p", 42), ("720p", 43), ("480p", 43)
    ] as [(String?, Int)])
    func theSavedQualityChoosesAmongVersionsThatFillTheSlot(quality: String?, file: Int) throws {
        let watch = try watch(Self.uhd, File(id: 42, seconds: 7205), File(id: 43, resolution: "720p", seconds: 7195))
        #expect(broadcast().version(in: watch, quality: quality)?.fileID == file)
    }

    @Test func versionsThatDoNotFillTheSlotAreLeftToTheServer() throws {
        for other in [
            File(id: 42, seconds: 7206), File(id: 42, seconds: 0), File(id: 42, edition: "directors-cut"), File(id: 42, parts: 2)
        ] {
            #expect(broadcast().version(in: try watch(Self.uhd, other), quality: "1080p")?.fileID == 41)
        }
    }

    @Test func theScheduledFileIsKeptWhenItMustBe() throws {
        let watch = try watch(Self.uhd, File(id: 42))
        #expect(broadcast(41, .scheduled).version(in: watch, quality: "1080p")?.fileID == 41)
        #expect(broadcast(41, .pinned).version(in: watch, quality: "1080p")?.fileID == 41)
        // A file this profile may not open is not stood in for.
        #expect(broadcast(99).version(in: watch, quality: "1080p") == nil)
    }

    @Test func anotherVersionEndsWithTheSlot() throws {
        let watch = try watch(Self.uhd, File(id: 42, seconds: 7204), File(id: 43, seconds: 7196))
        let longer = try #require(watch.version(42)), shorter = try #require(watch.version(43))
        #expect(broadcast().startPosition(in: longer, of: watch) == 604)
        #expect(broadcast().startPosition(in: shorter, of: watch) == 596)
        #expect(broadcast(at: 1).startPosition(in: shorter, of: watch) == 0)
    }

    @Test func onlyAPinnedFileForbidsAlternates() async throws {
        let watch = try watch(Self.uhd, File(id: 42, seconds: 7204))
        let quality = EffectiveSettingValue(
            key: "playback.preferred_quality", value: .string("1080p"), source: "profile", scope: "profile")
        let client = FakePlaybackClient(
            watch: watch, capabilities: PlaybackStartingTests.capabilities, effective: EffectiveSettings(items: [quality]))
        func body(_ selection: Broadcast.Selection) async throws -> [String: Any] {
            try await PlaybackStarter(client: client).prepare(
                itemID: "movie-1", scope: PlaybackStartingTests.scope, attemptID: "attempt-abcdefgh",
                capabilitiesProbe: PlaybackStartingTests.probe, broadcast: broadcast(41, selection)
            ).startRequest.encoded()
        }
        let chosen = try await body(.preferred)
        #expect(chosen["file_id"] as? String == "42" && chosen["start_position"] as? Double == 604)
        #expect(chosen["allow_alternate_versions"] == nil)
        #expect(chosen["quality_preference"] as? String == "1080p")
        let pinned = try await body(.pinned)
        #expect(pinned["file_id"] as? String == "41" && pinned["start_position"] as? Double == 600)
        #expect(pinned["allow_alternate_versions"] as? Bool == false)
        for body in [chosen, pinned] {
            #expect(body["origin"] as? String == "tv" && body["progress_persistence"] as? String == "client")
        }
    }

    // MARK: - The version that plays

    @Test func anOlderServerIsKnownByAPositionItDidNotMove() throws {
        let watch = try watch(Self.uhd, File(id: 42, seconds: 6600), File(id: 43, seconds: 7203))
        func isAligned(_ file: Int, _ position: Double, from start: Double) -> Bool {
            Broadcast.isAligned(plan(file, startingAt: position), requested: 41, at: start, in: watch)
        }
        #expect(isAligned(42, 2_400, from: 3_000))
        #expect(isAligned(42, 0, from: 300))
        #expect(!isAligned(42, 3_000, from: 3_000))
        #expect(!isAligned(42, 300, from: 300))
        // The version asked for, one that fills the slot, and one nobody knows.
        #expect(isAligned(41, 3_000, from: 3_000) && isAligned(43, 3_000, from: 3_000) && isAligned(77, 3_000, from: 3_000))
    }

    @Test func theChannelsPositionFollowsTheVersion() throws {
        let program = try #require(try LiveTVFixture.decode(TVTune.self, "tv_tune_on_air").program)
        let now = Date(timeIntervalSince1970: 1_767_377_045)
        var clock = ChannelClock(playKey: 1, onAir: ChannelTuner.OnAir(
            fileID: 41, mediaItemID: "movie-1", startPositionSeconds: 100,
            slotEndsAt: now.addingTimeInterval(7_100), program: program, receivedAt: now))
        #expect(clock.position(at: now) == 100)
        clock.follow(shift: 60, at: now)
        #expect(clock.position(at: now.addingTimeInterval(5)) == 165)
        // Joined before it is due: it starts at 0 and stays that far ahead.
        clock.follow(shift: -300, at: now)
        #expect(clock.position(at: now) == 0)
        #expect(clock.position(at: now.addingTimeInterval(500)) == 500)
        // The server moves the viewer by the difference, lead included.
        clock.follow(shift: 0, at: now.addingTimeInterval(500))
        #expect(clock.position(at: now.addingTimeInterval(500)) == 800)
    }

    @Test func aPlanForAnotherVersionMovesLiveAndItsMarkers() async throws {
        let client = LiveTVTestClient(), stage = PlaybackStage()
        let document = try watch(Self.uhd, File(id: 42, seconds: 6600))
        let program = try LiveTVFixture.decode(TVTune.self, "tv_tune_on_air").program
        client.watch = { document }
        client.tune = { _ in
            TVTune(status: "on_air", serverTime: TVInstant(.now), lineupRevision: "a", fileID: "41", mediaItemID: "movie-1",
                   startPositionSeconds: 3_000, slotEndAt: TVInstant(.now.addingTimeInterval(4_200)), program: program)
        }
        let channel = ChannelPlayback(
            channelID: "ch-000", filter: TVListFilter(), stage: stage, client: client,
            scope: { LiveTVTestClient.scope }, capability: { TVCapability(state: "available", allowed: true) })
        channel.watch("ch-000")
        await waitUntil { stage.session != nil }
        let model = try #require(stage.model)
        let before = try #require(channel.info.livePosition?())
        model.update(plan: plan(42, startingAt: 2_400))
        let after = try #require(channel.info.livePosition?())
        #expect(abs(before - after - 600) < 5)
        #expect(channel.info.markers.map(\.start) == [42])
        stage.stop()
    }

    @Test func aNewAttemptGoesBackToTheFileItAsksFor() throws {
        let model = PlayerModel(title: "", subtitle: nil, itemID: "movie-1")
        let engine = PlaybackEngineRouter(scriptedEngine: SessionEngine())
        let transport = PlaybackAPIClient(baseURL: LiveTVTestClient.baseURL, profileID: "p1", accessToken: "token")
        let capabilities = PlaybackConnectionInterruptionTests.capabilities
        let context = PlaybackConnectionInterruptionTests.context
        let session = PlayerSession(
            model: model, engine: engine,
            coordinator: PlaybackCoordinator(transport: transport, engine: engine, mediaBaseURL: LiveTVTestClient.baseURL),
            nowPlaying: PlayerNowPlaying(), installationID: "install-1", transport: transport,
            capabilities: capabilities, playbackContext: context)
        session.originalWatch = try watch(Self.uhd, File(id: 42, seconds: 6600))
        model.update(plan: plan(42, startingAt: 2_400))
        var request = StartRequest(
            installationID: "install-1", fileID: 41, profileID: "p1", playbackAttemptID: "a", clientFeatures: [],
            qualityPreference: nil, subtitleFidelityPreference: .preserve, startPositionSeconds: 3_000,
            progressPersistence: .client, audioTrack: nil, subtitleTrack: nil, metered: nil,
            bandwidthEstimateKbps: nil, bandwidthEstimateSource: nil, capabilities: capabilities, playbackContext: context)
        #expect(session.requestedFilePosition(2_500, of: request) == 2_500)
        request.isBroadcast = true
        #expect(session.requestedFilePosition(2_500, of: request) == 3_100)
    }

    // MARK: - Starts that do not play

    @Test func eachFailureHasItsOwnNextStep() {
        typealias Outcome = ChannelPlayback.StartOutcome
        let refused = PlaybackTerminal(reason: "no_alternate_version", message: "raw server words", isRetryable: false)
        #expect(Outcome(.transport(.mediaUnavailable), wasScheduledFile: false) == .startScheduledFile)
        #expect(Outcome(.transport(.mediaUnavailable), wasScheduledFile: true) == .retry(notBefore: 0))
        #expect(Outcome(.transport(.dependencyUnavailable(retryAfter: 20)), wasScheduledFile: false) == .retry(notBefore: 20))
        #expect(Outcome(nil, wasScheduledFile: true) == .retry(notBefore: 0))
        guard case .refused(let reason) = Outcome(.refused(refused), wasScheduledFile: false) else {
            return #expect(Bool(false), "not refused")
        }
        #expect(reason.contains("4K") && !reason.contains("raw server words"))
        #expect(ChannelMessage.programRefused(reason).detail.hasPrefix(reason))
        let passing = PlaybackTerminal(reason: "capacity_unavailable", message: nil, isRetryable: true)
        #expect(Outcome(.refused(passing), wasScheduledFile: true) == .retry(notBefore: 0))
    }
}
