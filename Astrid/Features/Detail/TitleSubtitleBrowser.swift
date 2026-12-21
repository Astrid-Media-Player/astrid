import Foundation

/// The same search and upload dialog, scoped to a title before a player exists.
@MainActor
final class TitleSubtitleBrowser: SubtitleBrowseActing {
    private let scope: ProfileScope
    private let token: SubtitleOperationToken
    private let client: any SubtitleBrowsing
    var didAdd: ((StoredSubtitle) -> Void)?

    init(scope: ProfileScope, file: String, client: any SubtitleBrowsing = SubtitleBrowseClient()) {
        self.scope = scope
        self.client = client
        token = SubtitleOperationToken(mediaFileID: file, sessionID: UUID().uuidString, playbackAttemptID: "")
    }

    func currentSearchToken() -> SubtitleOperationToken? { token }

    func isCurrentSearchToken(_ token: SubtitleOperationToken?, mediaFileID: String) -> Bool {
        token == self.token && mediaFileID == self.token.mediaFileID
    }

    func providerAvailability() async -> SubtitleBrowseModel.ProviderState {
        guard let status = try? await client.providerStatus(scope: scope) else { return .unknown }
        return status.isAvailable ? .available : .notConfigured(PlayerSession.providerWarning(for: status))
    }

    func search(mediaFileID: String, languages: [String], query: String) async throws -> SubtitleSearchResponse {
        guard mediaFileID == token.mediaFileID else { throw CancellationError() }
        async let listing = client.storedSubtitles(mediaFileID: mediaFileID, scope: scope)
        var response = try await client.searchSubtitles(mediaFileID: mediaFileID, languages: languages, scope: scope)
        let stored = try await listing
        for result in response.results where stored.contains(where: { $0.matches(result, fileID: mediaFileID) }) {
            response.storedKeys.insert(result.uniqueKey)
        }
        return response
    }

    func addSubtitle(mediaFileID: String, result: SubtitleSearchResult,
                     identity: SubtitleMediaIdentity) async -> SubtitleAddOutcome {
        await store(mediaFileID) {
            let rows = try await client.storedSubtitles(mediaFileID: mediaFileID, scope: scope)
            if let row = rows.first(where: { $0.matches(result, fileID: mediaFileID) }) { return row }
            try Task.checkCancellation()
            return try await client.downloadSubtitle(mediaFileID: mediaFileID, result: result, scope: scope)
        }
    }

    func uploadSubtitle(
        mediaFileID: String, file: ValidatedSubtitleFile, identity: SubtitleMediaIdentity,
        progress: @escaping @MainActor (Double) -> Void,
        phase: @escaping @MainActor (SubtitleBrowseModel.UploadPhase) -> Void
    ) async -> SubtitleAddOutcome {
        let upload = SubtitleUpload(filename: file.filename, data: file.data, language: nil,
                                    languageOverride: false, releaseName: "", hearingImpaired: false)
        return await store(mediaFileID) {
            try await PlayerSession.performUpload(upload, mediaFileID: mediaFileID, scope: scope,
                                                  client: client, progress: progress)
        }
    }

    private func store(_ file: String, operation: () async throws -> StoredSubtitle) async -> SubtitleAddOutcome {
        guard file == token.mediaFileID else { return .unknownOutcome("") }
        do {
            let row = try await operation()
            guard !Task.isCancelled, row.mediaFileID == file, !row.id.isEmpty else { return .unknownOutcome("") }
            didAdd?(row)
            return .activated(language: row.language)
        } catch let error as SiloAPIError where !SubtitleBrowseSessionRules.isUncertainDownload(error) {
            return .failed(SubtitleBrowseErrorText.message(
                for: error, fallback: L10n.string("Could not add that subtitle. Try again.")))
        } catch {
            return .unknownOutcome("")
        }
    }
}
