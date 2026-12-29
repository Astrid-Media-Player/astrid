//
//  PlayerSession+Intents.swift
//  Astrid
//

import AppKit
import AVFoundation
import Foundation

@MainActor
extension PlayerSession {
    // MARK: - Viewer intents

    func play() {
        model.stillWatching.automaticStarts = 0
        let live = model.playReturnsToLive ? model.channel?.livePosition?() : nil
        model.flashPlayPause(isPause: false)
        model.update(wantsToPlay: true)
        if model.stage == .paused { model.update(stage: .playing) }
        syncControlsVisibility()
        if let live { seek(toSourcePosition: live) }
        if let listeningPause {
            self.listeningPause = nil
            let rewind = AudiobookTimeline.rewind(after: nowSeconds() - listeningPause)
            if rewind > 0 { model.skip(by: -rewind) }
        }
        engine.play()
        reportProgressNow()
    }

    func pause() {
        if originalWatch?.isAudiobook == true, model.wantsToPlay { listeningPause = nowSeconds() }
        model.stillWatching.automaticStarts = 0
        model.flashPlayPause(isPause: true)
        model.update(wantsToPlay: false)
        model.channel?.hasSoughtWhilePaused = false
        syncControlsVisibility()
        engine.pause()
        coordinator.notePaused()
        reportProgressNow()
    }

    /// Play goes through the model: a channel answers it itself once another
    /// programme has come on behind the pause.
    func toggle() {
        if model.wantsToPlay {
            pause()
        } else {
            model.onPlay()
        }
    }

    /// A seek is local when the plan's window allows it, and otherwise moves
    /// the window through the server as `seek_reanchor` (§5, §6).
    ///
    /// The scrubber and timestamp move immediately to the requested position in
    /// every case; a newer request supersedes an older one (the local engine
    /// keeps only the newest seek; the replan queue keeps only the newest
    /// intent), so repeated seeks never leave the player stuck.
    func seek(toSourcePosition position: Double) {
        seek(toSourcePosition: position, tolerance: 0)
    }

    /// A skip button or arrow key. The viewer asked for "about ten seconds",
    /// so the engine may land on a nearby picture that is quicker to show.
    func skip(toSourcePosition position: Double) {
        let tolerance = Self.skipTolerance(
            from: model.positionSeconds, to: position, duration: model.scrubbableDuration)
        seek(toSourcePosition: position, tolerance: tolerance)
    }

    /// At most a quarter of the distance, so a short skip still clearly moves,
    /// and never over Aether's two-second cap. The start and end stay exact.
    nonisolated static func skipTolerance(from origin: Double, to target: Double, duration: Double?) -> Double {
        guard target > 0, duration.map({ target < $0 }) ?? true else { return 0 }
        return min(2, abs(target - origin) / 4)
    }

    private func seek(toSourcePosition position: Double, tolerance: Double) {
        model.stillWatching.automaticStarts = 0
        listeningPause = nil
        guard let plan = coordinator.currentPlan else { return }
        if !model.wantsToPlay { model.channel?.hasSoughtWhilePaused = true }
        let lower = max(0, position)
        let target = plan.sourceDurationSeconds.map { min(lower, $0) } ?? lower
        let origin = model.positionSeconds
        // The target the viewer asked for is shown at once, before the engine
        // has moved. Ticks from the old position are filtered until the
        // playhead crosses toward the target.
        accounting.allowMediaToSettle(at: nowSeconds())
        armSeekFilter(origin: origin, target: target)
        noteSeekForPlayingNext(to: target)
        updateSubtitleCue(at: target)
        model.update(positionSeconds: target)
        let local = plan.timeline.canSeekLocally(toSourcePosition: target)
            && target >= plan.timeline.timelineOffsetSeconds
        if local {
            let playerPosition = plan.timeline.playerPosition(forSourcePosition: target)
            coordinator.savePositionForRecovery()
            seekLocally(to: playerPosition, optimisticSource: target, tolerance: tolerance)
        } else if reconnecting {
            // A seek during an outage is applied to the plan the reconnect adopts.
            pendingSeekSourcePosition = target
        } else {
            requestReplan(operation: .seekReanchor, positionSeconds: target)
        }
    }

    func seekLocally(to playerPosition: Double, optimisticSource: Double, tolerance: Double) {
        model.update(positionSeconds: optimisticSource)
        coordinator.notePlayerPosition(playerPosition)
        let engine = self.engine
        Task {
            // Issued straight away on the main actor: AVFoundation and
            // AetherEngine both take the seek immediately and manage
            // superseded work inside the player.
            await engine.seek(toPlayerPosition: playerPosition, tolerance: tolerance)
        }
    }

