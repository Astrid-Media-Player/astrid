//
//  PlayerControlsTests.swift
//  AstridTests
//
//  The control surface's own logic: how a time is written, and what the track
//  and quality menus offer.
//

import Foundation
import Testing

@testable import Astrid

@MainActor
struct PlayerControlsTests {
    @Test func decoderStatsAreScopedToTheActiveAetherRoute() {
        let model = PlayerModel(title: "T", subtitle: nil)
        model.update(plan: Self.plan(duration: 100, subtitles: []))
        var settings = LocalPlaybackSettings()
        settings.videoDecoder = "libavcodec VP8 (SW)"
        settings.audioPipeline = "AAC → FLAC"
        model.localPlayback = settings
        let panel = PlayerStatsPanel(model: model, surface: .aether, close: {})
        #expect(panel.clipboardText.contains("libavcodec VP8 (SW)"))
        #expect(panel.clipboardText.contains("AAC → FLAC"))
        let fallback = PlayerStatsPanel(model: model, surface: .avPlayer, close: {})
        #expect(!fallback.clipboardText.contains("libavcodec"))
        model.localPlayback = nil
        #expect(!panel.clipboardText.contains("AAC → FLAC"))
    }

    @Test func audioDelayIsBoundedAndExactlyResettable() {
        var settings = LocalPlaybackSettings()
        #expect(settings.audioDelay == 0)
        settings.setDelaySteps(-100)
        #expect(settings.audioDelay == -2)
        settings.setDelaySteps(100)
        #expect(settings.audioDelay == 2)
        settings.setDelaySteps(1)
        #expect(settings.audioDelay == 0.1)
        settings.setDelaySteps(0)
        #expect(settings.audioDelay == 0)
    }

    // MARK: - VoiceOver

    @Test func scrubberSpeaksThePositionAndLength() {
        let model = PlayerModel(title: "T", subtitle: nil)
        model.update(positionSeconds: 62)
        let position = model.spokenPosition
        #expect(!position.contains(":"))
        #expect(position.contains("1") && position.contains("2"))
        model.update(plan: Self.plan(duration: 5400, subtitles: []))
        #expect(model.spokenPosition.hasPrefix(position))
        #expect(model.spokenPosition.count > position.count)
    }

    // MARK: - The clock

    @Test
    func finishTimeUsesProfileClockAndSpeedAcrossMidnight() {
        let now = Date(timeIntervalSince1970: 23 * 3600 + 55 * 60)
        let model = PlayerModel(title: "T", subtitle: nil)
        model.update(plan: Self.plan(duration: 1800))
        func finish(_ raw: String, speed: Double) -> String? {
            let settings = EffectiveSettings(items: [
                EffectiveSettingValue(key: "ui.time_format", value: .string(raw), source: "profile", scope: "profile")
            ])
            model.speed = speed
            guard let date = model.finishTime(now: now, previewPosition: 600) else { return nil }
            return settings.playerTimeFormat.format(date, locale: Locale(identifier: "en_US"), timeZone: .gmt)
        }
        #expect(finish("24h", speed: 2) == "00:05")
        #expect(finish("12h", speed: 1)?.split(whereSeparator: \.isWhitespace) == ["12:15", "AM"])
        #expect(finish("24h", speed: 0.5) == "00:35")
    }

    @Test
    func finishTimeFallsBackToDeviceAndOmitsInvalidEstimates() {
        let unknown = EffectiveSettingValue(key: "ui.time_format", value: .string("other"), source: nil, scope: nil)
        #expect(EffectiveSettings(items: [unknown]).playerTimeFormat == .auto)
        #expect(EffectiveSettings(items: []).playerTimeFormat == .auto)
        let model = PlayerModel(title: "T", subtitle: nil)
        model.update(plan: Self.plan(duration: 60))
        #expect(model.finishTime(previewPosition: .nan) == nil)
        model.speed = 0
        #expect(model.finishTime() == nil)
    }

