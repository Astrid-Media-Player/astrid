//
//  PlayerSession+Media.swift
//  Astrid
//

import AppKit
import AVFoundation
import Foundation
import Observation

@MainActor
extension PlayerSession {
    // MARK: - Bandwidth and buffering quality

    /// A plan has just been adopted into the session: the stall monitor starts
    /// a fresh plan period (keeping the attempt's start grace if it has not
    /// played yet), and the plan's summary will be posted once when it stops
    /// being the playing plan.
    func adoptPlanAccounting() {
        planAdoption &+= 1
        accounting.planAdopted(at: nowSeconds())
        syncHeadroomMeterWithAccounting()
    }

    /// The bitrate the plan delivers: its recipe's, else the source's. The
    /// step-down estimate and `plan_summary.delivered_kbps` use this, never the
    /// measured link rate.
    func deliveredBitrate(of plan: PlaybackPlan?) -> Int? {
        plan?.effectiveRecipe?.bitrateKbps ?? plan?.source?.bitrateKbps
    }

    /// Whether the plan names a lower quality rung the step-down can reach.
    func hasLowerRung(for plan: PlaybackPlan?, deliveredKbps: Int?) -> Bool {
        guard let plan else { return false }
        let ceiling: Int? = {
            if let named = plan.activeQuality,
               let rung = plan.availableQualities.first(where: { $0.label == named })?.bitrateKbps,
               rung > 0 {
                return min(rung, deliveredKbps ?? rung)
            }
            return deliveredKbps
        }()
        guard let ceiling else { return false }
        return plan.availableQualities.contains { rung in
            guard rung.label != "auto", let bitrate = rung.bitrateKbps, bitrate > 0 else { return false }
            return bitrate < ceiling
        }
    }

    var isAutoQuality: Bool { PlaybackQualityPreference.isAuto(qualityPreference) }

    func hasQualityReductionUnavailable(_ plan: PlaybackPlan?) -> Bool {
        guard let plan else { return false }
        return plan.degradationWarnings.contains { warning in
            if case .other(let code) = warning { return code == "quality_reduction_unavailable" }
            return false
        }
    }

    /// The player began waiting for media. The monitor decides whether this is
    /// the start's wait, a network stall candidate, a renderer wait (buffered
    /// media is available) or owned by a seek/pause/outage.
    func noteWaitingForMedia() {
        accounting.waitBegan(
            at: nowSeconds(),
            bufferedAheadSeconds: model.bufferedAheadSeconds,
            onSoftwareRoute: engine.isOnSoftwareDecodeRoute)
        syncHeadroomMeterWithAccounting()
    }

    /// Playback is running. Ends any wait in progress and evaluates the
    /// buffering-quality trigger.
    func notePlaybackRunning() {
        let now = nowSeconds()
        let delivered = deliveredBitrate(of: coordinator.currentPlan)
        accounting.playbackResumed(
            at: now,
            measuredThroughputKbps: engine.measuredThroughputKbps(),
            deliveredKbps: delivered)
        syncHeadroomMeterWithAccounting()
        evaluateBufferingTrigger(at: now)
    }

    /// A frame reached the screen: the plan is running. Any wait it ends is
    /// recorded here (a start wait only with slow-link evidence).
    func noteFirstFrame() {
        let delivered = deliveredBitrate(of: coordinator.currentPlan)
        accounting.firstFrame(
            at: nowSeconds(),
            measuredThroughputKbps: engine.measuredThroughputKbps(),
            deliveredKbps: delivered)
        syncHeadroomMeterWithAccounting()
    }

    /// What the buffering-quality trigger sees for the plan that is playing.
    func triggerFacts(for plan: PlaybackPlan?) -> PlaybackStallAccounting.TriggerFacts {
        let delivered = deliveredBitrate(of: plan)
        return PlaybackStallAccounting.TriggerFacts(
            deliveredKbps: delivered,
            measuredThroughputKbps: engine.measuredThroughputKbps(),
            linkThroughputKbps: engine.linkThroughputKbps(),
            isAuto: isAutoQuality,
            qualityReductionUnavailable: hasQualityReductionUnavailable(plan),
            lowerRungAvailable: hasLowerRung(for: plan, deliveredKbps: delivered))
    }

