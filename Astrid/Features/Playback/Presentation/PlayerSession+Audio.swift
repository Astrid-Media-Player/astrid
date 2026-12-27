//
//  PlayerSession+Audio.swift
//  Astrid
//

import Foundation

@MainActor
extension PlayerSession {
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
        let isListed = !options.isEmpty
        if let wanted, !isOffline, isListed || wanted.index > 0,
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
            // A viewer's switch may be waiting when the engine reports ready.
            guard requested != nil || audioSwitch?.planID != plan.planID
                    || audioSwitch?.index != wanted.index else { return }
            await switchAudio(to: wanted, for: plan, onConfirmed: rememberSelection)
            return
        }
        rememberSelection()
        publishAudio(options, for: plan)
    }

    /// Asks the player for another of the file's own audio tracks. The player
    /// may take a while or refuse, so the menu keeps showing the track that is
    /// playing until the switch is confirmed.
    func switchAudio(
        to wanted: TrackIdentity, for plan: PlaybackPlan, onConfirmed: @escaping () -> Void = {}
    ) async {
        audioSwitch?.task.cancel()
        accounting.allowMediaToSettle(at: nowSeconds())
        let task = Task { [weak self] in
            guard let coordinator = self?.coordinator else { return }
            await coordinator.selectAudio(wanted)
            for attempt in 0..<50 {
                let options = await coordinator.audioTrackOptions()
                guard let self, !Task.isCancelled, !self.finished,
                      coordinator.currentPlan?.planID == plan.planID else { return }
                self.publishAudio(options, for: plan)
                if options.contains(where: { $0.index == wanted.index && $0.isSelected }) {
                    onConfirmed()
                    break
                }
                if attempt < 49 { try? await Task.sleep(for: .milliseconds(100)) }
            }
            guard !Task.isCancelled else { return }
            self?.audioSwitch = nil
        }
        audioSwitch = AudioSwitch(planID: plan.planID, index: wanted.index, task: task)
    }

    private func publishAudio(_ options: [AudioTrackOption], for plan: PlaybackPlan) {
        // Until the player names a track, the plan's is the best answer.
        let planned = options.contains(where: \.isSelected) ? nil : plan.selectedTracks.audio?.index
        let choices = options.map { option in
            AudioTrackOption(index: option.index, id: "file:\(plan.effectiveMediaFileID):audio:\(option.index)",
                             name: option.name, language: option.language,
                             isSelected: option.isSelected || option.index == planned,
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
