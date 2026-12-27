import Foundation
import Testing

@testable import Astrid

/// Silo registers downloads against the device id, so losing it detaches them.
struct PlaybackDeviceIdentityTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private let suite = "astrid-identity-\(UUID().uuidString)"

    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        try body(defaults)
    }

    @Test
    func anExistingInstallationKeepsItsIDWhenTheFileIsLost() throws {
        try withDefaults { defaults in
            PlaybackDeviceIdentity.write("astrid-original", in: directory)
            #expect(PlaybackDeviceIdentity.resolve(in: directory, defaults: defaults) == "astrid-original")
            try FileManager.default.removeItem(at: directory)
            #expect(PlaybackDeviceIdentity.resolve(in: directory, defaults: defaults) == "astrid-original")
            #expect(PlaybackDeviceIdentity.stored(in: directory) == "astrid-original")
        }
    }

    @Test
    func anUnreadableFileIsNeverOverwritten() throws {
        try withDefaults { defaults in
            PlaybackDeviceIdentity.write("astrid-original", in: directory)
            let path = PlaybackDeviceIdentity.fileURL(in: directory).path
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path)
            let temporary = PlaybackDeviceIdentity.resolve(in: directory, defaults: defaults)
            #expect(PlaybackDeviceIdentity.resolve(in: directory, defaults: defaults) == temporary)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
            #expect(PlaybackDeviceIdentity.resolve(in: directory, defaults: defaults) == "astrid-original")
        }
    }

    @Test
    func aFailedWriteStillYieldsOneID() throws {
        try withDefaults { defaults in
            // A file where the folder should be makes every write fail.
            try Data().write(to: directory)
            let first = PlaybackDeviceIdentity.resolve(in: directory, defaults: defaults)
            #expect(PlaybackDeviceIdentity.resolve(in: directory, defaults: defaults) == first)
        }
    }
}
