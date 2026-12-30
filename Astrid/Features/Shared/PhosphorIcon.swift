//
//  PhosphorIcon.swift
//  Astrid
//

import AppKit
import SwiftUI

/// A Phosphor glyph for the native chrome, rendered from bundled SVG assets.
///
/// Astrid's iconography is Phosphor (MIT — see `Resources/Icons/Phosphor/LICENSE.txt`),
/// the same family the hosted frontend draws with `<Icon name="…" />`. The
/// player chrome used SF Symbols; it now draws the identical Phosphor glyphs by
/// semantic name. The glyph is a template image, so it takes the surrounding
/// foreground colour (`currentColor` in the web layer's terms).
struct PhosphorIcon: View {
    /// The semantic glyph names the native chrome uses. The raw value is the
    /// bundled SVG file name (a Phosphor component name at its `regular`
    /// weight, except the filled transport controls).
    nonisolated enum Name: String, CaseIterable {
        case play
        case clock
        case copy
        case timer
        case playFill
        case pauseFill
        case minus
        case plus
        case caretDown
        case stopFill
        case skipBack
        case skipForward
        case arrowClockwise
        case arrowCounterClockwise
        case pictureInPicture
        case arrowsOut
        case arrowsIn
        case speakerHigh
        case speakerX
        case subtitles
        case listBullets
        case queue
        case slidersHorizontal
        case gauge
        case info
        case warning
        case warningCircle
        case caretLeft
        case xmark = "x"
        case gearSix
        case check
        case heart
        case heartFill
    }

    let name: Name

    var body: some View {
        Image(nsImage: Self.image(for: name))
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
    }

    // MARK: - Loading

    /// The bundled SVG rendered to a template image, cached per name so each
    /// glyph is rasterised once for the process.
    private static func image(for name: Name) -> NSImage {
        if let cached = cache[name] {
            return cached
        }
        let loaded = loadImage(for: name) ?? NSImage(size: NSSize(width: 256, height: 256))
        cache[name] = loaded
        return loaded
    }

    private static func loadImage(for name: Name) -> NSImage? {
        for url in svgURLs(named: name.rawValue) {
            if let image = NSImage(contentsOf: url) {
                return image
            }
        }
        return nil
    }

    /// The filesystem-synchronised project may place bundle resources flat or
    /// under `Resources/Icons/Phosphor`; search both.
    private static func svgURLs(named filename: String) -> [URL] {
        var urls: [URL] = []
        if let url = Bundle.main.url(forResource: filename, withExtension: "svg") {
            urls.append(url)
        }
        if let url = Bundle.main.url(forResource: filename, withExtension: "svg", subdirectory: "Icons/Phosphor") {
            urls.append(url)
        }
        return urls
    }

    private static var cache: [Name: NSImage] = [:]
}
