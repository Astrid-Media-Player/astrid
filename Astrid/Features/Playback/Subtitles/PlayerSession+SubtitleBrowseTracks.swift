//
//  PlayerSession+SubtitleBrowseTracks.swift
//  Astrid
//

import Foundation

@MainActor
extension PlayerSession {
    // MARK: - Tracks

    /// The replan's `selected_tracks`: the playing audio plus the stored
    /// subtitle's identity when the current plan already lists it, or the
    /// subtitle positioned by its stored id (the server resolves a selection
    /// carrying `stored_subtitle_id`). Echoing the plan's current subtitle
    /// instead is the `track_change` off semantics; here an explicit track is
    /// always named once the stored row is known.
    func subtitleActivationTracks(
        for plan: PlaybackPlan, stored: StoredSubtitle
    ) -> SelectedTracksSelection {
        let audio = plan.selectedTracks.audio.map { TrackSelection(id: $0.id, index: $0.index) }
        // The new stored subtitle is a downloaded track: in the combined
        // ordinal space it follows the external and embedded tracks. Its
        // exact ordinal in the new plan is checked below; when the current
        // plan already carries it, its identity is echoed unchanged.
        let subtitle: TrackSelection
        if let existing = plan.subtitle.inventory.first(where: { $0.storedSubtitleID == stored.id }) {
            subtitle = TrackSelection(id: existing.trackID, index: existing.combinedIndex)
        } else {
            let nextIndex = Self.nextDownloadedOrdinal(in: plan.subtitle.inventory)
            let id = Self.downloadedTrackID(for: plan, ordinal: nextIndex)
            subtitle = TrackSelection(id: id, index: nextIndex)
        }
        return SelectedTracksSelection(audio: audio, subtitle: subtitle)
    }

    /// The ordinal a newly downloaded subtitle takes: one past the highest
    /// combined index in the plan's inventory. The inventory is the dense
    /// combined space, so the next downloaded row lands at its end.
    nonisolated static func nextDownloadedOrdinal(in inventory: [SubtitleTrack]) -> Int {
        (inventory.map(\.combinedIndex).max() ?? -1) + 1
    }

    /// The track identity shape the server emits (`file:{file}:subtitle:{n}`).
    nonisolated static func downloadedTrackID(for plan: PlaybackPlan, ordinal: Int) -> String {
        "file:\(plan.effectiveMediaFileID):subtitle:\(ordinal)"
    }

    /// The inventory entry the freshly downloaded subtitle became.
    nonisolated static func activateableTrack(for storedID: String, in inventory: [SubtitleTrack]) -> SubtitleTrack? {
        if let byID = inventory.first(where: { $0.storedSubtitleID == storedID }) {
            return byID
        }
        return inventory.last { track in
            guard track.source == .downloaded, let url = track.url,
                  let components = URLComponents(string: url),
                  let value = components.queryItems?.first(where: { $0.name == "downloaded_subtitle_id" })?.value else {
                return false
            }
            return value == storedID
        }
    }

    // MARK: - Failure mapping

    nonisolated static func activationFailureMessage(for error: PlaybackTransportError) -> String {
        switch error {
        case .sessionGone, .sessionEnded, .sessionPausedTimeout:
            L10n.string("Playback has ended.")
        case .unauthorised, .profileVerificationRequired:
            L10n.string("This profile can no longer change subtitles.")
        case .refused(_, let message?, _):
            message.isEmpty ? L10n.string("The player could not turn on that subtitle.") : message
        case .refused:
            L10n.string("The player could not turn on that subtitle.")
        case .validation(let message):
            message.isEmpty ? L10n.string("The player could not turn on that subtitle.") : message
        case .dependencyUnavailable, .unavailable, .network:
            L10n.string("The server could not be reached. The subtitle was not turned on.")
        case .mediaUnavailable, .conflict, .idempotencyConflict, .installationChanged, .replacementRequired:
            L10n.string("The player could not turn on that subtitle.")
        }
    }

    nonisolated static func activationFailureMessage(for terminal: PlaybackTerminal) -> String {
        if let message = terminal.message, !message.isEmpty { return message }
        return L10n.string("The player could not turn on that subtitle.")
    }

    nonisolated static func providerWarning(for status: SubtitleProviderStatus) -> String {
        if !status.allowed {
            return L10n.string("This profile is not allowed to search for subtitles.")
        }
        switch status.state {
        case "disabled":
            return L10n.string("Subtitle providers are turned off on this server.")
        case "not_configured":
            return L10n.string("No subtitle providers are connected to this server.")
        case "unsupported":
            return L10n.string("This server does not offer subtitle search.")
        default:
            return L10n.string("No subtitle providers are available right now.")
        }
    }

    // MARK: - Activation checks

