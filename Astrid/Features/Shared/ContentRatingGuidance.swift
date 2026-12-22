//
//  ContentRatingGuidance.swift
//  Astrid
//
//  Native interpretation of the content-rating strings Silo stores on titles.
//  Classification systems are not interchangeable: each label is resolved only
//  inside the system that actually uses it, an ambiguous label lists the systems
//  that could have issued it, and the original string is always preserved.
//

import Foundation

nonisolated enum ContentRatingStatus: String, Codable, Equatable, Sendable {
    /// Exactly one supported classification system uses this label.
    case recognised
    /// More than one supported classification system uses this label, so its
    /// country and rules cannot be determined from the label alone.
    case ambiguous
    /// No supported classification system uses this label.
    case unrecognised
}

nonisolated enum ContentRatingSystem: String, Codable, Equatable, Hashable, Sendable {
    case bbfc
    case mpa
    case fsk
    case acb
    /// The US TV Parental Guidelines, which are separate from MPA film ratings.
    case usTv
}

nonisolated enum ContentRatingMedium: String, Codable, Equatable, Sendable {
    case film
    case television
}

/// How the age guidance is enforced. Kept separate from the explanatory copy so
/// an age recommendation is never mistaken for a legal restriction.
nonisolated enum ContentRatingEnforcement: String, Codable, Equatable, Sendable {
    /// Advisory guidance only; not legally enforced.
    case advisory
    /// A voluntary rating system's cinema admission policy; not a legal
    /// restriction.
    case voluntaryCinema
    /// Legally enforced classification / age restriction.
    case legal
}

/// One classification body's interpretation of a rating label.
nonisolated struct ContentRatingDetail: Codable, Equatable, Sendable {
    let system: ContentRatingSystem
    let authority: String
    let country: String
    let medium: ContentRatingMedium
    /// The canonical label in that system, for example `PG-13`.
    let classification: String
    /// Plain-English explanation of the rating.
    let summary: String
    /// The recommended minimum age or parental guidance wording, when the
    /// system states one separately from `summary`.
    let guidance: String?
    /// The minimum age the system states, when it states one. This is a
    /// recommendation or admission threshold according to `enforcement`; it is
    /// never presented as a conversion from another country's rating.
    let minimumAge: Int?
    /// Applicable viewing or admission restrictions, when any.
    let restriction: String?
    let enforcement: ContentRatingEnforcement
}

/// The complete native interpretation for one stored content-rating string.
nonisolated struct ContentRatingGuidance: Codable, Equatable, Sendable {
    /// The rating exactly as supplied by Silo, preserved for display.
    let original: String
    let status: ContentRatingStatus
    /// Present only when `status` is `recognised`.
    let rating: ContentRatingDetail?
    /// Present only when `status` is `ambiguous`: the supported systems that
    /// actually use this label, each with its own independent guidance.
    let possibilities: [ContentRatingDetail]
}

/// A catalog entry before the issuing body's fixed authority/country/medium are
/// attached. Keeping the body details in one place stops one rating's country
/// from being attached to another system's label.
nonisolated struct ContentRatingCatalogEntry: Equatable, Sendable {
    let system: ContentRatingSystem
    let classification: String
    /// Further accepted spellings of the same system's label, already resolved
    /// inside that system (for example `12` for `FSK 12`).
    let aliases: [String]
    let summary: String
    let guidance: String?
    let minimumAge: Int?
    let restriction: String?
    let enforcement: ContentRatingEnforcement

    init(
        system: ContentRatingSystem,
        classification: String,
        aliases: [String] = [],
        summary: String,
        guidance: String? = nil,
        minimumAge: Int? = nil,
        restriction: String? = nil,
        enforcement: ContentRatingEnforcement
    ) {
        self.system = system
        self.classification = classification
        self.aliases = aliases
        self.summary = summary
        self.guidance = guidance
        self.minimumAge = minimumAge
        self.restriction = restriction
        self.enforcement = enforcement
    }
}

/// Normalisation used only to compare rating labels. It never changes the text
/// kept as `ContentRatingGuidance.original`.
nonisolated enum ContentRatingKey {
    static func normalized(_ value: String) -> String {
        value.uppercased().filter { $0.isLetter || $0.isNumber || $0 == "+" }
    }
}

