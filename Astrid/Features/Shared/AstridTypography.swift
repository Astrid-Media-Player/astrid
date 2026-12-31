//
//  AstridTypography.swift
//  Astrid
//

import SwiftUI

/// Astrid's native type: system text at the roles the frontend uses.
///
/// The sizes follow `--text-*` in `Frontend/src/styles/tokens.css`, with
/// `caption2` and the titles a little smaller to suit the player's tight rows.
/// Views name a role and never pass a size.
@MainActor
enum AstridFont {
    static let profile = ProfileTypography()

    enum Role: CGFloat {
        /// Tags and counts.
        case badge = 12
        /// Hints, metadata and small controls.
        case caption2 = 13
        /// Supporting lines.
        case caption = 14
        /// Buttons, menu rows and fields.
        case callout = 15
        case headline = 17
        /// Dialog titles.
        case title3 = 19.5
        case title2 = 22
        case title = 25
    }

    static func text(_ role: Role, weight: Font.Weight = .regular) -> Font {
        profile.font(role, weight: weight)
    }

    /// Text fitted to a glyph rather than to the type scale, such as the
    /// seconds inside the skip arrows.
    static func fitted(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}

/// The single window and its native player use the same active profile.
@MainActor
@Observable
final class ProfileTypography {
    var scale: CGFloat = 1
    var strong = false
    var highContrast = false

    func apply(_ values: [String: WebJSON]) {
        switch values["ui.text_scale"]?.stringValue {
        case "large": scale = 1.125
        case "x-large": scale = 1.25
        default: scale = 1
        }
        strong = values["ui.text_weight"] == .string("strong")
        highContrast = values["ui.high_contrast"] == .bool(true)
    }

    func font(_ role: AstridFont.Role, weight: Font.Weight) -> Font {
        let resolved: Font.Weight = switch weight {
        case .regular where strong: .medium
        case .medium where strong: .semibold
        case .semibold where strong: .bold
        default: weight
        }
        return .system(size: role.rawValue * scale, weight: resolved)
    }
}
