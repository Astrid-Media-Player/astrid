//
//  PlaybackStartingResumeTests.swift
//  AstridTests
//
//  Starting tests for the resume prompt, the player backdrop artwork and plan
//  media URL resolution.
//

import Foundation
import Testing

@testable import Astrid

extension PlaybackStartingTests {

    // MARK: - Resume prompt

    /// The watch document's `user_data.position_seconds` is the profile's
    /// saved position. It is offered as a resume only past the 30-second grace
    /// and not within 5 seconds of the end; the runtime falls back to the
    /// preferred version when the user data omits it.
    @Test
    func aSavedPositionPastTheGraceIsOfferedAsAResume() throws {
        let watch = try WatchState(data: Self.watchDocument(
            fileIDs: ["42"], position: 754.5, duration: 7200))
        #expect(watch.userData?.positionSeconds == 754.5)
        #expect(watch.userData?.durationSeconds == 7200)
        #expect(watch.savedResumePosition == 754.5)
    }

    @Test
    func aBriefStartOrANearlyEndIsNotOfferedAsAResume() throws {
        // 30 s or less: a brief start is not something to resume into.
        let brief = try WatchState(data: Self.watchDocument(
            fileIDs: ["42"], position: 30, duration: 7200))
        #expect(brief.savedResumePosition == nil)
        // Within 5 s of the end: counts as finished.
        let nearEnd = try WatchState(data: Self.watchDocument(
            fileIDs: ["42"], position: 7196, duration: 7200))
        #expect(nearEnd.savedResumePosition == nil)
        // The version's runtime is the fallback when user_data has none.
        let fallback = try WatchState(data: Self.watchDocument(
            fileIDs: ["42"], position: 7196, duration: nil))
        #expect(fallback.savedResumePosition == nil)
        let resumable = try WatchState(data: Self.watchDocument(
            fileIDs: ["42"], position: 100, duration: nil))
        #expect(resumable.savedResumePosition == 100)
    }

    @Test
    func anItemWithNoUserDataHasNoResume() throws {
        let watch = try WatchState(data: Self.watchDocument(fileIDs: ["42"]))
        #expect(watch.userData == nil)
        #expect(watch.savedResumePosition == nil)
    }

    /// The resume prompt's two choices are explicit start positions: Resume
    /// sends the saved position, Start from Beginning sends `0`, and a title
    /// with no saved point omits the field.
    @Test
    func resumeAndStartFromBeginningSetTheStartPositionExplicitly() async throws {
        let watch = try WatchState(data: Self.watchDocument(
            fileIDs: ["42"], position: 754.5, duration: 7200))
        let client = FakePlaybackClient(watch: watch, capabilities: Self.capabilities)
        let resume = try await PlaybackStarter(client: client).prepare(
            itemID: "movie-1", scope: Self.scope, attemptID: "attempt-1",
            capabilitiesProbe: Self.probe, watch: watch, startPosition: 754.5)
        #expect(resume.startRequest.startPositionSeconds == 754.5)
        #expect(resume.startRequest.encoded()["start_position"] as? Double == 754.5)

        let restart = try await PlaybackStarter(client: client).prepare(
            itemID: "movie-1", scope: Self.scope, attemptID: "attempt-2",
            capabilitiesProbe: Self.probe, watch: watch, startPosition: 0)
        #expect(restart.startRequest.startPositionSeconds == 0)
        #expect(restart.startRequest.encoded()["start_position"] as? Double == 0)
    }

    @Test
    func theResumeRuleAndTimestampFollowTheOfficialClient() {
        #expect(PlaybackResumePoint.position(31, duration: 7200) == 31)
        #expect(PlaybackResumePoint.position(30, duration: 7200) == nil)
        #expect(PlaybackResumePoint.position(nil, duration: 7200) == nil)
        #expect(PlaybackResumePoint.position(.nan, duration: 7200) == nil)
        // Unknown runtime: the end guard cannot apply, the grace still does.
        #expect(PlaybackResumePoint.position(5000, duration: nil) == 5000)
        #expect(PlaybackResumePoint.position(31, duration: 35) == nil)
        #expect(PlaybackResumePoint.timestamp(754.5) == "12:35")
        #expect(PlaybackResumePoint.timestamp(3723) == "1:02:03")
        #expect(PlaybackResumePoint.timestamp(-1) == "0:00")
    }

