//
//  FileCredentialStoreTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// Legacy session files from earlier releases.
struct FileCredentialStoreTests {
    private let serverKey = "http://10.10.0.2:8090"

    /// A fresh directory per test, so nothing touches the real container.
    private func makeStore() throws -> (FileCredentialStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("astrid-store-\(UUID().uuidString)", isDirectory: true)
        return (FileCredentialStore(directory: directory), directory)
    }

    @Test
    func aSavedSessionComesBack() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let credentials = StoredCredentials(accessToken: "acc", refreshToken: "ref", account: nil)

        try store.save(credentials, for: serverKey)

        #expect(try store.credentials(for: serverKey) == credentials)
    }

    @Test
    func aServerWithNoSessionHoldsNone() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(try store.credentials(for: serverKey) == nil)
    }

    @Test
    func savingReplacesTheSession() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        try store.save(StoredCredentials(accessToken: "a1", refreshToken: "r1", account: nil), for: serverKey)
        try store.save(StoredCredentials(accessToken: "a2", refreshToken: "r2", account: nil), for: serverKey)

        let stored = try store.credentials(for: serverKey)
        #expect(stored?.accessToken == "a2")
        #expect(stored?.refreshToken == "r2")
    }

    @Test
    func signingOutRemovesTheSession() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        try store.save(StoredCredentials(accessToken: "a", refreshToken: "r", account: nil), for: serverKey)

        try store.remove(for: serverKey)

        #expect(try store.credentials(for: serverKey) == nil)
    }

    /// Removing something that is not there is not an error: sign-out runs
    /// whether or not a session was stored.
    @Test
    func removingAnAbsentSessionIsFine() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        try store.remove(for: serverKey)
    }

    /// Only the owner can read the file, and only the owner can enter its
    /// directory.
    @Test
    func theSessionFileIsOwnerOnly() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        try store.save(StoredCredentials(accessToken: "a", refreshToken: "r", account: nil), for: serverKey)

        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        let file = try #require(files.first)
        let attributes = try FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent(file).path)
        let permissions = try #require(attributes[.posixPermissions] as? NSNumber)
        #expect(permissions.intValue & 0o777 == 0o600, "the session file is readable only by its owner")

        let directoryAttributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        let directoryPermissions = try #require(directoryAttributes[.posixPermissions] as? NSNumber)
        #expect(directoryPermissions.intValue & 0o777 == 0o700)
    }

    /// Two servers never share one file, whatever their keys look like.
    @Test
    func eachServerHasItsOwnSessionFile() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        try store.save(StoredCredentials(accessToken: "a", refreshToken: "r", account: nil), for: serverKey)
        try store.save(StoredCredentials(accessToken: "b", refreshToken: "s", account: nil), for: "https://other.test")

        #expect(try store.credentials(for: serverKey)?.accessToken == "a")
        #expect(try store.credentials(for: "https://other.test")?.accessToken == "b")
        // A key containing a slash must not create a nested path.
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(files.count == 2)
    }

    @Test
    func failedMigrationRetainsTheOnlyRecoverableCopy() throws {
        let (legacy, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let old = StoredCredentials(accessToken: "a", refreshToken: "r")
        try legacy.save(old, for: serverKey)
        let store = MigratingCredentials(destination: UnwritableStore(), legacy: legacy)
        #expect(throws: CredentialStoreError.unwritable) { try store.credentials(for: serverKey) }
        #expect(try legacy.credentials(for: serverKey) == old)
    }

    @Test
    func migrationMovesOnlyTheSelectedServerAndNeverOverwritesARotatedToken() throws {
        let (legacy, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = StubCredentialStore()
        let store = MigratingCredentials(destination: destination, legacy: legacy)
        let old = StoredCredentials(accessToken: "a", refreshToken: "r")
        let rotated = StoredCredentials(accessToken: "b", refreshToken: "s")
        try legacy.save(old, for: serverKey)
        try legacy.save(old, for: "other")
        #expect(try store.credentials(for: serverKey) == old)
        #expect(try legacy.credentials(for: serverKey) == nil)
        #expect(try legacy.credentials(for: "other") == old)
        try destination.save(rotated, for: "other")
        #expect(try store.credentials(for: "other") == rotated)
        #expect(try legacy.credentials(for: "other") == nil)
    }

    @Test
    func corruptLegacySessionIsDiscardedSoSignInCanStartAgain() throws {
        let (legacy, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        try legacy.save(StoredCredentials(accessToken: "a", refreshToken: "r"), for: serverKey)
        try Data("{not a session".utf8).write(to: legacy.fileURL(for: serverKey))
        let destination = StubCredentialStore()
        let store = MigratingCredentials(destination: destination, legacy: legacy)

        #expect(try store.credentials(for: serverKey) == nil)
        #expect(!FileManager.default.fileExists(atPath: legacy.fileURL(for: serverKey).path))

        let fresh = StoredCredentials(accessToken: "new", refreshToken: "fresh")
        try store.save(fresh, for: serverKey)
        #expect(try store.credentials(for: serverKey) == fresh)
    }
}

private nonisolated struct UnwritableStore: CredentialStoring {
    func credentials(for serverKey: String) throws -> StoredCredentials? { nil }
    func save(_ credentials: StoredCredentials, for serverKey: String) throws { throw CredentialStoreError.unwritable }
    func remove(for serverKey: String) throws { throw CredentialStoreError.unwritable }
}

// Only tests write fixtures in the legacy on-disk format.
private extension FileCredentialStore {
    func save(_ credentials: StoredCredentials, for serverKey: String) throws {
        try createDirectoryIfNeeded()
        let data = try JSONEncoder().encode(credentials)
        let url = fileURL(for: serverKey)
        // Written to a temporary neighbour first and then renamed, so a crash
        // mid-write never leaves a half-written session behind.
        let temporary = url.appendingPathExtension("writing")
        do {
            try data.write(to: temporary, options: [.atomic, .completeFileProtection])
            try setOwnerOnlyPermissions(temporary)
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
            try setOwnerOnlyPermissions(url)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw CredentialStoreError.unwritable
        }
    }

    private func createDirectoryIfNeeded() throws {
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            throw CredentialStoreError.unwritable
        }
    }

    /// Owner read and write only.
    private func setOwnerOnlyPermissions(_ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
