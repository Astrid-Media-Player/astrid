//
//  PlaybackDeviceIdentity.swift
//  Astrid
//

import Foundation

/// The stable device id playback identifies itself by.
///
/// `X-Silo-Device-Id` is what a learned bandwidth limit is kept against
/// (protocol §"Buffering quality"): a request without one neither records nor
/// applies a limit. It also registers the device for a start, so it must be
/// stable across launches and distinct per installation.
///
/// Stored as a file in the app's container, not the Keychain: it is not a
/// credential and survives ad-hoc rebuilds without a Keychain prompt. The file
/// is owner-only inside the sandbox.
nonisolated enum PlaybackDeviceIdentity {
    /// What the device calls itself to the server, alongside the id.
    static var name: String {
        "\(Host.current().localizedName ?? "Mac") (Astrid)"
    }
    static let platform = "macOS"

    /// The id, created on first use and kept thereafter.
    static var id: String {
        stored() ?? {
            let created = "astrid-" + UUID().uuidString.lowercased()
            write(created)
            return created
        }()
    }

    /// Where the id lives. Injectable so a test never touches the real file.
    static func fileURL(in directory: URL? = nil) -> URL {
        let base = directory ?? defaultDirectory
        return base.appendingPathComponent("device-id", isDirectory: false)
    }

    /// The app's own container, which the sandbox allows and other apps cannot
    /// reach.
    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Astrid/Playback", isDirectory: true)
    }

    /// Reads a stored id, if one exists and is usable.
    static func stored(in directory: URL? = nil) -> String? {
        let url = fileURL(in: directory)
        guard let data = try? Data(contentsOf: url),
              let value = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else {
            return nil
        }
        return value
    }

    /// Writes an id, with the directory and file readable only by this user.
    static func write(_ value: String, in directory: URL? = nil) {
        let url = fileURL(in: directory)
        let manager = FileManager.default
        try? manager.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try? Data(value.utf8).write(to: url, options: [.atomic])
        try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
