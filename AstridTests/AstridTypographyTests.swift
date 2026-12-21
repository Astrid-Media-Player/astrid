import AppKit
import SwiftUI
import Testing

@testable import Astrid

@MainActor
struct AstridTypographyTests {
    @Test func primaryWeightsResolveToBundledNunitoFaces() {
        let weights: [Font.Weight] = [.regular, .medium, .semibold]
        for weight in weights {
            let name = AstridFont.primaryFaceName(for: weight)
            let font = NSFont(name: name, size: 15)
            #expect(font?.familyName == "Nunito")
            #expect(font?.fontName == name)
        }
        #expect(AstridFont.primaryFaceName(for: .bold) == "Nunito-SemiBold")
    }
}