/// Central interpreter for stored content ratings. The classification tables
/// live in `ContentRatingCatalog.swift`; this type only resolves labels and
/// assembles the wire-ready guidance.
nonisolated enum ContentRatingInterpreter {
    /// Returns `nil` only when there is no rating to interpret.
    static func guidance(for raw: String) -> ContentRatingGuidance? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let qualified = qualified(trimmed) {
            let details = resolve(qualified.text, systems: qualified.systems)
            if details.isEmpty, qualified.systems.contains(.usTv),
                let tvDetail = tvDescriptorDetail(
                    for: ContentRatingKey.normalized(qualified.text)) {
                return ContentRatingGuidance(
                    original: raw, status: .recognised, rating: tvDetail, possibilities: [])
            }
            return assembled(original: raw, details: details)
        }

        let key = ContentRatingKey.normalized(trimmed)
        if let entries = lookup[key], !entries.isEmpty {
            return assembled(original: raw, details: entries.map(detail(from:)))
        }
        if let tvDetail = tvDescriptorDetail(for: key) {
            return ContentRatingGuidance(
                original: raw, status: .recognised, rating: tvDetail, possibilities: [])
        }
        return ContentRatingGuidance(
            original: raw, status: .unrecognised, rating: nil, possibilities: [])
    }

    private static func assembled(
        original: String, details: [ContentRatingDetail]
    ) -> ContentRatingGuidance {
        switch details.count {
        case 1:
            return ContentRatingGuidance(
                original: original, status: .recognised, rating: details[0], possibilities: [])
        case 2...:
            return ContentRatingGuidance(
                original: original, status: .ambiguous, rating: nil, possibilities: details)
        default:
            return ContentRatingGuidance(
                original: original, status: .unrecognised, rating: nil, possibilities: [])
        }
    }

    private static func detail(from entry: ContentRatingCatalogEntry) -> ContentRatingDetail {
        let info = ContentRatingCatalog.systemInfo(for: entry.system)
        return ContentRatingDetail(
            system: entry.system,
            authority: info.authority,
            country: L10n.string(info.country),
            medium: info.medium,
            classification: entry.classification,
            summary: L10n.string(entry.summary),
            guidance: entry.guidance.map { L10n.string($0) },
            minimumAge: entry.minimumAge,
            restriction: entry.restriction.map { L10n.string($0) },
            enforcement: entry.enforcement
        )
    }

    private static func resolve(
        _ text: String, systems: [ContentRatingSystem]
    ) -> [ContentRatingDetail] {
        let key = ContentRatingKey.normalized(text)
        guard !key.isEmpty else { return [] }
        var entries: [ContentRatingCatalogEntry] = []
        var seen: Set<String> = []
        for system in systems {
            for entry in systemLookup[system]?[key] ?? [] {
                let identity = "\(entry.system.rawValue)-\(entry.classification)"
                if seen.insert(identity).inserted { entries.append(entry) }
            }
        }
        return entries.map(detail(from:))
    }

    // MARK: - Explicit system/country qualifiers

    /// Parses `US:PG-13`, `GB:15`, `DE:12`, `AU:MA 15+`, `FSK 12` and similar
    /// explicitly qualified labels. A qualifier narrows the lookup to the
    /// stated system instead of guessing from a bare label.
    private static func qualified(
        _ text: String
    ) -> (text: String, systems: [ContentRatingSystem])? {
        if let separator = text.firstIndex(where: { $0 == ":" || $0 == "|" }) {
            let prefix = ContentRatingKey.normalized(String(text[..<separator]))
            if let systems = prefixAliases[prefix] {
                let remainder = String(text[text.index(after: separator)...])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return (remainder, systems)
            }
        }
        let parts = text.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
        guard parts.count == 2 else { return nil }
        let prefix = ContentRatingKey.normalized(String(parts[0]))
        guard let systems = prefixAliases[prefix] else { return nil }
        return (String(parts[1]), systems)
    }

    private static let prefixAliases: [String: [ContentRatingSystem]] = [
        "US": [.mpa, .usTv],
        "USA": [.mpa, .usTv],
        "USTV": [.usTv],
        "MPA": [.mpa],
        "MPAA": [.mpa],
        "CARA": [.mpa],
        "UK": [.bbfc],
        "GB": [.bbfc],
        "BBFC": [.bbfc],
        "DE": [.fsk],
        "GER": [.fsk],
        "GERMANY": [.fsk],
        "FSK": [.fsk],
        "AU": [.acb],
        "AUS": [.acb],
        "ACB": [.acb]
    ]

    // MARK: - US TV content descriptors

    /// Handles labels such as `TV-14-V` or `TV-PG-DLSV` while keeping the base
    /// rating's own interpretation. `TV-Y7-FV` is a catalog entry in its own
    /// right, because the official label includes fantasy violence.
    private static func tvDescriptorDetail(for key: String) -> ContentRatingDetail? {
        guard key.hasPrefix("TV") else { return nil }
        let bases = ["TVY7FV", "TVY7", "TVY", "TVG", "TVPG", "TV14", "TVMA"]
        for base in bases where key.hasPrefix(base) {
            let suffix = String(key.dropFirst(base.count))
            guard let entry = systemLookup[.usTv]?[base]?.first else { return nil }
            let detail = detail(from: entry)
            if suffix.isEmpty { return detail }
            guard base != "TVY7FV",
                let allowed = tvDescriptorRules[base],
                let tokens = tvDescriptorTokens(suffix),
                tokens.allSatisfy(allowed.contains),
                Set(tokens).count == tokens.count
            else { return nil }
            let descriptors = tokens.map(tvDescriptorLabel)
            let label = L10n.string(
                "Content descriptors: {descriptors}.",
                arguments: ["descriptors": descriptors.joined(separator: ", ")])
            return ContentRatingDetail(
                system: detail.system,
                authority: detail.authority,
                country: detail.country,
                medium: detail.medium,
                classification: detail.classification,
                summary: "\(detail.summary) \(label)",
                guidance: detail.guidance,
                minimumAge: detail.minimumAge,
                restriction: detail.restriction,
                enforcement: detail.enforcement
            )
        }
        return nil
    }

    /// Content descriptors allowed by the TV Parental Guidelines for each
    /// age rating: children's ratings take none (TV-Y7-FV is its own label),
    /// TV-PG and TV-14 take D/L/S/V, and TV-MA takes L/S/V.
    private static let tvDescriptorRules: [String: Set<String>] = [
        "TVY": [],
        "TVY7": ["FV"],
        "TVG": [],
        "TVPG": ["D", "L", "S", "V"],
        "TV14": ["D", "L", "S", "V"],
        "TVMA": ["L", "S", "V"]
    ]

    private static func tvDescriptorTokens(_ suffix: String) -> [String]? {
        var tokens: [String] = []
        var index = suffix.startIndex
        while index < suffix.endIndex {
            if suffix[index...].hasPrefix("FV") {
                tokens.append("FV")
                index = suffix.index(index, offsetBy: 2)
                continue
            }
            switch suffix[index] {
            case "D": tokens.append("D")
            case "L": tokens.append("L")
            case "S": tokens.append("S")
            case "V": tokens.append("V")
            default: return nil
            }
            index = suffix.index(after: index)
        }
        return tokens.isEmpty ? nil : tokens
    }

    private static func tvDescriptorLabel(_ token: String) -> String {
        switch token {
        case "D": return L10n.string("D (suggestive dialogue)")
        case "L": return L10n.string("L (coarse language)")
        case "S": return L10n.string("S (sexual situations)")
        case "V": return L10n.string("V (violence)")
        case "FV": return L10n.string("FV (fantasy violence)")
        default: return token
        }
    }

    // MARK: - Lookups

    private static let lookup: [String: [ContentRatingCatalogEntry]] = {
        var result: [String: [ContentRatingCatalogEntry]] = [:]
        for entry in ContentRatingCatalog.entries {
            for rawKey in [entry.classification] + entry.aliases {
                let key = ContentRatingKey.normalized(rawKey)
                guard !key.isEmpty else { continue }
                var bucket = result[key, default: []]
                if !bucket.contains(where: {
                    $0.system == entry.system && $0.classification == entry.classification
                }) {
                    bucket.append(entry)
                }
                result[key] = bucket
            }
        }
        return result
    }()

    private static let systemLookup: [ContentRatingSystem: [String: [ContentRatingCatalogEntry]]] = {
        var result: [ContentRatingSystem: [String: [ContentRatingCatalogEntry]]] = [:]
        for entry in ContentRatingCatalog.entries {
            var keys: [String: [ContentRatingCatalogEntry]] = result[entry.system] ?? [:]
            for rawKey in [entry.classification] + entry.aliases {
                let key = ContentRatingKey.normalized(rawKey)
                guard !key.isEmpty else { continue }
                var bucket = keys[key, default: []]
                if !bucket.contains(where: { $0.classification == entry.classification }) {
                    bucket.append(entry)
                }
                keys[key] = bucket
            }
            result[entry.system] = keys
        }
        return result
    }()
}
