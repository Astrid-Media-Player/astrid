//
//  SubtitleBrowseTests.swift
//  AstridTests
//
//  The in-player "Browse Subtitles…" flow: title detection, the Silo provider
//  contract (search, download, provider status), the session's handoff from a
//  downloaded subtitle to the existing playback engine, and the dialog model's
//  loading / error / success behaviour.
//

import Foundation
import Testing

@testable import Astrid

// MARK: - Contract

struct SubtitleBrowseContractTests {
    /// `contracts/api/v2/fixtures/subtitles_search_partial.json`.
    @Test
    func searchResponseDecodesTheContractFixture() throws {
        let json = """
        {
          "results": [
            {
              "id": "opaque-result",
              "provider": "example",
              "language": "en",
              "release_name": "",
              "format": "srt",
              "score": 0,
              "downloads": 0,
              "hearing_impaired": false
            }
          ],
          "warnings": [
            "One or more subtitle providers could not complete the search."
          ]
        }
        """
        let response = try JSONDecoder().decode(SubtitleSearchResponse.self, from: Data(json.utf8))
        #expect(response.results.count == 1)
        let result = try #require(response.results.first)
        #expect(result.id == "opaque-result")
        #expect(result.provider == "example")
        #expect(result.language == "en")
        #expect(result.format == "srt")
        #expect(result.hearingImpaired == false)
        #expect(result.uniqueKey == "example:opaque-result")
        #expect(response.warnings.count == 1)
    }

    @Test
    func searchResultToleratesAdditiveAndMissingMembers() throws {
        let json = #"{"results":[{"id":"x","provider":"subdl","language":"ar","format":"srt","score":82.5,"# +
            #""downloads":1200,"hearing_impaired":true,"upload_date":"2026-01-02T03:04:05.678Z","# +
            #""future_field":true}],"warnings":[]}"#
        let response = try JSONDecoder().decode(SubtitleSearchResponse.self, from: Data(json.utf8))
        let result = try #require(response.results.first)
        #expect(result.score == 82.5)
        #expect(result.downloads == 1200)
        #expect(result.hearingImpaired)
        #expect(result.releaseName.isEmpty)
        #expect(result.uploadDate == "2026-01-02T03:04:05.678Z")
    }

    /// `contracts/api/v2/fixtures/subtitle_download.json`.
    @Test
    func downloadResponseDecodesTheContractFixture() throws {
        let json = """
        {
          "subtitle": {
            "id": "9007199254740993",
            "media_file_id": "42",
            "provider": "example",
            "language": "en",
            "format": "srt",
            "release_name": "",
            "score": 0,
            "hearing_impaired": false,
            "created_at": "2026-01-02T03:04:05.678Z",
            "timing": {"offset_ms": 0, "scale": 1}
          }
        }
        """
        let response = try JSONDecoder().decode(SubtitleDownloadResponse.self, from: Data(json.utf8))
        #expect(response.subtitle.id == "9007199254740993")
        #expect(response.subtitle.mediaFileID == "42")
        #expect(response.subtitle.language == "en")
        #expect(response.subtitle.format == "srt")
    }

    @Test
    func providerStatusAvailability() {
        #expect(SubtitleProviderStatus(enabled: true, state: "available", allowed: true, providers: ["opensubtitles"]).isAvailable)
        #expect(!SubtitleProviderStatus(enabled: false, state: "available", allowed: true).isAvailable)
        #expect(!SubtitleProviderStatus(enabled: true, state: "not_configured", allowed: true).isAvailable)
        #expect(!SubtitleProviderStatus(enabled: true, state: "available", allowed: false).isAvailable)
    }

