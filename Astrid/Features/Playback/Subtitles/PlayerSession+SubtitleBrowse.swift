//
//  PlayerSession+SubtitleBrowse.swift
//  Astrid
//

import Foundation
import OSLog

/// The playback session's half of the subtitle browser: who the session is
/// searching as, the Silo provider calls, and the handoff from a downloaded
/// subtitle to the existing playback engine.
///
/// The flow follows the documented contract (`docs/subtitles-api.md`):
///
/// 1. `POST /api/v2/subtitles/search` with the playing `media_file_id` and the
///    language filters. Search is read-only and retryable.
/// 2. `POST /api/v2/subtitles/download` with the chosen result echoed back.
///    It is `non_retryable`: sent once, never replayed.
/// 3. The server stores the subtitle as a downloaded track of the file and
///    answers its stored row. A fresh `track_change` replan for the current
///    session returns a plan whose `subtitle.inventory` lists the new track
///    (in the combined ordinal space, after the external and embedded tracks)
///    with its fetchable sidecar URL.
/// 4. The session selects that track exactly as the menu does
///    (`applySubtitleLocally` + `coordinator.selectSubtitle`), so the overlay
///    fetches the plan's artifact and the cues render above the picture. No
///    seek, reload or restart is issued: when the replan names the same
///    transport, the plan is adopted in place (§8); otherwise the existing
///    replacement path loads the plan at the server's own timeline position.
@MainActor
extension PlayerSession: SubtitleBrowseActing {
    /// The scope the subtitle calls act as. Normally the scope playback was
    /// started with; the transport's own credentials are used when a session
    /// was built without one (tests, or a future caller that omitted it).
    func subtitleBrowseScope() -> ProfileScope? {
        if let scope = originalScope { return scope }
        if let transport = transport as? PlaybackAPIClient {
            return ProfileScope(
                baseURL: transport.baseURL,
                accessToken: transport.accessToken,
                profileID: transport.profileID,
                profileToken: transport.profileToken)
        }
        // A transport that is not the URLSession client (tests, or a custom
        // transport): the subtitle client is injected separately, so the
        // absence of a scope only means the session was built without one.
        return subtitleClientScopeFallback
    }

    /// Builds the subtitle browser for this playback. The current plan's own
    /// media file is the one the server plans and searches against.
    func makeSubtitleBrowser(model: PlayerModel) -> SubtitleBrowseModel? {
        guard let plan = coordinator.currentPlan,
              let mediaFileID = SubtitleMediaIdentity.mediaFileID(for: plan) else {
            return nil
        }
        let container = plan.stream.container ?? plan.source?.container
        let identity: SubtitleMediaIdentity
        if let originalWatch {
            identity = SubtitleMediaIdentity.from(
                watch: originalWatch, mediaFileID: mediaFileID, fallbackPath: originalFilePath,
                container: container)
        } else {
            let parsed = SubtitleTitleParser.parse(path: originalFilePath ?? model.title)
            let hints = originalFilePath.map(SubtitleTitleParser.releaseHints(for:)) ?? ReleaseHints(tokens: [], edition: nil)
            identity = SubtitleMediaIdentity(
                mediaFileID: mediaFileID,
                title: parsed.title.isEmpty ? model.title : parsed.title,
                year: parsed.year,
                seriesTitle: model.seriesTitle,
                seasonNumber: nil,
                episodeNumber: nil,
                releaseTokens: hints.tokens,
                edition: hints.edition,
                container: container,
                filePath: originalFilePath)
        }
        return SubtitleBrowseModel(
            identity: identity, actor: self, model: model,
            memoryScope: subtitleBrowseScope(),
            defaultLanguage: SubtitleBrowseModel.LanguageFilter.preferredDefault(
                profilePreference: originalPreferredSubtitleLanguage))
    }

    // Operation waits are bounded so a stalled provider or server cannot
    // leave a loading indicator up indefinitely.
    nonisolated static let downloadTimeoutSeconds: Double = 90
    nonisolated static let uploadTimeoutSeconds: Double = 120
    nonisolated static let activationTimeoutSeconds: Double = 45

    // MARK: - Operation token

    func currentSearchToken() -> SubtitleOperationToken? {
        guard let plan = coordinator.currentPlan,
              let attemptID = coordinator.attemptID,
              let mediaFileID = SubtitleMediaIdentity.mediaFileID(for: plan) else { return nil }
        return SubtitleOperationToken(
            mediaFileID: mediaFileID, sessionID: plan.sessionID,
            playbackAttemptID: attemptID)
    }