    @Test
    func anItemWithNoFilesIsRefusedRatherThanStarted() async throws {
        let client = FakePlaybackClient(watch: try WatchState(data: Self.watchDocument(fileIDs: [])),
                                        capabilities: Self.capabilities)
        await #expect(throws: PlaybackStartError.noVersions) {
            _ = try await PlaybackStarter(client: client).prepare(
                itemID: "x", scope: Self.scope, attemptID: "attempt-abcdefgh",
                capabilitiesProbe: Self.probe)
        }
    }

    @Test(arguments: [
        (#"{"state":"not_configured","allowed":false,"protocol_versions":[]}"#, PlaybackStartError.notConfigured),
        (#"{"state":"available","allowed":false,"installation_id":"i","protocol_versions":[3]}"#, .unavailable),
        (#"{"state":"unavailable","allowed":true,"installation_id":"i","protocol_versions":[3]}"#, .unavailable),
        (#"{"state":"unknown","allowed":true,"installation_id":"i","protocol_versions":[3]}"#, .unavailable),
        (#"{"state":"available","allowed":true,"protocol_versions":[3]}"#, .missingInstallationID),
        (#"{"state":"available","allowed":true,"installation_id":"  ","protocol_versions":[3]}"#, .missingInstallationID)
    ])
    func invalidPlaybackCapabilitiesPreventStart(_ document: String, _ expected: PlaybackStartError) async throws {
        let client = FakePlaybackClient(
            watch: try WatchState(data: Self.watchDocument(fileIDs: ["7"])),
            capabilities: try PlaybackContractDecoder.decodeCapabilities(Data(document.utf8)))
        await #expect(throws: expected) {
            _ = try await PlaybackStarter(client: client).prepare(
                itemID: "x", scope: Self.scope, attemptID: "attempt-abcdefgh",
                capabilitiesProbe: Self.probe)
        }
    }

    @Test
    func aServerWithoutThePlaybackContractIsRefused() async throws {
        let client = FakePlaybackClient(
            watch: try WatchState(data: Self.watchDocument(fileIDs: ["7"])),
            capabilities: PlaybackCapabilities(
                installationID: "i", revision: nil, state: nil, isAllowed: true,
                protocolVersions: [2], features: [], deliveries: []))
        await #expect(throws: PlaybackStartError.protocolUnsupported) {
            _ = try await PlaybackStarter(client: client).prepare(
                itemID: "x", scope: Self.scope, attemptID: "attempt-abcdefgh",
                capabilitiesProbe: Self.probe)
        }
    }

    // MARK: - Artwork for the player backdrop

    /// `getWatchState` publishes the title's own artwork. The player shows it
    /// behind its spinner while the media is being prepared.
    @Test
    func theWatchStateCarriesTheTitlesArtwork() throws {
        let watch = try WatchState(data: Self.watchDocument(
            fileIDs: ["42"],
            backdrop: "/api/v2/artwork/backdrop/heat.jpg?exp=1&sig=abc",
            poster: "/api/v2/artwork/poster/heat.jpg?exp=1&sig=def"),
            baseURL: Self.scope.baseURL)
        #expect(watch.backdropURL?.absoluteString
                == "https://silo.example.com/api/v2/artwork/backdrop/heat.jpg?exp=1&sig=abc")
        #expect(watch.posterURL?.path == "/api/v2/artwork/poster/heat.jpg")
        // The wide backdrop is preferred; the poster is the fallback.
        #expect(watch.playerBackdropURL == watch.backdropURL)
    }

    @Test
    func thePosterStandsInWhenThereIsNoBackdrop() throws {
        let watch = try WatchState(data: Self.watchDocument(
            fileIDs: ["42"], poster: "https://cdn.example/art/poster.jpg"),
            baseURL: Self.scope.baseURL)
        #expect(watch.backdropURL == nil)
        // An absolute object-storage link is kept as issued.
        #expect(watch.posterURL?.absoluteString == "https://cdn.example/art/poster.jpg")
        #expect(watch.playerBackdropURL == watch.posterURL)
    }

    @Test
    func aTitleWithoutArtworkHasNoBackdrop() throws {
        let watch = try WatchState(data: Self.watchDocument(fileIDs: ["42"]),
                                   baseURL: Self.scope.baseURL)
        #expect(watch.backdropURL == nil)
        #expect(watch.posterURL == nil)
        #expect(watch.playerBackdropURL == nil)
        #expect(watch.nowPlayingArtwork == nil)
    }

    /// The system Now Playing panel shows the poster when the server has one,
    /// else the backdrop.
    @Test
    func theNowPlayingArtworkPrefersThePosterAndFallsBackToTheBackdrop() throws {
        let both = try WatchState(data: Self.watchDocument(
            fileIDs: ["42"],
            backdrop: "/api/v2/artwork/backdrop/heat.jpg",
            poster: "/api/v2/artwork/poster/heat.jpg"),
            baseURL: Self.scope.baseURL)
        let poster = try #require(URL(string: "https://silo.example.com/api/v2/artwork/poster/heat.jpg"))
        let backdrop = try #require(URL(string: "https://silo.example.com/api/v2/artwork/backdrop/heat.jpg"))
        #expect(both.nowPlayingArtwork == PlaybackArtwork(
            url: poster, kind: .poster))
        let backdropOnly = try WatchState(data: Self.watchDocument(
            fileIDs: ["42"], backdrop: "/api/v2/artwork/backdrop/heat.jpg"),
            baseURL: Self.scope.baseURL)
        #expect(backdropOnly.nowPlayingArtwork == PlaybackArtwork(
            url: backdrop, kind: .backdrop))
    }

    /// Preparing a start carries the artwork to the player, so the window can
    /// show it as soon as it opens.
    @Test
    func preparingAStartCarriesTheBackdrop() async throws {
        let client = FakePlaybackClient(
            watch: try WatchState(data: Self.watchDocument(
                fileIDs: ["42"], backdrop: "/api/v2/artwork/backdrop/heat.jpg"),
                baseURL: Self.scope.baseURL),
            capabilities: Self.capabilities)
        let request = try await PlaybackStarter(client: client).prepare(
            itemID: "movie-1", scope: Self.scope, attemptID: "attempt-abcdefgh",
            capabilitiesProbe: Self.probe)
        #expect(request.backdropURL?.absoluteString
                == "https://silo.example.com/api/v2/artwork/backdrop/heat.jpg")
    }

    @Test
    func preparingAStartCarriesTheNowPlayingArtwork() async throws {
        let client = FakePlaybackClient(
            watch: try WatchState(data: Self.watchDocument(
                fileIDs: ["42"],
                backdrop: "/api/v2/artwork/backdrop/heat.jpg",
                poster: "/api/v2/artwork/poster/heat.jpg"),
                baseURL: Self.scope.baseURL),
            capabilities: Self.capabilities)
        let request = try await PlaybackStarter(client: client).prepare(
            itemID: "movie-1", scope: Self.scope, attemptID: "attempt-abcdefgh",
            capabilitiesProbe: Self.probe)
        let poster = try #require(URL(string: "https://silo.example.com/api/v2/artwork/poster/heat.jpg"))
        #expect(request.artwork == PlaybackArtwork(
            url: poster, kind: .poster))
    }

    /// A watch document without artwork falls back to the catalog detail's.
    @Test
    func missingWatchArtworkFallsBackToTheCatalogDetail() async throws {
        let fallbackURL = try #require(URL(string: "https://silo.example.com/api/v2/artwork/poster/fallback.jpg"))
        let fallback = PlaybackArtwork(
            url: fallbackURL, kind: .poster)
        let client = FakePlaybackClient(
            watch: try WatchState(data: Self.watchDocument(fileIDs: ["42"]),
                                  baseURL: Self.scope.baseURL),
            capabilities: Self.capabilities,
            artworkFallback: fallback)
        let request = try await PlaybackStarter(client: client).prepare(
            itemID: "movie-1", scope: Self.scope, attemptID: "attempt-abcdefgh",
            capabilitiesProbe: Self.probe)
        #expect(request.artwork == fallback)

        let withoutArtwork = FakePlaybackClient(
            watch: try WatchState(data: Self.watchDocument(fileIDs: ["42"]),
                                  baseURL: Self.scope.baseURL),
            capabilities: Self.capabilities)
        let bare = try await PlaybackStarter(client: withoutArtwork).prepare(
            itemID: "movie-1", scope: Self.scope, attemptID: "attempt-abcdefgh",
            capabilitiesProbe: Self.probe)
        #expect(bare.artwork == nil)
    }

    // MARK: - Plan media URLs (§4.2)

    @Test
    func aRelativePlanURLResolvesAgainstTheServer() throws {
        let plan = Self.plan(url: "/api/v2/stream/session-1?seek=12")
        let resolved = try #require(
            PlaybackCoordinator.mediaURL(for: plan, baseURL: URL(string: "https://silo.example.com")!))
        #expect(resolved.absoluteString == "https://silo.example.com/api/v2/stream/session-1?seek=12")
    }

    /// A relative URL on a server behind a reverse proxy keeps the prefix.
    @Test
    func aRelativePlanURLKeepsAProxyPrefix() throws {
        let plan = Self.plan(url: "/api/v2/stream/session-1")
        let resolved = try #require(
            PlaybackCoordinator.mediaURL(for: plan, baseURL: URL(string: "https://example.com/silo")!))
        #expect(resolved.path == "/silo/api/v2/stream/session-1")
    }

    /// A plan may hand back an absolute, self-authorising URL. It is replayed as
    /// issued: the client never composes a media URL (§4.2).
    @Test
    func anAbsolutePlanURLIsReplayedAsIssued() throws {
        let url = "https://node.example.net/stream/transcode/tok/master.m3u8?st=abc"
        let resolved = try #require(
            PlaybackCoordinator.mediaURL(for: Self.plan(url: url),
                                         baseURL: URL(string: "https://silo.example.com")!))
        #expect(resolved.absoluteString == url)
    }
}
