//
//  SubtitleBrowseUploadTests.swift
//  AstridTests
//
//  Local subtitle file validation, the upload model and the upload session
//  flow for the "Browse Subtitles…" dialog.
//

import Foundation
import Testing

@testable import Astrid

// MARK: - Local file validation and upload

struct SubtitleFileValidatorTests {
    @Test
    func supportedExtensionsMapToFormats() {
        #expect(SubtitleFileFormat(filename: "Movie.en.srt") == .srt)
        #expect(SubtitleFileFormat(filename: "Movie.vtt") == .vtt)
        #expect(SubtitleFileFormat(filename: "Movie.ass") == .ass)
        #expect(SubtitleFileFormat(filename: "Movie.SSA") == .ssa)
        #expect(SubtitleFileFormat(filename: "Movie.sub") == .sub)
        #expect(SubtitleFileFormat(filename: "Movie.txt") == nil)
        #expect(SubtitleFileFormat(filename: "Movie") == nil)
    }

    @Test
    func aValidSRTIsAccepted() throws {
        let srt = "1\n00:00:01,000 --> 00:00:03,500\nHello there\n\n2\n00:00:04,000 --> 00:00:06,000\nSecond line\n"
        let result = SubtitleFileValidator.validate(data: Data(srt.utf8), filename: "Film.en.srt", format: .srt)
        let file = try #require(try? result.get())
        #expect(file.format == .srt)
        #expect(file.cueCount == 2)
    }

    @Test
    func aValidVTTIsAccepted() {
        let vtt = "WEBVTT\n\n00:00:01.000 --> 00:00:03.500\nHello\n"
        let result = SubtitleFileValidator.validate(data: Data(vtt.utf8), filename: "film.vtt", format: .vtt)
        #expect((try? result.get())?.cueCount == 1)
    }

    @Test
    func aValidASSIsAccepted() {
        let ass = """
        [Script Info]
        Title: Test
        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,Hello there
        Dialogue: 0,0:00:04.00,0:00:06.00,Default,,0,0,0,,Second line
        """
        let result = SubtitleFileValidator.validate(data: Data(ass.utf8), filename: "film.ass", format: .ass)
        #expect((try? result.get())?.cueCount == 2)
    }

    @Test
    func aValidMicroDVDSUBIsAccepted() {
        let sub = "{100}{300}Hello there\n{400}{600}Second line\n"
        let result = SubtitleFileValidator.validate(data: Data(sub.utf8), filename: "film.sub", format: .sub)
        #expect((try? result.get())?.cueCount == 2)
    }

    @Test
    func renamedAndEmptyFilesAreRefused() {
        let plain = SubtitleFileValidator.validate(data: Data("just some text".utf8), filename: "film.srt", format: .srt)
        #expect(plain == .failure(.noCues))
        let empty = SubtitleFileValidator.validate(data: Data(), filename: "film.srt", format: .srt)
        #expect(empty == .failure(.emptyFile))
        let binary = SubtitleFileValidator.validate(data: Data([0, 1, 2, 3, 0, 0, 255]), filename: "film.vtt", format: .vtt)
        #expect(binary == .failure(.notText))
    }

    @Test
    func oversizedFilesAreRefusedWithoutARoundTrip() {
        let big = Data(repeating: 0x41, count: SubtitleUpload.maximumBytes + 1)
        let result = SubtitleFileValidator.validate(data: big, filename: "film.srt", format: .srt)
        guard case .failure(.tooLarge) = result else {
            Issue.record("expected tooLarge, got \(result)")
            return
        }
    }

    @Test
    func legacyEncodingsAreRead() {
        // "é" in Windows-1252 is 0xE9, not valid UTF-8 on its own.
        let data = Data([
            0x31, 0x0A, 0x30, 0x30, 0x3A, 0x30, 0x30, 0x3A, 0x30, 0x31, 0x2C, 0x30, 0x30, 0x30, 0x20,
            0x2D, 0x2D, 0x3E, 0x20, 0x30, 0x30, 0x3A, 0x30, 0x30, 0x3A, 0x30, 0x32, 0x2C, 0x30, 0x30,
            0x30, 0x0A, 0xE9, 0x0A
        ])
        let result = SubtitleFileValidator.validate(data: data, filename: "film.srt", format: .srt)
        #expect((try? result.get())?.cueCount == 1)
    }

