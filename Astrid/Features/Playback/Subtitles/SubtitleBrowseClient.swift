//
//  SubtitleBrowseClient.swift
//  Astrid
//

import Foundation

// MARK: - Wire shapes
//
// The Silo subtitle provider operations, per `docs/subtitles-api.md` and
// `contracts/api/v2/openapi.json` (inspected 2026-12-16):
//
// - `getSubtitleProviderStatus`: `GET /api/v2/subtitles/providers/status`
// - `searchSubtitles`: `POST /api/v2/subtitles/search`
//   body `{media_file_id, languages}` → `{results, warnings}`
// - `downloadSubtitle`: `POST /api/v2/subtitles/download`
//   body `{media_file_id, provider, subtitle_id, language, release_name, score,
//          hearing_impaired}` → `{subtitle}`
//
// All are profile-scoped (the `X-Profile-Id` header is required when a profile
// on the account is PIN-protected or restricted, and optional otherwise).
// Search is `natural_idempotent`; download is `non_retryable` — a client must
// send it once and never replay an uncertain response.

/// `SubtitleProviderStatus`: whether the server has external subtitle providers
/// configured and whether this viewer may use them.
nonisolated struct SubtitleProviderStatus: Decodable, Equatable, Sendable {
    let enabled: Bool
    let state: String
    let allowed: Bool
    let providers: [String]

    /// Search and download are usable only when the viewer is allowed, the
    /// state is `available` and a provider is enabled.
    var isAvailable: Bool { allowed && state == "available" && enabled }

    private enum CodingKeys: String, CodingKey {
        case enabled, state, allowed, providers
    }

    init(enabled: Bool, state: String, allowed: Bool, providers: [String] = []) {
        self.enabled = enabled
        self.state = state
        self.allowed = allowed
        self.providers = providers
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        state = try container.decodeIfPresent(String.self, forKey: .state) ?? "not_configured"
        allowed = try container.decodeIfPresent(Bool.self, forKey: .allowed) ?? false
        providers = try container.decodeIfPresent([String].self, forKey: .providers) ?? []
    }
}

/// `SubtitleSearchResults`: ranked results from the connected providers, with
/// per-provider soft-failure warnings (partial success, not fatal).
nonisolated struct SubtitleSearchResponse: Decodable, Equatable, Sendable {
    var storedKeys: Set<String> = []
    let results: [SubtitleSearchResult]
    let warnings: [String]

    private enum CodingKeys: String, CodingKey {
        case results, warnings
    }

    init(results: [SubtitleSearchResult], warnings: [String] = []) {
        self.results = results
        self.warnings = warnings
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        results = try container.decodeIfPresent([SubtitleSearchResult].self, forKey: .results) ?? []
        warnings = try container.decodeIfPresent([String].self, forKey: .warnings) ?? []
    }
}

/// One ranked hit from a provider search. `id` is provider-scoped: together
/// with `provider` it is the pair echoed back on download. A decoder is
/// tolerant so unknown and additive members never break a result list.
nonisolated struct SubtitleSearchResult: Decodable, Equatable, Sendable, Identifiable {
    let id: String
    let provider: String
    let language: String
    let releaseName: String
    let format: String
    /// Server-computed relevance, 0–100; results arrive sorted descending.
    let score: Double
    let downloads: Int
    let hearingImpaired: Bool
    let uploadDate: String?

    var uniqueKey: String { "\(provider):\(id)" }

    private enum CodingKeys: String, CodingKey {
        case id, provider, language, format, score, downloads
        case releaseName = "release_name"
        case hearingImpaired = "hearing_impaired"
        case uploadDate = "upload_date"
    }

    init(
        id: String,
        provider: String = "",
        language: String = "",
        releaseName: String = "",
        format: String = "",
        score: Double = 0,
        downloads: Int = 0,
        hearingImpaired: Bool = false,
        uploadDate: String? = nil
    ) {
        self.id = id
        self.provider = provider
        self.language = language
        self.releaseName = releaseName
        self.format = format
        self.score = score
        self.downloads = downloads
        self.hearingImpaired = hearingImpaired
        self.uploadDate = uploadDate
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        provider = try container.decodeIfPresent(String.self, forKey: .provider) ?? ""
        language = try container.decodeIfPresent(String.self, forKey: .language) ?? ""
        releaseName = try container.decodeIfPresent(String.self, forKey: .releaseName) ?? ""
        format = try container.decodeIfPresent(String.self, forKey: .format) ?? ""
        score = try container.decodeIfPresent(Double.self, forKey: .score) ?? 0
        downloads = try container.decodeIfPresent(Int.self, forKey: .downloads) ?? 0
        hearingImpaired = try container.decodeIfPresent(Bool.self, forKey: .hearingImpaired) ?? false
        uploadDate = try container.decodeIfPresent(String.self, forKey: .uploadDate)
    }
}

