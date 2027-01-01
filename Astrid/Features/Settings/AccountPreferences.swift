//
//  AccountPreferences.swift
//  Astrid
//

import Foundation
import Observation

/// One selectable option for an enum setting, from the settings manifest.
nonisolated struct PreferenceOption: Equatable, Sendable, Identifiable {
    let value: String
    let label: String
    var id: String { value }
}

/// A setting value as the page reads it: a bool, a string (enum values) or a
/// number (integer settings), as the settings contract types them.
nonisolated enum PreferenceValue: Equatable, Sendable {
    case boolean(Bool)
    case string(String)
    case number(Double)
    case none

    var boolValue: Bool? {
        if case .boolean(let value) = self { return value }
        return nil
    }

    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var numberValue: Double? {
        if case .number(let value) = self { return value }
        return nil
    }

    /// Decodes a value from the settings wire shape (any JSON value, possibly
    /// null or absent): a boolean, a string/number, otherwise none.
    static func decode(_ value: WebJSON?) -> PreferenceValue {
        guard let value else { return .none }
        switch value {
        case .bool(let flag): return .boolean(flag)
        case .string(let text): return .string(text)
        case .number(let number): return .number(number)
        default: return .none
        }
    }

    static func display(_ raw: WebJSON?, key: String) -> PreferenceValue {
        if key == "ui.card_presentation" { return decode(raw?.objectValue?["poster_size"]) }
        return decode(raw)
    }

    /// The JSON value to send back through the bridge or write to the server.
    var webJSON: WebJSON? {
        switch self {
        case .boolean(let flag): .bool(flag)
        case .string(let text): .string(text)
        case .number(let number): .number(number)
        case .none: nil
        }
    }
}

/// One setting the settings page can show, described by the server's settings
/// manifest (`GET /api/v2/settings/contract`) and carrying its effective value
/// for the acting profile (`GET /api/v2/settings/values/effective`).
nonisolated struct PreferenceItem: Equatable, Sendable, Identifiable {
    let key: String
    let title: String
    let detail: String
    let category: String
    /// `boolean`, `enum`, `integer` or `language` (a `language_tag` setting).
    let kind: String
    let options: [PreferenceOption]
    /// The effective value: a bool, a string (enum/language) or a number.
    let value: PreferenceValue
    let defaultValue: PreferenceValue
    /// Whether the value comes from a stored scope rather than the default.
    let isSet: Bool
    /// The scope the effective value came from (`profile`, `default`, …).
    let source: String
    /// The scope a write lands at: the effective/profile scope the contract
    /// allows, `profile` when the definition permits it.
    let writeScope: String
    /// For a `language` setting: the label shown for the unset value (the
    /// manifest's `unset_label`, e.g. "Original language" or "Match device").
    var unsetLabel: String?
    /// For a numeric setting: the schema's bounds (`minimum`/`maximum`), when
    /// it declares them, so the control can clamp what is typed.
    var minimum: Double?
    var maximum: Double?
    /// The declared step for a `number` setting (playback speed: 0.05).
    var step: Double?
    /// The manifest's `unit` (seconds, kbps, minutes, pulses…), shown beside
    /// the value.
    var unit: String?
    /// Whether the setting's value may be cleared (nullable schema).
    var nullable: Bool

    var id: String { key }

    init(
        key: String, title: String, detail: String, category: String, kind: String,
        options: [PreferenceOption], value: PreferenceValue, defaultValue: PreferenceValue,
        isSet: Bool, source: String, writeScope: String, unsetLabel: String? = nil,
        minimum: Double? = nil, maximum: Double? = nil, step: Double? = nil,
        unit: String? = nil, nullable: Bool = false
    ) {
        self.key = key
        self.title = title
        self.detail = detail
        self.category = category
        self.kind = kind
        self.options = options
        self.value = value
        self.defaultValue = defaultValue
        self.isSet = isSet
        self.source = source
        self.writeScope = writeScope
        self.unsetLabel = unsetLabel
        self.minimum = minimum
        self.maximum = maximum
        self.step = step
        self.unit = unit
        self.nullable = nullable
    }

    /// This item with another value, before Silo confirms which one applies.
    /// Pass the scope once the value is stored there.
    func showing(_ value: PreferenceValue, storedAt storedScope: String? = nil) -> PreferenceItem {
        let isSet = storedScope != nil || value != defaultValue
        let scope = storedScope ?? writeScope
        return PreferenceItem(
            key: key, title: title, detail: detail, category: category, kind: kind, options: options,
            value: value, defaultValue: defaultValue, isSet: isSet,
            source: isSet ? scope : "default", writeScope: scope,
            unsetLabel: unsetLabel, minimum: minimum, maximum: maximum,
            step: step, unit: unit, nullable: nullable)
    }
}