    /// The clean window restarted in the accounting: reset the engine's
    /// headroom meter to the same point so `headroom_kbps` covers only the
    /// clean window.
    func syncHeadroomMeterWithAccounting() {
        if accounting.consumeCleanWindowReset() {
            engine.resetHeadroomMeter()
        }
    }

    /// The profile's `playback.buffering_quality_mode`: what happens on Auto
    /// when playback keeps buffering (`always` lowers at once, `ask` prompts,
    /// `never` only detects and reports).
    var bufferingQualityMode: PlaybackPromptSettings.BufferingQualityMode {
        playingNextPromptSettings.bufferingQualityMode
    }

    /// Counts playback time and the clean window, and evaluates the trigger
    /// while a long stall is still in progress.
    func notePlaybackTick(position: Double, playing: Bool) {
        let now = nowSeconds()
        let lowering = accounting.tick(
            at: now,
            position: position,
            playing: playing,
            facts: triggerFacts(for: coordinator.currentPlan))
        syncHeadroomMeterWithAccounting()
        if let lowering { handleBufferingTrigger(lowering) }
    }

    private func evaluateBufferingTrigger(at now: Double) {
        guard let plan = coordinator.currentPlan else { return }
        guard let lowering = accounting.reviewTrigger(
            now: now, facts: triggerFacts(for: plan)) else { return }
        handleBufferingTrigger(lowering)
    }

    /// Applies Silo's buffering-quality mode to a fired trigger:
    ///
    /// - `never` does nothing (the stall is detected and reported only);
    /// - `always` on Auto lowers at once (the undo is the existing
    ///   "Restore quality" notice);
    /// - `ask`, and any quality the viewer picked (which is never lowered
    ///   silently), shows the prompt with "Lower quality" and "Keep quality".
    func handleBufferingTrigger(_ lowering: PlaybackStallAccounting.Lowering) {
        guard !bufferingQualityAnswered, bufferingReofferNotBefore <= nowSeconds() else { return }
        switch bufferingQualityMode {
        case .never:
            PlaybackLog.bufferingLowering(
                operation: "ignored", estimateKbps: lowering.estimateKbps,
                observedKbps: lowering.observedThroughputKbps,
                stallSeconds: accounting.inProgressStallSeconds(at: nowSeconds()))
        case .always where isAutoQuality:
            sendLowering(lowering)
        case .always, .ask:
            promptToLowerQuality(lowering)
        }
    }