    /// Checks that the playback and file are still the ones the operation
    /// started against, then activates the stored subtitle.
    func activateStoredSubtitle(
        _ stored: StoredSubtitle, onFile mediaFileID: String, identity: SubtitleMediaIdentity,
        origin: SubtitleOperationOrigin, phase: (@MainActor (SubtitleBrowseModel.UploadPhase) -> Void)?
    ) async -> SubtitleAddOutcome {
        // The playback may have changed (or the dialog opened for another
        // item) while the provider was answering: the stored row belongs to
        // the file that was playing when the dialog was opened.
        guard isSamePlaybackSession(origin), identity.mediaFileID == mediaFileID else {
            return .activationFailed(L10n.string("Playback changed, so the subtitle was not turned on."))
        }
        if !stored.mediaFileID.isEmpty, stored.mediaFileID != mediaFileID {
            return .activationFailed(L10n.string("The subtitle was saved, but for a different file."))
        }
        return await activateDownloadedSubtitle(
            stored, onFile: mediaFileID, origin: origin, phase: phase)
    }

    /// The media file, session and attempt a subtitle operation starts
    /// against, for checking after each await.
    struct SubtitleOperationOrigin: Equatable, Sendable {
        let mediaFileID: String
        let sessionID: String
        let attemptID: String
    }

    func captureSubtitleOrigin(mediaFileID: String) -> SubtitleOperationOrigin? {
        guard let plan = coordinator.currentPlan,
              let attemptID = coordinator.attemptID,
              SubtitleMediaIdentity.mediaFileID(for: plan) == mediaFileID else { return nil }
        return SubtitleOperationOrigin(
            mediaFileID: mediaFileID, sessionID: plan.sessionID, attemptID: attemptID)
    }

    func isSamePlaybackSession(_ origin: SubtitleOperationOrigin) -> Bool {
        isSamePlaybackSession(
            mediaFileID: origin.mediaFileID, sessionID: origin.sessionID, attemptID: origin.attemptID)
    }

    // MARK: - Local file upload

    func uploadSubtitle(
        mediaFileID: String, file: ValidatedSubtitleFile, identity: SubtitleMediaIdentity,
        progress: @escaping @MainActor (Double) -> Void,
        phase: @escaping @MainActor (SubtitleBrowseModel.UploadPhase) -> Void
    ) async -> SubtitleAddOutcome {
        guard !isOffline else {
            return .failed(L10n.string("Subtitles cannot be added during offline playback."))
        }
        guard let scope = subtitleBrowseScope() else {
            return .failed(L10n.string("Subtitle search is not available for this playback."))
        }
        guard let origin = captureSubtitleOrigin(mediaFileID: mediaFileID) else {
            return .failed(L10n.string("Playback has ended."))
        }
        guard !isSubtitleOperationInFlight else {
            return .failed(L10n.string("Another subtitle is already being added."))
        }
        let upload = SubtitleUpload(
            filename: file.filename, data: file.data, language: nil,
            languageOverride: false, releaseName: "", hearingImpaired: false)
        let stored: StoredSubtitle
        isSubtitleOperationInFlight = true
        defer { isSubtitleOperationInFlight = false }
        switch await uploadStoredSubtitle(
            upload, mediaFileID: mediaFileID, scope: scope, progress: progress
        ) {
        case .success(let value):
            stored = value
        case .failure(let outcome):
            return outcome
        }
        // The upload has finished; the remaining steps are loading the new
        // track into the player and making it the active subtitle.
        phase(.loadingIntoPlayer)
        return await activateStoredSubtitle(
            stored, onFile: mediaFileID, identity: identity, origin: origin, phase: phase)
    }

    /// Uploads the validated file once, mapping transport failures to the
    /// outcome the dialog shows.
    func uploadStoredSubtitle(
        _ upload: SubtitleUpload, mediaFileID: String, scope: ProfileScope,
        progress: @escaping @MainActor (Double) -> Void
    ) async -> SubtitleOperationResult<StoredSubtitle> {
        do {
            // The upload is non-retryable: sent exactly once. URLSession
            // reports the transfer progress through the task; the multipart
            // body is a single data task so its fraction is real. The total
            // wait is bounded so the spinner cannot stay up forever.
            let client = subtitleClient
            let progressSink = progress
            let stored = try await SubtitleOperationTimeout.run(seconds: Self.uploadTimeoutSeconds) {
                try await Self.performUpload(
                    upload, mediaFileID: mediaFileID, scope: scope, client: client,
                    progress: progressSink)
            }
            return .success(stored)
        } catch is SubtitleOperationTimeout.TimedOut {
            return .failure(.unknownOutcome(""))
        } catch let error as SiloAPIError where error.isCancellation {
            return .failure(.failed(L10n.string("The subtitle upload was cancelled.")))
        } catch let error as SiloAPIError {
            if SubtitleBrowseSessionRules.isUncertainDownload(error) {
                return .failure(.unknownOutcome(""))
            }
            return .failure(.failed(SubtitleBrowseErrorText.message(
                for: error, fallback: L10n.string("Could not add that subtitle. Try again."))))
        } catch is CancellationError {
            return .failure(.failed(L10n.string("The subtitle upload was cancelled.")))
        } catch {
            return .failure(.unknownOutcome(""))
        }
    }
}
