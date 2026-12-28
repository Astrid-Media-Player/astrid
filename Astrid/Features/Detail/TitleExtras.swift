//
//  TitleExtras.swift
//  Astrid
//

import Foundation

/// `ItemExtraInfo`: a featurette, deleted scene or local trailer.
nonisolated struct TitleExtra: Decodable, Equatable, Sendable {
    let id: String
    let kind: String
    let title: String
    let durationSeconds: Int?

    private enum CodingKeys: String, CodingKey {
        case id = "content_id"
        case kind, title
        case durationSeconds = "duration_seconds"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        kind = try container.decodeIfPresent(String.self, forKey: .kind) ?? ""
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        durationSeconds = try container.decodeIfPresent(Int.self, forKey: .durationSeconds)
    }
}

/// `ItemVideoInfo`: a trailer or clip on a video site.
nonisolated struct TitleTrailer: Decodable, Equatable, Sendable {
    let name: String
    let site: String
    let key: String
    let isOfficial: Bool

    private enum CodingKeys: String, CodingKey {
        case name, site
        case key = "site_key"
        case isOfficial = "is_official"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        site = try container.decodeIfPresent(String.self, forKey: .site) ?? ""
        key = try container.decodeIfPresent(String.self, forKey: .key) ?? ""
        isOfficial = try container.decodeIfPresent(Bool.self, forKey: .isOfficial) ?? false
    }

    /// The page to open. The key comes from a metadata provider, so only the
    /// characters these sites use are accepted, on hosts Astrid names itself.
    var url: URL? {
        guard !key.isEmpty, key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_".contains($0)) }) else {
            return nil
        }
        return switch site.lowercased() {
        case "youtube": URL(string: "https://www.youtube.com/watch?v=\(key)")
        case "vimeo": URL(string: "https://vimeo.com/\(key)")
        default: nil
        }
    }
}