    @Test
    func requestBodiesUseTheContractFieldNames() throws {
        let result = SubtitleSearchResult(id: "abc", provider: "subdl", language: "ar", releaseName: "Release",
                                          format: "srt", score: 88, downloads: 10, hearingImpaired: true)
        let search = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            SubtitleSearchBody(mediaFileID: "42", languages: ["ar"]))) as? [String: Any]
        #expect(search?["media_file_id"] as? String == "42")
        #expect(search?["languages"] as? [String] == ["ar"])
        #expect(search?["query"] == nil)

        let download = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            SubtitleDownloadBody(mediaFileID: "42", result: result))) as? [String: Any]
        #expect(download?["media_file_id"] as? String == "42")
        #expect(download?["provider"] as? String == "subdl")
        #expect(download?["subtitle_id"] as? String == "abc")
        #expect(download?["language"] as? String == "ar")
        #expect(download?["release_name"] as? String == "Release")
        #expect(download?["score"] as? Double == 88)
        #expect(download?["hearing_impaired"] as? Bool == true)
    }

    /// The playback inventory publishes `stored_subtitle_id` as an int64 JSON
    /// number (the stored-row APIs use string IDs): the decoder normalises
    /// both forms to the string ID so the downloaded track can be matched.
    @Test
    func theInventoryStoredSubtitleIDDecodesFromItsWireForms() throws {
        let numeric = #"{"track_id":"file:42:subtitle:4","combined_index":4,"source":"downloaded","codec":"srt","# +
            #""language":"spa","label":"Spanish (downloaded)","forced":false,"default":false,"hearing_impaired":false,"# +
            #""delivery":"sidecar","url":"/stream/s/subtitles/4.vtt?file_id=42","stored_subtitle_id":7}"#
        let numberTrack = try JSONSerialization.jsonObject(with: Data(numeric.utf8))
        #expect(PlaybackContractDecoder.decodeSubtitleTrack(numberTrack)?.storedSubtitleID == "7")
        let text = numeric.replacingOccurrences(of: "\"stored_subtitle_id\":7", with: "\"stored_subtitle_id\":\"9007199254740993\"")
        let textTrack = try JSONSerialization.jsonObject(with: Data(text.utf8))
        #expect(PlaybackContractDecoder.decodeSubtitleTrack(textTrack)?.storedSubtitleID == "9007199254740993")
        // A large int64 JSON number keeps its precision (no Double round-trip).
        let big = numeric.replacingOccurrences(of: "\"stored_subtitle_id\":7", with: "\"stored_subtitle_id\":9007199254740993")
        let bigTrack = try JSONSerialization.jsonObject(with: Data(big.utf8))
        #expect(PlaybackContractDecoder.decodeSubtitleTrack(bigTrack)?.storedSubtitleID == "9007199254740993")
        #expect(PlaybackContractDecoder.storedSubtitleID(nil) == nil)
    }

    @Test
    func uncertaintyRulesForTheNonRetryableDownload() {
        // A definite 4xx refusal is not uncertain.
        #expect(!SubtitleBrowseSessionRules.isUncertainDownload(SiloAPIError.problem(
            SiloProblem(type: "https://silo/api/v2/problems/validation_failed", title: "Validation Failed",
                        status: 422, detail: "bad subtitle_id", instance: "/api/v2/subtitles/download"))))
        #expect(!SubtitleBrowseSessionRules.isUncertainDownload(SiloAPIError.problem(
            SiloProblem(type: "https://silo/api/v2/problems/not_found", title: "Not Found",
                        status: 404, detail: "", instance: "/api/v2/subtitles/download"))))
        // A 5xx or lost transport answer may have stored the subtitle.
        #expect(SubtitleBrowseSessionRules.isUncertainDownload(SiloAPIError.problem(
            SiloProblem(type: "https://silo/api/v2/problems/internal_error", title: "Internal Error",
                        status: 500, detail: "", instance: "/api/v2/subtitles/download"))))
        #expect(SubtitleBrowseSessionRules.isUncertainDownload(SiloAPIError.network(URLError(.timedOut))))
        #expect(!SubtitleBrowseSessionRules.isUncertainDownload(SiloAPIError.network(URLError(.cancelled))))
    }
}

// MARK: - Subtitle cue display bounds