    func isCurrentSearchToken(_ token: SubtitleOperationToken?, mediaFileID: String) -> Bool {
        guard let token, token.mediaFileID == mediaFileID,
              let plan = coordinator.currentPlan,
              let attemptID = coordinator.attemptID else { return false }
        return token.matches(
            mediaFileID: SubtitleMediaIdentity.mediaFileID(for: plan) ?? "",
            sessionID: plan.sessionID, attemptID: attemptID)
    }

    /// Whether the live playback is still the session and media a subtitle
    /// operation was started for. A different session (a new attempt after
    /// the session expired) or a different media file means the operation's
    /// result must not be activated.
    func isSamePlaybackSession(mediaFileID: String, sessionID: String, attemptID: String) -> Bool {
        guard let plan = coordinator.currentPlan,
              let liveAttempt = coordinator.attemptID else { return false }
        return plan.sessionID == sessionID
            && liveAttempt == attemptID
            && SubtitleMediaIdentity.mediaFileID(for: plan) == mediaFileID
    }

    // MARK: - Provider availability

    func providerAvailability() async -> SubtitleBrowseModel.ProviderState {
        if subtitleProvidersUnsupported {
            return .notConfigured(L10n.string("This server does not offer subtitle search."))
        }
        guard let scope = subtitleBrowseScope() else {
            return .notConfigured(L10n.string("Subtitle search is not available for this playback."))
        }
        do {
            let status = try await subtitleClient.providerStatus(scope: scope)
            if status.isAvailable { return .available }
            return .notConfigured(Self.providerWarning(for: status))
        } catch {
            if let error = error as? SiloAPIError, SubtitleBrowseSessionRules.isUnsupported(error) {
                // An older server without the provider operations: the
                // search itself stays offered (the server's own refusal is
                // shown if the viewer presses Search).
                subtitleProvidersUnsupported = true
                return .unknown
            }
            // A transient failure keeps search offered: the search answers
            // for itself when the viewer presses it.
            return .unknown
        }
    }

    // MARK: - Search

    func search(mediaFileID: String, languages: [String], query: String) async throws -> SubtitleSearchResponse {
        guard let scope = subtitleBrowseScope() else {
            throw SiloAPIError.malformedProblem(statusCode: 0)
        }
        // The server keys the provider search on the playing file itself; the
        // viewer's search text is the title context the dialog shows. The
        // language filter is the only search parameter the contract takes.
        _ = query
        async let listing = subtitleClient.storedSubtitles(mediaFileID: mediaFileID, scope: scope)
        var response = try await subtitleClient.searchSubtitles(
            mediaFileID: mediaFileID, languages: languages, scope: scope)
        let stored = try await listing
        response.storedKeys = downloadedSubtitleKeys[mediaFileID] ?? []
        for result in response.results where stored.contains(where: { $0.matches(result, fileID: mediaFileID) }) {
            response.storedKeys.insert(result.uniqueKey)
        }
        return response
    }

    // MARK: - Download and activation

    func addSubtitle(
        mediaFileID: String, result: SubtitleSearchResult, identity: SubtitleMediaIdentity
    ) async -> SubtitleAddOutcome {
        guard let scope = subtitleBrowseScope() else {
            return .failed(L10n.string("Subtitle search is not available for this playback."))
        }
        // Capture the exact media item and playback session this retrieval
        // belongs to before the first await. The download and activation are
        // both checked against it afterwards: a subtitle is never applied to
        // another media item or another session.
        guard let origin = captureSubtitleOrigin(mediaFileID: mediaFileID) else {
            return .failed(L10n.string("Playback has ended."))
        }
        guard !isSubtitleOperationInFlight else {
            return .failed(L10n.string("Another subtitle is already being added."))
        }
        // The download is non-retryable: sent exactly once. A provider
        // download can take a while; the wait is bounded so the row's
        // spinner cannot stay up forever. A timeout after the request may
        // have reached Silo is an uncertain outcome, like a lost response.
        let stored: StoredSubtitle
        isSubtitleOperationInFlight = true
        defer { isSubtitleOperationInFlight = false }
        // Another client may have added this release since the search.
        do {
            let storedRows = try await subtitleClient.storedSubtitles(mediaFileID: mediaFileID, scope: scope)
            guard isSamePlaybackSession(origin), !Task.isCancelled else {
                return .failed(L10n.string("Playback has ended."))
            }
            if downloadedSubtitleKeys[mediaFileID]?.contains(result.uniqueKey) == true
                || storedRows.contains(where: { $0.matches(result, fileID: mediaFileID) }) {
                return .activationFailed(L10n.string("Already on server"))
            }
        } catch {
            return .failed(SubtitleBrowseErrorText.message(
                for: error, fallback: L10n.string("Could not check which subtitles are on the server.")))
        }
        switch await downloadSubtitle(mediaFileID: mediaFileID, result: result, scope: scope) {
        case .success(let value):
            stored = value
            downloadedSubtitleKeys[mediaFileID, default: []].insert(result.uniqueKey)
        case .failure(let outcome):
            return outcome
        }

        return await activateStoredSubtitle(
            stored, onFile: mediaFileID, identity: identity, origin: origin, phase: nil)
    }

