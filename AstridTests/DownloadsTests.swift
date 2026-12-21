//
//  DownloadsTests.swift
//  AstridTests
//
//  Downloads: the documented `getDownloadCapability` read, its decoding from
//  the official contract fixture, the wire payload the Downloads page reads,
//  and the session controller's handler across available, disabled,
//  unsupported and failed answers.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

/// The official contract fixture `contracts/api/v2/fixtures/download_capability.json`
/// from https://github.com/Silo-Server/silo-server (inspected 2026-12-15).
private let officialCapabilityFixture = Data(#"""
{
  "revision": "320314e115aea81028873c8f40b8929eb63c75e2b740032428b746a34aafa2af",
  "state": "available",
  "allowed": true,
  "bounded_creation": true,
  "subscription_mutations": true,
  "bounded_subscription_sync": true,
  "subscription_reads": true,
  "bounded_manifests": true,
  "file_delivery": false,
  "enabled": true,
  "download_allowed": true,
  "proxy_delivery": false,
  "ordered_status": true,
  "quality_presets": ["original", "10mbps", "2mbps"],
  "quality_options": [
    { "preset": "original" },
    { "preset": "10mbps", "bitrate_kbps": 10000, "max_height": 1080 },
    { "preset": "2mbps", "bitrate_kbps": 2000, "max_height": 720 }
  ],
  "transcode_enabled": true,
  "transcode_user_allowed": true,
  "season_download": false,
  "series_monitoring": false,
  "monitoring_modes": [],
  "bulk_quality": true,
  "monitor_quality": true,
  "batch_version": true,
  "preparation_progress": true,
  "direct_download_links": false,
  "prepare_again": true,
  "revoked_removes_local": true
}
"""#.utf8)

@Suite("Downloads capability")
struct DownloadsCapabilityTests {
    @Test
    func entryPointIsTheDocumentedPath() {
        #expect(SiloAPIEntryPoint.downloadCapability.path == "/api/v2/capabilities/downloads")
    }

    @Test
    func decodesTheOfficialContractFixture() throws {
        let capability = try JSONDecoder().decode(DownloadCapability.self, from: officialCapabilityFixture)
        #expect(capability.state == "available")
        #expect(capability.enabled == true)
        #expect(capability.downloadAllowed == true)
        #expect(capability.allowed == true)
        #expect(capability.qualityPresets == ["original", "10mbps", "2mbps"])
        #expect(capability.seasonDownload == false)
        #expect(capability.seriesMonitoring == false)
        #expect(capability.fileDelivery == false)
        #expect(capability.boundedCreation == true)
        #expect(capability.boundedManifests == true)
        #expect(capability.revision == "320314e115aea81028873c8f40b8929eb63c75e2b740032428b746a34aafa2af")
    }

    @Test
    func toleratesUnknownAndMissingFutureMembers() throws {
        let data = Data(#"{"enabled": false, "state": "disabled", "future_flag": {"nested": true}}"#.utf8)
        let capability = try JSONDecoder().decode(DownloadCapability.self, from: data)
        #expect(capability.enabled == false)
        #expect(capability.state == "disabled")
        #expect(capability.allowed == nil)
        #expect(capability.qualityPresets == nil)
    }

    /// `getDownloadCapability` is an authenticated, profile-scoped read: the
    /// request goes to the documented path with the profile header.
    @Test
    func theClientReadsTheCapabilityForTheActingProfile() async throws {
        let sent = try await WireRecorder.capture { scope in
            let client = HomeClient(session: WireRecorder.session())
            _ = try? await client.downloadCapability(scope)
        }
        let request = try #require(sent)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.path == "/api/v2/capabilities/downloads")
        #expect(request.value(forHTTPHeaderField: "X-Profile-Id") == "p-owner")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token")
    }
}

@Suite("Downloads capability payload")
struct WebDownloadsCapabilityStateTests {
    @Test
    func availableCarriesTheOrderedPresetsAndFlags() throws {
        let capability = try JSONDecoder().decode(DownloadCapability.self, from: officialCapabilityFixture)
        let state = WebDownloadsCapabilityState(capability: capability)
        #expect(state.availability == "available")
        #expect(state.reason == nil)
        #expect(state.serverState == "available")
        #expect(state.qualityPresets == ["original", "10mbps", "2mbps"])
        #expect(state.seasonDownload == false)
        #expect(state.seriesMonitoring == false)
        #expect(state.fileDelivery == false)
        #expect(state.boundedCreation == true)
        #expect(state.boundedManifests == true)
        #expect(state.failure == nil)
        let data = try JSONEncoder().encode(state)
        let object = try Self.asObject(state)
        #expect(object["schema"] as? String == "downloads.capability.v1")
        let decoded = try JSONDecoder().decode(WebDownloadsCapabilityState.self, from: data)
        #expect(decoded == state)
    }

    @Test
    func aServerWithDownloadsSwitchedOffReadsAsServerDisabled() {
        let capability = DownloadCapability(
            state: "disabled", enabled: false, downloadAllowed: true, allowed: true,
            qualityPresets: []
        )
        let state = WebDownloadsCapabilityState(capability: capability)
        #expect(state.availability == "disabled")
        #expect(state.reason == "serverDisabled")
        #expect(state.qualityPresets.isEmpty)
    }

    @Test
    func aProfileNotAllowedToDownloadReadsAsAccountNotAllowed() {
        let capability = DownloadCapability(
            state: "available", enabled: true, downloadAllowed: false, allowed: false,
            qualityPresets: []
        )
        let state = WebDownloadsCapabilityState(capability: capability)
        #expect(state.availability == "disabled")
        #expect(state.reason == "accountNotAllowed")
        #expect(state.qualityPresets.isEmpty)
    }

    @Test
    func noPresetsForTheAccountReadsAsNotAllowed() {
        let capability = DownloadCapability(
            state: "available", enabled: true, downloadAllowed: true, allowed: true,
            qualityPresets: []
        )
        let state = WebDownloadsCapabilityState(capability: capability)
        #expect(state.availability == "disabled")
        #expect(state.reason == "accountNotAllowed")
    }

    @Test
    func unavailableKeepsTheFailure() {
        let failure = WebLoadFailure(LoadFailure(kind: .unreachable))
        let state = WebDownloadsCapabilityState.unavailable(failure: failure, reason: "error")
        #expect(state.availability == "unavailable")
        #expect(state.reason == "error")
        #expect(state.failure?.kind == .unreachable)
        #expect(state.qualityPresets.isEmpty)
    }

    private static func asObject<T: Encodable>(_ value: T) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        let object = try JSONSerialization.jsonObject(with: data)
        return object as? [String: Any] ?? [:]
    }
}

/// Answers the capability from a closure so the controller handler can be
/// tested without a server.
private nonisolated struct StubDownloadCapabilityReader: DownloadCapabilityReading {
    let answer: @Sendable (ProfileScope) async throws -> DownloadCapability

    func downloadCapability(_ scope: ProfileScope) async throws -> DownloadCapability {
        try await answer(scope)
    }
}

@Suite("Downloads session handler")
@MainActor
struct WebSessionControllerDownloadsTests {
    private let baseURL = URL(string: "http://10.0.0.2:8090")!
    private let profile = AccountProfile(
        id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
    )

    private func makeController(
        reader: any DownloadCapabilityReading
    ) throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(
            modelContext: ModelContext(container),
            openExternal: { _ in }
        )
        let profile = self.profile
        controller.homeModel = HomeModel(
            client: StubHomeReadingForDownloads(),
            baseURL: baseURL,
            profile: profile,
            accountName: "laura",
            scope: { [baseURL] in
                ProfileScope(baseURL: baseURL, accessToken: "token", profileID: profile.id, profileToken: nil)
            },
            posterWidth: { nil }
        )
        controller.downloadsCapabilityReader = reader
        return controller
    }

    @Test
    func theCommandIsRegisteredAndImplemented() {
        #expect(WebBridgeCommands.downloadsCapability == "downloads.capability")
        #expect(WebBridgeCommands.implemented.contains(WebBridgeCommands.downloadsCapability))
    }

    @Test
    func availableAnswerCarriesTheCapability() async throws {
        let capability = try JSONDecoder().decode(DownloadCapability.self, from: officialCapabilityFixture)
        let reader = StubDownloadCapabilityReader { scope in
            #expect(scope.profileID == "p-owner")
            return capability
        }
        let controller = try makeController(reader: reader)
        let state = try await controller.handleDownloadsCapability(nil)
        #expect(state.availability == "available")
        #expect(state.qualityPresets == ["original", "10mbps", "2mbps"])
        #expect(state.failure == nil)
    }

    @Test
    func disabledServerAnswerIsAFriendlyDisabledState() async throws {
        let reader = StubDownloadCapabilityReader { _ in
            DownloadCapability(
                state: "disabled", enabled: false, downloadAllowed: true, allowed: true,
                qualityPresets: []
            )
        }
        let controller = try makeController(reader: reader)
        let state = try await controller.handleDownloadsCapability(nil)
        #expect(state.availability == "disabled")
        #expect(state.reason == "serverDisabled")
        #expect(state.failure == nil)
    }

    @Test
    func disallowedProfileAnswerIsAFriendlyDisabledState() async throws {
        let reader = StubDownloadCapabilityReader { _ in
            DownloadCapability(
                state: "available", enabled: true, downloadAllowed: false, allowed: false,
                qualityPresets: []
            )
        }
        let controller = try makeController(reader: reader)
        let state = try await controller.handleDownloadsCapability(nil)
        #expect(state.availability == "disabled")
        #expect(state.reason == "accountNotAllowed")
    }

    @Test
    func aServerWithoutTheDownloadsApiReadsAsUnsupported() async throws {
        let reader = StubDownloadCapabilityReader { _ in
            throw SiloAPIError.problem(SiloProblem(
                type: "https://siloserver.org/docs/api/v2/problems/not_found",
                title: "Not Found", status: 404, detail: "not found", instance: "urn:silo:request:1"
            ))
        }
        let controller = try makeController(reader: reader)
        let state = try await controller.handleDownloadsCapability(nil)
        #expect(state.availability == "unavailable")
        #expect(state.reason == "unsupported")
        #expect(state.failure == nil)
    }

    @Test
    func aFailedReadReadsAsUnavailableWithTheFailure() async throws {
        let reader = StubDownloadCapabilityReader { _ in
            throw SiloAPIError.network(URLError(.cannotConnectToHost))
        }
        let controller = try makeController(reader: reader)
        let state = try await controller.handleDownloadsCapability(nil)
        #expect(state.availability == "unavailable")
        #expect(state.reason == "error")
        #expect(state.failure != nil)
    }

    @Test
    func theHandlerRejectsUnexpectedPayloadFields() async throws {
        let reader = StubDownloadCapabilityReader { _ in
            DownloadCapability(
                state: "available", enabled: true, downloadAllowed: true, allowed: true,
                qualityPresets: ["original"]
            )
        }
        let controller = try makeController(reader: reader)
        await #expect(throws: WebBridgeError.self) {
            _ = try await controller.handleDownloadsCapability(["bogus": .bool(true)])
        }
    }
}

/// A minimal Home reader for the downloads handler tests: the handler only
/// needs the model's profile scope, never a layout read.
private nonisolated struct StubHomeReadingForDownloads: HomeReading {
    func layout(
        _ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?
    ) async throws -> HomeLayout {
        HomeLayout(sections: [], includedSections: [])
    }

    func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection {
        throw SiloAPIError.network(URLError(.unsupportedURL))
    }

    func libraries(_ scope: ProfileScope) async throws -> [Library] { [] }
    func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}
}
