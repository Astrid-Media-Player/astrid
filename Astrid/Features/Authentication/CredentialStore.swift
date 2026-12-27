//
//  CredentialStore.swift
//  Astrid
//

import Foundation
import Security

/// A token pair kept for one saved server, never returned in a log or a view.
///
/// The account travels with it because a session restored on the next launch
/// needs to know whose it is, and the account is public information.
nonisolated struct StoredCredentials: Codable, Equatable, Sendable {
    let accessToken: String
    let refreshToken: String
    var account: SignedInAccount?
}

/// Where a signed-in session's tokens live.
nonisolated protocol CredentialStoring: Sendable {
    func credentials(for serverKey: String) throws -> StoredCredentials?
    func save(_ credentials: StoredCredentials, for serverKey: String) throws
    func remove(for serverKey: String) throws
}

/// Reads and removes legacy sessions. Only the Keychain accepts new sessions.
nonisolated struct FileCredentialStore: Sendable {
    /// The directory holding the session files. Created on demand.
    let directory: URL

    /// - Parameter directory: defaults to `Application Support/Astrid/Sessions`
    ///   inside the app's container. Injectable so tests never touch the real
    ///   one.
    init(directory: URL? = nil) {
        self.directory = directory ?? Self.defaultDirectory
    }

    /// The app's own container, which the sandbox allows and other apps cannot
    /// reach.
    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Astrid/Sessions", isDirectory: true)
    }

    func credentials(for serverKey: String) throws -> StoredCredentials? {
        let url = fileURL(for: serverKey)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try JSONDecoder().decode(StoredCredentials.self, from: Data(contentsOf: url))
        } catch {
            // A file that cannot be read is no session: the person signs in
            // again rather than being shown a broken one.
            throw CredentialStoreError.unreadable
        }
    }

    func remove(for serverKey: String) throws {
        let url = fileURL(for: serverKey)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            throw CredentialStoreError.unwritable
        }
    }

    // MARK: - Private

    /// One file per server, named by a digest of its key: a server key is a
    /// URL, which is not a safe file name and can contain a slash.
    func fileURL(for serverKey: String) -> URL {
        let digest = serverKey.data(using: .utf8).map { String($0.base64EncodedString()) } ?? "server"
        let safe = digest
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "=", with: "")
        return directory.appendingPathComponent("\(safe).json", isDirectory: false)
    }

}

/// A storage failure, reported without its internals.
nonisolated enum CredentialStoreError: Error, Equatable, Sendable {
    /// The stored file exists but is not what Astrid wrote.
    case unreadable
    /// The file could not be written or removed.
    case unwritable
}

nonisolated struct KeychainCredentials: CredentialStoring {

    private func query(_ key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: AppIdentity.current.credentialService,
            kSecAttrAccount as String: key
        ]
    }

    func credentials(for serverKey: String) throws -> StoredCredentials? {
        var lookup = query(serverKey)
        lookup[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw CredentialStoreError.unreadable }
        do {
            return try JSONDecoder().decode(StoredCredentials.self, from: data)
        } catch {
            // Unreadable authentication state is no session. The item stays
            // until the next sign-in replaces it, so a newer build's session
            // survives an older build that cannot decode it.
            AstridDiagnosticIssueLog.shared.record(.credentialStorageFailure)
            return nil
        }
    }

    func save(_ credentials: StoredCredentials, for serverKey: String) throws {
        var item = query(serverKey)
        let data = try JSONEncoder().encode(credentials)
        var status = SecItemUpdate(item as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            item[kSecValueData as String] = data
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw CredentialStoreError.unwritable }
    }

    func remove(for serverKey: String) throws {
        let status = SecItemDelete(query(serverKey) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw CredentialStoreError.unwritable }
    }
}

/// Migrate one address at a time. Never discard a legacy session before
/// the Keychain confirms that it holds a copy.
nonisolated struct MigratingCredentials: CredentialStoring {
    var destination: any CredentialStoring = KeychainCredentials()
    var legacy = FileCredentialStore()

    func credentials(for serverKey: String) throws -> StoredCredentials? {
        if let current = try destination.credentials(for: serverKey) {
            retireLegacyCopy(for: serverKey)
            return current
        }
        do {
            guard let stored = try legacy.credentials(for: serverKey) else { return nil }
            try save(stored, for: serverKey)
            return stored
        } catch CredentialStoreError.unreadable {
            // A corrupt legacy file cannot be recovered. Discard the old
            // plaintext copy and let the person sign in again.
            try? legacy.remove(for: serverKey)
            return nil
        }
    }

    func save(_ credentials: StoredCredentials, for serverKey: String) throws {
        try destination.save(credentials, for: serverKey)
        retireLegacyCopy(for: serverKey)
    }

    /// The Keychain already holds the session, so a leftover file must not make
    /// it unusable. The next read tries the removal again.
    private func retireLegacyCopy(for serverKey: String) {
        do {
            try legacy.remove(for: serverKey)
        } catch {
            AstridDiagnosticIssueLog.shared.record(.credentialStorageFailure)
        }
    }

    func remove(for serverKey: String) throws {
        try legacy.remove(for: serverKey)
        try destination.remove(for: serverKey)
    }
}
