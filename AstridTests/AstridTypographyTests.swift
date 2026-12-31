import AppKit
import SwiftUI
import Testing

@testable import Astrid

@MainActor
struct AstridTypographyTests {
    @Test func profileTypeScalesAndResets() {
        let profile = ProfileTypography()
        profile.apply(["ui.text_scale": .string("x-large"), "ui.text_weight": .string("strong"), "ui.high_contrast": .bool(true)])
        #expect(profile.font(.caption, weight: .regular) == Font.system(size: 17.5, weight: .medium))
        #expect(profile.highContrast)
        profile.apply([:])
        #expect(profile.font(.caption, weight: .medium) == Font.system(size: 14, weight: .medium))
        #expect(!profile.highContrast)
    }

    @Test func playbackUsesTheBrandAssetAtStandardContrast() {
        #expect(AstridTokens.playbackProgress(.standard) == AstridTokens.accent)
        #expect(AstridTokens.playbackProgress(.increased) != AstridTokens.accent)
    }

    @Test(arguments: [ColorSchemeContrast.standard, .increased])
    func playbackProgressAndVolumeEdgeStandOutAgainstTheTrack(contrast: ColorSchemeContrast) throws {
        func luminance(_ color: Color) throws -> CGFloat {
            let rgb = try #require(NSColor(color).usingColorSpace(.sRGB))
            #expect(rgb.alphaComponent == 1)
            func linear(_ value: CGFloat) -> CGFloat {
                value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
        }
        let fill = try luminance(AstridTokens.playbackProgress(contrast))
        let track = try luminance(AstridTokens.playbackTrack)
        let edge = try luminance(AstridTokens.volumeTrackEdge(contrast))
        #expect((fill + 0.05) / (track + 0.05) >= 3)
        #expect((edge + 0.05) / (track + 0.05) >= (contrast == .increased ? 7 : 3))
    }

    @Test func fieldFocusStrengthensWithContrast() {
        let standard = AstridTokens.fieldFocus(.standard)
        let increased = AstridTokens.fieldFocus(.increased)
        #expect(standard.width == 1)
        #expect(increased.width == 2)
        #expect(increased.color == .white)
        #expect(standard.color != increased.color)
    }

    @Test func nativeRolesUseSystemFonts() {
        for weight: Font.Weight in [.regular, .medium, .semibold, .bold] {
            #expect(AstridFont.text(.callout, weight: weight) == Font.system(size: 15, weight: weight))
            #expect(AstridFont.fitted(size: 10, weight: weight) == Font.system(size: 10, weight: weight))
        }
        #expect(AstridFont.Role.badge.rawValue == 12)
    }
}
