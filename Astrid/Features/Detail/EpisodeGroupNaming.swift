//
//  EpisodeGroupNaming.swift
//  Astrid
//

import Foundation

/// Resolves display names without changing the grouping used by the catalog or player.
nonisolated enum EpisodeGroupNaming {
    static func label(title: String? = nil, number: Int?, isSpecials: Bool = false) -> String? {
        if let title = usableTitle(title) { return title }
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

    /// A short code for a narrow card, such as "S4 E2". The season part is left
    /// out when it would contradict the name the full label shows: a second
    /// group called "Series 1", or one called "The Final Season".
    static func compactLabel(
        title: String? = nil, number: Int?, isSpecials: Bool = false, episode: Int?
    ) -> String? {
        var parts: [String] = []
        if let number, showsNumber(number, title: title, isSpecials: isSpecials) {
            parts.append("S\(formattedNumber(number))")
        }
        if let episode { parts.append("E\(formattedNumber(episode))") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private static func showsNumber(_ number: Int, title: String?, isSpecials: Bool) -> Bool {
        // Group zero is always the specials, whatever they are called.
        if number == 0 { return true }
        guard number > 0 else { return false }
        guard let title = usableTitle(title) else { return !isSpecials }
        return firstNumber(in: title) == number
    }

    /// The first run of decimal digits, in any script. Nil when it is too long to be a number.
    private static func firstNumber(in title: String) -> Int? {
        let digits = title
            .drop { $0.decimalDigit == nil }
            .prefix { $0.decimalDigit != nil }
            .compactMap(\.decimalDigit)
        return Int(digits.map(String.init).joined())
    }

    private static func usableTitle(_ title: String?) -> String? {
        guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)),
              title.unicodeScalars.contains(where: {
                  CharacterSet.alphanumerics.contains($0) || CharacterSet.symbols.contains($0)
              })
        else { return nil }
        return title
    }

    private static func formattedNumber(_ number: Int) -> String {
        number.formatted(.number.grouping(.never).locale(L10nFormat.locale))
    }
}

private extension Character {
    nonisolated var decimalDigit: Int? {
        unicodeScalars.first?.properties.generalCategory == .decimalNumber ? wholeNumberValue : nil
    }
}