    /// Downloads the chosen result once, mapping transport failures to the
    /// outcome the dialog shows.
    func downloadSubtitle(
        mediaFileID: String, result: SubtitleSearchResult, scope: ProfileScope
    ) async -> SubtitleOperationResult<StoredSubtitle> {
        // The download is non-retryable: sent exactly once. A provider
        // download can take a while; the wait is bounded so the row's
        // spinner cannot stay up forever. A timeout after the request may
        // have reached Silo is an uncertain outcome, like a lost response.
        let client = subtitleClient
        do {
            let stored = try await SubtitleOperationTimeout.run(seconds: Self.downloadTimeoutSeconds) {
                try await client.downloadSubtitle(mediaFileID: mediaFileID, result: result, scope: scope)
            }
            return .success(stored)
        } catch is SubtitleOperationTimeout.TimedOut {
            return .failure(.unknownOutcome(L10n.string("The request timed out.")))
        } catch let error as SiloAPIError where error.isCancellation {
            return .failure(.failed(L10n.string("The subtitle download was canceled.")))
        } catch let error as SiloAPIError {
            if SubtitleBrowseSessionRules.isUncertainDownload(error) {
                let reason = SubtitleBrowseErrorText.message(for: error, fallback: "")
                return .failure(.unknownOutcome(reason))
            }
            return .failure(.failed(SubtitleBrowseErrorText.message(
                for: error, fallback: L10n.string("Could not add that subtitle. Try again."))))
        } catch is CancellationError {
            return .failure(.failed(L10n.string("The subtitle download was canceled.")))
        } catch {
            return .failure(.unknownOutcome(""))
        }
    }

    /// Uploads the file with real transfer progress when the client supports
    /// it. The multipart upload goes through the session's diagnostics and
    /// request rules; `progress` is only called with measured fractions.
    nonisolated static func performUpload(
        _ upload: SubtitleUpload, mediaFileID: String, scope: ProfileScope,
        client: any SubtitleBrowsing,
        progress: @escaping @MainActor (Double) -> Void
    ) async throws -> StoredSubtitle {
        if let real = client as? SubtitleBrowseClient {
            // URLSession measures the bytes it sends; the fraction is real.
            return try await real.uploadSubtitle(
                mediaFileID: mediaFileID, upload: upload, scope: scope, progress: { fraction in
                    Task { @MainActor in progress(fraction) }
                })
        }
        return try await client.uploadSubtitle(
            mediaFileID: mediaFileID, upload: upload, scope: scope)
    }

    /// Asks the server for a plan that names the freshly stored subtitle and
    /// activates it in the existing player without touching playback position
    /// or restarting the stream.
    func activateDownloadedSubtitle(
        _ stored: StoredSubtitle, onFile mediaFileID: String, origin: SubtitleOperationOrigin,
        phase: (@MainActor (SubtitleBrowseModel.UploadPhase) -> Void)? = nil
    ) async -> SubtitleAddOutcome {
        guard isSamePlaybackSession(origin),
              let plan = coordinator.currentPlan,
              let attemptID = coordinator.attemptID else {
            return .activationFailed(L10n.string("Playback has ended."))
        }
        let request = ReplanRequest(
            installationID: installationID,
            sessionID: plan.sessionID,
            operation: .trackChange,
            playbackAttemptID: attemptID,
            replanRequestID: UUID().uuidString,
            failedPlanID: plan.planID,
            planAttemptID: plan.planID,
            planAttemptKey: plan.planAttemptKey,
            attemptedPlanKeys: coordinator.attemptKeyHistory(),
            attemptCount: max(1, coordinator.attemptCount),
            qualityPreference: qualityPreference,
            positionSeconds: coordinator.sourcePosition(),
            clientFeatures: clientFeatures,
            failure: nil,
            selectedTracks: subtitleActivationTracks(for: plan, stored: stored),
            capabilities: capabilities,
            playbackContext: playbackContext)
        reportPlanSummary(for: plan)
        PlaybackLog.subtitleBrowseReplanRequested(storedSubtitleID: stored.id)

        let decision: PlaybackDecision
        switch await requestActivationReplan(request) {
        case .success(let value):
            decision = value
        case .failure(let outcome):
            return outcome
        }

        // A replan answer that arrives after the playback session ended or
        // changed is discarded: it belongs to another session's plan.
        guard isSamePlaybackSession(origin) else {
            return .activationFailed(L10n.string("Playback changed, so the subtitle was not turned on."))
        }

        switch decision {
        case .unavailable(let terminal):
            let message = terminal.message ?? Self.activationFailureMessage(for: terminal)
            PlaybackLog.subtitleBrowseActivationFailed(message)
            return .activationFailed(message)

        case .playable(let newPlan):
            return await adoptActivatedPlan(
                newPlan, stored: stored, priorSessionID: plan.sessionID, phase: phase)
        }
    }

