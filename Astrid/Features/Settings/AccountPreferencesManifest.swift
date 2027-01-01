//
//  AccountPreferencesManifest.swift
//  Astrid
//
//  The settings manifest wire shapes: contract, definitions, value schema and
//  effective setting values read by the Settings page.
//

import Foundation

/// `getSystemInfo`: the server build and contract identity.
nonisolated struct SystemInfo: Decodable, Equatable, Sendable {
    let apiMajor: Int?
    let serverVersion: String?
    let contractDigest: String?
    let requestOrigin: String?
    let links: Links?

    struct Links: Decodable, Equatable, Sendable {
        let openapi: String?
        let capabilities: String?
    }

    private enum CodingKeys: String, CodingKey {
        case apiMajor = "api_major"
        case serverVersion = "server_version"
        case contractDigest = "contract_digest"
        case requestOrigin = "request_origin"
        case links
    }

    init(
        apiMajor: Int?, serverVersion: String?, contractDigest: String?,
        requestOrigin: String? = nil, links: Links?
    ) {
        self.apiMajor = apiMajor
        self.serverVersion = serverVersion
        self.contractDigest = contractDigest
        self.requestOrigin = requestOrigin
        self.links = links
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        apiMajor = try container.decodeIfPresent(Int.self, forKey: .apiMajor)
        serverVersion = try container.decodeIfPresent(String.self, forKey: .serverVersion)
        contractDigest = try container.decodeIfPresent(String.self, forKey: .contractDigest)
        requestOrigin = try container.decodeIfPresent(String.self, forKey: .requestOrigin)
        links = try container.decodeIfPresent(Links.self, forKey: .links)
    }
}

/// `getSettingsContract`: the manifest members the page reads. The manifest
/// carries far more; only definitions are kept.
nonisolated struct SettingsManifest: Decodable, Equatable, Sendable {
    let revision: Int
    let definitions: [SettingsManifestDefinition]
    /// `option_sets`: the manifest's named option lists (e.g. language tags
    /// suggested for a `language_tag` setting).
    let optionSets: [String: SettingsOptionSet]

    init(revision: Int, definitions: [SettingsManifestDefinition], optionSets: [String: SettingsOptionSet] = [:]) {
        self.revision = revision
        self.definitions = definitions
        self.optionSets = optionSets
    }

    private enum CodingKeys: String, CodingKey {
        case revision, definitions
        case optionSets = "option_sets"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        revision = try container.decodeIfPresent(Int.self, forKey: .revision) ?? 0
        definitions = try container.decodeIfPresent([SettingsManifestDefinition].self, forKey: .definitions) ?? []
        optionSets = try container.decodeIfPresent([String: SettingsOptionSet].self, forKey: .optionSets) ?? [:]
    }
}

/// One setting definition from the settings manifest.
nonisolated struct SettingsManifestDefinition: Decodable, Equatable, Sendable {
    let key: String
    let label: String
    let description: String
    let category: String
    let allowedScopes: [String]
    let valueSchema: SettingsValueSchema
    let defaultValue: WebJSON?
    let deprecated: Bool
    /// `suggested_options`: the name of an `option_sets` entry whose values
    /// are suggested for this setting (the language list for a language tag).
    let suggestedOptions: String?
    /// `unset_label`: how the empty value reads ("Original language", "None",
    /// "Match device", "Library default"), for a nullable setting.
    let unsetLabel: String?
    /// The manifest's `unit` (seconds, kbps, minutes…), when declared.
    let unit: String?
    /// `platforms`: the platforms the setting is meant for, when declared; an
    /// absent list means every platform.
    let platforms: [String]

    private enum CodingKeys: String, CodingKey {
        case key, label, description, category, deprecated
        case allowedScopes = "allowed_scopes"
        case valueSchema = "value_schema"
        case defaultValue = "default_value"
        case suggestedOptions = "suggested_options"
        case unsetLabel = "unset_label"
        case unit, platforms
    }

    init(
        key: String, label: String, description: String, category: String,
        allowedScopes: [String], valueSchema: SettingsValueSchema,
        defaultValue: WebJSON?, deprecated: Bool,
        suggestedOptions: String? = nil, unsetLabel: String? = nil,
        unit: String? = nil, platforms: [String] = []
    ) {
        self.key = key
        self.label = label
        self.description = description
        self.category = category
        self.allowedScopes = allowedScopes
        self.valueSchema = valueSchema
        self.defaultValue = defaultValue
        self.deprecated = deprecated
        self.suggestedOptions = suggestedOptions
        self.unsetLabel = unsetLabel
        self.unit = unit
        self.platforms = platforms
    }

    /// Whether the setting is offered on macOS (an absent platform list means
    /// every platform; a list without macOS is offered nowhere here).
    ///
    /// The manifest's `platforms` list is advisory UI metadata that the server
    /// never enforces (settings contract schema). Theme music
    /// (`ui.theme_music_enabled`, `ui.theme_music_loop`) is published as a web
    /// setting at manifest revision 35 while its V2 theme-audio operations and
    /// item-detail `themes` member are documented for native clients; Astrid
    /// implements theme music, so those two keys are offered here even though
    /// the definition lists only `web`.
    var isOfferedOnMacOS: Bool {
        platforms.isEmpty || platforms.contains("macos")
            || Self.additionalMacKeys.contains(key)
    }

    /// Web-listed settings with an Astrid implementation.
    static let additionalMacKeys: Set<String> = [
        "ui.text_scale", "ui.text_weight", "ui.high_contrast",
        "ui.card_unstarted_episode_counts", "ui.card_quick_actions", "ui.card_quick_actions_enabled",
        "ui.theme_music_enabled", "ui.theme_music_loop"
    ]

    /// `allowed_scopes` entries are scope names, or `{scope, introduced_in}`
    /// tagged objects when the scope arrived in a later manifest revision
    /// (`ScopeEntry` in the settings contract). Only the scope name is kept.
    private static func decodeAllowedScopes(_ container: KeyedDecodingContainer<CodingKeys>) -> [String] {
        guard let raw = try? container.decode([WebJSON].self, forKey: .allowedScopes) else { return [] }
        return raw.compactMap { $0.stringValue ?? $0.objectValue?["scope"]?.stringValue }
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try container.decode(String.self, forKey: .key)
        label = try container.decodeIfPresent(String.self, forKey: .label) ?? key
        description = try container.decodeIfPresent(String.self, forKey: .description) ?? ""
        category = try container.decodeIfPresent(String.self, forKey: .category) ?? "general"
        allowedScopes = Self.decodeAllowedScopes(container)
        valueSchema = try container.decodeIfPresent(SettingsValueSchema.self, forKey: .valueSchema) ?? SettingsValueSchema()
        defaultValue = try container.decodeIfPresent(WebJSON.self, forKey: .defaultValue)
        deprecated = try container.decodeIfPresent(Bool.self, forKey: .deprecated) ?? false
        suggestedOptions = try container.decodeIfPresent(String.self, forKey: .suggestedOptions)
        unsetLabel = try container.decodeIfPresent(String.self, forKey: .unsetLabel)
        unit = try container.decodeIfPresent(String.self, forKey: .unit)
        platforms = try container.decodeIfPresent([String].self, forKey: .platforms) ?? []
    }

}

