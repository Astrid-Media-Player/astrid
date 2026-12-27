//
//  AstridTypography.swift
//  Astrid
//

import SwiftUI

/// Astrid's native type: Nunito at the roles the frontend uses.
///
/// The sizes follow `--text-*` in `Frontend/src/styles/tokens.css`, with
/// `caption2` and the titles a little smaller to suit the player's tight rows.
/// Views name a role and never pass a size.
enum AstridFont {
    enum Role: CGFloat {
        /// Tags and counts.
        case badge = 11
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
        .custom(primaryFaceName(for: weight), size: role.rawValue)
    }

    /// Nunito fitted to a glyph rather than to the type scale, such as the
    /// seconds inside the skip arrows.
    static func fitted(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .custom(primaryFaceName(for: weight), size: size)
    }

    /// The PostScript name of the Nunito instance for a weight, clamped to the
    /// weights Astrid ships (400/500/600).
    static func primaryFaceName(for weight: Font.Weight) -> String {
        switch weight {
        case .medium:
            "Nunito-Medium"
        case .semibold, .bold, .heavy, .black:
            "Nunito-SemiBold"
        default:
            "Nunito-Regular"
        }
    }
}
