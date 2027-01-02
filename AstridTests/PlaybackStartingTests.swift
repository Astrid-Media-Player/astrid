//
//  PlaybackStartingTests.swift
//  AstridTests
//
//  What happens between pressing Play and a player window existing: which file
//  the server's watch state names, and how a plan's URL is resolved.
//

import Foundation
import Testing

@testable import Astrid

struct PlaybackStartingTests {

    @Test
    func titleChoicesAreScopedToTheRequestedFile() async throws {
        let watch = try WatchState(data: Self.watchDocument(
            fileIDs: ["42"], audioTracks: [["language": "en"], ["language": "fr"]]))
        let starter = PlaybackStarter(client: FakePlaybackClient(watch: watch, capabilities: Self.capabilities))
        for file in [42, 43] {
            let request = try await starter.prepare(
                itemID: "movie-1", scope: Self.scope, attemptID: "attempt-abcdefgh",
                capabilitiesProbe: Self.probe, tracks: TitleTrackChoice(fileID: file, audio: 1, subtitle: .off))
            #expect(request.startRequest.audioTrack?.index == (file == 42 ? 1 : nil))
            #expect((request.titleTracks != nil) == (file == 42))
            #expect(request.startRequest.subtitleTrack == nil)
        }
    }

    // MARK: - Watch state

    @Test
    func theWatchStateNamesEveryPlayableFile() throws {
        let watch = try WatchState(data: Self.watchDocument(fileIDs: ["41", "42"]))
        #expect(watch.versions.count == 2)
        #expect(watch.versions.map(\.fileID) == [41, 42])
        // The server lists files in its order of preference; the first wins.
        #expect(watch.preferredVersion?.fileID == 41)
    }

    /// `versions[].audio_tracks` is the selectable audio list a remux or
    /// transcode plan cannot publish; `effective_audio_track_index` is the
    /// zero-based index into it that playback will pick.
    @Test
    func aVersionCarriesItsAudioTracksAndEffectiveSelection() throws {
        let watch = try WatchState(data: Self.watchDocument(
            fileIDs: ["42"],
            audioTracks: [
                ["codec": "eac3", "language": "en", "title": "English 5.1", "default": true, "channels": 6],
                ["codec": "aac", "language": "fr", "title": "French", "default": false, "channels": 2]
            ],
            effectiveAudioTrackIndex: 1))
        let version = try #require(watch.preferredVersion)
        #expect(version.audioTracks.count == 2)
        #expect(version.audioTracks[0].language == "en")
        #expect(version.audioTracks[0].title == "English 5.1")
        #expect(version.audioTracks[0].codec == "eac3")
        #expect(version.audioTracks[0].isDefault)
        #expect(version.audioTracks[0].channels == 6)
        #expect(version.audioTracks[1].language == "fr")
        #expect(version.audioTracks[1].isDefault == false)
        #expect(version.effectiveAudioTrackIndex == 1)
    }

    /// Preparing a start threads the preferred version's audio inventory into
    /// the request, so the session can offer an audio menu on a non-direct plan.
    @Test
    func preparingAStartCarriesTheAudioTracks() async throws {
        let watch = try WatchState(data: Self.watchDocument(
            fileIDs: ["42"],
            audioTracks: [
                ["codec": "eac3", "language": "en", "title": "English 5.1", "default": true, "channels": 6],
                ["codec": "aac", "language": "fr", "title": "French", "default": false, "channels": 2]
            ],
            effectiveAudioTrackIndex: 0))
        let request = try await PlaybackStarter(client: FakePlaybackClient(
            watch: watch, capabilities: Self.capabilities))
            .prepare(itemID: "movie-1", scope: Self.scope, attemptID: "attempt-abcdefgh",
                     capabilitiesProbe: Self.probe)
        #expect(request.audioTracks.count == 2)
        #expect(request.audioTracks[0].language == "en")
        #expect(request.audioTracks[1].language == "fr")
        #expect(request.effectiveAudioTrackIndex == 0)
    }