    /// "Playback keeps buffering" — asks before lowering. The prompt hovers in
    /// the notice bar; "Lower quality" sends the step-down, "Keep quality"
    /// answers the title at this quality, and the 15 s timer running out
    /// clears stall history and waits 120 s before offering again
    /// (buffering-quality design doc §"Ask first").
    func promptToLowerQuality(_ lowering: PlaybackStallAccounting.Lowering) {
        pendingBufferingLowering = lowering
        model.show(PlaybackNotice(
            kind: .information,
            message: L10n.string("Playback keeps buffering."),
            actionLabel: L10n.string("Lower quality"),
            secondaryActionLabel: L10n.string("Keep quality")))
        bufferingPromptTask?.cancel()
        bufferingPromptTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self else { return }
            guard self.pendingBufferingLowering != nil else { return }
            self.pendingBufferingLowering = nil
            self.bufferingReofferNotBefore = nowSeconds() + 120
            if self.model.notice?.secondaryActionLabel == L10n.string("Keep quality") {
                self.model.show(nil)
            }
        }
    }

    /// The viewer accepted the buffering prompt: lower the quality now.
    func acceptBufferingLowering() {
        guard let lowering = pendingBufferingLowering else { return }
        pendingBufferingLowering = nil
        bufferingPromptTask?.cancel()
        bufferingPromptTask = nil
        sendLowering(lowering)
    }

    /// The viewer declined the buffering prompt: the title is answered at this
    /// quality and is not asked or lowered again until the quality changes.
    func declineBufferingLowering() {
        pendingBufferingLowering = nil
        bufferingPromptTask?.cancel()
        bufferingPromptTask = nil
        bufferingQualityAnswered = true
        model.show(nil)
    }

    /// A quality change clears the answer and any prompt: the title is a new
    /// quality, so a later trigger may act on it again.
    func noteQualityChanged() {
        bufferingQualityAnswered = false
        bufferingReofferNotBefore = 0
        pendingBufferingLowering = nil
        bufferingPromptTask?.cancel()
        bufferingPromptTask = nil
    }

    /// Routes the notice bar's primary action: the buffering prompt lowers the
    /// quality; the learned-limit notice restores it.
    func handleNoticePrimaryAction() {
        if pendingBufferingLowering != nil {
            acceptBufferingLowering()
            return
        }
        if model.notice?.actionLabel == L10n.string("Restore quality") {
            restoreQuality()
        }
    }

    /// Routes the notice bar's secondary action: the buffering prompt's
    /// "Keep quality".
    func handleNoticeSecondaryAction() {
        if model.notice?.secondaryActionLabel == "Keep quality" {
            declineBufferingLowering()
        }
    }

    /// Sends the buffering-quality lowering: a `quality_change` on Auto with
    /// the step-down estimate. `bandwidth_estimate_source: observed_rebuffer`
    /// (which the server records as this device's learned limit) and
    /// `observed_throughput_kbps` travel only when the plan's media measurably
    /// arrived below its delivered bitrate; without that evidence the estimate
    /// goes alone, planning under it without recording a limit.
    private func sendLowering(_ lowering: PlaybackStallAccounting.Lowering) {
        PlaybackLog.bufferingLowering(
            operation: "quality_change",
            estimateKbps: lowering.estimateKbps,
            observedKbps: lowering.observedThroughputKbps,
            stallSeconds: accounting.inProgressStallSeconds(at: nowSeconds()))
        keptEstimateKbps = lowering.estimateKbps
        if lowering.hasSlowLinkEvidence {
            requestReplan(
                operation: .qualityChange,
                qualityPreference: "auto",
                bandwidthEstimateKbps: lowering.estimateKbps,
                bandwidthEstimateSource: .observedRebuffer,
                observedThroughputKbps: lowering.observedThroughputKbps)
        } else {
            // No source: the server plans under the estimate and records nothing.
            requestReplan(
                operation: .qualityChange,
                qualityPreference: "auto",
                bandwidthEstimateKbps: lowering.estimateKbps)
        }
    }

    // MARK: - Subtitles

    func reportSubtitleFailure() {
        guard model.notice?.kind != .failure else { return }
        model.show(PlaybackNotice(kind: .warning, message: L10n.string("The player could not turn on that subtitle.")))
    }

    func clearSubtitleArtifact(keepEmbedded: Bool = false) {
        if !keepEmbedded { engine.aetherEngine.clearEmbeddedSubtitle() }
        styledTask?.cancel()
        styledTask = nil
        styledRenderer = nil
        subtitleLoadTask?.cancel()
        pgsRenderTask?.cancel()
        subtitleFetchID &+= 1
        loadedSubtitleKey = nil
        subtitleArtifactLoadState = .idle
        subtitleTimeline = SubtitleTimeline()
        pgsTimeline = nil
        pgsIndex = nil
        model.pgsFrame = nil
        model.update(subtitleCue: nil)
    }

    func loadSubtitleArtifact(_ rawURL: String, isPGS: Bool = false, fontURL: String? = nil) {
        if loadedSubtitleKey == rawURL {
            switch subtitleArtifactLoadState {
            case .loading: return
            case .loaded(_, let count) where count > 0:
                updateSubtitleCue(at: coordinator.sourcePosition() ?? model.positionSeconds)
                return
            default: break
            }
        }
        clearSubtitleArtifact()
        loadedSubtitleKey = rawURL
        let fetchID = subtitleFetchID
        subtitleArtifactLoadState = .loading(url: rawURL)
        let transport = self.transport
        subtitleLoadTask = Task { [weak self] in
            do {
                let data = try await transport.fetchSubtitle(artifactURL: rawURL)
                try Task.checkCancellation()
                let bitmap = isPGS ? try await PGSTimeline.parse(data) : nil
                let text = isPGS ? "" : SubtitleDocument.decode(data)
                var styled: StyledSubtitleRenderer?
                if text.range(of: "[Events]", options: .caseInsensitive) != nil, !text.hasPrefix("WEBVTT") {
                    var fonts: Data?
                    if let fontURL, URLComponents(string: fontURL)?.path.hasSuffix("/fonts") == true {
                        fonts = try? await transport.fetchSubtitle(artifactURL: fontURL)
                    }
                    try Task.checkCancellation()
                    let aspect = Double(self?.model.pictureAspect ?? 0)
                    styled = await StyledSubtitleRenderer.make(script: Data(text.utf8), fonts: fonts, aspect: aspect)
                }
                guard let self, self.subtitleFetchID == fetchID else { return }
                self.pgsTimeline = bitmap
                if bitmap == nil && styled == nil {
                    self.subtitleTimeline = SubtitleTimeline(cues: SubtitleDocument.cues(in: text))
                }
                if let styled { self.startStyledSubtitles(styled) }
                let count = bitmap?.count ?? styled?.eventCount ?? self.subtitleTimeline.cues.count
                self.subtitleArtifactLoadState = .loaded(url: rawURL, cues: count)
                self.updateSubtitleCue(at: self.coordinator.sourcePosition() ?? self.model.positionSeconds)
                PlaybackLog.subtitleLoaded(cues: count)
            } catch {
                guard let self, self.subtitleFetchID == fetchID else { return }
                self.subtitleArtifactLoadState = .failed(url: rawURL)
                self.reportSubtitleFailure()
                PlaybackLog.subtitleFailed(error)
            }
        }
    }

    /// Waits (bounded) for the overlay's artifact fetch for `url` to settle,
    /// so a subtitle is only reported active once its cues actually loaded.
    /// Returns the settled state, or nil when the wait timed out.
    func awaitSubtitleArtifactLoad(of url: String, timeoutSeconds: Double = 8) async -> SubtitleArtifactLoadState? {
        let deadline = nowSeconds() + timeoutSeconds
        while nowSeconds() < deadline {
            switch subtitleArtifactLoadState {
            case .loaded(let loadedURL, _) where loadedURL == url: return subtitleArtifactLoadState
            case .failed(let failedURL) where failedURL == url: return subtitleArtifactLoadState
            case .idle where loadedSubtitleKey != url: return nil
            default:
                if Task.isCancelled { return nil }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
        return nil
    }

    // MARK: - Audio

    func applyAudioTracks(for plan: PlaybackPlan, requested: TrackIdentity? = nil) async {
        func rememberSelection() {
            guard !finished, !Task.isCancelled, coordinator.currentPlan?.planID == plan.planID,
                  let requested, plan.selectedTracks.audio == requested,
                  let version = originalWatch?.versions.first(where: { $0.fileID == plan.effectiveMediaFileID })
            else { return }
            episodeAudioStore?.save(requested.index, in: version)
        }
        guard plan.delivery == .originalHTTP else {
            rememberSelection()
            model.update(audioOptions: applyingAudioSourceFilter(nonDirectAudioOptions(for: plan)))
            return
        }
        let options = await coordinator.audioTrackOptions()
        guard coordinator.currentPlan?.planID == plan.planID else { return }
        let wanted = plan.selectedTracks.audio
        if let wanted, (!options.isEmpty || wanted.index > 0),
           !options.contains(where: { $0.index == wanted.index }) {
            guard !coordinator.attemptKeyHistory().contains(plan.planAttemptKey),
                  coordinator.attemptCount < PlaybackRecoveryPolicy.maximumAttemptCount else {
                fail(.connectionLost)
                return
            }
            coordinator.excludeCurrentPlan()
            requestReplan(operation: .failureRecovery, failure: PlaybackFailureReport(
                classification: "load_failed", message: nil, decoderName: nil))
            return
        }
        if let wanted, options.contains(where: { $0.index == wanted.index && !$0.isSelected }) {
            accounting.allowMediaToSettle(at: nowSeconds())
            await coordinator.selectAudio(wanted)
            guard coordinator.currentPlan?.planID == plan.planID else { return }
        }
        rememberSelection()
        let choices = options.map { option in
            AudioTrackOption(index: option.index, id: "file:\(plan.effectiveMediaFileID):audio:\(option.index)",
                             name: option.name, language: option.language,
                             isSelected: wanted.map { $0.index == option.index } ?? option.isSelected,
                             isAuxiliary: option.isAuxiliary)
        }
        model.update(audioOptions: applyingAudioSourceFilter(choices))
    }

    /// Applies the Mac-local audio-source filter: when enabled, commentary and
    /// audio-description tracks are hidden from the audio menu (never removed
    /// from what actually plays). The filter is a presentation choice.
    private func applyingAudioSourceFilter(_ options: [AudioTrackOption]) -> [AudioTrackOption] {
        guard PlayerAudioSourceFilterStore().enabled else { return options }
        return options.filter { !$0.isAuxiliary }
    }

    /// The audio menu for a remux or transcode plan, built from `getWatchState`'s
    /// `versions[].audio_tracks`. The plan names only the selected track, so the
    /// selectable list and the current selection come from the watch document
    /// threaded into the request, not from the plan.
    ///
    /// Note (verify before shipping): `WatchAudioTrack` carries no explicit index
    /// field. The ordinal a `track_change` replan addresses (and the plan's
    /// `selected_tracks.audio.index`) is taken to be the track's array position,
    /// matching the documented "zero-based audio track ordinal" and the version's
    /// `effective_audio_track_index`. This must be verified against a real
    /// multi-audio-track remux/transcode session. The identity id is rebuilt as
    /// `file:{effective_media_file_id}:audio:{index}`, the same shape the server
    /// itself emits (`TrackIDV3`).
    private func nonDirectAudioOptions(for plan: PlaybackPlan) -> [AudioTrackOption] {
        // The plan's selected ordinal is authoritative once it exists (a track
        // change re-plans onto it); the version's effective index is the start
        // selection, and the fallback when the plan omits the index.
        let version = originalWatch?.versions.first { $0.fileID == plan.effectiveMediaFileID }
        guard version != nil || originalWatch == nil else { return [] }
        let fallback = originalWatch == nil ? watchEffectiveAudioTrackIndex : version?.effectiveAudioTrackIndex
        let selectedIndex = plan.selectedTracks.audio?.index ?? fallback
        return (version?.audioTracks ?? watchAudioTracks).enumerated().map { index, track in
            let name = Self.audioTrackName(track, index: index)
            return AudioTrackOption(
                index: index,
                id: "file:\(plan.effectiveMediaFileID):audio:\(index)",
                name: name,
                language: track.language,
                isSelected: index == selectedIndex,
                isAuxiliary: AudioTrackOption.nameLooksAuxiliary(name))
        }
    }

    /// A readable label for one of the file's own audio tracks.
    static func audioTrackName(_ track: WatchAudioTrack, index: Int) -> String {
        if let title = track.title, !title.isEmpty { return title }
        if let embedded = track.embeddedTitle, !embedded.isEmpty { return embedded }
        let language = track.language.flatMap { value -> String? in
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return (trimmed.isEmpty || trimmed.lowercased() == "und") ? nil : trimmed.uppercased()
        }
        let codec = track.codec?.uppercased()
        let parts = [language, codec].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? L10n.string("Track {number}", arguments: ["number": String(index + 1)]) : parts.joined(separator: " · ")
    }

}