/// One settings category as the page groups them.
nonisolated struct PreferenceGroup: Equatable, Sendable, Identifiable {
    let id: String
    let title: String
    let items: [PreferenceItem]
}

/// The signed-in account's details, as `getAccountMe` and the session know
/// them (shown on the Account tab).
nonisolated struct AccountDetails: Equatable, Sendable {
    let id: String
    let username: String
    let email: String
    /// `admin` or `user`.
    let role: String
    /// The permissions the account holds after its access group's mask.
    let permissions: [String]
    let downloadAllowed: Bool
    /// The acting profile's name.
    let profileName: String
    let profileID: String
    let profileHasPIN: Bool
    let profileIsChild: Bool
    let profilePhotoURL: String?
}

/// The connected Silo server's details (shown on the Server tab).
nonisolated struct ServerDetails: Equatable, Sendable {
    let baseURL: String
    /// The server's own name from its public branding (`server_name`).
    var name: String?
    /// The origin the server says it was reached at (`request_origin`), or the
    /// host of the saved base URL: the address/IP the user connects to.
    var address: String?
    /// The sign-in subtitle from the server's branding.
    var loginSubtitle: String?
    /// The deployment's stable identity, when the server offered one.
    let serverID: String?
    /// `server_version` from `getSystemInfo`.
    let version: String?
    let apiMajor: Int?
    /// Absolute browser links to the contract and interactive API documentation.
    let openAPIURL: String?
    let apiDocsURL: String?
    /// The settings manifest revision the server serves.
    let manifestRevision: Int?
    let definitionCount: Int?
    let contractDigest: String?
}

/// `getRequestStatus` (`RequestStatus`): the subset of request capabilities the
/// Settings page needs to decide whether the watchlist auto-request preference
/// applies to this viewer. Unknown members are ignored.
nonisolated struct RequestsStatus: Decodable, Equatable, Sendable {
    let requestsEnabled: Bool
    let watchlistRequests: Bool

    private enum CodingKeys: String, CodingKey {
        case requestsEnabled = "requests_enabled"
        case watchlistRequests = "watchlist_requests"
    }

    init(requestsEnabled: Bool, watchlistRequests: Bool) {
        self.requestsEnabled = requestsEnabled
        self.watchlistRequests = watchlistRequests
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        requestsEnabled = try container.decodeIfPresent(Bool.self, forKey: .requestsEnabled) ?? false
        watchlistRequests = try container.decodeIfPresent(Bool.self, forKey: .watchlistRequests) ?? false
    }

    /// Whether the watchlist auto-request setting exists for this viewer.
    var watchlistAutoRequestAvailable: Bool { requestsEnabled && watchlistRequests }
}

/// `listUserLibraries` (`UserLibraryCollection`): the libraries the profile may
/// browse, for the library-restrictions picker. Only id/name/type are kept.
nonisolated struct UserLibrary: Decodable, Equatable, Sendable, Identifiable {
    let id: String
    let name: String
    let type: String

    init(id: String, name: String, type: String = "") {
        self.id = id
        self.name = name
        self.type = type
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        type = try container.decodeIfPresent(String.self, forKey: .type) ?? ""
    }

    private enum CodingKeys: String, CodingKey { case id, name, type }
}

nonisolated struct UserLibraryCollection: Decodable, Equatable, Sendable {
    let items: [UserLibrary]

    init(items: [UserLibrary]) { self.items = items }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([UserLibrary].self, forKey: .items) ?? []
    }

    private enum CodingKeys: String, CodingKey { case items }
}

/// The settings page's state.
nonisolated struct AccountPreferences: Equatable, Sendable {
    let account: AccountDetails
    let server: ServerDetails
    let groups: [PreferenceGroup]
    let loadedAt: Date
    /// The viewer's request capabilities, when the server reported them; nil
    /// hides the watchlist auto-request setting.
    var requestsStatus: RequestsStatus?
    /// The libraries the profile may browse, for the library-restrictions picker.
    var libraries: [UserLibrary] = []
}

extension AccountPreferencesModel {
    /// The account name and role while the read is still running or has
    /// failed, so the page can say who is signed in before the data lands.
    var accountName: String? { preferences?.account.username }
    var accountRole: String? { preferences?.account.role }
}