    @Test
    func UTF16WithBOMIsRead() {
        let text = "1\r\n00:00:01,000 --> 00:00:02,000\r\nHello\r\n"
        let data = text.data(using: .utf16)!
        let result = SubtitleFileValidator.validate(data: data, filename: "film.srt", format: .srt)
        #expect((try? result.get())?.cueCount == 1)
    }

    @Test
    func multipartBodyCarriesTheContractFields() throws {
        let upload = SubtitleUpload(filename: "Film.en.srt", data: Data("1".utf8), language: nil,
                                    languageOverride: false, releaseName: "", hearingImpaired: false)
        let body = SubtitleBrowseClient.multipartBody(mediaFileID: "42", upload: upload, boundary: "BOUNDARY")
        let text = try #require(String(bytes: body, encoding: .utf8))
        #expect(text.contains("name=\"media_file_id\"\r\n\r\n42\r\n"))
        #expect(text.contains("name=\"file\"; filename=\"Film.en.srt\""))
        #expect(text.contains("Content-Type: application/octet-stream\r\n\r\n1\r\n"))
        #expect(!text.contains("language_override"))
    }
}

@MainActor
struct SubtitleBrowseUploadModelTests {
    private let identity = SubtitleMediaIdentity(
        mediaFileID: "42", title: "Interstellar", year: 2014,
        seriesTitle: nil, seasonNumber: nil, episodeNumber: nil)

