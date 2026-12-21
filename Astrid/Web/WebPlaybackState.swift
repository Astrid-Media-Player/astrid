//
//  WebPlaybackState.swift
//  Astrid
//
//  The playback state snapshot the native side reports to the frontend, and the
//  mapping from `PlayerModel`. This is the single additive hook the bridge needs
//  from playback: it reads `PlayerModel`'s published state (PLAYBACK.md §4.1)
//  and produces a `Codable` snapshot. No playback file is modified.
//
//  The shape mirrors `PlaybackStateSnapshot` in Frontend/src/bridge/types.ts.
//

import Foundation

// MARK: - Wire enums

nonisolated enum WebPlaybackStageMode: String, Codable, Equatable, Sendable {
    case hidden
    case full
    case mini
}

nonisolated enum WebPlaybackStage: String, Codable, Equatable, Sendable {
    case connecting
    case preparing
    case buffering
    case ready
    case playing
    case paused
    case seeking
    case rebuffering
    case reconnecting
    case recovering
    case ended
    case failed
}

nonisolated enum WebSubtitleDelivery: String, Codable, Equatable, Sendable {
    case sidecar
    case burnInOnly
    case other
}

nonisolated enum WebPlaybackNoticeKind: String, Codable, Equatable, Sendable {
    case information
    case success
    case warning
    case failure
}

// MARK: - Nested payload types

nonisolated struct WebTrackIdentity: Codable, Equatable, Sendable {
    let id: String
    let index: Int
}

nonisolated struct WebAudioTrackOption: Codable, Equatable, Sendable {
    let index: Int
    let id: String
    let name: String
    let language: String?
    let isSelected: Bool
}

nonisolated struct WebSubtitleTrack: Codable, Equatable, Sendable {
    let trackID: String
    let combinedIndex: Int
    let language: String?
    let label: String?
    let isForced: Bool
    let delivery: WebSubtitleDelivery
    let isUnplayable: Bool
}

nonisolated struct WebSubtitleChoice: Codable, Equatable, Sendable {
    let track: WebSubtitleTrack
    let title: String
    let detail: String?
    let isSelected: Bool
}

nonisolated struct WebQualityRung: Codable, Equatable, Sendable {
    let label: String
    let displayName: String?
    let height: Int?
    let bitrateKbps: Int?
    let preservesSource: Bool
}

nonisolated struct WebPlaybackNotice: Codable, Equatable, Sendable {
    let kind: WebPlaybackNoticeKind
    let message: String
    let actionLabel: String?
}

/// The viewer's Silo-synced subtitle appearance and per-range brightness,
/// carried between the hosted Settings screen and native playback.
nonisolated struct WebSubtitleAppearance: Codable, Equatable, Sendable {
    let appearance: SubtitleAppearanceValue
    let brightness: SubtitleBrightnessValue
    let appearanceScope: String
    let brightnessScope: String
}

/// A Mac-local boolean preference (`downmix to stereo`, `audio source filter`)
/// carried between the hosted Settings screen and the native player via the
/// `playback.get*` / `playback.set*` command pairs.
nonisolated struct WebEnabledPreference: Codable, Equatable, Sendable {
    let enabled: Bool
}

// MARK: - Snapshot

