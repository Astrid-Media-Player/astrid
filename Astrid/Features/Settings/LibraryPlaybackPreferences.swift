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