    private func writeTemp(_ name: String, _ text: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("astrid-subtitle-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    @Test
    func droppingAValidFileUploadsOnceAndClosesAfterActivation() async throws {
        let url = try writeTemp("Film.en.srt", "1\n00:00:01,000 --> 00:00:02,000\nHello\n")
        let actor = FakeBrowseActor()
        actor.uploadOutcome = .activated(language: "en")
        let model = PlayerModel(title: "Interstellar", subtitle: nil, itemID: "movie:1")
        let browser = SubtitleBrowseModel(identity: identity, actor: actor, model: model)
        model.attachSubtitleBrowser(browser)
        model.openMenu = .browseSubtitles

        browser.upload(url)
        // Immediately: the upload area shows its working state, not idle.
        #expect(browser.isUploading)
        // A second selection while processing is ignored.
        browser.upload(url)
        try? await Task.sleep(for: .milliseconds(200))

        #expect(actor.uploadCalls.count == 1)
        #expect(actor.uploadCalls.first?.1.format == .srt)
        #expect(actor.uploadCalls.first?.1.filename == "Film.en.srt")
        #expect(model.openMenu == nil)
        #expect(model.notice?.message == "English subtitles have been added.")
    }

    @Test
    func anInvalidFileIsRejectedBeforeAnyUpload() async throws {
        let url = try writeTemp("Film.txt", "not a subtitle")
        let actor = FakeBrowseActor()
        let browser = SubtitleBrowseModel(identity: identity, actor: actor, model: nil)
        browser.upload(url)
        try? await Task.sleep(for: .milliseconds(200))
        #expect(actor.uploadCalls.isEmpty)
        guard let message = browser.uploadError else {
            Issue.record("expected an upload error")
            return
        }
        #expect(message.contains("Unsupported subtitle file"))
        browser.clearUploadError()
        #expect(browser.uploadError == nil)
    }

    @Test
    func aRenamedTextFileIsRejectedWithACueMessage() async throws {
        let url = try writeTemp("Film.srt", "just text here")
        let actor = FakeBrowseActor()
        let browser = SubtitleBrowseModel(identity: identity, actor: actor, model: nil)
        browser.upload(url)
        try? await Task.sleep(for: .milliseconds(200))
        #expect(actor.uploadCalls.isEmpty)
        #expect(browser.uploadError?.contains("does not contain readable subtitles") == true)
    }

    @Test
    func aFailedActivationKeepsTheDialogOpen() async throws {
        let url = try writeTemp("Film.srt", "1\n00:00:01,000 --> 00:00:02,000\nHello\n")
        let actor = FakeBrowseActor()
        actor.uploadOutcome = .activationFailed("The player couldn't turn on that subtitle.")
        let model = PlayerModel(title: "Interstellar", subtitle: nil, itemID: "movie:1")
        let browser = SubtitleBrowseModel(identity: identity, actor: actor, model: model)
        model.attachSubtitleBrowser(browser)
        model.openMenu = .browseSubtitles
        browser.upload(url)
        try? await Task.sleep(for: .milliseconds(200))
        #expect(browser.uploadError == "The player couldn't turn on that subtitle.")
        #expect(model.openMenu == .browseSubtitles)
        #expect(model.notice == nil)
        #expect(actor.uploadCalls.count == 1)
    }

    @Test
    func measuredProgressIsShownNotEstimated() async throws {
        let url = try writeTemp("Film.srt", "1\n00:00:01,000 --> 00:00:02,000\nHello\n")
        let actor = FakeBrowseActor()
        actor.reportProgress = 0.4
        actor.uploadDelay = .milliseconds(150)
        let browser = SubtitleBrowseModel(identity: identity, actor: actor, model: nil)
        browser.upload(url)
        try? await Task.sleep(for: .milliseconds(80))
        guard case .uploading(let name, let phase, let fraction) = browser.uploadState else {
            Issue.record("expected uploading state, got \(browser.uploadState)")
            return
        }
        #expect(name == "Film.srt")
        #expect(phase == .uploading)
        #expect(fraction == 0.4)
        try? await Task.sleep(for: .milliseconds(200))
    }

    @Test
    func dropTargetingIsTrackedForTheHighlight() {
        let actor = FakeBrowseActor()
        let browser = SubtitleBrowseModel(identity: identity, actor: actor, model: nil)
        #expect(!browser.isDropTargeted)
        browser.setDropTargeted(true)
        #expect(browser.isDropTargeted)
        browser.setDropTargeted(false)
        #expect(!browser.isDropTargeted)
    }
}

@MainActor
struct SubtitleBrowseUploadSessionTests {
    private let baseURL = URL(string: "https://silo.example.com")!

    @Test
    func uploadingAFileSendsItOnceThroughSiloAndActivatesTheStoredRow() async throws {
        let transport = ScriptedSubtitleTransport()
        transport.uploadResponse = StoredSubtitle(id: "888", mediaFileID: "42", provider: "upload", language: "de", format: "srt")
        let engine = ScriptedSubtitleEngine()
        let harness = try await Self.makeHarness(transport: transport, engine: engine)
        let plan = try #require(harness.coordinator.currentPlan)
        transport.replanPlan = plan
        transport.replanAnswer = { plan in .playable(Self.planSelecting(plan, storedID: "888", trackIndex: 1, language: "de")) }

        let file = ValidatedSubtitleFile(filename: "Film.de.srt", format: .srt,
                                         data: Data("1\n00:00:01,000 --> 00:00:02,000\nHallo\n".utf8), cueCount: 1)
        let identity = SubtitleMediaIdentity(
            mediaFileID: "42", title: "Interstellar", year: 2014,
            seriesTitle: nil, seasonNumber: nil, episodeNumber: nil)
        let outcome = await harness.session.uploadSubtitle(
            mediaFileID: "42", file: file, identity: identity, progress: { _ in }, phase: { _ in })
        #expect(outcome == .activated(language: "de"))
        #expect(transport.uploads.count == 1)
        #expect(transport.uploads.first?.upload.filename == "Film.de.srt")
        #expect(transport.uploads.first?.mediaFileID == "42")
        #expect(transport.replanRequests.count == 1)
        #expect(transport.replanRequests.first?.operation == .trackChange)
        // Activated in place: no reload, no seek, position unchanged.
        #expect(engine.loadedPlans.isEmpty)
        #expect(harness.model.positionSeconds == 600)
        #expect(harness.model.selectedSubtitle?.storedSubtitleID == "888")
        #expect(harness.model.isOverlaySubtitleActive)
    }

    @Test
    func anUploadRefusalLeavesPlaybackAlone() async throws {
        let transport = ScriptedSubtitleTransport()
        transport.uploadError = SiloAPIError.problem(
            SiloProblem(type: "https://silo/api/v2/problems/validation_failed", title: "Validation Failed",
                        status: 400, detail: "This file doesn't contain readable subtitles.", instance: "/api/v2/subtitles/upload"))
        let engine = ScriptedSubtitleEngine()
        let harness = try await Self.makeHarness(transport: transport, engine: engine)
        let file = ValidatedSubtitleFile(filename: "Film.srt", format: .srt, data: Data("x".utf8), cueCount: 1)
        let identity = SubtitleMediaIdentity(
            mediaFileID: "42", title: "Interstellar", year: 2014,
            seriesTitle: nil, seasonNumber: nil, episodeNumber: nil)
        let outcome = await harness.session.uploadSubtitle(
            mediaFileID: "42", file: file, identity: identity, progress: { _ in }, phase: { _ in })
        guard case .failed(let message) = outcome else {
            Issue.record("expected failure, got \(outcome)")
            return
        }
        #expect(message.contains("readable subtitles"))
        #expect(transport.replanRequests.isEmpty)
        #expect(harness.model.selectedSubtitle == nil)
        #expect(harness.model.stage == .playing)
    }

    struct Harness {
        let session: PlayerSession
        let model: PlayerModel
        let coordinator: PlaybackCoordinator
    }

    static func makeHarness(transport: ScriptedSubtitleTransport, engine: ScriptedSubtitleEngine) async throws -> Harness {
        let router = PlaybackEngineRouter(scriptedEngine: engine)
        let baseURL = URL(string: "https://silo.example.com")!
        let coordinator = PlaybackCoordinator(transport: transport, engine: router, mediaBaseURL: baseURL)
        let model = PlayerModel(title: "Interstellar", subtitle: nil, year: 2014, itemID: "movie:interstellar")
        let session = PlayerSession(
            model: model, engine: router, coordinator: coordinator, nowPlaying: PlayerNowPlaying(),
            installationID: "install-1", transport: transport,
            capabilities: SubtitleBrowseSessionTests.capabilities,
            playbackContext: SubtitleBrowseSessionTests.context,
            clientFeatures: [], serverFeatures: [])
        session.originalScope = ProfileScope(baseURL: baseURL, accessToken: "token", profileID: "p1", profileToken: nil)
        session.subtitleClient = transport
        let plan = SubtitleBrowseSessionTests.plan(fileID: 42, position: 600, inventory: [])
        transport.replanPlan = plan
        coordinator.beginNewAttempt(attemptID: "attempt-1")
        coordinator.adoptReplan(plan)
        model.update(plan: plan)
        model.update(positionSeconds: 600)
        coordinator.notePlayerPosition(600)
        model.update(wantsToPlay: true)
        model.update(stage: .playing)
        return Harness(session: session, model: model, coordinator: coordinator)
    }

    static func planSelecting(_ plan: PlaybackPlan, storedID: String, trackIndex: Int, language: String) -> PlaybackPlan {
        let track = SubtitleTrack(
            trackID: "file:42:subtitle:\(trackIndex)", combinedIndex: trackIndex, source: .downloaded, codec: "subrip",
            language: language, label: "Film", isForced: false, isDefault: false,
            isHearingImpaired: false, delivery: .sidecar,
            url: "/api/v2/stream/session-1/subtitles/\(trackIndex)?file_id=42&downloaded_subtitle_id=\(storedID)",
            fontBundleURL: nil, streamIndex: nil, containerTrackID: nil, isNativelySelectable: false,
            hlsRendition: nil, isUnplayable: false, storedSubtitleID: storedID)
        return PlaybackPlan(
            planID: "plan:2", planAttemptKey: "v3:initial", sessionID: plan.sessionID,
            expiresAt: plan.expiresAt, delivery: plan.delivery, stream: plan.stream,
            timeline: plan.timeline, selectedTracks: plan.selectedTracks,
            effectiveRecipe: plan.effectiveRecipe, claims: plan.claims,
            subtitle: SubtitleDecision(
                mode: .render, trackID: track.trackID,
                artifact: SubtitleArtifact(url: track.url, format: "vtt", mimeType: "text/vtt", timingOriginSeconds: 0),
                embedded: nil, hlsRendition: nil, inventory: [track]),
            subtitleFidelityPolicy: plan.subtitleFidelityPolicy,
            availableQualities: plan.availableQualities, activeQuality: plan.activeQuality,
            degradationWarnings: plan.degradationWarnings, decisionReason: "subtitle_track_changed",
            requestedMediaFileID: plan.requestedMediaFileID, effectiveMediaFileID: plan.effectiveMediaFileID,
            source: plan.source, bandwidthLimit: plan.bandwidthLimit, mediaTransport: plan.mediaTransport,
            playbackMethod: plan.playbackMethod, adaptationReasons: plan.adaptationReasons)
    }
}