    /// Chooses a subtitle. When the stream already carries the track as an HLS
    /// rendition (or the selected stream can carry a native embedded track),
    /// the player switches in place and the server is told with a
    /// `track_change` so its plan matches; the answer keeps the same stream and
    /// is adopted without a reload (§8).
    func select(subtitle: SubtitleTrack?, remember: Bool = true) {
        guard let plan = coordinator.currentPlan else { return }
        accounting.allowMediaToSettle(at: nowSeconds())
        if isOffline {
            if subtitle == nil || subtitle?.delivery == .sidecar || subtitle?.delivery == .other {
                applySubtitleLocally(subtitle, plan: plan)
            }
            return
        }
        // Applying in place is possible when the current plan is HLS and the
        // chosen track has an HLS rendition, or when the track is a native
        // embedded track on a direct plan (AVPlayer's legible group).
        let canApplyHLSRendition = plan.delivery.isHLS && (subtitle?.hlsRendition != nil)
        let canApplyNative = plan.delivery == .originalHTTP && (subtitle?.isNativelySelectable == true)
        if subtitle == nil || canApplyHLSRendition || canApplyNative {
            applySubtitleLocally(subtitle, plan: plan)
        } else if let track = subtitle, track.delivery == .sidecar || track.delivery == .other {
            // Sidecar or converted text is drawn by the overlay; select locally
            // and tell the server.
            applySubtitleLocally(track, plan: plan)
        }
        requestReplan(operation: .trackChange, subtitle: subtitle, rememberSubtitle: remember)
    }

    /// Keep writes in pick order without delaying playback or cancelling an
    /// accepted choice when the viewer closes the player.
    func rememberSubtitle(_ track: SubtitleTrack?) {
        guard originalRequest?.isBroadcast != true, let seriesID = model.seriesID, !seriesID.isEmpty else { return }
        subtitlePreferenceTask = Task { [previous = subtitlePreferenceTask, transport] in
            await previous?.value
            do {
                try await transport.saveSubtitlePreference(seriesID: seriesID, track: track)
            } catch {
                PlaybackLog.subtitlePreferenceFailed()
            }
        }
    }

    func applySubtitleLocally(_ track: SubtitleTrack?, plan: PlaybackPlan) {
        model.update(selectedSubtitle: track)
        // Whether the delay applies follows what the overlay draws: a
        // sidecar/converted/native selection is set below and mirrored here
        // each time the selection changes.
        defer {
            model.update(subtitleDelaySeconds: subtitleDelaySeconds, supportsDelay: overlaySubtitleActive)
        }
        if engine.surface == .aether, plan.delivery == .originalHTTP, let track {
            let selected = plan.subtitle.trackID == track.trackID
            let confirmed = selected ? plan.subtitle.embedded : nil
            let stream = confirmed?.streamIndex ?? (!selected && track.isNativelySelectable ? track.streamIndex : nil)
            if let stream {
                if engine.aetherEngine.activateEmbeddedSubtitle(stream) {
                    clearSubtitleArtifact(keepEmbedded: true)
                    overlaySubtitleActive = true
                    model.update(isOverlaySubtitleActive: true)
                    updateSubtitleCue(at: model.positionSeconds)
                    return
                }
                // A speculative switch still has a track_change in flight.
                // Only the returned native decision can fail authoritatively.
                if confirmed != nil {
                    clearSubtitleArtifact()
                    overlaySubtitleActive = false
                    model.update(isOverlaySubtitleActive: false)
                    requestReplan(operation: .failureRecovery, failure: PlaybackFailureReport(
                        classification: "subtitle_embedded_failed", message: nil, decoderName: nil))
                    return
                }
            }
        }
        // The plan's own decision is literal for the selected track: a
        // `render`/`convert` decision carries the artifact URL to fetch, which
        // may be the converted WebVTT beside a sidecar inventory URL. Any
        // other track in the menu uses its inventory URL.
        let artifactURL: String? = {
            guard let track else { return nil }
            if plan.subtitle.mode == .render || plan.subtitle.mode == .convert,
               plan.subtitle.trackID == track.trackID,
               let artifact = plan.subtitle.artifact?.url, !artifact.isEmpty {
                return artifact
            }
            return track.url
        }()
        let isRenderedByServer: Bool = {
            guard let track else { return false }
            return track.delivery == .sidecar
                || (plan.subtitle.trackID == track.trackID
                    && (plan.subtitle.mode == .render || plan.subtitle.mode == .convert)
                    && plan.subtitle.artifact != nil)
        }()
        // Even a legacy HLS plan may publish both. Prefer the sidecar so
        // delay, timing refresh and overlapping captions still work.
        let useRendition = plan.delivery.isHLS && track?.hlsRendition != nil
            && (!isRenderedByServer || artifactURL == nil)
        if plan.subtitle.mode == .burnIn, plan.subtitle.trackID == track?.trackID {
            overlaySubtitleActive = false
            model.update(isOverlaySubtitleActive: false)
            clearSubtitleArtifact()
        } else if !useRendition, isRenderedByServer, let url = artifactURL {
            overlaySubtitleActive = true
            model.update(isOverlaySubtitleActive: true)
            // The player's own legible selection is cleared so an HLS
            // rendition does not draw under the overlay.
            if engine.surface == .aether { engine.aetherEngine.clearEmbeddedSubtitle() }
            else { Task { await coordinator.selectSubtitle(nil) } }
            let sup = URLComponents(string: url)?.path.lowercased().hasSuffix(".sup") == true
                || (plan.subtitle.trackID == track?.trackID && plan.subtitle.artifact?.format?.lowercased() == "sup")
            loadSubtitleArtifact(url, isPGS: sup, fontURL: track?.fontBundleURL)
        } else if let track, track.isNativelySelectable || useRendition {
            overlaySubtitleActive = false
            model.update(isOverlaySubtitleActive: false)
            clearSubtitleArtifact()
            Task { await coordinator.selectSubtitle(track) }
        } else if track == nil {
            overlaySubtitleActive = false
            model.update(isOverlaySubtitleActive: false)
            clearSubtitleArtifact()
            if engine.surface == .aether { engine.aetherEngine.clearEmbeddedSubtitle() }
            else { Task { await coordinator.selectSubtitle(nil) } }
        }
    }