/// The `value_schema` of a setting definition, as far as the page reads it.
nonisolated struct SettingsValueSchema: Decodable, Equatable, Sendable {
    let type: String
    let values: [SettingsSchemaValue]
    /// Integer bounds (`minimum`/`maximum`) for numeric settings.
    let minimum: Double?
    let maximum: Double?
    /// Whether the setting's value may be null (a cleared / unset value).
    let nullable: Bool
    /// The `step` declared for a number setting (e.g. 0.05 for playback speed).
    let step: Double?

    init(
        type: String = "", values: [SettingsSchemaValue] = [], minimum: Double? = nil,
        maximum: Double? = nil, nullable: Bool = false, step: Double? = nil
    ) {
        self.type = type
        self.values = values
        self.minimum = minimum
        self.maximum = maximum
        self.nullable = nullable
        self.step = step
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decodeIfPresent(String.self, forKey: .type) ?? ""
        values = try container.decodeIfPresent([SettingsSchemaValue].self, forKey: .values) ?? []
        minimum = try container.decodeIfPresent(Double.self, forKey: .minimum)
        maximum = try container.decodeIfPresent(Double.self, forKey: .maximum)
        nullable = try container.decodeIfPresent(Bool.self, forKey: .nullable) ?? false
        step = try container.decodeIfPresent(Double.self, forKey: .step)
    }

    private enum CodingKeys: String, CodingKey { case type, values, minimum, maximum, nullable, step }
}

/// One enum option in a setting definition (`value_schema.values`).
nonisolated struct SettingsSchemaValue: Decodable, Equatable, Sendable {
    let value: WebJSON
    let label: String?

}

/// `getSettingsEffective` (`EffectiveSettingCollection`), the page's values.
nonisolated struct EffectiveSettings: Decodable, Equatable, Sendable {
    let items: [EffectiveSettingValue]
}

nonisolated enum SubtitleFallbackSetting {
    static let key = "playback.subtitle_fallback_language"
    static let introducedIn = 40
}

nonisolated struct SettingsContractCapabilities: Decodable, Sendable {
    let manifestRevision: Int
    let allowed: Bool
    let state: String
    let supportsBatchedEffective: Bool?
    let supportsBatchedWrites: Bool?

    var supportsSubtitleFallback: Bool {
        allowed && state == "available" && manifestRevision >= SubtitleFallbackSetting.introducedIn
    }

    private enum CodingKeys: String, CodingKey {
        case manifestRevision = "manifest_revision"
        case allowed, state
        case supportsBatchedEffective = "supports_batched_effective"
        case supportsBatchedWrites = "supports_batched_writes"
    }
}

/// One effective setting value row.
nonisolated struct EffectiveSettingValue: Decodable, Equatable, Sendable {
    let key: String
    let value: WebJSON?
    let source: String?
    let scope: String?
    let constrained: Bool?
    /// The values policy still allows, when policy narrowed the setting.
    let permittedValues: [WebJSON]?

    private enum CodingKeys: String, CodingKey {
        case key, value, source, scope, constrained
        case permittedValues = "permitted_values"
    }

    init(
        key: String, value: WebJSON?, source: String?, scope: String?,
        constrained: Bool? = nil, permittedValues: [WebJSON]? = nil
    ) {
        self.key = key
        self.value = value
        self.source = source
        self.scope = scope
        self.constrained = constrained
        self.permittedValues = permittedValues
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try container.decode(String.self, forKey: .key)
        value = try container.decodeIfPresent(WebJSON.self, forKey: .value)
        source = try container.decodeIfPresent(String.self, forKey: .source)
        scope = try container.decodeIfPresent(String.self, forKey: .scope)
        constrained = try container.decodeIfPresent(Bool.self, forKey: .constrained)
        permittedValues = try container.decodeIfPresent([WebJSON].self, forKey: .permittedValues)
    }
}
