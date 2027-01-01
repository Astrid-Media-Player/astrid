//
//  AccountPreferencesCompose.swift
//  Astrid
//
//  Building the Settings page's groups from the server documents: mapping the
//  settings manifest (categories, value kinds, language option sets) onto the
//  page's sections, together with the account and server details.
//

import Foundation

extension AccountPreferencesModel {
    /// Builds the page's groups from the server documents and session facts.
    nonisolated static func compose(
        account: AccountMe,
        manifest: SettingsManifest,
        effective: EffectiveSettings,
        info: SystemInfo? = nil,
        context: SettingsContext? = nil,
        branding: ServerBranding? = nil,
        requestsStatus: RequestsStatus? = nil,
        libraries: [UserLibrary] = [],
        supportsSubtitleFallback: Bool = false
    ) -> AccountPreferences {
        let effectiveByKey = Dictionary(
            effective.items.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first }
        )
        let bySection = groupedItems(
            manifest: manifest, effectiveByKey: effectiveByKey, requestsStatus: requestsStatus,
            supportsSubtitleFallback: supportsSubtitleFallback
        )
        let groups = shownCategories.compactMap { section -> PreferenceGroup? in
            guard let items = bySection[section], !items.isEmpty else { return nil }
            let order = sectionKeyOrder[section] ?? []
            return PreferenceGroup(
                id: section,
                title: categoryTitles[section] ?? section.capitalized,
                items: items.sorted { lhs, rhs in
                    let left = order.firstIndex(of: lhs.key) ?? order.count
                    let right = order.firstIndex(of: rhs.key) ?? order.count
                    if left != right { return left < right }
                    return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
                }
            )
        }
        let details = AccountDetails(
            id: account.id,
            username: account.username,
            email: account.email,
            role: account.role,
            permissions: account.permissions,
            downloadAllowed: account.downloadAllowed,
            profileName: context?.profileName ?? "",
            profileID: context?.profileID ?? "",
            profileHasPIN: context?.profileHasPIN ?? false,
            profileIsChild: context?.profileIsChild ?? false,
            profilePhotoURL: context?.profilePhotoURL
        )
        let brandName = branding?.serverName.trimmingCharacters(in: .whitespacesAndNewlines)
        // SystemInfo.links.capabilities is a path prefix, not a document.
        // The public API viewer lists the per-domain capabilities. Keep both
        // destinations on the validated server, including its proxy prefix.
        let baseURL = context.flatMap { URL(string: $0.serverBaseURL) }
        let server = ServerDetails(
            baseURL: context?.serverBaseURL ?? "",
            name: brandName?.isEmpty == false ? brandName : nil,
            address: addressText(info: info, context: context),
            loginSubtitle: branding?.loginSubtitle,
            serverID: context?.serverID,
            version: info?.serverVersion,
            apiMajor: info?.apiMajor,
            openAPIURL: info?.links?.openapi == "/api/v2/openapi.json"
                ? baseURL.map { SiloRequestURL.make(path: "/api/v2/openapi.json", baseURL: $0).absoluteString } : nil,
            apiDocsURL: info?.apiMajor == 2
                ? baseURL.map { SiloRequestURL.make(path: "/api/v2/docs", baseURL: $0).absoluteString } : nil,
            manifestRevision: manifest.revision,
            definitionCount: manifest.definitions.count,
            contractDigest: info?.contractDigest
        )
        return AccountPreferences(
            account: details,
            server: server,
            groups: groups,
            loadedAt: Date(),
            requestsStatus: requestsStatus,
            libraries: libraries
        )
    }

    /// The page's section items, keyed by the section they belong to: the
    /// manifest's profile-scoped simple settings, with the keys the Audio,
    /// Subtitles and Content sections own placed there by key. The watchlist
    /// auto-request preference is offered only when the viewer has requests
    /// with watchlist requests enabled.
    nonisolated static func groupedItems(
        manifest: SettingsManifest,
        effectiveByKey: [String: EffectiveSettingValue],
        requestsStatus: RequestsStatus? = nil,
        supportsSubtitleFallback: Bool = false
    ) -> [String: [PreferenceItem]] {
        var bySection: [String: [PreferenceItem]] = [:]
        for definition in manifest.definitions {
            if definition.key == SubtitleFallbackSetting.key, !supportsSubtitleFallback { continue }
            guard !definition.deprecated, !hiddenKeys.contains(definition.key) else { continue }
            guard definition.allowedScopes.contains("profile") else { continue }
            guard definition.isOfferedOnMacOS else { continue }
            if definition.key == "requests.watchlist_auto_request",
               requestsStatus?.watchlistAutoRequestAvailable != true { continue }
            guard let item = item(for: definition, effective: effectiveByKey[definition.key], manifest: manifest)
            else { continue }
            let section: String?
            if audioKeys.contains(item.key) {
                section = "audio"
            } else if subtitleKeys.contains(item.key) {
                section = "subtitles"
            } else {
                section = Self.section(forCategory: definition.category)
            }
            guard let section else { continue }
            bySection[section, default: []].append(item)
        }
        return bySection
    }

    /// Which page section a manifest category belongs to.
    nonisolated static func section(forCategory category: String) -> String? {
        switch category {
        case "ui", "appearance": "appearance"
        case "playback": "playback"
        case "player": "player"
        case "nav", "navigation": "navigation"
        case "search": "search"
        case "catalog", "requests": "catalog"
        default: shownCategories.contains(category) ? category : nil
        }
    }

    /// The address shown on the Server tab: the origin the server reports it
    /// was reached at, else the saved base URL (host and port).
    nonisolated static func addressText(info: SystemInfo?, context: SettingsContext?) -> String? {
        if let origin = info?.requestOrigin, !origin.isEmpty { return origin }
        if let base = context?.serverBaseURL, let url = URL(string: base), let host = url.host() {
            if let port = url.port { return "\(host):\(port)" }
            return host
        }
        return context?.serverBaseURL
    }

    /// A whole-number enum value written without a decimal suffix ("5", "10"),
    /// so an integer-valued enum option maps back to its server value.
    private nonisolated static func enumNumberString(_ number: Double) -> String {
        Int(exactly: number).map(String.init) ?? String(number)
    }

    /// The picker options for a `language_tag` setting: the manifest's
    /// suggested option set (labels are resolved in the UI from the tag),
    /// with the stored value first when it is not in the set. The `ui.app_language`
    /// set lists every language Silo's clients ship; the hosted picker disables
    /// the ones Astrid does not support (its shipped localizations).
    private nonisolated static func languageOptions(
        definition: SettingsManifestDefinition,
        manifest: SettingsManifest,
        current: WebJSON?
    ) -> [PreferenceOption] {
        let set = definition.suggestedOptions.flatMap { manifest.optionSets[$0] }
        var options = (set?.options ?? []).compactMap { entry -> PreferenceOption? in
            guard let raw = entry.value.stringValue else { return nil }
            return PreferenceOption(value: raw, label: entry.label ?? "")
        }
        if let stored = current?.stringValue, !stored.isEmpty,
           !options.contains(where: { $0.value == stored }) {
            options.insert(PreferenceOption(value: stored, label: ""), at: 0)
        }
        // Silo resolves `x-silo-original` to each item's original language for
        // the metadata language from manifest revision 3; the option set only
        // lists concrete languages.
        if definition.key == "catalog.metadata_language", manifest.revision >= 3 {
            let original = PreferenceOption(value: "x-silo-original", label: "Original Language")
            if let existing = options.firstIndex(where: { $0.value == original.value }) {
                options[existing] = original
            } else {
                options.insert(original, at: 0)
            }
        }
        return options
    }

    nonisolated static func item(
        for definition: SettingsManifestDefinition,
        effective: EffectiveSettingValue?,
        manifest: SettingsManifest
    ) -> PreferenceItem? {
        let schema = definition.valueSchema
        let typed = typedKind(for: definition, schema: schema, manifest: manifest, current: effective?.value)
        guard let (kind, manifestOptions) = typed else { return nil }
        var options = manifestOptions
        var defaultValue = definition.defaultValue
        var value = effective?.value ?? defaultValue
        if definition.key == "search.media_scope" {
            options = options.filter { SearchMediaScope.profileDefaults.contains($0.value) }
            guard !options.isEmpty else { return nil }
            if !options.contains(where: { $0.value == value?.stringValue }) {
                value = .string(SearchMediaScope.video.rawValue)
            }
        }
        let source = effective?.source ?? "default"
        if definition.key == LiveTVModel.timeZoneKey {
            // The server's default is UTC, which nobody chose: Astrid shows
            // this Mac's zone until the viewer picks one.
            defaultValue = .string("")
            if source == "default" { value = defaultValue }
            options = timeZoneOptions(current: value?.stringValue)
        }
        let deviceChoice = ["ui.card_presentation", "ui.text_scale", "ui.text_weight", "ui.high_contrast"].contains(definition.key)
            || (definition.key == "ui.app_language" && source == "profile_device")
            || (definition.key == SubtitleFallbackSetting.key && source == "profile_device")
            || (definition.key == "ui.title_art" && source != "profile")
        let writeScope = deviceChoice && definition.allowedScopes.contains("profile_device")
            ? "profile_device" : "profile"
        return PreferenceItem(
            key: definition.key,
            title: definition.label,
            detail: detailText(definition: definition),
            category: definition.category,
            kind: kind,
            options: options,
            value: PreferenceValue.display(value, key: definition.key),
            defaultValue: PreferenceValue.display(defaultValue, key: definition.key),
            isSet: deviceChoice ? source == writeScope : source != "default",
            source: source,
            writeScope: writeScope,
            unsetLabel: definition.unsetLabel,
            minimum: schema.minimum,
            maximum: schema.maximum,
            step: schema.step,
            unit: definition.unit,
            nullable: schema.nullable
        )
    }

    /// The control kind and options a definition's schema maps to, or nil when
    /// the setting is not offered on the page.
    private nonisolated static func typedKind(
        for definition: SettingsManifestDefinition,
        schema: SettingsValueSchema,
        manifest: SettingsManifest,
        current: WebJSON?
    ) -> (kind: String, options: [PreferenceOption])? {
        if definition.key == "ui.card_presentation", schema.type == "object" {
            return ("enum", [
                PreferenceOption(value: "compact", label: "Compact"),
                PreferenceOption(value: "standard", label: "Standard"),
                PreferenceOption(value: "large", label: "Large")
            ])
        }
        if definition.key == LiveTVModel.timeZoneKey { return ("enum", []) }
        switch schema.type {
        case "boolean":
            // A nullable boolean is a three-state switch: unset (inherit the
            // server default), on, or off. It becomes a select with an
            // "Unset" row so the cleared state is reachable.
            return (schema.nullable ? "nullable_boolean" : "boolean", [])
        case "enum":
            return enumKind(for: schema)
        case "integer", "number":
            if schema.minimum == nil, schema.maximum == nil { return nil }
            return (schema.type, [])
        case "language_tag":
            // A suggested option set (the manifest's language list) is offered
            // as a picker; the current value is always included so a stored
            // tag off the list stays visible.
            return ("language", languageOptions(definition: definition, manifest: manifest, current: current))
        default:
            // Strings and structured blobs are left to the server's own
            // settings surfaces for now.
            return nil
        }
    }

    /// Every zone this Mac knows, and the stored one when it is under a name
    /// this Mac does not list. The empty value clears the setting.
    private nonisolated static func timeZoneOptions(current: String?) -> [PreferenceOption] {
        var names = TimeZone.knownTimeZoneIdentifiers
        if let current, !current.isEmpty, !names.contains(current) { names.insert(current, at: 0) }
        return [PreferenceOption(value: "", label: "Match This Mac")]
            + names.map { PreferenceOption(value: $0, label: $0.replacingOccurrences(of: "_", with: " ")) }
    }

    /// The picker options for an `enum` setting: string options preferred,
    /// integer-valued enums fall back to `enum_number`.
    private nonisolated static func enumKind(for schema: SettingsValueSchema) -> (kind: String, options: [PreferenceOption])? {
        // Enum values may be strings or integers (skip intervals are
        // integer-valued). Integer-valued enums become an `enum_number`
        // control so the frontend writes a number, not a string.
        let stringOptions = schema.values.compactMap { entry -> PreferenceOption? in
            guard let raw = entry.value.stringValue else { return nil }
            return PreferenceOption(value: raw, label: entry.label ?? raw)
        }
        if !stringOptions.isEmpty {
            return ("enum", stringOptions)
        }
        let numericOptions = schema.values.compactMap { entry -> PreferenceOption? in
            guard case .number(let number) = entry.value else { return nil }
            let raw = Self.enumNumberString(number)
            return PreferenceOption(value: raw, label: entry.label ?? raw)
        }
        guard !numericOptions.isEmpty else { return nil }
        return ("enum_number", numericOptions)
    }

    /// The setting's description, with the unit appended when the manifest
    /// declares one and the description does not already name it.
    private nonisolated static func detailText(definition: SettingsManifestDefinition) -> String {
        definition.description
    }
}
