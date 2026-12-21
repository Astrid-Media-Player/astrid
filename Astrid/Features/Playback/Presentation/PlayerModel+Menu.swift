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
                title: track.label ?? track.language?.uppercased() ?? L10n.string(
                    "Track {number}", arguments: ["number": String(track.combinedIndex)]),
                detail: Self.detail(for: track),
                isSelected: track.trackID == selectedSubtitle?.trackID)
        }
    }

    static func detail(for track: SubtitleTrack) -> String? {
        if track.isNativelySelectable { return track.isForced ? L10n.string("Forced") : nil }
        return switch track.delivery {
        case .burnInOnly: L10n.string("Burns in (transcodes)")
        case .sidecar: track.isForced ? L10n.string("Forced") : nil
        case .other: nil
        }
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

    /// The player menus, drawn as Astrid dialogs over the picture.
    ///
    /// `browseSubtitles` is a full dialog with its own model; the two menu
    /// values are the compact menus the controls open. `openMenu` only ever
    /// holds a compact menu, so the controls' menu handling is unchanged.
    enum PlayerMenu: String, Identifiable, Equatable {
        case subtitles
        case settings
        case browseSubtitles
        var id: String { rawValue }

        var isCompactMenu: Bool {
            self == .subtitles || self == .settings
        }
    }

    /// Opens a player menu (drawn as an Astrid dialog over the picture).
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