/// The documented settings reads and writes the settings page needs.
nonisolated protocol PreferencesReading: Sendable {
    /// `getAccountMe`: the authenticated caller's login account.
    func account(_ scope: ProfileScope) async throws -> AccountMe
    /// `getSystemInfo`: the server's build and contract identity.
    func systemInfo(_ scope: ProfileScope) async throws -> SystemInfo
    /// `getSettingsContract`: the public settings manifest the server serves.
    func settingsContract(_ scope: ProfileScope) async throws -> SettingsManifest
    func settingsContractCapabilities(_ scope: ProfileScope) async throws -> SettingsContractCapabilities
    /// `getSettingsEffective`: every effective setting value for the profile.
    func effectiveSettings(_ scope: ProfileScope) async throws -> EffectiveSettings
    /// `updateSettingValue`: write one setting at one scope.
    func setSetting(
        key: String, value: PreferenceValue, scopeName: String, _ scope: ProfileScope
    ) async throws -> SettingValue
    /// `deleteSettingValue`: remove an explicit value so it inherits again.
    func deleteSetting(key: String, scopeName: String, _ scope: ProfileScope) async throws
    /// `getRequestStatus`: whether watchlist requests apply to this viewer.
    func requestsStatus(_ scope: ProfileScope) async throws -> RequestsStatus
    /// `listUserLibraries`: the libraries the acting profile may browse.
    func userLibraries(_ scope: ProfileScope) async throws -> UserLibraryCollection
}

extension PreferencesReading {
    func settingsContractCapabilities(_ scope: ProfileScope) async throws -> SettingsContractCapabilities {
        throw SiloAPIError.malformedProblem(statusCode: 0)
    }

    /// Clears one stored value. Nothing stored there is already the result
    /// this asks for.
    func clearSetting(key: String, scopeName: String, _ scope: ProfileScope) async throws {
        do {
            try await deleteSetting(key: key, scopeName: scopeName, scope)
        } catch SiloAPIError.problem(let problem) where problem.status == 404 {}
    }

    /// Stubs that predate the request-status read answer "not available".
    func requestsStatus(_ scope: ProfileScope) async throws -> RequestsStatus {
        throw SiloAPIError.malformedProblem(statusCode: 404)
    }

    /// Stubs that predate the library list answer an empty list.
    func userLibraries(_ scope: ProfileScope) async throws -> UserLibraryCollection {
        UserLibraryCollection(items: [])
    }
}

// MARK: - Wire shapes

/// `getAccountMe` (`Account`), the account facts.
nonisolated struct AccountMe: Decodable, Equatable, Sendable {
    let id: String
    let username: String
    let email: String
    let role: String
    let permissions: [String]
    let downloadAllowed: Bool
    /// Whether the account holds a temporary password that must be changed.
    let passwordChangeRequired: Bool

    private enum CodingKeys: String, CodingKey {
        case id, username, email, role, permissions
        case downloadAllowed = "download_allowed"
        case passwordChangeRequired = "password_change_required"
    }

    init(
        id: String, username: String, email: String, role: String, permissions: [String],
        downloadAllowed: Bool, passwordChangeRequired: Bool = false
    ) {
        self.id = id
        self.username = username
        self.email = email
        self.role = role
        self.permissions = permissions
        self.downloadAllowed = downloadAllowed
        self.passwordChangeRequired = passwordChangeRequired
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        username = try container.decode(String.self, forKey: .username)
        email = try container.decodeIfPresent(String.self, forKey: .email) ?? ""
        role = try container.decodeIfPresent(String.self, forKey: .role) ?? "user"
        permissions = try container.decodeIfPresent([String].self, forKey: .permissions) ?? []
        downloadAllowed = try container.decodeIfPresent(Bool.self, forKey: .downloadAllowed) ?? false
        passwordChangeRequired =
            try container.decodeIfPresent(Bool.self, forKey: .passwordChangeRequired) ?? false
    }
}

/// `updateSettingValue` (`SettingValue`): the stored row.
nonisolated struct SettingValue: Decodable, Equatable, Sendable {
    let key: String
    let scope: String
    let value: WebJSON?
    let revision: Int?

}

// MARK: - Client

/// The settings reads and writes over the app's shared request rules.
extension HomeClient: PreferencesReading {
    func account(_ scope: ProfileScope) async throws -> AccountMe {
        try await get(
            SiloRequestURL.make(entryPoint: .accountMe, baseURL: scope.baseURL),
            scope: scope,
            decoding: AccountMe.self
        )
    }

