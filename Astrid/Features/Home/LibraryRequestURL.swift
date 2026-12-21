//
//  LibraryRequestURL.swift
//  Astrid
//

import Foundation

/// A library page's paths, built from the documented patterns.
///
/// `SiloAPIEntryPoint` carries `librarySections` with a `{id}` placeholder
/// because the operation is documented; the identifier is filled here and is
/// percent-encoded as one segment, so a value containing a slash cannot reach a
/// different route.
nonisolated enum LibraryRequestURL {
    /// `listLibrarySections`: `/api/v2/library/{id}/sections`.
    static func sections(libraryID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(
            path: "/api/v2/library/\(escapedSegment(libraryID))/sections",
            baseURL: baseURL
        )
    }

    /// `getLibraryCollections`: `/api/v2/library/{id}/collections`.
    static func collections(libraryID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(
            path: "/api/v2/library/\(escapedSegment(libraryID))/collections",
            baseURL: baseURL
        )
    }

    /// `getLibrarySectionItems`: `/api/v2/library/{id}/sections/{section_id}/items`.
    static func sectionItems(libraryID: String, sectionID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(
            path: "/api/v2/library/\(escapedSegment(libraryID))/sections/\(escapedSegment(sectionID))/items",
            baseURL: baseURL
        )
    }

    /// An identifier made safe as one path segment: everything outside the
    /// RFC 3986 segment set is percent-encoded.
    static func escapedSegment(_ identifier: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~!$&'()*+,;=:@")
        return identifier.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}
