//
//  LibraryPlaybackPreferences.swift
//  Astrid
//
//  Audio and subtitle choices for one library. Silo applies them above the
//  profile's and this Mac's own settings, and below a choice made for a series.
//

import Foundation

/// `LibraryPlaybackPreference`. An absent or empty member inherits.
nonisolated struct LibraryPlaybackPreference: Codable, Equatable, Sendable {
    let libraryID: String
    var audioLanguage: String?
    var subtitleLanguage: String?
    var subtitleMode: String?
    var showForcedSubtitles: Bool?

    private enum CodingKeys: String, CodingKey {
        case libraryID = "library_id"
        case audioLanguage = "audio_language"
        case subtitleLanguage = "subtitle_language"
        case subtitleMode = "subtitle_mode"
        case showForcedSubtitles = "show_forced_subtitles"
    }

    /// The members a client may change, by their wire names.
    static let fields: Set<String> = [
        "audio_language", "subtitle_language", "subtitle_mode", "show_forced_subtitles"
    ]
}

nonisolated struct LibraryPlaybackPreferenceList: Decodable, Sendable {
    let items: [LibraryPlaybackPreference]
}

extension HomeClient {
    /// `listLibraryPlaybackPreferences`.
    func libraryPlaybackPreferences(_ scope: ProfileScope) async throws -> [LibraryPlaybackPreference] {
        let url = SiloRequestURL.make(path: "/api/v2/library-playback-prefs", baseURL: scope.baseURL)
        return try await get(
            url, scope: scope, decoding: LibraryPlaybackPreferenceList.self,
            operationName: "listLibraryPlaybackPreferences").items
    }

    /// `updateLibraryPlaybackPreference`: a partial edit, where null inherits.
    func updateLibraryPlaybackPreference(
        libraryID: String, changes: [String: WebJSON], _ scope: ProfileScope
    ) async throws {
        let url = SiloRequestURL.make(
            path: "/api/v2/library-playback-prefs/\(ProfileRequestURL.escapedSegment(libraryID))", baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try diagnostics.encodeBody(
            changes, method: "PATCH", url: url, context: .profile(scope),
            operationName: "updateLibraryPlaybackPreference")
        try await sendWithoutResponse(request, scope: scope, operationName: "updateLibraryPlaybackPreference")
    }
}

/// Resolved library values for the subtitle controls, including independent inheritance.
nonisolated struct LibrarySubtitleSettings: Encodable, Sendable {
    let libraryID: String
    let mode: String?
    let hasPreferredLanguage: Bool
    /// Nil inherits. An empty string represents an explicit None.
    let fallbackOverride: String?

    init(_ context: LibrarySubtitleContext) {
        libraryID = context.id
        mode = context.settings.first { $0.key == "playback.subtitle_mode" }?.value?.stringValue
        let language = context.settings.first { $0.key == "playback.subtitle_language" }?.value?.stringValue
        hasPreferredLanguage = language?.isEmpty == false
        let fallback = context.settings.first { $0.key == SubtitleFallbackSetting.key }
        fallbackOverride = fallback?.source == "profile_library" ? (fallback?.value?.stringValue ?? "") : nil
    }
}

nonisolated struct LibrarySubtitleContext: Decodable, Sendable {
    let id: String
    let settings: [EffectiveSettingValue]

    private enum CodingKeys: String, CodingKey {
        case id = "context_id"
        case settings
    }
}

nonisolated struct LibrarySubtitleContexts: Decodable, Sendable {
    let items: [LibrarySubtitleContext]
}

nonisolated struct LibraryPlaybackSettingsState: Encodable, Sendable {
    let items: [LibraryPlaybackPreference]
    let subtitles: [LibrarySubtitleSettings]
    let canResetSubtitles: Bool
}

extension HomeClient {
    func settingsContractCapabilities(_ scope: ProfileScope) async throws -> SettingsContractCapabilities {
        try await get(
            SiloRequestURL.make(path: "/api/v2/settings/contract/capabilities", baseURL: scope.baseURL),
            scope: scope, decoding: SettingsContractCapabilities.self,
            operationName: "getSettingsContractCapabilities"
        )
    }

    func requireSubtitleFallbackSupport(for key: String, _ scope: ProfileScope) async throws {
        guard key == SubtitleFallbackSetting.key else { return }
        guard try await settingsContractCapabilities(scope).supportsSubtitleFallback else {
            throw SiloAPIError.malformedProblem(statusCode: 0)
        }
    }

    func librarySubtitleSettings(
        _ ids: [String], _ scope: ProfileScope
    ) async throws -> [LibrarySubtitleSettings] {
        var result: [LibrarySubtitleSettings] = []
        for start in stride(from: 0, to: ids.count, by: 100) {
            let contexts = ids.dropFirst(start).prefix(100).map { ["context_id": $0, "library_id": $0] }
            let body: [String: WebJSON] = [
                "keys": .array(["playback.subtitle_mode", "playback.subtitle_language", SubtitleFallbackSetting.key].map(WebJSON.string)),
                "contexts": .array(contexts.map { .object($0.mapValues(WebJSON.string)) })
            ]
            let response: LibrarySubtitleContexts = try await librarySettingsRequest(
                .object(body), method: "POST", entry: .settingsEffective,
                operation: "resolveEffectiveSettings", scope: scope)
            result += response.items.map(LibrarySubtitleSettings.init)
        }
        return result
    }

    func resetLibrarySubtitles(_ id: String, _ scope: ProfileScope) async throws {
        let keys = ["playback.subtitle_mode", "playback.subtitle_language",
                    "playback.show_forced_subtitles", SubtitleFallbackSetting.key]
        let entries: [WebJSON] = keys.map { key in
            .object(["key": .string(key), "scope": .string("profile_library"),
                     "library_id": .string(id), "delete": .bool(true)])
        }
        let _: EffectiveSettings = try await librarySettingsRequest(
            .object(["entries": .array(entries)]), method: "PUT", entry: .settingsBatch,
            operation: "updateSettingValues", scope: scope)
    }

    func setLibrarySubtitleFallback(_ value: WebJSON, libraryID: String, _ scope: ProfileScope) async throws {
        if value == .null {
            do {
                try await deleteSetting(key: SubtitleFallbackSetting.key, scopeName: "profile_library", scope, libraryID: libraryID)
            } catch SiloAPIError.problem(let problem) where problem.status == 404 {}
        } else {
            let normalized: WebJSON = value.stringValue?.isEmpty == true ? .null : value
            _ = try await putSetting(key: SubtitleFallbackSetting.key, wireValue: normalized,
                                     scopeName: "profile_library", scope, libraryID: libraryID)
        }
    }

    private func librarySettingsRequest<Value: Decodable>(
        _ body: WebJSON, method: String, entry: SiloAPIEntryPoint, operation: String,
        scope: ProfileScope
    ) async throws -> Value {
        let url = SiloRequestURL.make(entryPoint: entry, baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try diagnostics.encodeBody(
            body, method: method, url: url, context: .profile(scope), operationName: operation)
        return try await sendJSONRequest(request, scope: scope, decoding: Value.self, operationName: operation)
    }
}
