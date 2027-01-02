//
//  AstridTokens.swift
//  Astrid
//

import SwiftUI

/// Astrid's native design tokens, mirrored from `Frontend/src/styles/tokens.css`.
///
/// The player chrome is native SwiftUI but must look like Astrid, not macOS.
/// These are the same colours and radii the hosted frontend draws with, so a
/// surface, accent or wash drawn natively is indistinguishable from one drawn
/// by the React layer. The application is always rendered in its dark
/// appearance, so there is no light variant. Text, lines and tracks brighten
/// with macOS Increase Contrast, to the same values as `data-contrast="high"`.
enum AstridTokens {
    // MARK: - Surfaces

    /// `--bg`: the window canvas, also painted before the frontend loads.
    private nonisolated static let backgroundRGB: UInt32 = 0x0D111C
    static let background = rgb(backgroundRGB)
    nonisolated static var backgroundCSS: String {
        String(format: "#%06x", backgroundRGB)
    }
    /// `--surface-overlay`: the floating-menu / popover ground.
    static let surfaceOverlay = rgb(0x121725)
    /// `--surface-dialog`: dialogs and context menus.
    private nonisolated static let surfaceDialogRGB: UInt32 = 0x131827
    static let surfaceDialog = rgb(surfaceDialogRGB)
    nonisolated static var surfaceDialogCSS: String { String(format: "#%06x", surfaceDialogRGB) }
    /// `--surface-inset`: a recessed ground.
    static let surfaceInset = rgb(0x0A0E18)
    /// `--surface-raised`: a raised card / control ground.
    static let surfaceRaised = rgb(0x20273A)
    /// `--surface-active`: a control's pressed / hovered ground.
    static let surfaceActive = rgb(0x2A3246)

    // MARK: - Text

    private nonisolated static let textPrimaryRGB: UInt32 = 0xF2F2F4
    nonisolated static var textPrimaryCSS: String { String(format: "#%06x", textPrimaryRGB) }

    /// `--text-primary`.
    @MainActor static var textPrimary: Color { textPrimaryPair.current }
    private static let textPrimaryPair = ContrastPair(textPrimaryRGB, increased: 0xFFFFFF)
    /// `--text-secondary`.
    @MainActor static var textSecondary: Color { textSecondaryPair.current }
    private static let textSecondaryPair = ContrastPair(0xC0C0C5, increased: 0xEEEEEE)
    /// `--text-tertiary`.
    @MainActor static var textTertiary: Color { textTertiaryPair.current }
    private static let textTertiaryPair = ContrastPair(0xAAAAB0, increased: 0xDDDDDD)

    // MARK: - Lines

    /// `--menu-separator`: a hairline that reads as a seam, not an outline.
    static let separator = rgba(textPrimaryRGB, 0.055, increased: 0x777777)
    /// `--border`: the thin neutral edge on floating menus and inputs.
    static let border = rgba(textPrimaryRGB, 0.07, increased: 0x888888)

    // MARK: - Accent (the Astrid logo blue)

    /// `--accent`.
    static let accent = Color("AccentColor")

    /// The recovery page must render even when the bundled styles are missing.
    nonisolated static var accentCSS: String {
        guard let color = NSColor(named: "AccentColor")?.usingColorSpace(.sRGB) else {
            return "ButtonFace"
        }
        let channels = [color.redComponent, color.greenComponent, color.blueComponent]
            .map { String(Int(($0 * 255).rounded())) }
        return "rgb(\(channels.joined(separator: " ")))"
    }

    /// `--accent-hover`.
    static let accentHover = rgb(0x3266E1)
    /// `--accent-pressed`.
    static let accentPressed = rgb(0x214FBE)
    @MainActor static var accentText: Color { accentTextPair.current }
    private static let accentTextPair = ContrastPair(0xDCDCE0, increased: 0xFFFFFF)
    /// Use the asset colour unless the system or profile requests higher contrast.
    @MainActor static func playbackProgress(_ contrast: ColorSchemeContrast) -> Color {
        contrast == .increased || AstridFont.profile.highContrast ? rgb(0xBCBCBC) : accent
    }
    /// `--focus-ring`.
    @MainActor static var focusRing: Color { textPrimary }
    /// `--field-focus`: a single neutral edge around text inputs.
    @MainActor static func fieldFocus(_ contrast: ColorSchemeContrast) -> (color: Color, width: CGFloat) {
        contrast == .increased || AstridFont.profile.highContrast ? (.white, 2) : (rgb(0x97979E), 1)
    }
    /// `--accent-contrast`: text/glyph on an accent fill.
    static let accentContrast = rgb(0xFFFFFF)
    /// `--accent-soft`: the selected-tint wash.
    static let accentSoft = accent.opacity(0.2)

    // MARK: - Semantic