nonisolated struct WebPlaybackStateSnapshot: Equatable, Sendable {
    static let schemaVersion = "playback.state.v1"

    let schema: String
    let mode: WebPlaybackStageMode
    let stage: WebPlaybackStage
    let title: String
    let subtitle: String?
    let seriesTitle: String?
    let itemID: String
    let seriesID: String?
    let positionSeconds: Double
    let durationSeconds: Double?
    let isPlaying: Bool
    let wantsToPlay: Bool
    let bufferedAheadSeconds: Double?
    let volume: Double
    let isMuted: Bool
    let speed: Double
    let canRetry: Bool
    let hasVideo: Bool
    let isPictureInPicturePossible: Bool
    let isPictureInPictureActive: Bool
    let notice: WebPlaybackNotice?
    let audioOptions: [WebAudioTrackOption]
    let selectedAudio: WebTrackIdentity?
    let subtitleChoices: [WebSubtitleChoice]
    let qualityChoices: [WebQualityRung]
    let activeQuality: String?
    let finishTime: String?

    init(
        mode: WebPlaybackStageMode,
        stage: WebPlaybackStage,
        title: String,
        subtitle: String?,
        seriesTitle: String?,
        itemID: String,
        seriesID: String?,
        positionSeconds: Double,
        durationSeconds: Double?,
        isPlaying: Bool,
        wantsToPlay: Bool,
        bufferedAheadSeconds: Double?,
        volume: Double,
        isMuted: Bool,
        speed: Double,
        canRetry: Bool,
        hasVideo: Bool,
        isPictureInPicturePossible: Bool,
        isPictureInPictureActive: Bool,
        notice: WebPlaybackNotice?,
        audioOptions: [WebAudioTrackOption],
        selectedAudio: WebTrackIdentity?,
        subtitleChoices: [WebSubtitleChoice],
        qualityChoices: [WebQualityRung],
        activeQuality: String?,
        finishTime: String?
    ) {
        schema = Self.schemaVersion
        self.mode = mode
        self.stage = stage
        self.title = title
        self.subtitle = subtitle
        self.seriesTitle = seriesTitle
        self.itemID = itemID
        self.seriesID = seriesID
        self.positionSeconds = positionSeconds
        self.durationSeconds = durationSeconds
        self.isPlaying = isPlaying
        self.wantsToPlay = wantsToPlay
        self.bufferedAheadSeconds = bufferedAheadSeconds
        self.volume = volume
        self.isMuted = isMuted
        self.speed = speed
        self.canRetry = canRetry
        self.hasVideo = hasVideo
        self.isPictureInPicturePossible = isPictureInPicturePossible
        self.isPictureInPictureActive = isPictureInPictureActive
        self.notice = notice
        self.audioOptions = audioOptions
        self.selectedAudio = selectedAudio
        self.subtitleChoices = subtitleChoices
        self.qualityChoices = qualityChoices
        self.activeQuality = activeQuality
        self.finishTime = finishTime
    }
}

extension WebPlaybackStateSnapshot: Codable {}

extension WebPlaybackStateSnapshot {
    /// The snapshot reported when nothing is playing: the player is hidden and
    /// every playback fact is empty. Lets the frontend render a single
    /// "player hidden" state rather than distinguishing "no model" from
    /// "an empty model".
    static let hidden = WebPlaybackStateSnapshot(
        mode: .hidden,
        stage: .paused,
        title: "",
        subtitle: nil,
        seriesTitle: nil,
        itemID: "",
        seriesID: nil,
        positionSeconds: 0,
        durationSeconds: nil,
        isPlaying: false,
        wantsToPlay: false,
        bufferedAheadSeconds: nil,
        volume: 1,
        isMuted: false,
        speed: 1,
        canRetry: false,
        hasVideo: false,
        isPictureInPicturePossible: false,
        isPictureInPictureActive: false,
        notice: nil,
        audioOptions: [],
        selectedAudio: nil,
        subtitleChoices: [],
        qualityChoices: [],
        activeQuality: nil,
        finishTime: nil
    )
}

// MARK: - Mapping from PlayerModel (the additive hook)

