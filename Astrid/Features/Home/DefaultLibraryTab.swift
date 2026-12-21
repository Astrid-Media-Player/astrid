//
//  DefaultLibraryTab.swift
//  Astrid
//

import Foundation

/// The tab a media library opens on when entered through normal navigation.
nonisolated enum DefaultLibraryTab: String, CaseIterable, Equatable, Sendable {
    case recommended
    case library
    case collections

    /// Existing users keep opening libraries on Recommended.
    static let fallback: DefaultLibraryTab = .recommended

    /// The tab to open for a stored preference. Recommended and Library are
    /// always part of a Silo library page; Collections is only available when
    /// the server and acting profile report collections as supported and
    /// allowed (`getCollectionCapabilities`). An unavailable Collections
    /// preference falls back to Library rather than navigating to a tab the
    /// viewer cannot use.
    static func resolve(
        _ preference: DefaultLibraryTab,
        collectionsAvailable: Bool
    ) -> DefaultLibraryTab {
        if preference == .collections, !collectionsAvailable { return .library }
        return preference
    }
}

/// The server, account and profile a client-side preference belongs to.
/// Matches the scope of Astrid's other profile-local preferences (such as the
/// sidebar arrangement): profile ids are only unique within an account, and
/// two servers can share account or profile ids.
nonisolated struct DefaultLibraryTabScope: Equatable, Sendable {
    let server: String
    let account: String
    let profile: String
}

/// Stores the default library tab locally on this Mac, scoped to the
/// authenticated server, account and acting profile. It is a client-side
/// browsing preference, never written to Silo's server settings.
nonisolated struct DefaultLibraryTabStore: Sendable {
    static let keyPrefix = "astrid.defaultLibraryTab.v1"

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The UserDefaults key for one server/account/profile scope, or nil when
    /// any scope member is missing.
    static func key(for scope: DefaultLibraryTabScope) -> String? {
        guard !scope.server.isEmpty, !scope.account.isEmpty, !scope.profile.isEmpty else {
            return nil
        }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let parts = [scope.server, scope.account, scope.profile].map {
            $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0
        }
        return ([keyPrefix] + parts).joined(separator: ":")
    }

    /// The stored tab for the scope, or nil when the user has not chosen one
    /// (or the stored value is unrecognized).
    func storedTab(for scope: DefaultLibraryTabScope) -> DefaultLibraryTab? {
        guard let key = Self.key(for: scope), let raw = defaults.string(forKey: key) else {
            return nil
        }
        return DefaultLibraryTab(rawValue: raw)
    }

    /// The effective stored preference, defaulting to Recommended.
    func tab(for scope: DefaultLibraryTabScope) -> DefaultLibraryTab {
        storedTab(for: scope) ?? .fallback
    }

    func save(_ tab: DefaultLibraryTab, for scope: DefaultLibraryTabScope) {
        guard let key = Self.key(for: scope) else { return }
        defaults.set(tab.rawValue, forKey: key)
    }

    func remove(for scope: DefaultLibraryTabScope) {
        guard let key = Self.key(for: scope) else { return }
        defaults.removeObject(forKey: key)
    }
}
