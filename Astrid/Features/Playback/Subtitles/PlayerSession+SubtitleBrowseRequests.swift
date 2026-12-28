//
//  PlayerSession+SubtitleBrowseRequests.swift
//  Astrid
//
//  Provider availability, search and retrieval for the in-player subtitle
//  browser. Offline playback refuses these server-only operations before any
//  client call, so no request is made while disconnected.
//

import Foundation

@MainActor
extension PlayerSession {
    // MARK: - Provider availability

    func providerAvailability() async -> SubtitleBrowseModel.ProviderState {
        if isOffline {
            return .notConfigured(L10n.string("Subtitle search is unavailable during offline playback."))
        }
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
        guard !isOffline else {
            throw SiloAPIError.network(URLError(.notConnectedToInternet))
        }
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
        guard !isOffline else {
            return .failed(L10n.string("Subtitles cannot be added during offline playback."))
        }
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
            return .failure(.failed(L10n.string("The subtitle download was cancelled.")))
        } catch let error as SiloAPIError {
            if SubtitleBrowseSessionRules.isUncertainDownload(error) {
                let reason = SubtitleBrowseErrorText.message(for: error, fallback: "")
                return .failure(.unknownOutcome(reason))
            }
            return .failure(.failed(SubtitleBrowseErrorText.message(
                for: error, fallback: L10n.string("Could not add that subtitle. Try again."))))
        } catch is CancellationError {
            return .failure(.failed(L10n.string("The subtitle download was cancelled.")))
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

}
