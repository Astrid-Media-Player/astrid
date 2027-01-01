//
//  OfflineSubtitlesTests.swift
//  AstridTests
//
//  Offline playback keeps cached subtitle sidecars and embedded local tracks
//  available without the server, applies the last cached subtitle preferences,
//  and makes no provider or playback-session requests while disconnected.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

private struct OfflineSubtitleTestError: Error {}

private let offlineMediaBody = Data("0123456789ab".utf8)

private struct FixedOfflineSubtitleProbe: OfflineSubtitleProbing {
    let tracks: [OfflineEmbeddedSubtitle]

    func embeddedSubtitles(in mediaURL: URL) -> [OfflineEmbeddedSubtitle] { tracks }
}

private struct SeededOfflineDownload {
    let manager: DownloadManager
    let scope: ProfileScope
    let root: URL

    @MainActor
    func cleanup() {
        manager.retire()
        try? FileManager.default.removeItem(at: root)
    }
}

private func offlineManifest(
    subtitles: [[String: Any]],
    audioTracks: [[String: Any]] = [
        ["index": 0, "language": "eng", "codec": "aac", "channels": 2, "default": true]
    ],
    selectedAudioIndex: Int? = 0
) throws -> DownloadManifestResponse {
    let base = try downloadTestManifest(downloadID: "dl-1", expectedBytes: Int64(offlineMediaBody.count))
    guard var root = try JSONSerialization.jsonObject(with: base.raw) as? [String: Any] else {
        throw OfflineSubtitleTestError()
    }
    root["subtitles"] = subtitles
    root["audio_tracks"] = audioTracks
    root["selected_audio_track_index"] = selectedAudioIndex
    let data = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    return DownloadManifestResponse(
        manifest: try JSONDecoder().decode(DownloadManifest.self, from: data), raw: data)
}

private func offlineSubtitleJSON(
    ref: String, language: String, format: String, external: Bool,
    title: String? = nil, forced: Bool = false, hearingImpaired: Bool = false,
    fileSize: Int64? = nil, revision: String? = nil
) -> [String: Any] {
    var entry: [String: Any] = [
        "language": language, "format": format, "forced": forced,
        "hearing_impaired": hearingImpaired, "external": external,
        "fetch_url": "/api/v2/downloads/dl-1/subtitles/\(ref)"
    ]
    if let title { entry["title"] = title }
    if let fileSize { entry["file_size"] = fileSize }
    if let revision { entry["revision"] = revision }
    return entry
}

@MainActor
private func writeSeedFiles(
    _ seeded: SeededOfflineDownload, manifest: DownloadManifestResponse, subtitleData: [Data]
) throws -> URL {
    let manager = seeded.manager
    try manager.store.ensureDirectory(
        serverURL: manager.serverURL, profileID: "p1", downloadID: "dl-1")
    try manager.store.writeManifest(
        manifest.raw, serverURL: manager.serverURL, profileID: "p1", downloadID: "dl-1")
    let media = manager.store.mediaURL(
        serverURL: manager.serverURL, profileID: "p1", downloadID: "dl-1", fileName: "media.mp4")
    try offlineMediaBody.write(to: media)
    for (index, subtitle) in manifest.manifest.subtitles.enumerated() where index < subtitleData.count {
        try manager.store.writeSubtitle(
            subtitle, data: subtitleData[index], serverURL: manager.serverURL,
            profileID: "p1", downloadID: "dl-1")
    }
    return media
}

