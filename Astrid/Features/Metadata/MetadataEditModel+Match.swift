//
//  MetadataEditModel+Match.swift
//  Astrid
//
//  The match form's inputs: the title, year and provider IDs the user types
//  (seeded from the scanner's hints), used by `searchMatches()`.
//

import Foundation

extension MetadataEditModel {
    func setMatchQuery(_ value: String) { matchQuery = value }
    func setMatchYear(_ value: String) { matchYear = value }
    func setMatchImdbID(_ value: String) { matchImdbID = value }
    func setMatchTmdbID(_ value: String) { matchTmdbID = value }
    func setMatchTvdbID(_ value: String) { matchTvdbID = value }

    /// Sets or clears one generic provider ID (`isbn`, …).
    func setMatchProviderID(provider: String, value: String) {
        let key = provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty { return }
        if trimmed.isEmpty {
            matchProviderIDs.removeValue(forKey: key)
        } else {
            matchProviderIDs[key] = trimmed
        }
    }

    /// Clears the provider-ID fields (used when the user switches item types
    /// or a fresh form is opened).
    func clearMatchProviderIDs() {
        matchImdbID = ""
        matchTmdbID = ""
        matchTvdbID = ""
        matchProviderIDs = [:]
    }
}
