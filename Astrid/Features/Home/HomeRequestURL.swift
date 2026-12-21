//
//  HomeRequestURL.swift
//  Astrid
//

import Foundation

/// Paths below the saved server base whose identifier is not in
/// `SiloAPIEntryPoint`, because that enum carries only identifier-free
/// operations. Each name here mirrors one documented pattern.
nonisolated enum HomeRequestURL {
    /// `getHomeSectionItems`: `/api/v2/home/sections/{id}/items`.
    static func sectionItems(sectionID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(
            path: "/api/v2/home/sections/\(escapedSegment(sectionID))/items",
            baseURL: baseURL
        )
    }

    /// `dismissHomeCard` / `restoreHomeCard`:
    /// `/api/v2/home/dismissals/{surface}/{item_id}`.
    static func dismissals(surface: String, itemID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(
            path: "/api/v2/home/dismissals/\(escapedSegment(surface))/\(escapedSegment(itemID))",
            baseURL: baseURL
        )
    }

    /// An identifier made safe as one path segment: everything outside the
    /// RFC 3986 segment set is percent-encoded, so a slash cannot reach another
    /// route.
    static func escapedSegment(_ identifier: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~!$&'()*+,;=:@")
        return identifier.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}