@MainActor
private func seedOfflineDownload(
    manifest: DownloadManifestResponse, subtitleData: [Data]
) throws -> SeededOfflineDownload {
    let root = FileManager.default.temporaryDirectory
        .appending(path: "offline-subtitles-\(UUID().uuidString)")
    let manager = try makeTestDownloadManager(
        root: root, service: ScriptedDownloadService(), transfer: ScriptedFileTransfer())
    let scope = ProfileScope(
        baseURL: URL(string: "http://a.test:8090")!, accessToken: "token",
        profileID: "p1", profileToken: nil)
    let record = OfflineDownloadRecord(
        serverURL: manager.serverURL, profileID: "p1",
        entry: DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready"),
        title: "Heat", subtitle: nil, kind: "movie",
        seriesID: nil, seasonNumber: nil, episodeNumber: nil, phase: .ready)
    record.hasManifest = true
    record.mediaFileName = "media.mp4"
    record.bytesDownloaded = Int64(offlineMediaBody.count)
    record.fileSize = Int64(offlineMediaBody.count)
    manager.modelContext.insert(record)
    try manager.modelContext.save()
    let seeded = SeededOfflineDownload(manager: manager, scope: scope, root: root)
    _ = try writeSeedFiles(seeded, manifest: manifest, subtitleData: subtitleData)
    manager.reloadLocal()
    return seeded
}

private func expectCachedTracks(
    inventory: [SubtitleTrack], transport: OfflinePlaybackTransport,
    externalData: Data, downloadedData: Data
) async throws {
    let external = inventory[0]
    #expect(external.label == "English external")
    #expect(external.source == .external)
    #expect(external.delivery == .sidecar)
    #expect(external.url?.hasPrefix("file://") == true)
    #expect(external.url?.contains("/api/") == false)
    #expect(external.isNativelySelectable == false)

    let manifestEmbedded = inventory[1]
    #expect(manifestEmbedded.label == "German Signs")
    #expect(manifestEmbedded.source == .embedded)
    #expect(manifestEmbedded.isForced)
    #expect(manifestEmbedded.url?.hasPrefix("file://") == true)
    #expect(manifestEmbedded.url?.hasSuffix(".ass") == true)

    let downloaded = inventory[3]
    #expect(downloaded.source == .downloaded)
    #expect(downloaded.language == "fr")
    #expect(downloaded.isHearingImpaired)
    #expect(downloaded.storedSubtitleID == "7")
    #expect(downloaded.url?.hasPrefix("file://") == true)
    #expect(downloaded.url?.contains("/api/") == false)

    let localURL = try #require(external.url)
    #expect(try await transport.fetchSubtitle(artifactURL: localURL) == externalData)
    let downloadedURL = try #require(downloaded.url)
    #expect(try await transport.fetchSubtitle(artifactURL: downloadedURL) == downloadedData)
    await #expect(throws: PlaybackTransportError.self) {
        try await transport.fetchSubtitle(
            artifactURL: "http://a.test:8090/api/v2/downloads/dl-1/subtitles/external:0")
    }
}

private func expectProbedEmbeddedTrack(inventory: [SubtitleTrack]) {
    let probed = inventory[2]
    #expect(probed.trackID == "offline:embedded:3")
    #expect(probed.source == .embedded)
    #expect(probed.label == "Japanese (embedded)")
    #expect(probed.language == "ja")
    #expect(probed.codec == "srt")
    #expect(probed.streamIndex == 3)
    #expect(probed.isNativelySelectable)
    #expect(probed.url == nil)
}

