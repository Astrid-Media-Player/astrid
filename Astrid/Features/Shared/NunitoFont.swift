//
//  NunitoFont.swift
//  Astrid
//

import AppKit
import Foundation

/// Registers Nunito — Astrid's primary typeface — with CoreText at launch.
///
/// The frontend bundles Nunito as a woff2 variable font, which CoreText cannot
/// read. The three static instances bundled here (`Nunito-Regular`,
/// `Nunito-Medium`, `Nunito-SemiBold`, weights 400/500/600) are instantiated
/// from the official Nunito variable font
/// (`https://github.com/google/fonts` — `ofl/nunito/Nunito[wght].ttf`,
/// Copyright 2014 The Nunito Project Authors). Nunito is licensed under the SIL
/// Open Font License 1.1; the full text ships at `Resources/Fonts/OFL.txt`.
///
/// The filesystem-synchronised project may place bundle resources flat or in a
/// subfolder, so registration searches both.
enum NunitoFont {
    /// The bundled faces, by PostScript name.
    static let faces = ["Nunito-Regular", "Nunito-Medium", "Nunito-SemiBold"]

    /// Registers every bundled Nunito face with the process. Idempotent: a face
    /// already registered is ignored by CoreText.
    static func register() {
        for face in faces {
            for url in fontURLs(named: face) {
                var error: Unmanaged<CFError>?
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
            }
        }
    }

    private static func fontURLs(named name: String) -> [URL] {
        var urls: [URL] = []
        if let url = Bundle.main.url(forResource: name, withExtension: "ttf") {
            urls.append(url)
        }
        if let url = Bundle.main.url(forResource: name, withExtension: "ttf", subdirectory: "Fonts") {
            urls.append(url)
        }
        return urls
    }
}