    /// Chooses a quality rung. The plan, not the client, decides what that means
    /// (§10), so this is a `quality_change` replan carrying the rung's label.
    func select(quality label: String) {
        qualityPreference = label
        qualityPreferenceOmitted = false
        model.update(qualityPreference: label)
        noteQualityChanged()
        if model.notice?.secondaryActionLabel == L10n.string("Keep quality") { model.show(nil) }
        requestReplan(operation: .qualityChange, qualityPreference: label)
    }

    /// Menu labels and engine stream IDs are local. Only the source
    /// ordinal identifies the requested track on Silo's effective file.
    func select(audio: TrackIdentity) {
        guard let plan = coordinator.currentPlan, audio.index >= 0 else { return }
        let selection = TrackIdentity(id: "file:\(plan.effectiveMediaFileID):audio:\(audio.index)", index: audio.index)
        if isOffline {
            Task { await switchAudio(to: selection, for: plan) }
            return
        }
        requestReplan(operation: .trackChange, audio: selection)
    }

    /// The player moved to another display: its output's HDR facts changed,
    /// so the plan is renegotiated with an `output_change` intent replan
    /// (protocol §6). The probe is re-measured for the new screen so the
    /// server sees the panel the picture is actually on.
    ///
    /// Entering or leaving full screen is not a display move: macOS re-homes
    /// the window in the same display's full-screen Space and posts
    /// `didChangeScreenNotification` while the window's `screen` is briefly
    /// unset or reporting the primary display. The measured output is
    /// unchanged then, and no replan is sent. A server that does not advertise
    /// `output_change_v1` keeps its route whatever the output says (protocol
    /// §2.1).
    func noteDisplayChanged(screen: NSScreen?) {
        guard coordinator.currentPlan != nil,
              serverFeatures.contains(PlaybackCapabilities.Feature.outputChange.rawValue) else { return }
        let probe = PlaybackCapabilityProbe.forThisMac(screen: screen).forVersions(originalWatch?.versions ?? [])
        let server = serverCapabilityView
        let context = probe.context(server: server)
        guard context.output != playbackContext.output else { return }
        // A burst of screen notifications measures the same output more than
        // once: only the first sends the replan.
        guard context.output != lastOutputChangeContext else { return }
        lastOutputChangeContext = context.output
        playbackContext = context
        capabilityProbe = probe
        capabilities = probe.capabilities(server: server)
        PlaybackLog.outputChanged(screen: screen)
        requestReplan(operation: .outputChange)
    }
}
