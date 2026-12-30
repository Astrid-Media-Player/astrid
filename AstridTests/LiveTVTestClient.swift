//
//  LiveTVTestClient.swift
//  AstridTests
//
//  A scripted Silo for the Live TV tests. Every answer can be replaced.
//

import Foundation

@testable import Astrid

@MainActor
final class LiveTVTestClient: LiveTVClient {
    struct Unscripted: Error {}

    static let offline = SiloAPIError.network(URLError(.cannotConnectToHost))
    nonisolated static let baseURL = URL(string: "http://silo.test:8090") ?? URL(fileURLWithPath: "/")
    nonisolated static let scope = ProfileScope(
        baseURL: baseURL, accessToken: "token", profileID: "p1", profileToken: nil)

    static func problem(_ status: Int, _ type: String = "not_found") -> SiloProblem {
        SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/\(type)", title: "", status: status, detail: "", instance: "")
    }

    var capability: () throws -> TVCapabilityAnswer = {
        TVCapabilityAnswer(
            capability: TVCapability(state: "available", allowed: true, supportedModes: ["live"], homeRows: true), etag: "\"1\"")
    }
    /// Runs after the server has decided its capability answer, before it arrives.
    var beforeCapability: () async -> Void = {}
    var onNow: ([String: String]) throws -> TVOnNowPage = { _ in try LiveTVFixture.decode(TVOnNowPage.self, "tv_on_now") }
    var guide: ([String: String]) throws -> TVGuidePage = { _ in throw Unscripted() }
    var program: () throws -> TVProgram = { throw Unscripted() }
    var titleOverview: (String) throws -> String? = { _ in throw Unscripted() }
    var tune: (String) throws -> TVTune = { _ in try LiveTVFixture.decode(TVTune.self, "tv_tune_unavailable") }
    var startSession: (String) throws -> TVLiveSession = { _ in throw Unscripted() }
    var homeRows: () throws -> [TVHomeRow] = { [] }
    var saveHomeRows: () throws -> Void = {}
    var favorite: () throws -> Void = {}
    var watch: () throws -> WatchState = { throw Unscripted() }

    private(set) var capabilityETags: [String?] = []
    private(set) var tuned: [String] = []
    private(set) var stopped: [String] = []
    private(set) var favorites: [String: Bool] = [:]
    private(set) var savedRows: [WebJSON] = []
    private(set) var savedETag: String?
    private(set) var settings: [String: PreferenceValue] = [:]
    var effective = EffectiveSettings(items: [])

    private func fields(_ query: [URLQueryItem]) -> [String: String] {
        query.reduce(into: [:]) { $0[$1.name] = $1.value }
    }

    @MainActor func tvCapability(etag: String?, _: ProfileScope) async throws -> TVCapabilityAnswer {
        capabilityETags.append(etag)
        let answer = try capability()
        await beforeCapability()
        return answer
    }

    @MainActor func tvCollections(_: ProfileScope) async throws -> TVCollections { TVCollections(items: [], lineupRevision: "a") }
    @MainActor func tvGroups(_: ProfileScope) async throws -> TVGroups { TVGroups(items: []) }
    @MainActor func tvOnNow(_ query: [URLQueryItem], _: ProfileScope) async throws -> TVOnNowPage { try onNow(fields(query)) }
    @MainActor func tvGuide(_ query: [URLQueryItem], _: ProfileScope) async throws -> TVGuidePage { try guide(fields(query)) }
    @MainActor func tvGuideSummary(channelID _: String, at _: Date, _: ProfileScope) async throws -> TVProgramSummary? { nil }
    @MainActor func tvProgram(_: String, _: ProfileScope) async throws -> TVProgram { try program() }
    @MainActor func tvTitleOverview(itemID: String, _: ProfileScope) async throws -> String? { try titleOverview(itemID) }

    @MainActor func tuneTVChannel(_ id: String, _: ProfileScope) async throws -> TVTune {
        tuned.append(id)
        return try tune(id)
    }

    @MainActor func setTVFavorite(_ isFavorite: Bool, channelID: String, _: ProfileScope) async throws {
        try favorite()
        favorites[channelID] = isFavorite
    }

    @MainActor func setTVCollection(hidden _: Bool, collectionID _: String, _: ProfileScope) async throws {}
    @MainActor func tvHomeRows(editing _: Bool, _: ProfileScope) async throws -> (rows: TVHomeRows, etag: String?) {
        (TVHomeRows(items: try homeRows()), "\"rows\"")
    }

    @MainActor func replaceTVHomeRows(_ rows: [WebJSON], etag: String, _: ProfileScope) async throws {
        try saveHomeRows()
        savedRows = rows
        savedETag = etag
    }

    @MainActor func startTVLiveSession(channelID: String, _: TVLiveStart, _: ProfileScope) async throws -> TVLiveSession {
        try startSession(channelID)
    }

    @MainActor func tvLiveSession(_: String, wait _: Bool, _: ProfileScope) async throws -> TVLiveSession { throw Unscripted() }
    @MainActor func heartbeatTVLiveSession(_: String, _: TVLiveHeartbeat, _: ProfileScope) async throws -> TVLiveSession {
        throw Unscripted()
    }

    @MainActor func stopTVLiveSession(_ id: String, release _: Bool, _: ProfileScope) async throws { stopped.append(id) }

    @MainActor func watchState(itemID _: String, scope _: ProfileScope) async throws -> WatchState { try watch() }
    @MainActor func capabilities(scope _: ProfileScope) async throws -> PlaybackCapabilities { PlaybackStartingTests.capabilities }
    @MainActor func effectiveSettings(_: ProfileScope) async throws -> EffectiveSettings { effective }

    @MainActor func account(_: ProfileScope) async throws -> AccountMe { throw Unscripted() }
    @MainActor func systemInfo(_: ProfileScope) async throws -> SystemInfo { throw Unscripted() }
    @MainActor func settingsContract(_: ProfileScope) async throws -> SettingsManifest { throw Unscripted() }
    @MainActor func setSetting(
        key: String, value: PreferenceValue, scopeName _: String, _: ProfileScope
    ) async throws -> SettingValue {
        settings[key] = value
        throw Unscripted()
    }

    @MainActor func deleteSetting(key _: String, scopeName _: String, _: ProfileScope) async throws {}
}