@MainActor
struct OfflineSubtitleInventoryTests {
    @Test
    func offlineInventoryIncludesCachedExternalEmbeddedDownloadedAndProbedTracks() async throws {
        let externalData = Data("WEBVTT\n\n00:00:00.000 --> 00:00:01.000\nExternal\n".utf8)
        let embeddedData = Data("[Script Info]\nTitle: Signs\n".utf8)
        let downloadedData = Data("WEBVTT\n\n00:00:00.000 --> 00:00:01.000\nBonjour\n".utf8)
        let manifest = try offlineManifest(subtitles: [
            offlineSubtitleJSON(
                ref: "external:0", language: "en", format: "vtt", external: true,
                title: "English external", fileSize: Int64(externalData.count)),
            offlineSubtitleJSON(
                ref: "embedded:0", language: "de", format: "ass", external: false,
                title: "German Signs", forced: true),
            offlineSubtitleJSON(
                ref: "downloaded:7", language: "fr", format: "vtt", external: false,
                hearingImpaired: true, revision: "rev-1")
        ])
        let seeded = try seedOfflineDownload(
            manifest: manifest, subtitleData: [externalData, embeddedData, downloadedData])
        defer { seeded.cleanup() }
        let manager = seeded.manager
        let data = try #require(manager.offlinePlaybackData(downloadID: "dl-1"))
        #expect(data.subtitles.count == 3)
        let probe = FixedOfflineSubtitleProbe(tracks: [
            OfflineEmbeddedSubtitle(
                streamIndex: 3, codec: "srt", language: "ja",
                label: "Japanese (embedded)", isForced: false, isDefault: false,
                isHearingImpaired: false)
        ])
        let request = OfflinePlaybackBuilder.makeRequest(
            data: data, manager: manager, scope: seeded.scope, subtitleProbe: probe)
        let transport = try #require(request.transport as? OfflinePlaybackTransport)
        let inventory = transport.plan.subtitle.inventory
        #expect(inventory.map(\.combinedIndex) == [0, 1, 2, 3])
        #expect(inventory.map(\.source) == [.external, .embedded, .embedded, .downloaded])
        #expect(Set(inventory.map(\.trackID)).count == inventory.count)
        try await expectCachedTracks(
            inventory: inventory, transport: transport,
            externalData: externalData, downloadedData: downloadedData)
        expectProbedEmbeddedTrack(inventory: inventory)
    }

    @Test
    func missingCachedSubtitleIsOmittedFromOfflineInventory() throws {
        let manifest = try offlineManifest(subtitles: [
            offlineSubtitleJSON(
                ref: "external:0", language: "en", format: "vtt", external: true),
            offlineSubtitleJSON(
                ref: "downloaded:7", language: "fr", format: "vtt", external: false)
        ])
        let seeded = try seedOfflineDownload(
            manifest: manifest, subtitleData: [Data("WEBVTT\n\n".utf8)])
        defer { seeded.cleanup() }
        let manager = seeded.manager
        // The downloaded row's cached file is absent, so it is omitted rather
        // than offered as a broken track.
        let data = try #require(manager.offlinePlaybackData(downloadID: "dl-1"))
        #expect(data.subtitles.count == 1)
        let request = OfflinePlaybackBuilder.makeRequest(
            data: data, manager: manager, scope: seeded.scope,
            subtitleProbe: FixedOfflineSubtitleProbe(tracks: []))
        let transport = try #require(request.transport as? OfflinePlaybackTransport)
        #expect(transport.plan.subtitle.inventory.count == 1)
        #expect(transport.plan.subtitle.inventory.first?.source == .external)
    }
}

@MainActor
struct OfflineSubtitlePreferenceTests {
    @Test
    func offlinePlaybackAppliesCachedFallbackModeAppearanceAndAudioLanguage() throws {
        let manifest = try offlineManifest(
            subtitles: [
                offlineSubtitleJSON(
                    ref: "external:0", language: "en", format: "vtt", external: true,
                    title: "English"),
                offlineSubtitleJSON(
                    ref: "downloaded:7", language: "fr", format: "vtt", external: false,
                    title: "French")
            ],
            audioTracks: [
                ["index": 0, "language": "eng", "codec": "aac", "channels": 2, "default": true],
                ["index": 1, "language": "jpn", "codec": "eac3", "channels": 6, "default": false]
            ],
            selectedAudioIndex: 0)
        let seeded = try seedOfflineDownload(
            manifest: manifest,
            subtitleData: [
                Data("WEBVTT\n\n00:00:00.000 --> 00:00:01.000\nHello\n".utf8),
                Data("WEBVTT\n\n00:00:00.000 --> 00:00:01.000\nBonjour\n".utf8)
            ])
        defer { seeded.cleanup() }
        let appearance = WebSubtitleAppearance(
            appearance: SubtitleAppearanceValue(fontSize: "xlarge", fontColor: "#ffcc00"),
            brightness: SubtitleBrightnessValue(sdr: 80), appearanceScope: "profile",
            brightnessScope: "profile")
        let preferences = OfflinePlaybackPreferences(
            subtitleLanguage: "nl", subtitleFallbackLanguage: "fr", subtitleMode: "always", showForcedSubtitles: true,
            subtitleSyncSeconds: 0.25, subtitleAppearance: appearance)
        let data = try #require(seeded.manager.offlinePlaybackData(downloadID: "dl-1"))
        let request = OfflinePlaybackBuilder.makeRequest(
            data: data, manager: seeded.manager, scope: seeded.scope, preferences: preferences,
            subtitleProbe: FixedOfflineSubtitleProbe(tracks: []))
        let transport = try #require(request.transport as? OfflinePlaybackTransport)
        let plan = transport.plan
        #expect(request.preferredSubtitleLanguage == "nl")
        #expect(request.subtitleSyncSeconds == 0.25)
        #expect(request.subtitleAppearance.appearanceScope == "profile")
        #expect(request.subtitleAppearance.appearance.fontSize == "xlarge")
        #expect(request.watch.audioLanguage(for: plan) == "eng")
        let preference = try #require(request.initialSubtitlePreference)
        let selected = preference.track(
            in: plan.subtitle.inventory, audioLanguage: request.watch.audioLanguage(for: plan))
        #expect(selected?.language == "fr")
        #expect(selected?.source == .downloaded)
    }

