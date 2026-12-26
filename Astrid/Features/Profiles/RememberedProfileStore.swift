//
//  RememberedProfileStore.swift
//  Astrid
//

import Foundation

/// The profile this Mac was last watching as on a server, remembered across
/// launches so the app can still open that profile's Home when the server is
/// unreachable at launch.
///
/// Only the profile's public, local description is kept (id, name, photo,
/// PIN flag, child/primary flags): never a credential or a profile token. A
/// PIN-locked profile is not entered from this record — its PIN can only be
/// checked by the server — so it is never used to bypass the picker.
nonisolated struct RememberedProfileStore: Sendable {
    static let keyPrefix = "rememberedProfile."

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// A remembered profile as stored: the profile photo keeps its raw form
    /// (`silo-avatar:` for a relative path) so it resolves exactly as the
    /// decoder resolves a server's `avatar_url`.
    private struct Stored: Codable {
        let id: String
        let name: String
        let avatarURL: String?
        let isUpload: Bool?
        let hasPIN: Bool
        let isChild: Bool
        let isPrimary: Bool
    }

    private func key(for serverKey: String) -> String {
        Self.keyPrefix + serverKey
    }

    /// Remembers the profile a server was last used with.
    func save(_ profile: AccountProfile, forServerKey serverKey: String) {
        let stored = Stored(
            id: profile.id,
            name: profile.name,
            avatarURL: profile.avatarURL.map { url in
                // Offline thumbnails need the revision, never the temporary signature.
                guard ArtworkURLResolver.isSignedPreset(url) else { return url.absoluteString }
                return String(url.absoluteString.prefix { $0 != "?" })
            },
            isUpload: profile.isUpload,
            hasPIN: profile.hasPIN,
            isChild: profile.isChild,
            isPrimary: profile.isPrimary)
        guard let data = try? JSONEncoder().encode(stored) else { return }
        defaults.set(data, forKey: key(for: serverKey))
    }

    /// The remembered profile for a server, or nil when none is stored.
    func profile(forServerKey serverKey: String) -> AccountProfile? {
        guard let data = defaults.data(forKey: key(for: serverKey)),
              let stored = try? JSONDecoder().decode(Stored.self, from: data) else { return nil }
        return AccountProfile(
            id: stored.id,
            name: stored.name,
            avatarURL: Self.decodeAvatar(stored.avatarURL),
            hasPIN: stored.hasPIN,
            isChild: stored.isChild,
            isPrimary: stored.isPrimary, isUpload: stored.isUpload ?? false)
    }

    /// Forgets the remembered profile for a server (sign-out).
    func remove(forServerKey serverKey: String) {
        defaults.removeObject(forKey: key(for: serverKey))
    }

    /// The same `avatar_url` reading the profile decoder applies: a relative
    /// path carries the internal `silo-avatar:` marker; an absolute http(s)
    /// URL is kept; anything else is no photo.
    private static func decodeAvatar(_ raw: String?) -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        if raw.hasPrefix("silo-avatar:") { return URL(string: raw) }
        if raw.hasPrefix("/") { return URL(string: "silo-avatar:\(raw)") }
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { return nil }
        return url
    }
}
