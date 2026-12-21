import Foundation

nonisolated extension EffectiveSettings {
    static let subtitleSyncKey = "player.subtitle_sync_ms"

    static func syncSeconds(_ milliseconds: Double?) -> Double {
        guard let milliseconds, milliseconds.isFinite else { return 0 }
        return min(10000, max(-10000, milliseconds)) / 1000
    }

    var subtitleSyncSeconds: Double {
        Self.syncSeconds(items.first { $0.key == Self.subtitleSyncKey }?.value?.numberValue())
    }

    /// Playback already has the effective documents. Decode them independently
    /// with the published sparse defaults, without requiring the Settings UI
    /// or a second request. An invalid document cannot block playback.
    var subtitleAppearance: WebSubtitleAppearance {
        let style = items.first { $0.key == SubtitleSetting.appearance.key }
        let light = items.first { $0.key == SubtitleSetting.brightness.key }
        let appearance = try? style?.value?.decode(SubtitleAppearanceValue.self).sanitized()
        let brightness = try? light?.value?.decode(SubtitleBrightnessValue.self)
        return WebSubtitleAppearance(
            appearance: appearance ?? .default, brightness: brightness ?? .default,
            appearanceScope: appearance == nil ? "unavailable" : style?.source ?? "default",
            brightnessScope: brightness == nil ? "unavailable" : light?.source ?? "default")
    }
}

nonisolated enum SubtitleSetting: String {
    case appearance, brightness

    var key: String { "playback.subtitle_\(rawValue)" }

    /// Appearance follows the profile; brightness may belong to this display.
    func writeScope(source: String) -> String {
        self == .brightness && source == "profile_device" ? "profile_device" : "profile"
    }

    /// Writes are complete documents. Sparse values are accepted only on reads.
    func validate(_ raw: WebJSON) throws {
        let canonical: WebJSON
        switch self {
        case .appearance:
            canonical = try WebJSON.encode(raw.decode(SubtitleAppearanceValue.self).sanitized())
        case .brightness:
            canonical = try WebJSON.encode(raw.decode(SubtitleBrightnessValue.self))
        }
        guard canonical == raw else { throw WebBridgeError.invalidPayload("Invalid subtitle setting") }
    }
}

extension WebSubtitleAppearance {
    /// A device row replaces the profile document. Fill its missing members
    /// from the manifest, never from another scope.
    nonisolated init(manifest: SettingsManifest, effective: EffectiveSettings) throws {
        func resolve(_ setting: SubtitleSetting) -> (WebJSON, String) {
            guard let definition = manifest.definitions.first(where: { $0.key == setting.key }),
                  !definition.deprecated, definition.valueSchema.type == "object",
                  definition.platforms.isEmpty || definition.platforms.contains("macos"),
                  let row = effective.items.first(where: { $0.key == setting.key }),
                  let source = row.source, ["profile", "profile_device", "default"].contains(source),
                  definition.allowedScopes.contains(setting.writeScope(source: source)),
                  source != "profile_device" || definition.allowedScopes.contains(source),
                  let value = row.value?.objectValue else { return (.object([:]), "unavailable") }
            let defaults = definition.defaultValue?.objectValue ?? [:]
            return (.object(defaults.merging(value) { _, stored in stored }), source)
        }
        let (style, styleScope) = resolve(.appearance)
        let (light, lightScope) = resolve(.brightness)
        self.init(
            appearance: try style.decode(SubtitleAppearanceValue.self).sanitized(),
            brightness: try light.decode(SubtitleBrightnessValue.self),
            appearanceScope: styleScope, brightnessScope: lightScope)
    }
}

extension HomeClient {
    func subtitleSettings(
        _ scope: ProfileScope, changing setting: SubtitleSetting? = nil, value: WebJSON? = nil
    ) async throws -> WebSubtitleAppearance {
        async let contract = settingsContract(scope)
        let effective = try await effectiveSettings(scope)
        let manifest = try await contract
        let current = try WebSubtitleAppearance(manifest: manifest, effective: effective)
        guard let setting else { return current }
        let source = setting == .appearance ? current.appearanceScope : current.brightnessScope
        guard source != "unavailable" else { throw WebBridgeError(.notImplemented, "Subtitle setting unavailable") }
        let target = setting.writeScope(source: source)
        if let value {
            _ = try await putSetting(key: setting.key, wireValue: value, scopeName: target, scope)
        } else if source != "default" {
            try await clearSubtitleSetting(setting, at: target, scope)
        }
        // Save the durable profile choice before clearing a shadowing override.
        if source == "profile_device" && target == "profile" {
            try await clearSubtitleSetting(setting, at: source, scope)
        }
        return try await WebSubtitleAppearance(manifest: manifest, effective: effectiveSettings(scope))
    }

    private func clearSubtitleSetting(_ setting: SubtitleSetting, at target: String, _ scope: ProfileScope) async throws {
        do {
            try await deleteSetting(key: setting.key, scopeName: target, scope)
        } catch SiloAPIError.problem(let problem) where problem.status == 404 {
            // A profile row need not exist underneath a device override.
        }
    }
}