    @Test
    func offlinePreferenceStoreRoundTripsByProfileAndPreservesAppearance() throws {
        let suite = "astrid.offline.prefs.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = OfflinePlaybackPreferencesStore(defaults: defaults)
        let server = "http://a.test:8090"
        let effective = try EffectiveSettings(items: [
            EffectiveSettingValue(
                key: "playback.subtitle_language", value: .string("fr"), source: "profile", scope: nil),
            EffectiveSettingValue(
                key: SubtitleFallbackSetting.key, value: .string("en"), source: "profile", scope: nil),
            EffectiveSettingValue(
                key: "playback.subtitle_mode", value: .string("always"), source: "profile", scope: nil),
            EffectiveSettingValue(
                key: "playback.show_forced_subtitles", value: .bool(false), source: "profile", scope: nil),
            EffectiveSettingValue(
                key: EffectiveSettings.subtitleSyncKey, value: .number(250), source: "profile", scope: nil),
            EffectiveSettingValue(
                key: SubtitleSetting.appearance.key,
                value: try WebJSON.encode(SubtitleAppearanceValue(fontSize: "xlarge")),
                source: "profile", scope: nil)
        ])
        store.record(effective: effective, serverURL: server, profileID: "p1")
        let loaded = try #require(store.load(serverURL: server, profileID: "p1"))
        #expect(loaded.subtitleLanguage == "fr")
        #expect(loaded.subtitleFallbackLanguage == "en")
        #expect(loaded.subtitleMode == "always")
        #expect(loaded.showForcedSubtitles == false)
        #expect(loaded.subtitleSyncSeconds == 0.25)
        #expect(loaded.subtitleAppearance?.appearance.fontSize == "xlarge")
        #expect(loaded.effectiveSettings.preferredSubtitleLanguage == "fr")
        #expect(store.load(serverURL: server, profileID: "p2") == nil)
    }

    @Test
    func cachedFallbackDistinguishesUnsupportedFromSupportedWithNoLanguage() throws {
        let legacy = try JSONDecoder().decode(OfflinePlaybackPreferences.self, from: Data("{}".utf8))
        #expect(legacy.subtitleFallbackLanguage == nil)
        let effective = EffectiveSettings(items: [
            EffectiveSettingValue(key: SubtitleFallbackSetting.key, value: nil, source: "default", scope: nil)
        ])
        let cached = OfflinePlaybackPreferences.from(effective)
        let decoded = try JSONDecoder().decode(OfflinePlaybackPreferences.self, from: JSONEncoder().encode(cached))
        #expect(decoded.subtitleFallbackLanguage?.isEmpty == true)
    }
}