    @Test
    func aClockShowsHoursOnlyWhenThereAreHours() {
        #expect(PlayerControls.clock(0) == "0:00")
        #expect(PlayerControls.clock(59) == "0:59")
        #expect(PlayerControls.clock(60) == "1:00")
        #expect(PlayerControls.clock(3599) == "59:59")
        #expect(PlayerControls.clock(3600) == "1:00:00")
        #expect(PlayerControls.clock(7325) == "2:02:05")
    }

    /// A position before a plan's first frame can be slightly negative, and an
    /// unknown duration is not a number. Neither may render as garbage.
    @Test
    func anImpossibleTimeWritesZeroRatherThanNonsense() {
        #expect(PlayerControls.clock(-1) == "0:00")
        #expect(PlayerControls.clock(.nan) == "0:00")
        #expect(PlayerControls.clock(.infinity) == "0:00")
    }

    /// The timeline's right-hand clock counts down from the end, not up to it.
    @Test
    func theRemainingClockCountsDownToTheEnd() {
        #expect(PlayerControls.remaining(position: 0, duration: 60) == "-1:00")
        #expect(PlayerControls.remaining(position: 30, duration: 60) == "-0:30")
        #expect(PlayerControls.remaining(position: 60, duration: 60) == "-0:00")
        // A position past the end never reads as a negative runtime.
        #expect(PlayerControls.remaining(position: 90, duration: 60) == "-0:00")
    }

    // MARK: - The scrubber

    /// Seeking is clamped to the title. A drag past the end must not ask the
    /// server for a position outside the media.
    @Test
    func aSeekIsClampedToTheTitle() {
        let model = PlayerModel(title: "T", subtitle: nil)
        var requested: [Double] = []
        model.onSeek = { requested.append($0) }
        model.update(plan: Self.plan(duration: 100))

        model.seek(toSourcePosition: 140)
        model.seek(toSourcePosition: -5)
        #expect(requested == [100, 0])
    }

    /// Without a known runtime, only the lower bound can be enforced.
    @Test
    func aSeekWithoutAKnownDurationStillRefusesToGoBelowZero() {
        let model = PlayerModel(title: "T", subtitle: nil)
        var requested: [Double] = []
        model.onSeek = { requested.append($0) }
        model.update(plan: Self.plan(duration: nil))

        model.seek(toSourcePosition: -3)
        model.seek(toSourcePosition: 500)
        #expect(requested == [0, 500])
    }

    @Test
    func skippingMovesByTheInterval() {
        let model = PlayerModel(title: "T", subtitle: nil)
        var requested: [Double] = []
        model.onSkip = { requested.append($0) }
        model.update(plan: Self.plan(duration: 100))
        model.update(positionSeconds: 50)

        model.skip(by: 10)
        model.skip(by: -10)
        #expect(requested == [60, 40])
    }

    @Test
    func skipBackUsesTheConfiguredSiloIntervalAndClampsAtTheStart() {
        let model = PlayerModel(title: "T", subtitle: nil)
        var requested: [Double] = []
        model.onSkip = { requested.append($0) }
        model.update(plan: Self.plan(duration: 100))
        model.update(skipIntervals: PlaybackSkipIntervals(backSeconds: 30, forwardSeconds: 45))
        #expect(model.skipBackLabel == "Back 30 seconds")
        #expect(model.skipForwardLabel == "Forward 45 seconds")

        model.update(positionSeconds: 12)
        model.skipBack()
        model.update(positionSeconds: 80)
        model.skipBack()
        model.skipForward()
        #expect(requested == [0, 50, 100])
    }

    /// The scrubber must never be built from the player's own duration (§5).
    @Test
    func theScrubberUsesTheServersDurationOnly() {
        let model = PlayerModel(title: "T", subtitle: nil)
        #expect(model.scrubbableDuration == nil)
        model.update(plan: Self.plan(duration: 7200))
        #expect(model.scrubbableDuration == 7200)
    }

    // MARK: - Finish time

