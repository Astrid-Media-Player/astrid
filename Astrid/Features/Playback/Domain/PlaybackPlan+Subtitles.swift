//
//  PlaybackPlan+Subtitles.swift
//  Astrid
//

import Foundation

// MARK: - Subtitles (§8)

nonisolated struct SubtitleDecision: Equatable, Sendable {
    let mode: SubtitleMode
    /// Absent when `mode == .off`.
    let trackID: String?
    let artifact: SubtitleArtifact?
    let embedded: EmbeddedSubtitle?
    let hlsRendition: HLSRendition?
    /// The authoritative list. Select by echoing `trackID` or `combinedIndex`;
    /// never derive an ordinal by counting tracks.
    fileprivate(set) var inventory: [SubtitleTrack]

    var isOff: Bool { mode == .off }

    /// Lists a track Silo announced during playback. False when its ordinal is
    /// neither the next free one nor its own already: a stored subtitle was
    /// deleted, which moved the later ones, and only a new plan names them all.
    mutating func add(_ track: SubtitleTrack) -> Bool {
        guard let id = track.storedSubtitleID else { return false }
        if let listed = inventory.first(where: { $0.storedSubtitleID == id }) {
            return listed.combinedIndex == track.combinedIndex
        }
        guard track.combinedIndex == PlayerSession.nextDownloadedOrdinal(in: inventory) else { return false }
        inventory.append(track)
        return true
    }
}

nonisolated enum SubtitleMode: Equatable, Sendable {
    case off
    /// The client renders the selected embedded stream or sidecar.
    case render
    /// The server converts it to WebVTT first.
    case convert
    /// Rendered into the video, which forces a transcode.
    case burnIn
    case unrecognised(String)

    init(rawValue: String) {
        switch rawValue {
        case "off": self = .off
        case "render": self = .render
        case "convert": self = .convert
        case "burn_in": self = .burnIn
        default: self = .unrecognised(rawValue)
        }
    }
}

nonisolated struct SubtitleArtifact: Equatable, Sendable {
    /// The session-scoped artifact URL, carrying its own query parameters.
    /// Replayed as issued; never composed (protocol §4.2).
    let url: String?
    /// `vtt`, `srt`, `ass`, `sup`. Part of the representation contract: a
    /// suffix that does not match the served bytes is a `415`.
    let format: String?
    let mimeType: String?
    let timingOriginSeconds: Double
}

nonisolated struct EmbeddedSubtitle: Equatable, Sendable {
    /// The absolute probed FFmpeg stream index.
    let streamIndex: Int
    /// The canonical container track id, when the scanner recorded one.
    let containerTrackID: String?
}

nonisolated struct HLSRendition: Equatable, Sendable {
    let groupID: String
    let name: String
    let format: String?
    let mimeType: String?
    /// One-based place in the group, when the plan lists every track.
    let index: Int?
}

/// One entry of the combined subtitle ordinal space.
///
/// The space is dense and gap-free across external, embedded then downloaded
/// tracks. A track with no sidecar keeps its ordinal and is published as
/// `burnInOnly`, so counting delivered URLs would misaddress every later track.
nonisolated struct SubtitleTrack: Equatable, Sendable {
    let trackID: String
    let combinedIndex: Int
    let source: SubtitleSource
    let codec: String?
    let language: String?
    let label: String?
    let isForced: Bool
    let isDefault: Bool
    let isHearingImpaired: Bool
    let delivery: SubtitleDelivery
    /// Present only on `sidecar` tracks.
    let url: String?
    let fontBundleURL: String?
    let streamIndex: Int?
    let containerTrackID: String?
    /// Present when selecting this track gives the plan a native embedded
    /// subtitle.
    let isNativelySelectable: Bool
    let hlsRendition: HLSRendition?
    /// Present when no route can show this track at all.
    let isUnplayable: Bool
    /// Stored subtitle row ID (`stored_subtitle_id`), matching
    /// `subtitle_ready.subtitle_id` and the download response's `subtitle.id`.
    /// Present for downloaded, uploaded and generated tracks; absent on plans
    /// from older servers.
    let storedSubtitleID: String?

    init(
        trackID: String,
        combinedIndex: Int,
        source: SubtitleSource,
        codec: String?,
        language: String?,
        label: String?,
        isForced: Bool,
        isDefault: Bool,
        isHearingImpaired: Bool,
        delivery: SubtitleDelivery,
        url: String?,
        fontBundleURL: String?,
        streamIndex: Int?,
        containerTrackID: String?,
        isNativelySelectable: Bool,
        hlsRendition: HLSRendition?,
        isUnplayable: Bool,
        storedSubtitleID: String? = nil
    ) {
        self.trackID = trackID
        self.combinedIndex = combinedIndex
        self.source = source
        self.codec = codec
        self.language = language
        self.label = label
        self.isForced = isForced
        self.isDefault = isDefault
        self.isHearingImpaired = isHearingImpaired
        self.delivery = delivery
        self.url = url
        self.fontBundleURL = fontBundleURL
        self.streamIndex = streamIndex
        self.containerTrackID = containerTrackID
        self.isNativelySelectable = isNativelySelectable
        self.hlsRendition = hlsRendition
        self.isUnplayable = isUnplayable
        self.storedSubtitleID = storedSubtitleID
    }
}