extension WebPlaybackStateSnapshot {
    /// Builds the snapshot from a live `PlayerModel` and the stage's mode.
    /// Runs on the main actor because `PlayerModel` is `@MainActor`.
    @MainActor
    init(model: PlayerModel, mode: PlaybackStageMode) {
        self.init(
            mode: Self.map(mode),
            stage: Self.map(model.stage),
            title: model.title,
            subtitle: model.subtitle,
            seriesTitle: model.seriesTitle,
            itemID: model.itemID,
            seriesID: model.seriesID,
            positionSeconds: model.positionSeconds,
            durationSeconds: model.durationSeconds,
            isPlaying: model.isPlaying,
            wantsToPlay: model.wantsToPlay,
            bufferedAheadSeconds: model.bufferedAheadSeconds,
            volume: model.volume,
            isMuted: model.isMuted,
            speed: model.speed,
            canRetry: model.canRetry,
            hasVideo: model.hasVideo,
            isPictureInPicturePossible: model.isPictureInPicturePossible,
            isPictureInPictureActive: model.isPictureInPictureActive,
            notice: model.notice.map(Self.map),
            audioOptions: model.audioOptions.map(Self.map),
            selectedAudio: model.selectedAudio.map(Self.map),
            subtitleChoices: model.subtitleChoices.map(Self.map),
            qualityChoices: model.qualityChoices.map(Self.map),
            activeQuality: model.activeQuality,
            finishTime: model.finishTime().map(Self.iso8601)
        )
    }

    @MainActor
    private static func map(_ stage: PlayerModel.Stage) -> WebPlaybackStage {
        switch stage {
        case .connecting, .preparing, .buffering, .ready, .playing, .paused:
            return mapActiveStage(stage)
        case .seeking, .rebuffering, .reconnecting, .recovering, .ended, .failed:
            return mapWaitStage(stage)
        }
    }

    @MainActor
    private static func mapActiveStage(_ stage: PlayerModel.Stage) -> WebPlaybackStage {
        switch stage {
        case .connecting: .connecting
        case .preparing: .preparing
        case .buffering: .buffering
        case .ready: .ready
        case .playing: .playing
        case .paused: .paused
        default: .connecting
        }
    }

    @MainActor
    private static func mapWaitStage(_ stage: PlayerModel.Stage) -> WebPlaybackStage {
        switch stage {
        case .seeking: .seeking
        case .rebuffering: .rebuffering
        case .reconnecting: .reconnecting
        case .recovering: .recovering
        case .ended: .ended
        case .failed: .failed
        default: .connecting
        }
    }

    private static func map(_ mode: PlaybackStageMode) -> WebPlaybackStageMode {
        switch mode {
        case .hidden: .hidden
        case .full: .full
        case .mini: .mini
        }
    }

    private static func map(_ notice: PlaybackNotice) -> WebPlaybackNotice {
        let kind: WebPlaybackNoticeKind = switch notice.kind {
        case .information: .information
        case .success: .success
        case .warning: .warning
        case .failure: .failure
        }
        return WebPlaybackNotice(kind: kind, message: notice.message, actionLabel: notice.actionLabel)
    }

    private static func map(_ track: TrackIdentity) -> WebTrackIdentity {
        WebTrackIdentity(id: track.id, index: track.index)
    }

    private static func map(_ option: AudioTrackOption) -> WebAudioTrackOption {
        WebAudioTrackOption(
            index: option.index,
            id: option.id,
            name: option.name,
            language: option.language,
            isSelected: option.isSelected
        )
    }

    private static func map(_ track: SubtitleTrack) -> WebSubtitleTrack {
        let delivery: WebSubtitleDelivery = switch track.delivery {
        case .sidecar: .sidecar
        case .burnInOnly: .burnInOnly
        case .other: .other
        }
        return WebSubtitleTrack(
            trackID: track.trackID,
            combinedIndex: track.combinedIndex,
            language: track.language,
            label: track.label,
            isForced: track.isForced,
            delivery: delivery,
            isUnplayable: track.isUnplayable
        )
    }

    private static func map(_ choice: PlayerModel.SubtitleChoice) -> WebSubtitleChoice {
        WebSubtitleChoice(
            track: map(choice.track),
            title: choice.title,
            detail: choice.detail,
            isSelected: choice.isSelected
        )
    }

    private static func map(_ rung: QualityRung) -> WebQualityRung {
        WebQualityRung(
            label: rung.label,
            displayName: rung.displayName,
            height: rung.height,
            bitrateKbps: rung.bitrateKbps,
            preservesSource: rung.preservesSource
        )
    }

    private static func iso8601(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }
}
