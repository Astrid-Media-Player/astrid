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

    @Test func nativeRolesUseSystemFonts() {
        for weight: Font.Weight in [.regular, .medium, .semibold, .bold] {
            #expect(AstridFont.text(.callout, weight: weight) == Font.system(size: 15, weight: weight))
            #expect(AstridFont.fitted(size: 10, weight: weight) == Font.system(size: 10, weight: weight))
        }
        #expect(AstridFont.Role.badge.rawValue == 12)
    }
}