    /// `--danger`.
    static let danger = rgb(0xFFB0A8)
    /// `--danger-soft`.
    static let dangerSoft = rgba(0xD8776D, 0.14)
    /// A destructive button under the pointer, as `.astrid-button` mixes it.
    static let dangerHover = danger.opacity(0.18)
    /// `--warning`.
    static let warning = rgb(0xE8C084)
    /// `--warning-soft`.
    static let warningSoft = rgba(0xE8C084, 0.14)
    /// `--connection-warning-surface`: an sRGB mix of warning and surface overlay.
    static let connectionWarningSurface = rgb(0x413C3A)
    /// `--connection-warning-border`.
    @MainActor static var connectionWarningBorder: Color { connectionWarningBorderPair.current }
    private static let connectionWarningBorderPair = ContrastPair(0x6C5E4D, increased: 0xCCCCCC)
    /// `--success`.
    static let success = rgb(0x9BD5AC)
    /// `--success-soft`.
    static let successSoft = rgba(0x9BD5AC, 0.14)
    /// `--info-soft`: a neutral informational wash.
    static let infoSoft = rgba(textPrimaryRGB, 0.07)
    /// A plain white wash for informational notices (`rgba(255,255,255,.05)`).
    static let whiteSoft = rgba(0xFFFFFF, 0.05)

    // MARK: - Player (always dark)

    /// `--player-overlay`: the neutral scrim over the picture (`rgba(6,6,8,.66)`).
    static let playerOverlay = rgba(0x060608, 0.66)
    /// The bottom scrim behind the player toolbar: a slight dark gradient
    /// rather than the full overlay, so the picture stays visible under the
    /// controls while their white glyphs still read over a bright frame.
    static let playerToolbarGradient = rgba(0x060608, 0.42)

    // MARK: - TV channels

    /// `--channel-*`: the colours a server names a TV channel by.
    static func channelHue(_ name: String?) -> Color? {
        guard let name, let hue = channelHues[name] else { return nil }
        return rgb(hue)
    }

    private static let channelHues: [String: UInt32] = [
        "red": 0xDC2626,
        "orange": 0xC2410C,
        "amber": 0xB45309,
        "green": 0x15803D,
        "teal": 0x0F766E,
        "cyan": 0x0E7490,
        "blue": 0x2563EB,
        "indigo": 0x4F46E5,
        "purple": 0x7E22CE,
        "pink": 0xBE185D,
        "slate": 0x475569
    ]

    // MARK: - Hover / press wash

    /// `--hover-wash`: the soft wash under the pointer.
    static let hoverWash = rgba(textPrimaryRGB, 0.07)
    /// `--pressed-wash`: the deeper wash while a control is held.
    static let pressedWash = rgba(textPrimaryRGB, 0.12)

    // MARK: - Scrubber

    /// `--playback-track`: keep the contrast with the progress fill independent of the video.
    static let playbackTrack = rgb(0x101012)
    /// Keep the full volume range visible when the video behind the track is dark.
    @MainActor static func volumeTrackEdge(_ contrast: ColorSchemeContrast) -> Color {
        contrast == .increased || AstridFont.profile.highContrast ? rgb(0xDDDDDD) : rgb(0x77777C)
    }
    /// The empty portion of an unavailable timeline control.
    static let scrubberTrack = rgba(0xFFFFFF, 0.30, increased: 0x888888)
    /// The buffered range behind the playhead.
    static let scrubberBuffered = rgba(0xFFFFFF, 0.66, increased: 0xDDDDDD)

    // MARK: - Radii

    /// `--radius-sm`.
    static let radiusSm: CGFloat = 6
    /// `--radius-md`.
    static let radiusMd: CGFloat = 10
    /// `--radius-lg`.
    static let radiusLg: CGFloat = 14
    /// `--radius-xl`.
    static let radiusXl: CGFloat = 20

    // MARK: - Motion

    /// `--motion` in the hosted interface.
    static let disclosureMotion = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.2)

    // MARK: - Helpers

    /// Cache the dynamic AppKit colour across player updates. An explicit
    /// profile override can only raise the system contrast.
    private struct ContrastPair {
        let system: Color
        let high: Color

        init(_ hex: UInt32, increased: UInt32) {
            system = rgb(hex, increased: increased)
            high = rgb(increased)
        }

        @MainActor var current: Color { AstridFont.profile.highContrast ? high : system }
    }

    private static func rgb(_ hex: UInt32) -> Color {
        Color(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }

    private static func rgba(_ hex: UInt32, _ alpha: Double) -> Color {
        rgb(hex).opacity(alpha)
    }

    private static func rgb(_ hex: UInt32, increased: UInt32) -> Color {
        rgba(hex, 1, increased: increased)
    }

    private static func rgba(_ hex: UInt32, _ alpha: Double, increased: UInt32) -> Color {
        // AppKit asks again whenever the appearance changes, so views need no
        // contrast check of their own.
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [
                .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua
            ])
            let isIncreased = match == .accessibilityHighContrastAqua || match == .accessibilityHighContrastDarkAqua
            return isIncreased ? color(increased, 1) : color(hex, alpha)
        })
    }

    nonisolated static func color(_ hex: UInt32, _ alpha: Double) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}