    /// `file_id` is a string in the watch document and an integer in a start
    /// request. A value that is not one cannot be addressed.
    @Test
    func aFileIdentifierThatIsNotAnIntegerIsNotGuessed() throws {
        let watch = try WatchState(data: Self.watchDocument(fileIDs: ["not-a-number"]))
        let version = try #require(watch.preferredVersion)
        #expect(version.fileID == nil)
        #expect(version.rawFileID == "not-a-number")
    }

    @Test
    func anEpisodeNamesItsSeasonAndEpisode() throws {
        let watch = try WatchState(data: Self.watchDocument(
            fileIDs: ["7"], season: 2, episode: 5, seriesTitle: "The Show"))
        #expect(watch.subtitleLine == "The Show · Season 2 Episode 5")
    }

    @Test
    func thePlayerHeaderNamesTheShowOnce() {
        // The watch state's subtitle line already names the show for an
        // episode, so the header must not prepend the series title again.
        #expect(
            PlayerContextLine.text(seriesTitle: "The Show", subtitle: "The Show · S2E5")
                == "The Show · S2E5"
        )
        // A subtitle that is only the numbering still gets the show's name.
        #expect(PlayerContextLine.text(seriesTitle: "The Show", subtitle: "S2E5") == "The Show · S2E5")
        #expect(PlayerContextLine.text(seriesTitle: "The Show", subtitle: nil) == "The Show")
        #expect(PlayerContextLine.text(seriesTitle: "The Show", subtitle: "  ") == "The Show")
    }

    @Test
    func aMovieHasNoSubtitleLine() throws {
        let watch = try WatchState(data: Self.watchDocument(fileIDs: ["7"]))
        #expect(watch.subtitleLine == nil)
    }

    /// The document is large and grows additively; an unknown member must not
    /// stop it decoding.
    @Test
    func anUnknownMemberDoesNotStopDecoding() throws {
        var document = try #require(
            try JSONSerialization.jsonObject(with: Self.watchDocument(fileIDs: ["7"])) as? [String: Any])
        document["some_future_field"] = ["nested": true]
        let data = try JSONSerialization.data(withJSONObject: document)
        #expect(try WatchState(data: data).preferredVersion?.fileID == 7)
    }

    // MARK: - Preparing a start

    @Test
    func preparingAStartUsesThePreferredFile() async throws {
        let client = FakePlaybackClient(watch: try WatchState(data: Self.watchDocument(fileIDs: ["42", "43"])),
                                        capabilities: Self.capabilities)
        let request = try await PlaybackStarter(client: client).prepare(
            itemID: "movie-1", scope: Self.scope, attemptID: "attempt-abcdefgh",
            capabilitiesProbe: Self.probe)

        #expect(request.startRequest.fileID == 42)
        #expect(request.startRequest.profileID == "profile-1")
        // A Play press leaves the position to the server's saved resume point.
        #expect(request.startRequest.startPositionSeconds == nil)
        // Omission is a request: `start_position` is not echoed.
        #expect(request.startRequest.encoded()["start_position"] == nil)
        #expect(request.startRequest.subtitleFidelityPreference == .preserve)
        #expect(request.title == "A Title")
    }

    @Test func stereoMixKeepsOriginalHEVCAvailableAndCapsServerFallback() async throws {
        let watch = try WatchState(data: Data("""
        {"content_id":"movie-1","type":"movie","title":"A Title","versions":[
          {"file_id":"42","container":"mkv","codec_video":"hevc","codec_audio":"aac",
           "audio_tracks":[{"codec":"aac","channels":8}],"hdr":true,"resolution":"2160p"}]}
        """.utf8))
        let decoder = DecodeCapabilities(videoCodecs: ["hevc"], audioCodecs: ["aac"], containers: ["mkv"])
        let display = PlaybackOutputProbe(maximumEDR: 1, maximumPotentialEDR: 1, referenceEDR: 0,
                                          displayID: "1", isEligibleForHDRPlayback: false)
        let probe = PlaybackCapabilityProbe(decoder: decoder, output: display.output(decoder: decoder),
            appVersion: "1", appBuild: "1", hlsEnabled: true, downmixToStereo: true, aetherAvailable: true)
        let client = FakePlaybackClient(watch: watch, capabilities: Self.capabilities)
        let request = try await PlaybackStarter(client: client).prepare(
            itemID: "movie-1", scope: Self.scope, attemptID: "attempt-abcdefgh", capabilitiesProbe: probe)
        #expect(request.mixesOriginalToStereo)
        let deliveries = request.startRequest.playbackContext.deliveries
        let direct = try #require(deliveries["original_http"])
        #expect(direct.validatedClaims.contains("client_managed_dynamic_range_v1"))
        #expect(direct.encoded()["max_channels"] == nil)
        #expect(direct.maxChannelsByCodec["aac"] == nil)
        #expect(deliveries["hls"]?.maxChannels == 2)
        let other = try WatchState(data: Self.watchDocument(fileIDs: ["43"]))
        let mixed = probe.forVersions(watch.versions + other.versions)
        #expect(mixed.mixesOriginalToStereo)
        #expect(mixed.deliveries(server: Self.capabilities)["original_http"]?.maxChannels == nil)
        for available in [true, false] {
            let alternate = PlaybackCapabilityProbe(decoder: decoder, output: display.output(decoder: decoder),
                appVersion: "1", appBuild: "1", hlsEnabled: true, downmixToStereo: !available,
                aetherAvailable: available).forVersions(watch.versions)
            #expect(!alternate.mixesOriginalToStereo)
            #expect(alternate.deliveries(server: Self.capabilities)["original_http"]?.maxChannels == (available ? nil : 2))
        }
    }

    @Test func preparedStartCarriesNegotiatedCodecListsAndCodecScopedHDRClaim() async throws {
        let watch = try WatchState(data: Data("""
        {"content_id":"movie-1","type":"movie","title":"A Title","versions":[
          {"file_id":"42","container":"mkv","codec_video":"hevc","codec_audio":"aac"}]}
        """.utf8))
        let decoder = DecodeCapabilities(
            videoCodecs: ["hevc", "av1"], audioCodecs: ["aac"], containers: ["mkv", "mp4"])
        let display = PlaybackOutputProbe(
            maximumEDR: 1, maximumPotentialEDR: 1, referenceEDR: 0, displayID: "1",
            isEligibleForHDRPlayback: false)
        let probe = PlaybackCapabilityProbe(
            decoder: decoder, output: display.output(decoder: decoder),
            appVersion: "1", appBuild: "1", hlsEnabled: true, aetherAvailable: true)
        let newer = PlaybackCapabilities(
            installationID: "install-1", revision: nil, state: nil, isAllowed: true,
            protocolVersions: [3],
            features: ["playback_plan_v3", "explicit_codec_lists_v1",
                       "codec_managed_dynamic_range_v1"],
            deliveries: ["original_http"])
        let request = try await PlaybackStarter(
            client: FakePlaybackClient(watch: watch, capabilities: newer)
        ).prepare(
            itemID: "movie-1", scope: Self.scope, attemptID: "attempt-abcdefgh",
            capabilitiesProbe: probe)
        let deliveries = request.startRequest.playbackContext.deliveries
        let direct = try #require(deliveries["original_http"])
        #expect(direct.validatedClaims.contains("client_managed_dynamic_range_hevc_v1"))
        #expect(!direct.validatedClaims.contains("client_managed_dynamic_range_v1"))
        #expect(direct.videoCodecs == ["hevc", "av1"])
        #expect(direct.audioDecodeCodecs == ["aac"])
        let progressive = try #require(deliveries["progressive"])
        #expect(progressive.videoCodecs == ["hevc", "av1"])
        #expect(progressive.audioDecodeCodecs == ["aac"])
        for route in deliveries.values {
            #expect(route.features.contains("explicit_codec_lists_v1"))
        }

        let older = PlaybackCapabilities(
            installationID: "install-1", revision: nil, state: nil, isAllowed: true,
            protocolVersions: [3], features: ["playback_plan_v3"], deliveries: ["original_http"])
        let legacy = try await PlaybackStarter(
            client: FakePlaybackClient(watch: watch, capabilities: older)
        ).prepare(
            itemID: "movie-1", scope: Self.scope, attemptID: "attempt-abcdefgh",
            capabilitiesProbe: probe)
        let legacyDirect = try #require(
            legacy.startRequest.playbackContext.deliveries["original_http"])
        #expect(legacyDirect.validatedClaims.contains("client_managed_dynamic_range_v1"))
        #expect(!legacyDirect.validatedClaims.contains("client_managed_dynamic_range_hevc_v1"))
        #expect(legacy.startRequest.playbackContext.deliveries.values.allSatisfy {
            !$0.features.contains("explicit_codec_lists_v1")
        })
    }

    // MARK: - Preferred quality and auto-play-next

    /// `playback.preferred_quality` is read at start and sent as the start's
    /// `quality_preference`, so the plan respects the profile's choice instead
    /// of always assuming Auto.
    @Test
    func thePreferredQualityIsSentAsTheQualityPreference() async throws {
        let watch = try WatchState(data: Self.watchDocument(fileIDs: ["42"]))
        let client = FakePlaybackClient(
            watch: watch, capabilities: Self.capabilities,
            effective: EffectiveSettings(items: [
                EffectiveSettingValue(key: "playback.preferred_quality", value: .string("1080p"), source: "profile", scope: "profile")
            ]))
        let request = try await PlaybackStarter(client: client).prepare(
            itemID: "movie-1", scope: Self.scope, attemptID: "attempt-abcdefgh",
            capabilitiesProbe: Self.probe)
        #expect(request.startRequest.qualityPreference == "1080p")
    }

    /// An unset or `auto` preference is omitted, so the start body sends the
    /// documented `auto` (the meaning of "no preference").
    @Test
    func anAutoQualityPreferenceIsOmitted() async throws {
        let watch = try WatchState(data: Self.watchDocument(fileIDs: ["42"]))
        let client = FakePlaybackClient(
            watch: watch, capabilities: Self.capabilities,
            effective: EffectiveSettings(items: [
                EffectiveSettingValue(key: "playback.preferred_quality", value: .string("auto"), source: "profile", scope: "profile")
            ]))
        let request = try await PlaybackStarter(client: client).prepare(
            itemID: "movie-1", scope: Self.scope, attemptID: "attempt-abcdefgh",
            capabilitiesProbe: Self.probe)
        #expect(request.startRequest.qualityPreference == nil)
    }

    /// `playback.auto_play_next` defaults to true when the server sent nothing.
    @Test
    func playbackReadsDeviceSubtitleStyleBrightnessAndSyncBeforeSettingsOpens() async throws {
        let effective = try JSONDecoder().decode(EffectiveSettings.self, from: Data("""
        {"items":[
          {"key":"player.subtitle_sync_ms","value":-1250,"source":"profile_device"},
          {"key":"playback.subtitle_appearance","value":{"fontSize":"small","position":"top"},"source":"profile_device"},
          {"key":"playback.subtitle_brightness","value":{"hdr":40},"source":"profile"}
        ]}
        """.utf8))
        let client = FakePlaybackClient(
            watch: try WatchState(data: Self.watchDocument(fileIDs: ["42"])),
            capabilities: Self.capabilities, effective: effective)
        let request = try await PlaybackStarter(client: client).prepare(
            itemID: "movie-1", scope: Self.scope, attemptID: "attempt-abcdefgh",
            capabilitiesProbe: Self.probe)
        #expect(request.subtitleSyncSeconds == -1.25)
        #expect(request.subtitleAppearance.appearanceScope == "profile_device")
        #expect(request.subtitleAppearance.appearance.fontSize == "small")
        #expect(request.subtitleAppearance.appearance.position == "top")
        #expect(request.subtitleAppearance.appearance.backgroundOpacity == 75)
        #expect(request.subtitleAppearance.brightness.hdr == 40)
        #expect(request.subtitleAppearance.brightness.sdr == 100)
    }

    @Test
    func autoPlayNextDefaultsToTrue() async throws {
        let watch = try WatchState(data: Self.watchDocument(fileIDs: ["42"]))
        let client = FakePlaybackClient(watch: watch, capabilities: Self.capabilities)
        let request = try await PlaybackStarter(client: client).prepare(
            itemID: "movie-1", scope: Self.scope, attemptID: "attempt-abcdefgh",
            capabilitiesProbe: Self.probe)
        #expect(request.autoPlayNext == true)
    }

    /// Turning `playback.auto_play_next` off is carried to the request, so the
    /// shell does not advance to the next episode.
    @Test
    func autoPlayNextOffIsCarriedToTheRequest() async throws {
        let watch = try WatchState(data: Self.watchDocument(fileIDs: ["42"]))
        let client = FakePlaybackClient(
            watch: watch, capabilities: Self.capabilities,
            effective: EffectiveSettings(items: [
                EffectiveSettingValue(key: "playback.auto_play_next", value: .bool(false), source: "profile", scope: "profile")
            ]))
        let request = try await PlaybackStarter(client: client).prepare(
            itemID: "movie-1", scope: Self.scope, attemptID: "attempt-abcdefgh",
            capabilitiesProbe: Self.probe)
        #expect(request.autoPlayNext == false)
    }

    /// The Skip Back interval comes from Silo's effective settings, not from a
    /// constant in the player.
    @Test
    func videoSkipIntervalsReadTheEffectiveValuesAndDefaults() async throws {
        let defaults = EffectiveSettings(items: []).videoSkipIntervals
        #expect(defaults == PlaybackSkipIntervals(backSeconds: 10, forwardSeconds: 30))

        let custom = EffectiveSettings(items: [
            EffectiveSettingValue(key: "player.video_skip_back_seconds", value: .number(45),
                                  source: "profile", scope: "profile"),
            EffectiveSettingValue(key: "player.video_skip_forward_seconds", value: .number(15),
                                  source: "profile", scope: "profile")
        ]).videoSkipIntervals
        #expect(custom == PlaybackSkipIntervals(backSeconds: 45, forwardSeconds: 15))

        let invalid = EffectiveSettings(items: [
            EffectiveSettingValue(key: "player.video_skip_back_seconds", value: .number(0),
                                  source: "profile", scope: "profile"),
            EffectiveSettingValue(key: "player.video_skip_forward_seconds", value: .number(-5),
                                  source: "profile", scope: "profile")
        ]).videoSkipIntervals
        #expect(invalid == defaults)

        let watch = try WatchState(data: Self.watchDocument(fileIDs: ["42"]))
        let client = FakePlaybackClient(
            watch: watch, capabilities: Self.capabilities,
            effective: EffectiveSettings(items: [
                EffectiveSettingValue(key: "player.video_skip_back_seconds", value: .number(30),
                                      source: "profile", scope: "profile")
            ]))
        let request = try await PlaybackStarter(client: client).prepare(
            itemID: "movie-1", scope: Self.scope, attemptID: "attempt-abcdefgh",
            capabilitiesProbe: Self.probe)
        #expect(request.skipIntervals.backSeconds == 30)
        #expect(request.skipIntervals.forwardSeconds == 30)
    }
}