private struct OfflineSessionHarness {
    let session: PlayerSession
    let model: PlayerModel
    let plan: PlaybackPlan
    let probeTransport: ScriptedSubtitleTransport
    let seeded: SeededOfflineDownload
}

@MainActor
private func makeOfflineSession(
    preferences: OfflinePlaybackPreferences
) throws -> OfflineSessionHarness {
    let enData = Data("WEBVTT\n\n00:00:00.000 --> 00:00:05.000\nHello\n".utf8)
    let frData = Data("WEBVTT\n\n00:00:00.000 --> 00:00:05.000\nBonjour\n".utf8)
    let manifest = try offlineManifest(subtitles: [
        offlineSubtitleJSON(
            ref: "external:0", language: "en", format: "vtt", external: true,
            title: "English"),
        offlineSubtitleJSON(
            ref: "downloaded:7", language: "fr", format: "vtt", external: false,
            title: "French")
    ])
    let seeded = try seedOfflineDownload(
        manifest: manifest, subtitleData: [enData, frData])
    let data = try #require(seeded.manager.offlinePlaybackData(downloadID: "dl-1"))
    let request = OfflinePlaybackBuilder.makeRequest(
        data: data, manager: seeded.manager, scope: seeded.scope, preferences: preferences,
        subtitleProbe: FixedOfflineSubtitleProbe(tracks: []))
    let transport = try #require(request.transport as? OfflinePlaybackTransport)
    let probeTransport = ScriptedSubtitleTransport()
    let router = PlaybackEngineRouter(scriptedEngine: ScriptedSubtitleEngine())
    let coordinator = PlaybackCoordinator(
        transport: transport, engine: router, mediaBaseURL: seeded.scope.baseURL)
    let model = PlayerModel(
        title: "Heat", subtitle: nil, year: 1995, itemID: "movie:heat", seriesID: nil)
    let session = PlayerSession(
        model: model, engine: router, coordinator: coordinator, nowPlaying: PlayerNowPlaying(),
        installationID: "offline", transport: transport,
        capabilities: SubtitleBrowseSessionTests.capabilities,
        playbackContext: SubtitleBrowseSessionTests.context,
        clientFeatures: [], serverFeatures: [])
    session.originalScope = seeded.scope
    session.originalWatch = request.watch
    session.originalPreferredSubtitleLanguage = request.preferredSubtitleLanguage
    session.initialSubtitlePreference = request.initialSubtitlePreference
    session.subtitleClient = probeTransport
    coordinator.beginNewAttempt(attemptID: "offline-attempt")
    coordinator.adoptReplan(transport.plan)
    coordinator.notePlayerPosition(0)
    model.update(plan: transport.plan)
    model.update(positionSeconds: 0)
    return OfflineSessionHarness(
        session: session, model: model, plan: transport.plan,
        probeTransport: probeTransport, seeded: seeded)
}

@MainActor
struct OfflineSubtitleSessionTests {
    @Test
    func offlineSessionSelectsAndSwitchesCachedSubtitlesLocally() async throws {
        let preferences = OfflinePlaybackPreferences(
            subtitleLanguage: "fr", subtitleMode: "always", showForcedSubtitles: true)
        let harness = try makeOfflineSession(preferences: preferences)
        defer { harness.seeded.cleanup() }
        harness.session.applyInitialSubtitles(for: harness.plan)
        await harness.session.subtitleLoadTask?.value
        #expect(harness.model.selectedSubtitle?.language == "fr")
        #expect(harness.model.subtitleCueText == "Bonjour")

        let english = try #require(harness.plan.subtitle.inventory.first { $0.language == "en" })
        harness.session.select(subtitle: english, remember: false)
        await harness.session.subtitleLoadTask?.value
        #expect(harness.model.selectedSubtitle?.language == "en")
        #expect(harness.model.subtitleCueText == "Hello")

        harness.session.select(subtitle: nil, remember: false)
        #expect(harness.model.selectedSubtitle == nil)
        #expect(harness.model.subtitleCueText == nil)
        #expect(harness.probeTransport.searches.isEmpty)
        #expect(harness.probeTransport.subtitleWrites.isEmpty)
    }