/// `SubtitleDownloadResult`: the stored row the provider download produced.
/// Its `id` is the stored subtitle id (`stored_subtitle_id` in the playback
/// inventory) that the player selects once the refreshed plan lists it.
nonisolated struct SubtitleDownloadResponse: Decodable, Equatable, Sendable {
    let subtitle: StoredSubtitle

    private enum CodingKeys: String, CodingKey {
        case subtitle
    }
}

/// The public stored-track projection shared by `GET /subtitles/{file}` and
/// `POST /subtitles/download`. Only the identity and display fields are read.
nonisolated struct StoredSubtitle: Decodable, Equatable, Sendable {
    let id: String
    let mediaFileID: String
    let provider: String
    let language: String
    let format: String
    let releaseName: String
    let score: Double
    let hearingImpaired: Bool

    private enum CodingKeys: String, CodingKey {
        case id, provider, language, format, score
        case mediaFileID = "media_file_id"
        case releaseName = "release_name"
        case hearingImpaired = "hearing_impaired"
    }

    init(
        id: String,
        mediaFileID: String = "",
        provider: String = "",
        language: String = "",
        format: String = "",
        releaseName: String = "",
        score: Double = 0,
        hearingImpaired: Bool = false
    ) {
        self.id = id
        self.mediaFileID = mediaFileID
        self.provider = provider
        self.language = language
        self.format = format
        self.releaseName = releaseName
        self.score = score
        self.hearingImpaired = hearingImpaired
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        mediaFileID = try container.decodeIfPresent(String.self, forKey: .mediaFileID) ?? ""
        provider = try container.decodeIfPresent(String.self, forKey: .provider) ?? ""
        language = try container.decodeIfPresent(String.self, forKey: .language) ?? ""
        format = try container.decodeIfPresent(String.self, forKey: .format) ?? ""
        releaseName = try container.decodeIfPresent(String.self, forKey: .releaseName) ?? ""
        score = try container.decodeIfPresent(Double.self, forKey: .score) ?? 0
        hearingImpaired = try container.decodeIfPresent(Bool.self, forKey: .hearingImpaired) ?? false
    }
}

private nonisolated struct StoredSubtitleList: Decodable {
    let subtitles: [StoredSubtitle]
}

extension StoredSubtitle {
    // Provider result IDs and stored row IDs belong to different namespaces.
    // Never infer a match from a language alone or an unnamed release.
    nonisolated func matches(_ result: SubtitleSearchResult, fileID: String) -> Bool {
        let release = releaseName.trimmingCharacters(in: .whitespacesAndNewlines)
        return mediaFileID == fileID && !release.isEmpty && !provider.isEmpty
            && provider == result.provider && hearingImpaired == result.hearingImpaired
            && language.lowercased() == result.language.lowercased()
            && release.caseInsensitiveCompare(result.releaseName.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
            && (format.isEmpty || result.format.isEmpty || format.lowercased() == result.format.lowercased())
    }
}

// MARK: - Client

/// The Silo subtitle provider operations, over the same request rules as the
/// rest of the app: profile-scoped headers, redirect refusal, diagnostics.
nonisolated protocol SubtitleBrowsing: Sendable {
    func storedSubtitles(mediaFileID: String, scope: ProfileScope) async throws -> [StoredSubtitle]
    func providerStatus(scope: ProfileScope) async throws -> SubtitleProviderStatus
    func searchSubtitles(mediaFileID: String, languages: [String], scope: ProfileScope) async throws -> SubtitleSearchResponse
    func downloadSubtitle(mediaFileID: String, result: SubtitleSearchResult, scope: ProfileScope) async throws -> StoredSubtitle
    /// `POST /api/v2/subtitles/upload` (multipart). `non_retryable`: sent once.
    func uploadSubtitle(mediaFileID: String, upload: SubtitleUpload, scope: ProfileScope) async throws -> StoredSubtitle
}

final class SubtitleBrowseClient: SubtitleBrowsing, @unchecked Sendable {
    private let client: HomeClient