    /// The header says when the title ends, in the Mac's own clock, so a person
    /// can tell at a glance whether to start something.
    @Test
    func theFinishTimeIsTheRemainingRuntimeFromNow() {
        let model = PlayerModel(title: "T", subtitle: nil)
        model.update(plan: Self.plan(duration: 3600))
        model.update(positionSeconds: 600)
        let now = Date(timeIntervalSince1970: 1_000_000)
        let finish = model.finishTime(now: now)
        #expect(finish == now.addingTimeInterval(3000))
    }

    /// A runtime the server does not know gives no finish time: a guessed one
    /// would be worse than none.
    @Test
    func anUnknownRuntimeHasNoFinishTime() {
        let model = PlayerModel(title: "T", subtitle: nil)
        model.update(plan: Self.plan(duration: nil))
        #expect(model.finishTime(now: Date()) == nil)
    }

    @Test
    func aFinishedTitleFinishesNowRatherThanInThePast() {
        let model = PlayerModel(title: "T", subtitle: nil)
        model.update(plan: Self.plan(duration: 100))
        model.update(positionSeconds: 140)
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(model.finishTime(now: now) == now)
    }
}

// MARK: - Track and quality menus

extension PlayerControlsTests {
    @Test
    func theSubtitleMenuOffersEveryTrackPlusOff() {
        let model = PlayerModel(title: "T", subtitle: nil)
        model.update(plan: Self.plan(duration: 100, subtitles: [
            Self.track(id: "file:1:subtitle:0", index: 0, label: "English", delivery: .sidecar),
            Self.track(id: "file:1:subtitle:1", index: 1, label: "French", delivery: .burnInOnly, language: "fr")
        ]))

        let choices = model.subtitleChoices
        #expect(choices.count == 2)
        #expect(choices.map(\.title) == ["English", "French"])
        // A burn-in-only track says what choosing it costs.
        #expect(choices[1].detail == "Your server converts the video to show these")
        #expect(choices[0].detail == nil)
        // Nothing is marked until the player reports a selection.
        #expect(choices.allSatisfy { !$0.isSelected })
    }

    @Test
    func identicalSubtitleLabelsKeepLanguageAndIdentity() {
        let model = PlayerModel(title: "T", subtitle: nil)
        let tracks = [
            Self.track(id: "en", index: 0, label: "SDH", delivery: .sidecar, sdh: true),
            Self.track(id: "fr", index: 1, label: "SDH", delivery: .sidecar, language: "fr", sdh: true)
        ]
        model.update(plan: Self.plan(duration: 100, subtitles: tracks))
        #expect(model.subtitleChoices.map(\.title) == ["English · SDH", "French · SDH"])
        #expect(model.subtitleChoices.map(\.track) == tracks)
    }

