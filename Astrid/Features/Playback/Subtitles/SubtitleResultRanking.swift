//
//  SubtitleResultRanking.swift
//  Astrid
//

import Foundation

/// Ranks Silo's provider search results for the playing media and marks
/// duplicates.
///
/// Silo returns the aggregated list sorted by its own relevance `score`. The
/// dialog keeps that order as the baseline and refines it with what it knows
/// about the playing file: an exact release match (the result's release name
/// carries the same technical tokens as the playing filename) floats above
/// approximate ones, and exact language / hearing-impaired / edition markers
/// break ties. The refinement is presentation only: no result is dropped,
/// and the server's `score` is shown beside the row.
///
/// Duplicates are the same subtitle offered more than once: the same
/// provider+id is the server's unique key (never repeated), so a duplicate is
/// two results with the same language, format and hearing-impaired flag
/// whose release names normalise to the same text (same release re-posted
/// under another id or provider).
nonisolated enum SubtitleResultRanking {
    /// A result with its server index and whether its release matches the file.
    private struct ScoredResult {
        let index: Int
        let result: SubtitleSearchResult
        let exact: Bool
    }

    struct Ranked: Equatable, Sendable {
        let result: SubtitleSearchResult
        /// Non-nil when this result repeats an earlier (better-ranked) one.
        let duplicateOfKey: String?
        /// Whether the release matches the playing file's release.
        let isExactReleaseMatch: Bool
    }

    /// The ranked list. Stable for equal ranks (server order preserved).
    static func rank(_ results: [SubtitleSearchResult], for identity: SubtitleMediaIdentity) -> [Ranked] {
        let scored = results.enumerated().map { index, result in
            ScoredResult(
                index: index, result: result, exact: isExactReleaseMatch(result: result, identity: identity)
            )
        }
        let sorted = scored.sorted { lhs, rhs in
            if lhs.exact != rhs.exact { return lhs.exact }
            return lhs.index < rhs.index
        }
        // Duplicate detection in the ranked order: the first (best-ranked)
        // occurrence is the kept one, later ones are marked.
        var seen: [String: String] = [:]
        var ranked: [Ranked] = []
        for entry in sorted {
            let fingerprint = duplicateFingerprint(of: entry.result)
            let duplicateOf = fingerprint.isEmpty ? nil : seen[fingerprint]
            if duplicateOf == nil, !fingerprint.isEmpty { seen[fingerprint] = entry.result.uniqueKey }
            ranked.append(Ranked(
                result: entry.result,
                duplicateOfKey: duplicateOf,
                isExactReleaseMatch: entry.exact))
        }
        return ranked
    }

    /// A result whose release name carries every technical token of the
    /// playing file and no token the file does not have (a subset match is
    /// approximate). Needs at least one release token on the playing file and
    /// on the result to call a match; a file whose name was not visible (no
    /// hints) never produces an "exact" claim.
    static func isExactReleaseMatch(
        result: SubtitleSearchResult, identity: SubtitleMediaIdentity
    ) -> Bool {
        guard identity.hasReleaseHints else { return false }
        let name = result.releaseName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        let resultTokens = releaseTokens(in: name)
        guard !resultTokens.isEmpty else { return false }
        // The result must carry the file's tokens (resolution/source/codec
        // among them), and any edition the file names must agree.
        guard identity.releaseTokens.isSubset(of: resultTokens) else { return false }
        if let edition = identity.edition {
            let resultEdition = SubtitleTitleParser.releaseHints(for: name).edition
            if resultEdition != edition { return false }
        }
        return true
    }

    private static func releaseTokens(in name: String) -> Set<String> {
        let normalized = name
            .replacingOccurrences(of: " ", with: ".")
            .replacingOccurrences(of: "_", with: ".")
            .replacingOccurrences(of: "-", with: ".")
            .lowercased()
        var tokens: Set<String> = []
        for part in normalized.split(separator: ".") {
            let bare = part.trimmingCharacters(in: CharacterSet(charactersIn: "[]()"))
            if SubtitleTitleParser.technicalVocabulary.contains(bare) { tokens.insert(bare) }
        }
        return tokens
    }

    /// Two results with the same normalised release name, language, format
    /// and hearing-impaired flag are the same subtitle. Results without a
    /// release name cannot be compared and never count as duplicates.
    static func duplicateFingerprint(of result: SubtitleSearchResult) -> String {
        let release = normalizedReleaseName(result.releaseName)
        guard !release.isEmpty else { return "" }
        return [result.language.lowercased(), result.format.lowercased(),
                result.hearingImpaired ? "hi" : "std", release].joined(separator: "\u{1F}")
    }

    static func normalizedReleaseName(_ name: String) -> String {
        let lower = name.lowercased()
        let allowed = CharacterSet.alphanumerics
        return String(String.UnicodeScalarView(lower.unicodeScalars.filter { allowed.contains($0) }))
    }
}