/// A short confirmation the subtitle browser shows through the player's notice
/// slot after a subtitle is added and active.
nonisolated struct SubtitleBrowseToast: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case success
        case failure
    }

    let kind: Kind
    let message: String

    static func added(language: String) -> String {
        L10n.string(
            "{language} subtitles have been added.",
            arguments: ["language": SubtitleLanguageName.displayName(for: language)])
    }
}

extension SubtitleBrowseToast.Kind {
    var noticeKind: PlaybackNotice.Kind {
        self == .success ? .success : .failure
    }
}

/// A human-readable language name for a BCP 47 tag ("en" → "English",
/// "pt-BR" → "Portuguese (Brazil)"), used by the subtitle browser's result
/// rows and success toast. Tag variants without a region or script fold onto
/// the base language's name.
nonisolated enum SubtitleLanguageName {
    /// The human name for a BCP 47 tag. Regional English variants
    /// (`en-US`, `en-GB`, ...) fold onto "English": subtitles make no
    /// meaningful distinction between them, and the picker offers one
    /// English choice that covers them all. Other regional variants keep
    /// their region (`pt-BR` → "Portuguese (Brazil)") because Silo's own
    /// subtitle language option set distinguishes them.
    static func displayName(for tag: String) -> String {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let base = trimmed.split(whereSeparator: { $0 == "-" || $0 == "_" })
            .first.map(String.init)?.lowercased() ?? trimmed.lowercased()
        let locale = Locale(identifier: "en_US")
        if base == "en" {
            let name = locale.localizedString(forLanguageCode: "en")
            return name.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "English"
        }
        if let name = locale.localizedString(forIdentifier: trimmed) {
            return name.prefix(1).uppercased() + name.dropFirst()
        }
        if let name = locale.localizedString(forLanguageCode: base) {
            return name.prefix(1).uppercased() + name.dropFirst()
        }
        return trimmed.uppercased()
    }

    /// The language tag a provider or preference reports, folded to the
    /// choice the picker offers: any English variant is `en`; a supported
    /// regional tag (`pt-BR`, `zh-Hant`, ...) keeps its tag when the list
    /// offers it; otherwise the base language is used.
    static func foldedTag(_ tag: String, choices: [String]) -> String {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "en" }
        let primary = trimmed.split(whereSeparator: { $0 == "-" || $0 == "_" })
            .first.map(String.init)?.lowercased() ?? trimmed.lowercased()
        if primary == "en" { return "en" }
        let canonical = SubtitleBrowseLanguageTagFormatter.canonical(trimmed)
        if choices.contains(where: { $0.lowercased() == canonical.lowercased() }) { return canonical }
        let mapped = (primary == "nb" || primary == "nn") ? "no" : primary
        if choices.contains(where: { $0.lowercased() == mapped }) { return mapped }
        return "en"
    }
}

/// BCP 47 spelling of a user language preference (`en_us`, `pt_br` →
/// `en-US`, `pt-BR`).
nonisolated enum SubtitleBrowseLanguageTagFormatter {
    static func canonical(_ value: String) -> String {
        let parts = value.replacingOccurrences(of: "_", with: "-")
            .split(separator: "-")
            .map(String.init)
        guard let first = parts.first else { return value }
        var result = [first.lowercased()]
        for part in parts.dropFirst() {
            if part.count == 4 {
                result.append(part.prefix(1).uppercased() + part.dropFirst().lowercased())
            } else if part.count == 2 || part.allSatisfy({ $0.isNumber }) {
                result.append(part.uppercased())
            } else {
                result.append(part.lowercased())
            }
        }
        return result.joined(separator: "-")
    }
}

nonisolated enum SubtitleSource: String, Sendable {
    case external
    case embedded
    case downloaded
    /// A source this build does not know. A server may add one; playback keeps
    /// working and the client simply does not special-case it.
    case other

    init(wireValue: String) {
        self = SubtitleSource(rawValue: wireValue) ?? .other
    }
}

nonisolated enum SubtitleDelivery: String, Sendable {
    case sidecar
    case burnInOnly = "burn_in_only"
    case other

    init(wireValue: String) {
        self = SubtitleDelivery(rawValue: wireValue) ?? .other
    }
}

nonisolated enum SubtitleFidelityPolicy: Equatable, Sendable {
    /// The client must not have an ASS track simplified.
    case requireAuthoredFidelity
    case allowSimplifiedRendering
    case unrecognised(String)

    init(rawValue: String) {
        switch rawValue {
        case "require_authored_fidelity": self = .requireAuthoredFidelity
        case "allow_simplified_rendering": self = .allowSimplifiedRendering
        default: self = .unrecognised(rawValue)
        }
    }
}