struct SubtitleCueDisplayTests {
    @Test
    func ordinaryTextIsLeftAlone() {
        #expect(SubtitleCueDisplay.text("Hello there") == "Hello there")
        #expect(SubtitleCueDisplay.text("Line one\nLine two") == "Line one\nLine two")
    }

    @Test
    func blankLinesAndSurroundingSpaceAreDropped() {
        #expect(SubtitleCueDisplay.text("  Line one \n\n  Line two  ") == "Line one\nLine two")
        #expect(SubtitleCueDisplay.text("   \n  ") == "")
    }

    @Test
    func extraLinesAreCutWithAnEllipsis() {
        let text = "One\nTwo\nThree\nFour\nFive"
        let shown = SubtitleCueDisplay.text(
            text, limits: SubtitleCueDisplay.Limits(maxLines: 3, maxCharactersPerLine: 90, maxTotalCharacters: 220))
        #expect(shown == "One\nTwo\nThree…")
    }

    @Test
    func anOverlongLineIsCutAtAWordBoundaryWithAnEllipsis() {
        let line = String(repeating: "word ", count: 60) + "end"
        let shown = SubtitleCueDisplay.text(line)
        #expect(shown.hasSuffix("…"))
        #expect(shown.count <= 91)
        #expect(!shown.contains("\n"))
        // The cut lands on a whole word, never mid-word.
        let kept = shown.dropLast()
        #expect(line.hasPrefix(kept))
        #expect(kept.last?.isWhitespace == false)
    }

    @Test
    func anUnbreakableRunIsHardCut() {
        let run = String(repeating: "a", count: 500)
        let shown = SubtitleCueDisplay.text(
            run, limits: SubtitleCueDisplay.Limits(maxLines: 3, maxCharactersPerLine: 90, maxTotalCharacters: 220))
        #expect(shown == String(repeating: "a", count: 90) + "…")
    }

    @Test
    func theWholeCueIsBoundedToo() {
        let text = (0..<3).map { _ in String(repeating: "x", count: 88) }.joined(separator: "\n")
        let shown = SubtitleCueDisplay.text(text)
        #expect(shown.count <= 221)
        #expect(shown.hasSuffix("…"))
    }

    @Test
    func theCompactOverlayUsesTighterLimits() {
        let text = String(repeating: "word ", count: 40)
        let shown = SubtitleCueDisplay.text(text, limits: SubtitleCueDisplay.compact)
        #expect(shown.count <= 53)
        #expect(shown.hasSuffix("…"))
        let lines = SubtitleCueDisplay.text("A\nB\nC", limits: SubtitleCueDisplay.compact)
        #expect(lines == "A\nB…")
    }

    @Test
    func aCueThatAlreadyEndsWithAnEllipsisDoesNotGetTwo() {
        let text = "One\nTwo\nThree…\nFour"
        let shown = SubtitleCueDisplay.text(
            text, limits: SubtitleCueDisplay.Limits(maxLines: 3, maxCharactersPerLine: 90, maxTotalCharacters: 220))
        #expect(shown == "One\nTwo\nThree…")
        #expect(!shown.contains("……"))
    }
}

// MARK: - Doubles

@MainActor
final class FakeBrowseActor: SubtitleBrowseActing {
    struct SearchCall: Equatable {
        let mediaFileID: String
        let languages: [String]
        let query: String
    }

    var providerState: SubtitleBrowseModel.ProviderState = .available
    var searchResponse = SubtitleSearchResponse(results: [])
    var searchError: Error?
    var searchDelay: Duration = .zero
    var addOutcome: SubtitleAddOutcome = .activated(language: "en")
    var addDelay: Duration = .zero
    private(set) var searchCalls: [SearchCall] = []
    private(set) var addCalls: [(String, SubtitleSearchResult)] = []

    func providerAvailability() async -> SubtitleBrowseModel.ProviderState { providerState }

    func search(mediaFileID: String, languages: [String], query: String) async throws -> SubtitleSearchResponse {
        searchCalls.append(SearchCall(mediaFileID: mediaFileID, languages: languages, query: query))
        if searchDelay > .zero { try? await Task.sleep(for: searchDelay) }
        if let searchError { throw searchError }
        return searchResponse
    }