    /// Sends the one replan, its refusal reported here rather than routed
    /// through recovery: a failed subtitle activation must leave playback
    /// alone. The wait is bounded by the replan's own lease scaled up so a
    /// stalled server cannot leave the activation spinner up.
    func requestActivationReplan(
        _ request: ReplanRequest
    ) async -> SubtitleOperationResult<PlaybackDecision> {
        let transport = self.transport
        do {
            let decision = try await SubtitleOperationTimeout.run(seconds: Self.activationTimeoutSeconds) {
                try await transport.replan(request)
            }
            return .success(decision)
        } catch is SubtitleOperationTimeout.TimedOut {
            let message = L10n.string("The server did not answer in time. The subtitle was not turned on.")
            PlaybackLog.subtitleBrowseActivationFailed(message)
            return .failure(.activationFailed(message))
        } catch let error as PlaybackTransportError {
            if error.isCancellation {
                return .failure(.activationFailed(L10n.string("The subtitle could not be turned on right now.")))
            }
            let message = Self.activationFailureMessage(for: error)
            PlaybackLog.subtitleBrowseActivationFailed(message)
            return .failure(.activationFailed(message))
        } catch {
            let message = L10n.string("The server could not be reached. The subtitle was not turned on.")
            PlaybackLog.subtitleBrowseActivationFailed(message)
            return .failure(.activationFailed(message))
        }
    }

    /// Adopts a replan that names the stored subtitle and confirms that the
    /// player actually shows it.
    func adoptActivatedPlan(
        _ newPlan: PlaybackPlan, stored: StoredSubtitle, priorSessionID: String,
        phase: (@MainActor (SubtitleBrowseModel.UploadPhase) -> Void)?
    ) async -> SubtitleAddOutcome {
        // The subtitle is in the new plan's inventory: locate it by its
        // stored row id (or, on a server that does not publish that
        // field, by the newest downloaded track's sidecar URL carrying
        // `downloaded_subtitle_id`).
        guard let targetTrack = Self.activateableTrack(for: stored.id, in: newPlan.subtitle.inventory),
              priorSessionID == newPlan.sessionID,
              coordinator.currentPlan?.sessionID == newPlan.sessionID else {
            let message = L10n.string("The subtitle was saved, but it could not be turned on now.")
            PlaybackLog.subtitleBrowseActivationFailed(message)
            return .activationFailed(message)
        }
        // A track the server marks unplayable has no rendering route at
        // all: the player cannot turn it on, so say so rather than
        // reporting success.
        guard !targetTrack.isUnplayable else {
            let message = L10n.string("The player could not turn on that subtitle.")
            PlaybackLog.subtitleBrowseActivationFailed(message)
            return .activationFailed(message)
        }
        phase?(.activating)
        let keptTransport = coordinator.adoptReplan(newPlan, allowReuse: true)
        if keptTransport {
            // Same stream, same timeline, same recipe: only the plan's
            // subtitle decision moved (§8). The plan is adopted in place
            // and the viewer's position, playback state and buffers are
            // untouched.
            PlaybackLog.replanAdoptedInPlace(.trackChange)
            if model.notice?.kind == .failure { model.show(nil) }
            model.update(plan: newPlan)
            showBandwidthLimitNoticeIfNeeded(newPlan)
            applySubtitleLocally(targetTrack, plan: newPlan)
        } else {
            // The server answered with a new transport (for example a
            // burn-in track that forces a transcode). The existing
            // replacement path loads the plan at the server's timeline,
            // which resumes at the source position; the viewer's pause
            // intent is kept.
            let resume = model.wantsToPlay
            model.update(plan: newPlan)
            await replaceLoadedPlan(newPlan, resumePlayback: resume)
            return await confirmActivation(of: stored, track: targetTrack, plan: newPlan)
        }
        return await confirmActivation(of: stored, track: targetTrack, plan: newPlan)
    }