    @Test
    func offlineSessionRefusesProviderActionsWithoutNetwork() async throws {
        let preferences = OfflinePlaybackPreferences(
            subtitleLanguage: "fr", subtitleMode: "always", showForcedSubtitles: true)
        let harness = try makeOfflineSession(preferences: preferences)
        defer { harness.seeded.cleanup() }
        let session = harness.session
        #expect(session.isOffline)
        #expect(session.makeSubtitleBrowser(model: harness.model) == nil)
        let provider = await session.providerAvailability()
        #expect(provider == .notConfigured(L10n.string(
            "Subtitle search is unavailable during offline playback.")))
        await #expect(throws: SiloAPIError.self) {
            _ = try await session.search(mediaFileID: "42", languages: ["en"], query: "")
        }
        let identity = SubtitleMediaIdentity(
            mediaFileID: "42", title: "Heat", year: 1995,
            seriesTitle: nil, seasonNumber: nil, episodeNumber: nil)
        let result = SubtitleSearchResult(
            id: "r1", provider: "subdl", language: "en", releaseName: "Heat",
            format: "srt", score: 1, downloads: 1, hearingImpaired: false)
        let added = await session.addSubtitle(
            mediaFileID: "42", result: result, identity: identity)
        guard case .failed = added else {
            Issue.record("expected offline addSubtitle refusal")
            return
        }
        let file = ValidatedSubtitleFile(
            filename: "Heat.en.srt", format: .srt, data: Data("1".utf8), cueCount: 1)
        let uploaded = await session.uploadSubtitle(
            mediaFileID: "42", file: file, identity: identity, progress: { _ in }, phase: { _ in })
        guard case .failed = uploaded else {
            Issue.record("expected offline upload refusal")
            return
        }
        #expect(harness.probeTransport.searches.isEmpty)
        #expect(harness.probeTransport.downloads.isEmpty)
        #expect(harness.probeTransport.uploads.isEmpty)
        #expect(harness.probeTransport.subtitleWrites.isEmpty)
    }
}

@MainActor
struct OfflineSubtitleAssetFailureTests {
    @Test
    func unavailableSubtitleAssetDoesNotBlockDownloadOrOfflinePlayback() async throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "offline-assets-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        let manifest = try downloadTestManifest(
            downloadID: "dl-1", expectedBytes: Int64(offlineMediaBody.count),
            subtitleURL: "/api/v2/downloads/dl-1/subtitles/external:0")
        service.setManifest(manifest, for: "dl-1")
        service.setListSnapshot([
            DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready")
        ])
        let forbidden = SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/permission_denied",
            title: "Forbidden", status: 403, detail: "asset unavailable", instance: "")
        service.setAssetError(.problem(forbidden))
        transfer.setBody(offlineMediaBody, for: "dl-1")
        let manager = try makeTestDownloadManager(root: root, service: service, transfer: transfer)
        defer { manager.retire() }
        manager.sync()
        await waitForDownload { manager.storedRecord("dl-1")?.isPlayable == true }
        let record = try #require(manager.storedRecord("dl-1"))
        #expect(record.isPlayable)
        #expect(record.hasManifest)
        #expect(service.assetsFetched.contains("/api/v2/downloads/dl-1/subtitles/external:0"))
        let data = try #require(manager.offlinePlaybackData(downloadID: "dl-1"))
        #expect(data.subtitles.isEmpty)
        let request = OfflinePlaybackBuilder.makeRequest(
            data: data, manager: manager, scope: ProfileScope(
                baseURL: URL(string: "http://a.test:8090")!, accessToken: "token",
                profileID: "p1", profileToken: nil),
            subtitleProbe: FixedOfflineSubtitleProbe(tracks: []))
        let transport = try #require(request.transport as? OfflinePlaybackTransport)
        #expect(transport.plan.subtitle.inventory.isEmpty)
        #expect(transport.plan.stream.url.hasPrefix("file://"))
    }
}