    func systemInfo(_ scope: ProfileScope) async throws -> SystemInfo {
        let info = try await get(
            SiloRequestURL.make(entryPoint: .systemInfo, baseURL: scope.baseURL),
            scope: scope,
            decoding: SystemInfo.self
        )
        ServerDiagnosticStore.shared.record(apiMajor: info.apiMajor, serverVersion: info.serverVersion)
        return info
    }

    func settingsContract(_ scope: ProfileScope) async throws -> SettingsManifest {
        try await get(
            SiloRequestURL.make(entryPoint: .settingsContract, baseURL: scope.baseURL),
            scope: scope,
            decoding: SettingsManifest.self
        )
    }

    func effectiveSettings(_ scope: ProfileScope) async throws -> EffectiveSettings {
        try await get(
            SiloRequestURL.make(entryPoint: .settingsEffective, baseURL: scope.baseURL),
            scope: scope,
            decoding: EffectiveSettings.self
        )
    }

    /// `PUT /api/v2/settings/values/{key}?scope=<scopeName>` with `{value}`.
    func setSetting(
        key: String, value: PreferenceValue, scopeName: String, _ scope: ProfileScope
    ) async throws -> SettingValue {
        try await requireSubtitleFallbackSupport(for: key, scope)
        guard var wireValue = value.webJSON ?? (key == SubtitleFallbackSetting.key ? WebJSON.null : nil) else {
            throw SiloAPIError.malformedProblem(statusCode: 0)
        }
        if key == "ui.card_presentation" {
            guard case .string(let size) = value, ["compact", "standard", "large"].contains(size) else {
                throw SiloAPIError.malformedProblem(statusCode: 0)
            }
            wireValue = .object(["poster_size": .string(size), "caption": .string("title_metadata")])
        }
        return try await putSetting(key: key, wireValue: wireValue, scopeName: scopeName, scope)
    }

    func putSetting(
        key: String, wireValue: WebJSON, scopeName: String, _ scope: ProfileScope, libraryID: String? = nil
    ) async throws -> SettingValue {
        var components = URLComponents(
            url: SiloRequestURL.make(path: "/api/v2/settings/values/\(Self.settingKey(key))", baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "scope", value: scopeName)]
        if let libraryID { components?.queryItems?.append(URLQueryItem(name: "library_id", value: libraryID)) }
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try SiloDiagnostics.shared.encodeBody(
            SettingValueWrite(value: wireValue),
            method: "PUT", url: url, context: .profile(scope), operationName: "updateSettingValue"
        )
        return try await sendJSONRequest(request, scope: scope, decoding: SettingValue.self)
    }

    func requestsStatus(_ scope: ProfileScope) async throws -> RequestsStatus {
        try await get(
            SettingsRequestURL.requestStatus(baseURL: scope.baseURL),
            scope: scope, decoding: RequestsStatus.self, operationName: "getRequestStatus"
        )
    }

    func userLibraries(_ scope: ProfileScope) async throws -> UserLibraryCollection {
        try await get(
            SiloRequestURL.make(entryPoint: .userLibraries, baseURL: scope.baseURL),
            scope: scope, decoding: UserLibraryCollection.self, operationName: "listUserLibraries"
        )
    }

    /// `DELETE /api/v2/settings/values/{key}?scope=<scopeName>`: 204.
    func deleteSetting(key: String, scopeName: String, _ scope: ProfileScope) async throws {
        try await requireSubtitleFallbackSupport(for: key, scope)
        try await deleteSetting(key: key, scopeName: scopeName, scope, libraryID: nil)
    }

    func deleteSetting(key: String, scopeName: String, _ scope: ProfileScope, libraryID: String?) async throws {
        var components = URLComponents(
            url: SiloRequestURL.make(path: "/api/v2/settings/values/\(Self.settingKey(key))", baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "scope", value: scopeName)]
        if let libraryID { components?.queryItems?.append(URLQueryItem(name: "library_id", value: libraryID)) }
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        try await sendWithoutResponse(request, scope: scope)
    }

    /// A setting key is a path segment (`ui.theme`, `playback.subtitle_language`)
    /// and is escaped so no value can reach another route.
    private static func settingKey(_ key: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return key.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}

/// `updateSettingValue` body: `{ "value": … }`.
nonisolated struct SettingValueWrite: Encodable, Equatable, Sendable {
    let value: WebJSON
}