    /// Verifies that the player actually shows the subtitle before the dialog
    /// reports success and closes. The state is checked after the local
    /// selection took effect: the model reflects the track, and for an
    /// overlay-drawn subtitle its document actually loaded (a failed or empty
    /// fetch is an activation failure, not a success).
    func confirmActivation(
        of stored: StoredSubtitle, track: SubtitleTrack, plan: PlaybackPlan
    ) async -> SubtitleAddOutcome {
        // Give the engine's selection a turn to run (the HLS/native paths
        // select asynchronously), then verify the model reflects the track.
        try? await Task.sleep(for: .milliseconds(60))
        let active = model.selectedSubtitle?.trackID == track.trackID
            || model.selectedSubtitle?.storedSubtitleID == stored.id
        guard active else {
            let message = L10n.string("The subtitle was saved, but the player could not turn it on.")
            PlaybackLog.subtitleBrowseActivationFailed(message)
            return .activationFailed(message)
        }
        if overlaySubtitleActive, let artifactURL = Self.overlayArtifactURL(for: track, plan: plan) {
            let state = await awaitSubtitleArtifactLoad(of: artifactURL)
            switch state {
            case .loaded(_, let cues) where cues > 0:
                break
            case .loaded:
                let message = L10n.string("The subtitle has no readable text.")
                PlaybackLog.subtitleBrowseActivationFailed(message)
                return .activationFailed(message)
            case .failed:
                let message = L10n.string("The subtitle was saved, but the player could not load it.")
                PlaybackLog.subtitleBrowseActivationFailed(message)
                return .activationFailed(message)
            case .loading, .idle, nil:
                let message = L10n.string("The subtitle was saved, but the player could not load it.")
                PlaybackLog.subtitleBrowseActivationFailed(message)
                return .activationFailed(message)
            }
            if Task.isCancelled {
                return .activationFailed(L10n.string("The subtitle could not be turned on right now."))
            }
        }
        let language = stored.language.isEmpty ? (track.language ?? "") : stored.language
        if coordinator.currentPlan?.planID == plan.planID, model.selectedSubtitle?.trackID == track.trackID {
            rememberSubtitle(track)
        }
        PlaybackLog.subtitleBrowseActivated(
            storedSubtitleID: stored.id, language: language, trackID: track.trackID)
        return .activated(language: language.isEmpty ? (track.label ?? "") : language)
    }

    /// The URL the overlay loads for `track` under `plan` — the plan's
    /// artifact when it names this track, else the inventory sidecar URL.
    nonisolated static func overlayArtifactURL(for track: SubtitleTrack, plan: PlaybackPlan) -> String? {
        if plan.subtitle.trackID == track.trackID,
           plan.subtitle.mode == .render || plan.subtitle.mode == .convert,
           let artifact = plan.subtitle.artifact?.url, !artifact.isEmpty {
            return artifact
        }
        return track.url
    }
}

/// Pure classification rules of the subtitle browse session flow, kept
/// outside the main-actor session so they can be tested directly.
nonisolated enum SubtitleBrowseSessionRules {
    /// Whether a Silo error says the subtitle provider operations do not
    /// exist on this server (an older server: 404/501).
    static func isUnsupported(_ error: SiloAPIError) -> Bool {
        guard case .problem(let problem) = error else { return false }
        return problem.status == 404 || problem.status == 501
    }

    /// Whether a failed download's answer leaves its outcome unknown. The
    /// operation is non-retryable and the provider may already have stored
    /// the subtitle: a transport failure after the request left, or a 5xx
    /// answer, cannot prove nothing was stored. A 4xx refusal with a problem
    /// document is a definite answer.
    static func isUncertainDownload(_ error: SiloAPIError) -> Bool {
        switch error {
        case .network(let urlError):
            return urlError.code != .cancelled
        case .problem(let problem):
            return (500..<600).contains(problem.status)
        case .malformedProblem(let status):
            return (500..<600).contains(status)
        case .decodingFailed(let status, _):
            return (200..<300).contains(status)
        case .undecodableResponse:
            return true
        case .serializationFailed:
            return false
        }
    }
}

// MARK: - Media file identity

nonisolated extension SubtitleMediaIdentity {
    /// The media file the plan actually plays (`effective_media_file_id`),
    /// which is the file the subtitle operations act on.
    static func mediaFileID(for plan: PlaybackPlan) -> String? {
        guard plan.effectiveMediaFileID > 0 else { return nil }
        return String(plan.effectiveMediaFileID)
    }
}