// MARK: - Fixtures

extension PlaybackStartingTests {
    // MARK: - Helpers

    static let scope = ProfileScope(
        baseURL: URL(string: "https://silo.example.com")!,
        accessToken: "token", profileID: "profile-1", profileToken: nil)

    static let capabilities = PlaybackCapabilities(
        installationID: "install-1", revision: nil, state: nil, isAllowed: true,
        protocolVersions: [3], features: ["playback_plan_v3"], deliveries: ["original_http"])

    static let probe = PlaybackCapabilityProbe(
        decoder: DecodeCapabilities(videoCodecs: ["h264"], audioCodecs: ["aac"], containers: ["mp4"]),
        output: PlaybackOutput(hdrDetails: nil, display: nil),
        appVersion: "1", appBuild: "1", hlsEnabled: true)

    static func watchDocument(
        fileIDs: [String],
        episodeID: String? = nil,
        season: Int? = nil,
        episode: Int? = nil,
        seriesTitle: String = "",
        backdrop: String? = nil,
        poster: String? = nil,
        position: Double? = nil,
        duration: Double? = nil,
        played: Bool? = nil,
        lastFileID: String? = nil,
        audioTracks: [[String: Any]] = [],
        effectiveAudioTrackIndex: Int? = nil
    ) throws -> Data {
        var root: [String: Any] = [
            "content_id": episodeID ?? "movie-1",
            "type": episodeID == nil ? "movie" : "episode",
            "title": "A Title",
            "series_title": seriesTitle,
            "subtitles": [],
            "versions": fileIDs.map { id in
                var version: [String: Any] = [
                    "file_id": id,
                    "resolution": "1080p",
                    "codec_video": "h264",
                    "codec_audio": "aac",
                    "hdr": false,
                    "container": "mp4",
                    "file_size": 1000,
                    "duration_seconds": 7200,
                    "bitrate": 8000,
                    "added_at": "2026-01-01T00:00:00Z",
                    "marker_segments": [],
                    "trickplay_available": false
                ]
                if !audioTracks.isEmpty { version["audio_tracks"] = audioTracks }
                if let effectiveAudioTrackIndex { version["effective_audio_track_index"] = effectiveAudioTrackIndex }
                return version
            }
        ]
        if let season { root["season_number"] = season }
        if let episode { root["episode_number"] = episode }
        if let backdrop { root["backdrop_url"] = backdrop }
        if let poster { root["poster_url"] = poster }
        if position != nil || duration != nil || played != nil || lastFileID != nil {
            var userData: [String: Any] = [
                "watched_count": 0, "unplayed_count": 1, "in_progress_count": 1,
                "played": played ?? false
            ]
            if let position { userData["position_seconds"] = position }
            if let duration { userData["duration_seconds"] = duration }
            if let lastFileID { userData["last_file_id"] = lastFileID }
            root["user_data"] = userData
        }
        return try JSONSerialization.data(withJSONObject: root)
    }

