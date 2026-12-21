//
//  SubtitleAppearance.swift
//  Astrid
//

import Foundation
import Observation

/// Silo's shared subtitle-appearance document. The server schema is sparse,
/// so decoding fills omitted members from the published defaults.
nonisolated struct SubtitleAppearanceValue: Codable, Equatable, Sendable {
    var fontSize: String
    var fontFamily: String
    var fontColor: String
    var textOpacity: Int
    var backgroundColor: String
    var backgroundStyle: String
    var backgroundOpacity: Int
    var textOutline: Bool
    var textOutlineColor: String
    var position: String

    static let `default` = SubtitleAppearanceValue()

    private enum CodingKeys: String, CodingKey {
        case fontSize, fontFamily, fontColor, textOpacity, backgroundColor
        case backgroundStyle, backgroundOpacity, textOutline, textOutlineColor, position
    }

    init(
        fontSize: String = "large", fontFamily: String = "sans-serif",
        fontColor: String = "#ffffff", textOpacity: Int = 100,
        backgroundColor: String = "#000000", backgroundStyle: String = "box",
        backgroundOpacity: Int = 75, textOutline: Bool = false,
        textOutlineColor: String = "#000000", position: String = "bottom"
    ) {
        self.fontSize = fontSize
        self.fontFamily = fontFamily
        self.fontColor = fontColor
        self.textOpacity = textOpacity
        self.backgroundColor = backgroundColor
        self.backgroundStyle = backgroundStyle
        self.backgroundOpacity = backgroundOpacity
        self.textOutline = textOutline
        self.textOutlineColor = textOutlineColor
        self.position = position
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Self.default
        let size = try values.decodeIfPresent(String.self, forKey: .fontSize) ?? defaults.fontSize
        let family = try values.decodeIfPresent(String.self, forKey: .fontFamily) ?? defaults.fontFamily
        let color = try values.decodeIfPresent(String.self, forKey: .fontColor) ?? defaults.fontColor
        let textAlpha = try values.decodeIfPresent(Int.self, forKey: .textOpacity) ?? defaults.textOpacity
        let background = try values.decodeIfPresent(String.self, forKey: .backgroundColor) ?? defaults.backgroundColor
        let style = try values.decodeIfPresent(String.self, forKey: .backgroundStyle) ?? defaults.backgroundStyle
        let backgroundAlpha = try values.decodeIfPresent(Int.self, forKey: .backgroundOpacity) ?? defaults.backgroundOpacity
        let outline = try values.decodeIfPresent(Bool.self, forKey: .textOutline) ?? defaults.textOutline
        let outlineColor = try values.decodeIfPresent(String.self, forKey: .textOutlineColor) ?? defaults.textOutlineColor
        let placement = try values.decodeIfPresent(String.self, forKey: .position) ?? defaults.position
        self.init(
            fontSize: size, fontFamily: family, fontColor: color, textOpacity: textAlpha,
            backgroundColor: background, backgroundStyle: style, backgroundOpacity: backgroundAlpha,
            textOutline: outline, textOutlineColor: outlineColor, position: placement)
    }

    func sanitized() -> Self {
        var result = self
        if !["small", "medium", "large", "xlarge", "xxlarge"].contains(fontSize) {
            result.fontSize = Self.default.fontSize
        }
        if fontFamily.isEmpty || fontFamily.hasPrefix(" ") || fontFamily.unicodeScalars.count > 64 ||
            fontFamily.range(of: #"[\x00-\x1f"'(){};:,\\/]"#, options: .regularExpression) != nil {
            result.fontFamily = Self.default.fontFamily
        }
        if !Self.validColor(fontColor) { result.fontColor = Self.default.fontColor }
        if !Self.validColor(backgroundColor) { result.backgroundColor = Self.default.backgroundColor }
        if !Self.validColor(textOutlineColor) { result.textOutlineColor = Self.default.textOutlineColor }
        if !["box", "shadow", "outline", "none"].contains(backgroundStyle) {
            result.backgroundStyle = Self.default.backgroundStyle
        }
        if !["bottom", "lower-third", "top"].contains(position) { result.position = Self.default.position }
        result.textOpacity = min(100, max(1, textOpacity))
        result.backgroundOpacity = min(100, max(0, backgroundOpacity))
        return result
    }

    private static func validColor(_ value: String) -> Bool {
        value.range(of: #"^#[0-9a-fA-F]{6}$"#, options: .regularExpression) != nil
    }

    /// macOS subtitle point-size ladder scaled to the Astrid video surface.
    var pointSize: Double {
        switch fontSize {
        case "small": 20
        case "medium": 26
        case "xlarge": 40
        case "xxlarge": 48
        default: 32
        }
    }
}

nonisolated struct SubtitleBrightnessValue: Codable, Equatable, Sendable {
    var sdr: Int
    var hdr: Int
    var dolbyVision: Int

    static let `default` = SubtitleBrightnessValue()

    init(sdr: Int = 100, hdr: Int = 100, dolbyVision: Int = 100) {
        self.sdr = Self.clamp(sdr)
        self.hdr = Self.clamp(hdr)
        self.dolbyVision = Self.clamp(dolbyVision)
    }

    private enum CodingKeys: String, CodingKey { case sdr, hdr, dolbyVision }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            sdr: try values.decodeIfPresent(Int.self, forKey: .sdr) ?? 100,
            hdr: try values.decodeIfPresent(Int.self, forKey: .hdr) ?? 100,
            dolbyVision: try values.decodeIfPresent(Int.self, forKey: .dolbyVision) ?? 100)
    }

    static func clamp(_ value: Int) -> Int { min(100, max(10, value)) }

    func scale(for range: String?) -> Double {
        let percentage = switch range?.lowercased() {
        case "dv", "dovi", "dolbyvision", "dolby_vision", "dolby vision": dolbyVision
        case "hdr", "hdr10", "hdr10+", "hdr10plus", "hdr10_plus", "hlg": hdr
        default: sdr
        }
        return Double(percentage) / 100
    }
}

/// Server settings live only for the selected profile. The original local
/// controls remain a fallback for servers without an appearance definition.
@MainActor
@Observable
final class SubtitleAppearance {
    static let shared = SubtitleAppearance()
    private let store = PlayerSubtitleStore()
    private(set) var value = SubtitleAppearanceValue.default
    private(set) var brightness = SubtitleBrightnessValue.default
    private var localSize: Double?
    private var localOpacity: Double?
    var usesLocalControls: Bool { localSize != nil }
    var size: Double { localSize ?? value.pointSize }
    var opacity: Double { localOpacity ?? Double(value.textOpacity) / 100 }

    func apply(_ state: WebSubtitleAppearance?) {
        value = state?.appearance ?? .default
        brightness = state?.brightness ?? .default
        let local = state?.appearanceScope == "unavailable" || state == nil
        localSize = local ? store.size : nil
        localOpacity = local ? store.opacity : nil
    }

    func setSize(_ size: Double) {
        guard localSize != nil else { return }
        localSize = PlayerSubtitleStore.clampSize(size)
        store.save(size: size, opacity: opacity)
    }

    func setOpacity(_ opacity: Double) {
        guard localOpacity != nil else { return }
        localOpacity = PlayerSubtitleStore.clampOpacity(opacity)
        store.save(size: size, opacity: opacity)
    }
}
