//
//  AstridTypography.swift
//  Astrid
//

import SwiftUI

/// Astrid's typography scale: one place that gives the interface its text sizes.
///
/// The system text styles stay the starting point — they keep the familiar
/// hierarchy and Dynamic Type — but each role is drawn a little larger than
/// stock so the app reads like a desktop media app rather than a compact
/// utility. The sizes are role-based, not scattered per view, so the hierarchy
/// stays consistent: titles lead, body copy is comfortable, supporting text is
/// clearly smaller but never so small it cannot be read.
///
/// Each font follows one of the system text styles for accessibility scaling,
/// anchored to a base size of its own. The result is a modest lift over stock
/// (roughly 10–15%) with reading roles — descriptions, cast, episode metadata —
/// given the most room.
enum AstridFont {
    private enum Role {
        case largeTitle
        case title
        case title2
        case title3
        case headline
        case body
        case callout
        case subheadline
        case caption
        case caption2
        /// Film and series descriptions.
        case description
        /// Actor names in the cast row.
        case castName
        /// Character names in the cast row.
        case castCharacter
        /// Episode metadata: runtime and air date.
        case metadata
        /// Sidebar navigation labels.
        case sidebar
        /// Sidebar section headings.
        case sidebarSection
        /// The film or series name at the top of a page.
        case heroTitle
        /// Screen titles on the connection and sign-in screens.
        case screenTitle

        /// Base size before Dynamic Type scaling.
        var baseSize: CGFloat {
            switch self {
            case .largeTitle: 30
            case .title: 25
            case .title2: 21
            case .title3: 19
            case .headline: 17
            case .body: 16
            case .callout: 15
            case .subheadline: 14
            case .caption: 13
            case .caption2: 12
            case .description: 17
            case .castName: 15.5
            case .castCharacter: 14
            case .metadata: 13.5
            case .sidebar: 14.5
            case .sidebarSection: 12
            case .heroTitle: 40
            case .screenTitle: 34
            }
        }

    }

    private static func font(
        _ role: Role,
        weight: Font.Weight = .regular,
        design: Font.Design = .default
    ) -> Font {
        .system(size: role.baseSize, weight: weight, design: design)
    }

    // MARK: - Titles

    static var largeTitle: Font { font(.largeTitle, weight: .semibold) }
    static var screenTitle: Font { font(.screenTitle, weight: .semibold) }
    static var heroTitle: Font { font(.heroTitle, weight: .bold) }
    static var title: Font { font(.title, weight: .semibold) }
    static var title3: Font { font(.title3) }

    // MARK: - Section headings

    /// Section and row headings: "Continue Watching", "Cast", "Seasons".
    static var sectionHeading: Font { font(.title2, weight: .semibold) }
    /// Smaller headings inside a page.
    static var subheading: Font { font(.title3, weight: .semibold) }

    // MARK: - Content

    /// Film and series descriptions under a title.
    static var description: Font { font(.description) }
    static var body: Font { font(.body) }
    /// A prominent label or numeric readout (the player's clock, a key stat).
    static var headline: Font { font(.headline) }
    /// A secondary line just under a heading (the player's "Finishes at").
    static var subheadline: Font { font(.subheadline) }
    /// Callout text: notices and status lines.
    static var callout: Font { font(.callout) }
    /// Card headlines.
    static var cardTitle: Font { font(.body, weight: .medium) }
    /// Card subtitles: an episode's number and name, a title's year.
    static var cardSubtitle: Font { font(.callout) }
    /// Episode titles in the season listing.
    static var episodeTitle: Font { font(.headline, weight: .semibold) }
    /// Episode overview text.
    static var episodeOverview: Font { font(.callout) }
    /// Episode numbering and other metadata.
    static var metadata: Font { font(.metadata) }
    /// Runtime and air date under an episode.
    static var metadataProminent: Font { font(.metadata, weight: .medium) }

    // MARK: - Cast

    static var castName: Font { font(.castName, weight: .medium) }
    static var castCharacter: Font { font(.castCharacter) }
    static var castPlaceholder: Font { font(.title2, weight: .semibold) }

    // MARK: - Controls

    static var button: Font { font(.callout, weight: .medium) }
    static var primaryButton: Font { font(.headline) }
    static var heroButton: Font { font(.callout, weight: .semibold) }
    static var seeAll: Font { font(.callout, weight: .medium) }
    static var link: Font { font(.callout, weight: .medium) }

    // MARK: - Supporting text

    /// Secondary and muted lines that must stay legible.
    static var secondary: Font { font(.callout) }
    static var caption: Font { font(.caption) }
    static var captionStrong: Font { font(.caption, weight: .semibold) }
    static var badge: Font { font(.caption2, weight: .bold).monospacedDigit() }
    static var monoCaption: Font { font(.caption, design: .monospaced) }

    // MARK: - Sidebar

    static var sidebar: Font { font(.sidebar) }
    static var sidebarSelected: Font { font(.sidebar, weight: .medium) }
    static var sidebarSection: Font { font(.sidebarSection, weight: .semibold) }

    // MARK: - Symbols

    static func symbol(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    // MARK: - Nunito

    /// Nunito — the application's primary typeface — at an explicit size and
    /// weight. The face is bundled and registered at launch (`NunitoFont.register()`);
    /// only the three static instances Astrid ships exist, so heavier weights
    /// clamp to SemiBold (600), matching the frontend's 400/500/600 ceiling.
    static func primary(size: CGFloat, weight: Font.Weight = .regular) -> Font {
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