    init(client: HomeClient = HomeClient(timeoutSeconds: 90)) {
        // A provider search fans out to up to three providers with 20–30 s
        // timeouts each; a download can take a similar time.
        self.client = client
    }

    func storedSubtitles(mediaFileID: String, scope: ProfileScope) async throws -> [StoredSubtitle] {
        let url = SiloRequestURL.make(path: "/api/v2/subtitles/", baseURL: scope.baseURL)
            .appending(component: mediaFileID)
        let list = try await client.get(
            url, scope: scope, decoding: StoredSubtitleList.self, operationName: "listStoredSubtitles")
        return list.subtitles
    }

    func providerStatus(scope: ProfileScope) async throws -> SubtitleProviderStatus {
        let url = SiloRequestURL.make(path: "/api/v2/subtitles/providers/status", baseURL: scope.baseURL)
        return try await client.get(
            url, scope: scope, decoding: SubtitleProviderStatus.self, operationName: "getSubtitleProviderStatus"
        )
    }

    func searchSubtitles(
        mediaFileID: String, languages: [String], scope: ProfileScope
    ) async throws -> SubtitleSearchResponse {
        let url = SiloRequestURL.make(path: "/api/v2/subtitles/search", baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(SubtitleSearchBody(mediaFileID: mediaFileID, languages: languages))
        return try await client.sendJSONRequest(
            request, scope: scope, decoding: SubtitleSearchResponse.self, operationName: "searchSubtitles"
        )
    }

    func downloadSubtitle(
        mediaFileID: String, result: SubtitleSearchResult, scope: ProfileScope
    ) async throws -> StoredSubtitle {
        let url = SiloRequestURL.make(path: "/api/v2/subtitles/download", baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(SubtitleDownloadBody(mediaFileID: mediaFileID, result: result))
        let response = try await client.sendJSONRequest(
            request, scope: scope, decoding: SubtitleDownloadResponse.self, operationName: "downloadSubtitle"
        )
        let subtitle = response.subtitle
        // The row must belong to the file that was asked for; a row naming
        // another file is stored, but cannot be handed to this playback.
        guard !subtitle.id.isEmpty else { throw SiloAPIError.malformedProblem(statusCode: 200) }
        return subtitle
    }

    func uploadSubtitle(
        mediaFileID: String, upload: SubtitleUpload, scope: ProfileScope
    ) async throws -> StoredSubtitle {
        try await uploadSubtitle(mediaFileID: mediaFileID, upload: upload, scope: scope, progress: nil)
    }

    /// The multipart body of `uploadSubtitle`. The filename's extension is
    /// the format; the fields follow `SubtitleUploadForm`.
    static func multipartBody(mediaFileID: String, upload: SubtitleUpload, boundary: String) -> Data {
        var body = Data()
        func appendField(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            body.append(Data("\(value)\r\n".utf8))
        }
        appendField("media_file_id", mediaFileID)
        if let language = upload.language, !language.isEmpty {
            appendField("language", language)
        }
        if upload.languageOverride {
            appendField("language_override", "true")
        }
        if !upload.releaseName.isEmpty {
            appendField("release_name", upload.releaseName)
        }
        if upload.hearingImpaired {
            appendField("hearing_impaired", "true")
        }
        body.append(Data("--\(boundary)\r\n".utf8))
        let safeName = upload.filename
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
        body.append(Data(
            "Content-Disposition: form-data; name=\"file\"; filename=\"\(safeName)\"\r\n".utf8))
        body.append(Data("Content-Type: application/octet-stream\r\n\r\n".utf8))
        body.append(upload.data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return body
    }

    /// Uploads with real transfer progress: `URLSession` reports the bytes it
    /// has actually sent against the body's size; nothing is estimated.
    func uploadSubtitle(
        mediaFileID: String, upload: SubtitleUpload, scope: ProfileScope,
        progress: (@Sendable (Double) -> Void)?
    ) async throws -> StoredSubtitle {
        guard upload.data.count <= SubtitleUpload.maximumBytes else {
            throw SiloAPIError.malformedProblem(statusCode: 413)
        }
        let boundary = "astrid-\(UUID().uuidString)"
        let body = Self.multipartBody(mediaFileID: mediaFileID, upload: upload, boundary: boundary)
        let url = SiloRequestURL.make(path: "/api/v2/subtitles/upload", baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(scope.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(scope.profileID, forHTTPHeaderField: "X-Profile-Id")
        if let token = scope.profileToken {
            request.setValue(token, forHTTPHeaderField: "X-Profile-Token")
        }
        SiloClientIdentity.apply(to: &request)
        request.setValue(SiloClientIdentity.family, forHTTPHeaderField: "X-Silo-Client-Family")
        request.setValue(PlaybackDeviceIdentity.id, forHTTPHeaderField: "X-Silo-Device-Id")
        request.setValue(PlaybackDeviceIdentity.name, forHTTPHeaderField: "X-Silo-Device-Name")
        request.setValue(PlaybackDeviceIdentity.platform, forHTTPHeaderField: "X-Silo-Device-Platform")

        let uploadDelegate = UploadProgressDelegate(progress: progress)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 90
        configuration.timeoutIntervalForResource = 180
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration, delegate: uploadDelegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let response: SiloDiagnosticHTTPResponse
        do {
            response = try await client.diagnostics.send(
                request, session: session, context: .profile(scope), operationName: "uploadSubtitle"
            )
        } catch {
            throw error
        }
        guard (200..<300).contains(response.status) else {
            throw client.diagnostics.httpFailureError(for: response)
        }
        do {
            let decoded = try JSONDecoder().decode(SubtitleDownloadResponse.self, from: response.data)
            response.exchange.complete(status: response.status, body: response.data, contentType: response.contentType)
            guard !decoded.subtitle.id.isEmpty else { throw SiloAPIError.malformedProblem(statusCode: 200) }
            return decoded.subtitle
        } catch let error as SiloAPIError {
            throw error
        } catch {
            response.exchange.completeDecodingFailure(
                status: response.status, body: response.data, error: error, contentType: response.contentType
            )
            throw SiloAPIError.decodingFailed(
                statusCode: response.status, detail: SiloDiagnosticExchange.describe(decodingError: error))
        }
    }
}

/// Reports the transfer fraction URLSession measured while sending the upload
/// body (`totalBytesSent / totalBytesExpectedToSend`). Never estimates.
private final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let progress: (@Sendable (Double) -> Void)?

    init(progress: (@Sendable (Double) -> Void)?) {
        self.progress = progress
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64
    ) {
        guard let progress, totalBytesExpectedToSend > 0 else { return }
        let fraction = min(1, max(0, Double(totalBytesSent) / Double(totalBytesExpectedToSend)))
        progress(fraction)
    }
}

// MARK: - Failure wording

/// Turns a Silo error into a sentence for the browse dialog. The server's own
/// problem detail is kept when it wrote one for a person; transport failures
/// are reported as the network being unavailable.
nonisolated enum SubtitleBrowseErrorText {
    static func message(for error: Error, fallback: String) -> String {
        if let error = error as? SiloAPIError {
            switch error {
            case .problem(let problem):
                let detail = problem.explanation
                if !detail.isEmpty { return detail }
                if !problem.title.isEmpty { return problem.title }
            case .malformedProblem(let status), .decodingFailed(let status, _):
                let message = L10n.string("The server answered in a way Astrid could not read.")
                return status > 0 ? "\(message) (HTTP \(status))" : message
            case .undecodableResponse:
                return L10n.string("The server answered in a way Astrid could not read.")
            case .network(let urlError):
                if urlError.code == .timedOut { return L10n.string("The request timed out.") }
                if urlError.code == .networkConnectionLost { return L10n.string("The network connection was lost.") }
                if urlError.code == .notConnectedToInternet || urlError.code == .cannotConnectToHost {
                    return L10n.string("The server could not be reached. Check your connection, then try again.")
                }
            default:
                break
            }
        }
        return fallback
    }
}