    static func plan(url: String) -> PlaybackPlan {
        PlaybackPlan(
            planID: "plan:1", planAttemptKey: "v3:k", sessionID: "session-1",
            expiresAt: "2030-01-01T00:00:00Z", delivery: .originalHTTP,
            stream: PlaybackStream(url: url, protocolName: "http_progressive",
                                   container: "mp4", mimeType: "video/mp4",
                                   headers: [:], headerRefresh: .none),
            timeline: PlaybackTimeline(
                sourceStartSeconds: 0, streamOriginSeconds: 0, playerStartSeconds: 0,
                timelineOffsetSeconds: 0, canSeekAnywhere: true,
                seekRestoration: .playerPosition, seekWindowStartSeconds: nil,
                seekWindowEndSeconds: nil),
            selectedTracks: SelectedTracks(audio: nil, subtitle: nil),
            effectiveRecipe: nil, claims: nil,
            subtitle: SubtitleDecision(mode: .off, trackID: nil, artifact: nil,
                                       embedded: nil, hlsRendition: nil, inventory: []),
            subtitleFidelityPolicy: .allowSimplifiedRendering,
            availableQualities: [], activeQuality: nil, degradationWarnings: [],
            decisionReason: "validated_original_playback",
            requestedMediaFileID: 42, effectiveMediaFileID: 42,
            source: nil, bandwidthLimit: nil, mediaTransport: .regular,
            playbackMethod: nil, adaptationReasons: [])
    }
}

final class FakePlaybackClient: PlaybackStarting, @unchecked Sendable {
    let watch: WatchState
    let capabilitiesValue: PlaybackCapabilities
    let effective: EffectiveSettings
    var artworkFallback: PlaybackArtwork?

    init(
        watch: WatchState,
        capabilities: PlaybackCapabilities,
        effective: EffectiveSettings = EffectiveSettings(items: []),
        artworkFallback: PlaybackArtwork? = nil
    ) {
        self.watch = watch
        self.capabilitiesValue = capabilities
        self.effective = effective
        self.artworkFallback = artworkFallback
    }

    func watchState(itemID: String, scope: ProfileScope) async throws -> WatchState { watch }
    func capabilities(scope: ProfileScope) async throws -> PlaybackCapabilities { capabilitiesValue }
    func effectiveSettings(_ scope: ProfileScope) async throws -> EffectiveSettings { effective }
    func nowPlayingArtworkFallback(itemID: String, scope: ProfileScope) async -> PlaybackArtwork? {
        artworkFallback
    }
}