    func addSubtitle(
        mediaFileID: String, result: SubtitleSearchResult, identity: SubtitleMediaIdentity
    ) async -> SubtitleAddOutcome {
        addCalls.append((mediaFileID, result))
        if addDelay > .zero { try? await Task.sleep(for: addDelay) }
        return addOutcome
    }

    var uploadOutcome: SubtitleAddOutcome = .activated(language: "en")
    var uploadDelay: Duration = .zero
    private(set) var uploadCalls: [(String, ValidatedSubtitleFile)] = []
    var reportProgress: Double?

    func uploadSubtitle(
        mediaFileID: String, file: ValidatedSubtitleFile, identity: SubtitleMediaIdentity,
        progress: @escaping @MainActor (Double) -> Void,
        phase: @escaping @MainActor (SubtitleBrowseModel.UploadPhase) -> Void
    ) async -> SubtitleAddOutcome {
        uploadCalls.append((mediaFileID, file))
        if let reportProgress { progress(reportProgress) }
        if uploadDelay > .zero {
            try? await Task.sleep(for: uploadDelay)
        }
        phase(.loadingIntoPlayer)
        return uploadOutcome
    }

    var searchToken: SubtitleOperationToken? = SubtitleOperationToken(
        mediaFileID: "42", sessionID: "session-1", playbackAttemptID: "attempt-1")
    func currentSearchToken() -> SubtitleOperationToken? { searchToken }
    func isCurrentSearchToken(_ token: SubtitleOperationToken?, mediaFileID: String) -> Bool {
        guard let token, let current = searchToken else { return false }
        return token == current && token.mediaFileID == mediaFileID
    }
}

/// A transport that records the subtitle calls and replans and answers from
/// the test's script; every other playback operation is a no-op.
final class ScriptedSubtitleTransport: SubtitleBrowsing, @unchecked Sendable {
    func providerStatus(scope: ProfileScope) async throws -> SubtitleProviderStatus {
        SubtitleProviderStatus(enabled: true, state: "available", allowed: true, providers: ["subdl"])
    }

    var storedRows: [StoredSubtitle] = []

    func storedSubtitles(mediaFileID: String, scope: ProfileScope) async throws -> [StoredSubtitle] {
        storedRows
    }

    func searchSubtitles(mediaFileID: String, languages: [String], scope: ProfileScope) async throws -> SubtitleSearchResponse {
        lock.lock()
        searches.append((mediaFileID, languages))
        lock.unlock()
        if let searchError { throw searchError }
        return searchResponse
    }

    var downloadDelay: Duration = .zero
    func downloadSubtitle(mediaFileID: String, result: SubtitleSearchResult, scope: ProfileScope) async throws -> StoredSubtitle {
        lock.lock()
        downloads.append((mediaFileID, result))
        let error = downloadError
        let response = downloadResponse
        let delay = downloadDelay
        lock.unlock()
        if delay > .zero { try? await Task.sleep(for: delay) }
        if let error { throw error }
        return response
    }

    var uploadResponse: StoredSubtitle?
    var uploadError: Error?
    var fetchSubtitleError: Error?
    var fetchSubtitleData: Data?
    func uploadSubtitle(mediaFileID: String, upload: SubtitleUpload, scope: ProfileScope) async throws -> StoredSubtitle {
        lock.lock()
        uploads.append((mediaFileID, upload))
        let error = uploadError
        let response = uploadResponse ?? downloadResponse
        lock.unlock()
        if let error { throw error }
        return response
    }

    var searchResponse: SubtitleSearchResponse
    var searchError: Error?
    var downloadResponse = StoredSubtitle(id: "777", mediaFileID: "42", provider: "subdl", language: "en", format: "srt")
    var downloadError: Error?
    var replanAnswer: ((PlaybackPlan) -> PlaybackDecision)?
    var replanPlan: PlaybackPlan?
    var replanError: PlaybackTransportError?

