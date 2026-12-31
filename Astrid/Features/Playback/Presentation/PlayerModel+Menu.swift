//
//  PlayerModel+Menu.swift
//  Astrid
//

import Foundation
import Observation

@MainActor
extension PlayerModel {
    // MARK: - Menu content

    /// The subtitle menu: track choices plus an explicit Off.
    ///
    /// The plan's inventory is authoritative; an entry with no fetchable form
    /// and no rendition is marked by its own delivery (§8).
    var subtitleChoices: [PlayerModel.SubtitleChoice] {
        let inventory = plan?.subtitle.inventory ?? []
        return inventory.map { track in
            SubtitleChoice(
                track: track,
                title: Self.subtitleTitle(for: track),
                detail: Self.detail(for: track),
                isSelected: track.trackID == selectedSubtitle?.trackID)
        }
    }

    private static func subtitleTitle(for track: SubtitleTrack) -> String {
        let language = track.language.map(SubtitleLanguageName.displayName) ?? ""
        let label = track.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if label.isEmpty {
            return language.isEmpty ? L10n.string(
                "Track {number}", arguments: ["number": String(track.combinedIndex)]) : language
        }
        guard !language.isEmpty, !label.localizedCaseInsensitiveContains(language) else { return label }
        return "\(language) · \(label)"
    }

    static func detail(for track: SubtitleTrack) -> String? {
        var parts: [String] = []
        let label = track.label ?? ""
        let words = label.lowercased().split { !$0.isLetter && !$0.isNumber }
        if track.isForced, !words.contains("forced") { parts.append(L10n.string("Forced")) }
        if track.isHearingImpaired, !words.contains("sdh") { parts.append(L10n.string("SDH")) }
        if track.isUnplayable {
            parts.append(L10n.string("Unavailable"))
        } else if !track.isNativelySelectable, track.delivery == .burnInOnly {
            parts.append(L10n.string("Your server converts the video to show these"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The quality menu, rendered verbatim from the plan (§10).
    ///
    /// Auto is the absence of a pinned rung, so it is offered separately and
    /// marked when the plan chose it.
    var qualityChoices: [QualityRung] {
        plan?.availableQualities ?? []
    }

    /// Which rung to mark. Auto unless the plan says otherwise (§10).
    var activeQuality: String? {
        plan?.activeQuality
    }

    // MARK: - Selected preset versus delivered output

    /// The quality preference normalised to its wire alias: `original` is the
    /// legacy alias of `auto`.
    static func normalizedQualityPreference(_ value: String) -> String {
        PlaybackQualityPreference.normalized(value)
    }

    var normalizedQualityPreference: String {
        Self.normalizedQualityPreference(qualityPreference)
    }

    var isAutoQualitySelected: Bool {
        normalizedQualityPreference == "auto"
    }

    /// The menu row to light. Auto wins whenever the session's preference is
    /// `auto`, whatever `active_quality` names; a pinned preference lights the
    /// plan's `active_quality` entry when the menu contains it (§10).
    var selectedQualityOptionID: String? {
        guard let qualities = plan?.availableQualities, !qualities.isEmpty else { return nil }
        if isAutoQualitySelected { return "auto" }
        guard let active = plan?.activeQuality,
              qualities.contains(where: { $0.label == active }) else { return nil }
        return active
    }

    /// The viewer's selected preset, shown independently of what the server
    /// actually encoded.
    var selectedQualityTitle: String {
        if isAutoQualitySelected { return L10n.string("Auto") }
        let preference = normalizedQualityPreference
        if let rung = plan?.availableQualities.first(where: { $0.label == preference }) {
            return rung.displayName ?? rung.label
        }
        return qualityPreference
    }

    /// The dimensions and bitrate of the bytes the server actually delivers
    /// (`effective_recipe`, falling back to the source when a plan omits
    /// recipe fields), separate from the selected preset's nominal values.
    var deliveredQualitySummary: String? {
        guard let plan else { return nil }
        let recipe = plan.effectiveRecipe
        let source = plan.source
        let width = recipe?.width ?? source?.width
        let height = recipe?.height ?? source?.height
        let bitrate = recipe?.bitrateKbps ?? source?.bitrateKbps
        var parts: [String] = []
        if let width, let height, width > 0, height > 0 {
            parts.append("\(width)×\(height)")
        }
        if let label = Self.qualityBitrateLabel(bitrate) {
            parts.append(label)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// A quality bitrate in the menu's notation: Mbps for 1,000 kbps and up,
    /// kbps below that, in the active interface locale.
    static func qualityBitrateLabel(_ kbps: Int?) -> String? {
        guard let kbps, kbps > 0 else { return nil }
        if kbps >= 1_000 {
            let mbps = Double(kbps) / 1_000
            let fractionDigits = mbps == mbps.rounded() ? 0 : 1
            let value = mbps.formatted(
                .number.locale(L10nFormat.locale).precision(.fractionLength(fractionDigits)))
            return L10n.string("{rate} Mbps", arguments: ["rate": value])
        }
        return L10n.string("{rate} kbps", arguments: ["rate": L10nFormat.count(kbps)])
    }

    /// The player menus, drawn as Astrid dialogs over the picture.
    ///
    /// `browseSubtitles` is a full dialog with its own model, and `episodes`
    /// is the panel above the controls. The rest are compact menus.
    enum PlayerMenu: String, Identifiable, Equatable {
        case subtitles
        case settings
        case channels
        case browseSubtitles
        case episodes
        var id: String { rawValue }

        var isCompactMenu: Bool {
            self != .browseSubtitles && self != .episodes
        }
    }

    /// Opens a player menu (drawn as an Astrid dialog over the picture).
    /// Whether there is anything to choose in the subtitles menu.
    var offersSubtitleMenu: Bool {
        if channel?.message != nil { return false }
        guard let channel = channel, channel.isLive else { return true }
        return !channel.captions.isEmpty
    }

    /// A live session has one picture, one sound and one speed.
    var offersSettingsMenu: Bool {
        channel?.isLive != true && channel?.message == nil
    }

    func openMenu(_ menu: PlayerMenu) {
        openMenu = menu
    }

    func closeMenu() {
        openMenu = nil
    }

    /// One row of the subtitle menu.
    struct SubtitleChoice: Identifiable, Equatable {
        let track: SubtitleTrack
        let title: String
        let detail: String?
        let isSelected: Bool

        var id: String { track.trackID }
    }
}