    @Test
    func subtitleDetailsKeepAccessibilityAndDeliveryTogether() {
        let model = PlayerModel(title: "T", subtitle: nil)
        let tracks = [
            Self.track(id: "a", index: 0, label: "English", delivery: .sidecar, sdh: true),
            Self.track(id: "b", index: 1, label: "English", delivery: .burnInOnly, sdh: true, forced: true, native: true),
            Self.track(id: "c", index: 2, label: "English", delivery: .burnInOnly, sdh: true),
            Self.track(id: "d", index: 3, label: "English", delivery: .burnInOnly, sdh: true, unavailable: true),
            Self.track(id: "e", index: 4, label: "English (sdh)", delivery: .sidecar, sdh: true)
        ]
        model.update(plan: Self.plan(duration: 100, subtitles: tracks))
        let choices = model.subtitleChoices
        #expect(choices.map(\.track) == tracks)
        #expect(choices.map(\.detail) == [
            "SDH", "Forced · SDH", "SDH · Your server converts the video to show these", "SDH · Unavailable", nil
        ])
    }

    @Test
    func commentaryFilteringProtectsSelectedAndDescriptiveAudio() {
        func hidden(_ name: String, selected: Bool = false, descriptive: Bool = false) -> Bool {
            AudioTrackOption(index: 0, id: "test", name: name, language: "en",
                             isSelected: selected, isAudioDescription: descriptive).canHideAsCommentary
        }
        #expect(!hidden("English"))
        #expect(hidden("Director commentary"))
        #expect(!hidden("Director commentary", selected: true))
        #expect(!hidden("Commentary", descriptive: true))
        #expect(!hidden("English Audio Description"))
        #expect(!hidden("Audio Description and Commentary"))
    }

    @Test
    func choosingSubtitlesOffIsAnExplicitIntent() {
        let model = PlayerModel(title: "T", subtitle: nil)
        var selections: [SubtitleTrack?] = []
        model.onSelectSubtitle = { selections.append($0) }
        model.select(subtitle: nil)
        #expect(selections.count == 1)
        #expect(selections[0] == nil)
    }

    @Test
    func theMarriedSelectionIsTheOneMarked() {
        let model = PlayerModel(title: "T", subtitle: nil)
        let track = Self.track(id: "file:1:subtitle:0", index: 0, label: "English", delivery: .sidecar)
        model.update(plan: Self.plan(duration: 100, subtitles: [track]))
        model.update(selectedSubtitle: track)
        #expect(model.subtitleChoices.first?.isSelected == true)
    }

    // MARK: - Quality

    /// The menu is the plan's list, rendered verbatim (§10).
    @Test
    func theQualityMenuIsThePlansOwnList() {
        let model = PlayerModel(title: "T", subtitle: nil)
        model.update(plan: Self.plan(duration: 100))
        #expect(model.qualityChoices.map(\.label) == ["original", "1080p"])
        // No `active_quality` means Auto is the honest mark.
        #expect(model.activeQuality == nil)
    }

    @Test
    func choosingAQualitySendsItsLabel() {
        let model = PlayerModel(title: "T", subtitle: nil)
        var labels: [String] = []
        model.onSelectQuality = { labels.append($0) }
        model.select(quality: "1080p")
        #expect(labels == ["1080p"])
    }

    // MARK: - Helpers

    private static func track(
        id: String,
        index: Int,
        label: String,
        delivery: SubtitleDelivery,
        language: String = "eng",
        sdh: Bool = false,
        forced: Bool = false,
        native: Bool = false,
        unavailable: Bool = false
    ) -> SubtitleTrack {
        SubtitleTrack(
            trackID: id, combinedIndex: index, source: .embedded, codec: "subrip",
            language: language, label: label, isForced: forced, isDefault: false,
            isHearingImpaired: sdh, delivery: delivery,
            url: delivery == .sidecar ? "/stream/s/subtitles/0.vtt?file_id=1" : nil,
            fontBundleURL: nil, streamIndex: index, containerTrackID: nil,
            isNativelySelectable: native, hlsRendition: nil, isUnplayable: unavailable)
    }

    static func plan(duration: Double?, subtitles: [SubtitleTrack] = []) -> PlaybackPlan {
        PlaybackPlan(
            planID: "plan:1", planAttemptKey: "v3:k", sessionID: "session-1",
            expiresAt: "2030-01-01T00:00:00Z", delivery: .originalHTTP,
            stream: PlaybackStream(url: "/api/v2/stream/session-1", protocolName: "http_progressive",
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
                                       embedded: nil, hlsRendition: nil, inventory: subtitles),
            subtitleFidelityPolicy: .allowSimplifiedRendering,
            availableQualities: [
                QualityRung(label: "original", displayName: "Original", height: 1080,
                            bitrateKbps: 8000, preservesSource: true),
                QualityRung(label: "1080p", displayName: "1080p", height: 1080,
                            bitrateKbps: 4000, preservesSource: false)
            ],
            activeQuality: nil, degradationWarnings: [],
            decisionReason: "validated_original_playback",
            requestedMediaFileID: 1, effectiveMediaFileID: 1,
            source: duration.map {
                MediaSource(mediaFileID: 1, container: "mp4", videoCodec: "h264",
                            width: 1920, height: 1080, bitrateKbps: 8000,
                            dynamicRange: "sdr", durationSeconds: $0)
            },
            bandwidthLimit: nil, mediaTransport: .regular,
            playbackMethod: nil, adaptationReasons: [])
    }
}