    private let lock = NSLock()
    private var samples: [ProgressSample] = []
    private(set) var searches: [(mediaFileID: String, languages: [String])] = []
    private(set) var downloads: [(mediaFileID: String, result: SubtitleSearchResult)] = []
    private(set) var uploads: [(mediaFileID: String, upload: SubtitleUpload)] = []
    private(set) var subtitleWrites: [(seriesID: String, track: SubtitleTrack?)] = []
    private(set) var replanRequests: [ReplanRequest] = []

    init(search: SubtitleSearchResponse = SubtitleSearchResponse(results: [])) {
        searchResponse = search
    }
}

extension ScriptedSubtitleTransport: PlaybackTransport {
    func saveSubtitlePreference(seriesID: String, track: SubtitleTrack?) async throws {
        lock.withLock { subtitleWrites.append((seriesID, track)) }
    }

    func capabilities() async throws -> PlaybackCapabilities {
        throw PlaybackTransportError.unavailable
    }

    func start(_ request: StartRequest) async throws -> PlaybackDecision {
        throw PlaybackTransportError.unavailable
    }

    func replan(_ request: ReplanRequest) async throws -> PlaybackDecision {
        lock.lock()
        replanRequests.append(request)
        let error = replanError
        let answer = replanAnswer
        lock.unlock()
        if let error { throw error }
        if let answer, let plan = replanPlan {
            return answer(plan)
        }
        throw PlaybackTransportError.unavailable
    }

    var progressSamples: [ProgressSample] { lock.withLock { samples } }

    func reportProgress(_ sample: ProgressSample, sessionID: String) async throws -> ProgressReceipt {
        lock.withLock { samples.append(sample) }
        return .applied
    }

    func stop(_ request: StopRequest, sessionID: String) async throws -> StopReceipt {
        StopReceipt(outcome: "stopped", stopID: request.stopID)
    }
    func reportRouteEvent(_ event: RouteEvent) async throws {}
    func fetchSubtitle(artifactURL: String) async throws -> Data {
        if let fetchSubtitleError { throw fetchSubtitleError }
        return fetchSubtitleData ?? Data("WEBVTT\n\n00:00:00.000 --> 00:00:05.000\nHello\n".utf8)
    }
    func playbackConnection() async throws -> PlaybackConnection { throw PlaybackTransportError.unavailable }
    func resetLearnedLimit() async throws {}
    func reportBandwidthProbe(_ result: BandwidthProbeResult) async throws {}
    func probe(probeURL: String, targetKbps: Int?, manual: Bool) async throws -> BandwidthProbeOutcome {
        throw BandwidthProbeError.noMeasurement
    }

}

@MainActor
final class ScriptedSubtitleEngine: PlaybackEngine {
    private(set) var loadedPlans: [PlaybackPlan] = []
    private(set) var seeks: [Double] = []
    private var handler: (@Sendable (PlaybackEngineEvent) -> Void)?

    func load(_ plan: PlaybackPlan, mediaURL: URL) async throws {
        loadedPlans.append(plan)
    }
    func seek(toPlayerPosition seconds: Double) async { seeks.append(seconds) }
    func play() {}
    func pause() {}
    func currentPlayerPosition() -> Double { seeks.last ?? 0 }
    var audioOptions: [AudioTrackOption] = []
    private(set) var chosenAudio: TrackIdentity?
    func audioTrackOptions() async -> [AudioTrackOption] { audioOptions }
    func selectSubtitle(_ track: SubtitleTrack?) async {}
    func selectAudio(_ track: TrackIdentity?) async {
        chosenAudio = track
        audioOptions = audioOptions.map {
            AudioTrackOption(index: $0.index, id: $0.id, name: $0.name, language: $0.language,
                             isSelected: $0.index == track?.index)
        }
    }
    func observe(_ handler: @escaping @Sendable (PlaybackEngineEvent) -> Void) { self.handler = handler }
}
