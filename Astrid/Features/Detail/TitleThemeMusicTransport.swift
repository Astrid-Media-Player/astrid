//
//  TitleThemeMusicTransport.swift
//  Astrid
//

import AVFoundation
import Foundation

/// The formats the app decodes as theme audio, sent as the playback request's
/// `accepted_formats`: the server sends the original audio when it matches and
/// otherwise converts it to AAC in an audio-only MP4 (`mp4` + `aac`).
///
/// AVFoundation on macOS decodes MP3, AAC/ALAC in MP4/M4A, FLAC and WAV; its
/// Ogg/Opus support is not relied on, so an Ogg theme comes back converted.
nonisolated enum ThemeAudioFormats {
    static let accepted: [ThemeAudioFormat] = [
        ThemeAudioFormat(container: "mp3", audioCodec: "mp3"),
        ThemeAudioFormat(container: "mp4", audioCodec: "aac"),
        ThemeAudioFormat(container: "m4a", audioCodec: "aac"),
        ThemeAudioFormat(container: "m4a", audioCodec: "alac"),
        ThemeAudioFormat(container: "aac", audioCodec: "aac"),
        ThemeAudioFormat(container: "flac", audioCodec: "flac"),
        ThemeAudioFormat(container: "wav", audioCodec: "pcm")
    ]
}

/// The audio transport the theme model drives. Production uses `AVPlayer`;
/// tests use a scriptable stand-in.
@MainActor
protocol TitleThemeAudioTransport: AnyObject {
    var isLoaded: Bool { get }
    var volume: Float { get }
    var currentTime: Double { get }
    var loop: Bool { get set }
    var onProgress: (() -> Void)? { get set }
    var onEnded: (() -> Void)? { get set }
    var onFailed: (() -> Void)? { get set }
    func load(url: URL)
    func play()
    func pause()
    func setVolume(_ volume: Float)
    func stop()
}

/// The live transport: one `AVPlayer` with an `AVPlayerItem` per grant. The
/// signed URL lives only in the item.
@MainActor
final class AVPlayerThemeAudioTransport: TitleThemeAudioTransport {
    private let player = AVPlayer()
    private var item: AVPlayerItem?
    private var timeObserver: Any?
    private var notificationTokens: [NSObjectProtocol] = []
    private var statusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var reportedProgress = false

    var onProgress: (() -> Void)?
    var onEnded: (() -> Void)?
    var onFailed: (() -> Void)?

    var isLoaded: Bool { item != nil }
    var volume: Float {
        get { player.volume }
        set { player.volume = newValue }
    }
    var currentTime: Double {
        let time = player.currentTime()
        return time.isNumeric ? CMTimeGetSeconds(time) : 0
    }
    var loop = false {
        didSet { player.actionAtItemEnd = loop ? .none : .pause }
    }

    init() {
        player.actionAtItemEnd = .pause
        player.volume = 0
    }

    private func statusText(_ status: AVPlayerItem.Status) -> String {
        switch status {
        case .unknown: "unknown"
        case .readyToPlay: "readyToPlay"
        case .failed: "failed"
        @unknown default: "other"
        }
    }

    private func statusText(_ status: AVPlayer.TimeControlStatus) -> String {
        switch status {
        case .paused: "paused"
        case .waitingToPlayAtSpecifiedRate: "waitingToPlayAtSpecifiedRate"
        case .playing: "playing"
        @unknown default: "other"
        }
    }

    private func describe(_ error: Error?) -> String {
        guard let error else { return "none" }
        let nsError = error as NSError
        return "\(nsError.domain)/\(nsError.code): \(nsError.localizedDescription)"
    }

    func load(url: URL) {
        stop()
        let newItem = AVPlayerItem(url: url)
        item = newItem
        reportedProgress = false
        let center = NotificationCenter.default
        notificationTokens.append(center.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: newItem, queue: .main
        ) { [weak self] note in
            let error = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)
            Task { @MainActor [weak self] in
                guard let self, self.item === newItem else { return }
                ThemeMusicLog.write("transport: AVPlayerItemFailedToPlayToEndTime error=\(self.describe(error))")
                self.onFailed?()
            }
        })
        notificationTokens.append(center.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: newItem, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.itemDidEnd(newItem) }
        })
        statusObservation = newItem.observe(\.status, options: [.new]) { [weak self] observed, _ in
            let status = observed.status
            let error = observed.error
            Task { @MainActor [weak self] in
                guard let self, self.item === observed else { return }
                ThemeMusicLog.write("transport: item status=\(self.statusText(status)) error=\(self.describe(error))")
                if status == .failed { self.onFailed?() }
            }
        }
        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            let reason = player.reasonForWaitingToPlay?.rawValue ?? "none"
            Task { @MainActor [weak self] in
                guard let self else { return }
                let playerState = "volume=\(self.player.volume) rate=\(self.player.rate) muted=\(self.player.isMuted)"
                ThemeMusicLog.write(
                    "transport: timeControlStatus=\(self.statusText(status)) reason=\(reason) \(playerState)"
                )
            }
        }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, !self.reportedProgress, time.isNumeric, CMTimeGetSeconds(time) > 0 else { return }
                self.reportedProgress = true
                ThemeMusicLog.write("transport: first progress at \(String(format: "%.2f", CMTimeGetSeconds(time)))s")
                self.onProgress?()
            }
        }
        ThemeMusicLog.write("transport: replaceCurrentItem")
        player.replaceCurrentItem(with: newItem)
    }

    private func itemDidEnd(_ ended: AVPlayerItem) {
        guard item === ended else { return }
        ThemeMusicLog.write("transport: item did end loop=\(loop)")
        if loop {
            // Original audio supports byte ranges: loop natively by seeking the
            // same item back to its start. The model clears `loop` for a
            // converted theme, which it replays with a fresh grant instead.
            player.seek(to: .zero)
            player.play()
        } else {
            onEnded?()
        }
    }

    func play() {
        let itemStatus = item.map { statusText($0.status) } ?? "nil"
        ThemeMusicLog.write(
            "transport: play() itemStatus=\(itemStatus) error=\(describe(item?.error)) volume=\(player.volume)"
        )
        player.play()
    }

    func pause() {
        ThemeMusicLog.write("transport: pause()")
        player.pause()
    }

    func setVolume(_ volume: Float) {
        player.volume = volume
    }

    func stop() {
        statusObservation?.invalidate()
        statusObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        for token in notificationTokens {
            NotificationCenter.default.removeObserver(token)
        }
        notificationTokens = []
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        reportedProgress = false
        item = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
    }
}
