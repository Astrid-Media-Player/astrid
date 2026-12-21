//
//  LibraryAdminRequestURL.swift
//  Astrid
//
//  Library-management paths, built from the documented v2 patterns. The
//  identifiers are percent-encoded as single segments, so a value containing a
//  slash cannot reach a different route.
//

import Foundation

/// The paths behind the sidebar's library management actions.
nonisolated enum LibraryAdminRequestURL {
    /// `startLibraryScan`: `POST /api/v2/scan`.
    static func scan(baseURL: URL) -> URL {
        SiloRequestURL.make(entryPoint: .startLibraryScan, baseURL: baseURL)
    }

    /// `refreshLibraryMetadata`: `POST /api/v2/libraries/{id}/refresh-metadata`.
    static func refreshMetadata(libraryID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(
            path: "/api/v2/libraries/\(escaped(libraryID))/refresh-metadata", baseURL: baseURL
        )
    }

    /// `getLibraryJob`: `GET /api/v2/library-jobs/{job_id}`.
    static func libraryJob(jobID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/library-jobs/\(escaped(jobID))", baseURL: baseURL)
    }

    /// `cancelLibraryJob`: `POST /api/v2/library-jobs/{job_id}/cancel`.
    static func cancelLibraryJob(jobID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/library-jobs/\(escaped(jobID))/cancel", baseURL: baseURL)
    }

    /// An identifier made safe as one path segment (RFC 3986 `pchar`).
    static func escaped(_ identifier: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~!$&'()*+,;=:@")
        return identifier.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}
