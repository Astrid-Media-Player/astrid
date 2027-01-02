//
//  EpisodeGroupNaming.swift
//  Astrid
//

import Foundation

/// Resolves display names without changing the grouping used by the catalog or player.
nonisolated enum EpisodeGroupNaming {
    static func label(title: String? = nil, number: Int?, isSpecials: Bool = false) -> String? {
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)),
           title.unicodeScalars.contains(where: {
               CharacterSet.alphanumerics.contains($0) || CharacterSet.symbols.contains($0)
           }) {
            return title
        }
        if isSpecials || number == 0 { return L10n.string("Specials") }
        guard let number, number > 0 else { return nil }
        return L10n.string(
            "Season {number}",
            arguments: ["number": formattedNumber(number)])
    }

    static func episodeLabel(group: String? = nil, number: Int?, end: Int? = nil) -> String? {
        guard let number else { return group }
        let episode: String
        if let end, end > number {
            episode = L10n.string(
                "Episodes {first}–{last}",
                arguments: ["first": formattedNumber(number), "last": formattedNumber(end)])
        } else {
            episode = L10n.string("Episode {number}", arguments: ["number": formattedNumber(number)])
        }
        guard let group else { return episode }
        return L10n.string("{group} {episode}", arguments: ["group": group, "episode": episode])
    }

    private static func formattedNumber(_ number: Int) -> String {
        number.formatted(.number.grouping(.never).locale(L10nFormat.locale))
    }
}
