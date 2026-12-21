//
//  ThemeSongClient.swift
//  Astrid
//

import Foundation

/// One local theme song attached to a catalog item (`ThemeSong` in the v2
/// item-detail document's `themes` member).
nonisolated struct ThemeSong: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let durationSeconds: Int
    let container: String
}

extension ThemeSong: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id, title, container
        case durationSeconds = "duration_seconds"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        durationSeconds = try container.decodeIfPresent(Int.self, forKey: .durationSeconds) ?? 0
        self.container = try container.decodeIfPresent(String.self, forKey: .container) ?? ""
    }
}

/// The ordered theme-song set an item inherits (`ThemeSongSet`: `owner_id`
/// and `items`). A season without themes inherits its series' set, and an
/// episode its season's then its series' set; `owner_id` names the item that
/// owns the theme, which is what a playback grant is requested for.
nonisolated struct ThemeSongSet: Equatable, Sendable {
    let ownerID: String
    let items: [ThemeSong]

    var first: ThemeSong? { items.first }
}

extension ThemeSongSet: Decodable {
    private enum CodingKeys: String, CodingKey {
        case ownerID = "owner_id"
        case items
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ownerID = try container.decodeIfPresent(String.self, forKey: .ownerID) ?? ""
        items = try container.decodeIfPresent([ThemeSong].self, forKey: .items) ?? []
    }
}

/// `getThemeSongsCapability` (`GET /api/v2/catalog/themes/capabilities`):
/// whether this deployment can serve local theme audio to the caller.
nonisolated struct ThemeSongsCapability: Decodable, Equatable, Sendable {
    enum State: String, Decodable, Sendable {
        case available, disabled, notConfigured = "not_configured", unsupported
    }

    enum Delivery: String, Decodable, Sendable {
        case localDirectPlay = "local_direct_play", routed
    }

    let state: State
    let allowed: Bool
    let delivery: Delivery
    let transcode: Bool
    let clusterRouting: Bool
    let grantLifetimeSeconds: Int
    let revision: String

    private enum CodingKeys: String, CodingKey {
        case state, allowed, delivery, transcode, revision
        case clusterRouting = "cluster_routing"
        case grantLifetimeSeconds = "grant_lifetime_seconds"
    }

    /// Whether the acting profile may play theme music on this server.
    var isUsable: Bool { state == .available && allowed }
}

/// One entry of the playback request's `accepted_formats` list: a container
/// and audio codec pair the client decodes (`ThemeAudioFormat`).
nonisolated struct ThemeAudioFormat: Encodable, Equatable, Sendable {
    let container: String
    let audioCodec: String

    private enum CodingKeys: String, CodingKey {
        case container
        case audioCodec = "audio_codec"
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.container.lowercased(), forKey: .container)
        if !audioCodec.isEmpty {
            try container.encode(audioCodec.lowercased(), forKey: .audioCodec)
        }
    }
}

/// The documented body of `createThemeSongPlayback`.
nonisolated struct ThemePlaybackRequest: Encodable, Equatable, Sendable {
    let acceptedFormats: [ThemeAudioFormat]

    private enum CodingKeys: String, CodingKey {
        case acceptedFormats = "accepted_formats"
    }
}

/// `createThemeSongPlayback`'s answer (`ThemePlayback`): a short-lived
/// credential for the theme's audio, where it is served from (relative to the
/// server or absolute on a proxy node's origin), how it is delivered and its
/// media type.
///
/// The URL is a credential: it is never logged or persisted.
nonisolated struct ThemePlaybackGrant: Decodable, Equatable, Sendable {
    enum Delivery: String, Decodable, Sendable {
        case original, converted
    }

    let url: String
    let expiresAt: Date
    let delivery: Delivery
    let contentType: String

    private enum CodingKeys: String, CodingKey {
        case url, delivery
        case expiresAt = "expires_at"
        case contentType = "content_type"
    }

    init(url: String, expiresAt: Date, delivery: Delivery, contentType: String) {
        self.url = url
        self.expiresAt = expiresAt
        self.delivery = delivery
        self.contentType = contentType
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        url = try container.decode(String.self, forKey: .url)
        delivery = try container.decode(Delivery.self, forKey: .delivery)
        contentType = try container.decodeIfPresent(String.self, forKey: .contentType) ?? ""
        let expiry = try container.decode(String.self, forKey: .expiresAt)
        guard let parsed = GrantDate.parse(expiry) else {
            throw DecodingError.dataCorruptedError(
                forKey: .expiresAt, in: container,
                debugDescription: "expires_at is not an RFC 3339 instant: \(expiry)"
            )
        }
        expiresAt = parsed
    }
}

/// Parses the RFC 3339 instants grants carry, with or without fractional
/// seconds.
private enum GrantDate {
    private static let formatters: [ISO8601DateFormatter] = {
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return [fractional, plain]
    }()

    static func parse(_ text: String) -> Date? {
        for formatter in formatters {
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }
}

/// The theme-audio operations on the title page's client.
nonisolated protocol ThemeSongReading: Sendable {
    /// `getThemeSongsCapability`.
    func themeSongsCapability(_ scope: ProfileScope) async throws -> ThemeSongsCapability
    /// `createThemeSongPlayback`: authorizes one theme's audio for the acting
    /// profile, advertising what this client decodes.
    func themePlayback(
        ownerID: String, themeID: String, acceptedFormats: [ThemeAudioFormat], _ scope: ProfileScope
    ) async throws -> ThemePlaybackGrant
}

extension HomeClient: ThemeSongReading {
    func themeSongsCapability(_ scope: ProfileScope) async throws -> ThemeSongsCapability {
        try await get(
            SiloRequestURL.make(entryPoint: .themeSongsCapability, baseURL: scope.baseURL),
            scope: scope,
            decoding: ThemeSongsCapability.self,
            operationName: "getThemeSongsCapability"
        )
    }

    func themePlayback(
        ownerID: String, themeID: String, acceptedFormats: [ThemeAudioFormat], _ scope: ProfileScope
    ) async throws -> ThemePlaybackGrant {
        let url = TitleRequestURL.themePlayback(ownerID: ownerID, themeID: themeID, baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !acceptedFormats.isEmpty {
            // The documented body lists the container/codec pairs this client
            // decodes. An absent body would ask for the original audio only.
            let body = ThemePlaybackRequest(acceptedFormats: acceptedFormats)
            request.httpBody = try diagnostics.encodeBody(
                body, method: "POST", url: url, context: .profile(scope),
                operationName: "createThemeSongPlayback"
            )
        }
        return try await sendJSONRequest(request, scope: scope, decoding: ThemePlaybackGrant.self)
    }
}
