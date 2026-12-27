//
//  VideoResolutionName.swift
//  Astrid
//
//  Friendly names for the resolution classes the server sends.
//

import Foundation

/// The friendly class name for a resolution label such as `1080p`, used
/// wherever a title's video quality is shown.
nonisolated enum VideoResolutionName {
    /// Orders resolution classes, for a quality cap. Nil for `auto`, `original`
    /// and anything else that names no class.
    static func rank(of resolution: String) -> Int? {
        switch resolution.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "480p": 0
        case "720p": 1
        case "1080p": 2
        case "1440p": 3
        case "4k", "2160p": 4
        case "4320p", "8k": 5
        default: nil
        }
    }

    /// Maps the server's resolution vocabulary (`480p`, `720p`, `1080p`,
    /// `2160p`, `4K`, ...) to the familiar SD/HD classes. A value the app does
    /// not recognise is returned trimmed and unchanged, so a newer server's
    /// label still reaches the screen.
    static func displayName(for resolution: String) -> String {
        let trimmed = resolution.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        switch trimmed.lowercased() {
        case "240p", "360p", "420p", "480p", "576p":
            return L10n.string("SD")
        case "720p":
            return L10n.string("HD")
        case "1080i", "1080p":
            return L10n.string("FHD")
        case "1440p":
            return L10n.string("QHD")
        case "4k", "2160p", "uhd":
            return L10n.string("UHD")
        case "4320p", "8k":
            return L10n.string("8K")
        default:
            return trimmed
        }
    }
}
