//
//  DownloadDirectoryMigrator.swift
//  Astrid
//
//  Moves Astrid's managed download directories to a newly chosen folder.
//  Only recognized profile/download hash directories are copied; unrelated
//  files in either folder are never touched. Copies are staged and verified
//  before they become visible in the destination, and the old folder remains
//  authoritative until the new preference is saved.
//

import Foundation

nonisolated struct DownloadDirectoryMigrator: Sendable {
    struct Progress: Sendable {
        let copiedBytes: Int64
        let totalBytes: Int64

        var fraction: Double {
            guard totalBytes > 0 else { return 0 }
            return min(1, max(0, Double(copiedBytes) / Double(totalBytes)))
        }
    }

    struct Snapshot: Sendable {
        let count: Int
        let bytes: Int64
        let hasDownloads: Bool
    }

    struct Plan: Sendable {
        let sourceRoot: URL
        let destinationRoot: URL
        let managedDirectories: [String]
        let createdDestinationDirectories: [String]
    }

    enum MigrationError: LocalizedError, Equatable {
        case sameLocation
        case overlappingLocations
        case destinationConflict(String)
        case copyFailed(String)
        case verificationFailed(String)
        case insufficientSpace

        var errorDescription: String? {
            switch self {
            case .sameLocation:
                return "That folder is already the download location."
            case .overlappingLocations:
                return "Choose a folder that isn't inside the current download folder."
            case .destinationConflict:
                return "The new folder already contains downloads with the same names. Choose an empty folder or keep the current location."
            case .copyFailed:
                return "The downloads could not be moved. They are still in the current folder."
            case .verificationFailed:
                return "The moved downloads could not be verified. They are still in the current folder."
            case .insufficientSpace:
                return "There isn't enough space in the new folder. Your downloads are still in the current folder."
            }
        }
    }

    static let chunkSize = 4 * 1024 * 1024
    private static let stagingPrefix = ".astrid-migration-"

    /// Relative paths (`profile-key/dl-key`) of every managed download in a
    /// library root. Unknown files and folders are ignored. A folder that
    /// exists but cannot be listed is an error: treating it as empty would let
    /// a move finish while leaving its downloads behind.
    static func managedDownloadDirectories(in root: URL) throws -> [String] {
        let manager = FileManager.default
        guard manager.fileExists(atPath: root.path) else { return [] }
        let profiles = try manager.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles])
        var result: [String] = []
        for profile in profiles.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard isValidManagedDirectory(profile, prefix: "profile-") else { continue }
            let downloads = try manager.contentsOfDirectory(
                at: profile, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles])
            for download in downloads.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard isValidManagedDirectory(download, prefix: "dl-") else { continue }
                result.append("\(profile.lastPathComponent)/\(download.lastPathComponent)")
            }
        }
        return result
    }

    static func snapshot(in root: URL) throws -> Snapshot {
        let directories = try managedDownloadDirectories(in: root)
        var bytes: Int64 = 0
        for relative in directories {
            bytes += treeBytes(at: root.appendingPathComponent(relative, isDirectory: true))
        }
        return Snapshot(count: directories.count, bytes: bytes, hasDownloads: !directories.isEmpty)
    }

    private struct PendingCopy {
        let relative: String
        let staged: URL
        let final: URL
    }

    private struct CopyContext: Sendable {
        let sourceRoot: URL
        let staging: URL
        let destination: URL
        let totalBytes: Int64
        let progress: @Sendable (Progress) async -> Void
    }

    static func migrate(
        from sourceRoot: URL,
        to destinationRoot: URL,
        availableCapacityProvider: @escaping @Sendable (URL) -> Int64? = {
            DownloadDirectoryMigrator.availableCapacity(at: $0)
        },
        progress: @escaping @Sendable (Progress) async -> Void
    ) async throws -> Plan {
        let roots = try validatedRoots(from: sourceRoot, to: destinationRoot)
        let source = roots.0
        let destination = roots.1
        let relativeDirectories: [String]
        do {
            relativeDirectories = try managedDownloadDirectories(in: source)
        } catch {
            throw MigrationError.copyFailed("source")
        }
        let totalBytes = relativeDirectories.reduce(Int64(0)) { partial, relative in
            partial + treeBytes(at: source.appendingPathComponent(relative, isDirectory: true))
        }
        try ensureDestination(destination)
        cleanupStaleStaging(in: destination)
        if totalBytes > 0, let available = availableCapacityProvider(destination) {
            let margin = min(64 * 1024 * 1024, max(1024 * 1024, totalBytes / 20))
            guard available >= totalBytes + margin else { throw MigrationError.insufficientSpace }
        }
        guard !relativeDirectories.isEmpty else {
            return Plan(
                sourceRoot: source, destinationRoot: destination, managedDirectories: [],
                createdDestinationDirectories: [])
        }
        let staging = destination.appendingPathComponent(
            "\(stagingPrefix)\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: staging, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        } catch {
            throw MigrationError.copyFailed("staging")
        }
        do {
            await progress(Progress(copiedBytes: 0, totalBytes: totalBytes))
            var copiedBytes: Int64 = 0
            var pendingCopies: [PendingCopy] = []
            for relative in relativeDirectories {
                let context = CopyContext(
                    sourceRoot: source, staging: staging, destination: destination,
                    totalBytes: totalBytes, progress: progress)
                let result = try await prepareDownloadCopy(
                    relative, context: context, copiedBytes: copiedBytes)
                copiedBytes = result.copiedBytes
                if let copy = result.copy { pendingCopies.append(copy) }
            }
            let created = try moveIntoPlace(pendingCopies, destination: destination)
            try? FileManager.default.removeItem(at: staging)
            return Plan(
                sourceRoot: source, destinationRoot: destination,
                managedDirectories: relativeDirectories,
                createdDestinationDirectories: created)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            if let migrationError = error as? MigrationError { throw migrationError }
            throw MigrationError.copyFailed("migration")
        }
    }

    private static func validatedRoots(from sourceRoot: URL, to destinationRoot: URL) throws -> (URL, URL) {
        let source = sourceRoot.standardizedFileURL.resolvingSymlinksInPath()
        let destination = destinationRoot.standardizedFileURL.resolvingSymlinksInPath()
        guard source.path != destination.path else { throw MigrationError.sameLocation }
        let sourcePrefix = source.path.hasSuffix("/") ? source.path : source.path + "/"
        let destinationPrefix = destination.path.hasSuffix("/") ? destination.path : destination.path + "/"
        guard !sourcePrefix.hasPrefix(destinationPrefix),
              !destinationPrefix.hasPrefix(sourcePrefix) else {
            throw MigrationError.overlappingLocations
        }
        return (source, destination)
    }

    private static func prepareDownloadCopy(
        _ relative: String, context: CopyContext, copiedBytes: Int64
    ) async throws -> (copy: PendingCopy?, copiedBytes: Int64) {
        let sourceDirectory = context.sourceRoot.appendingPathComponent(relative, isDirectory: true)
        let finalDirectory = context.destination.appendingPathComponent(relative, isDirectory: true)
        if FileManager.default.fileExists(atPath: finalDirectory.path) {
            guard directoriesMatch(sourceDirectory, finalDirectory) else {
                throw MigrationError.destinationConflict(relative)
            }
            let next = copiedBytes + treeBytes(at: sourceDirectory)
            await context.progress(Progress(copiedBytes: next, totalBytes: context.totalBytes))
            return (nil, next)
        }
        let stagedDirectory = context.staging.appendingPathComponent(relative, isDirectory: true)
        var next = copiedBytes
        try await copyTree(
            from: sourceDirectory, to: stagedDirectory, completed: &next,
            totalBytes: context.totalBytes
        ) { value in
            await context.progress(Progress(copiedBytes: value, totalBytes: context.totalBytes))
        }
        guard directoriesMatch(sourceDirectory, stagedDirectory) else {
            throw MigrationError.verificationFailed(relative)
        }
        return (PendingCopy(relative: relative, staged: stagedDirectory, final: finalDirectory), next)
    }

    private static func moveIntoPlace(
        _ copies: [PendingCopy], destination: URL
    ) throws -> [String] {
        var created: [String] = []
        for copy in copies {
            let parent = copy.final.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: parent, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            do {
                try FileManager.default.moveItem(at: copy.staged, to: copy.final)
                created.append(copy.relative)
            } catch {
                for relative in created {
                    try? FileManager.default.removeItem(
                        at: destination.appendingPathComponent(relative, isDirectory: true))
                }
                throw MigrationError.copyFailed(copy.relative)
            }
        }
        return created
    }

    /// Removes the migrated source directories after the preference switch
    /// succeeded. Unknown files in the old root are preserved.
    static func cleanupSources(_ plan: Plan) {
        let manager = FileManager.default
        var profileFolders = Set<URL>()
        for relative in plan.managedDirectories {
            let url = plan.sourceRoot.appendingPathComponent(relative, isDirectory: true)
            profileFolders.insert(url.deletingLastPathComponent())
            try? manager.removeItem(at: url)
        }
        for profile in profileFolders {
            if let remaining = try? manager.contentsOfDirectory(atPath: profile.path), remaining.isEmpty {
                try? manager.removeItem(at: profile)
            }
        }
    }

    /// Removes destination directories created by a failed preference save,
    /// leaving any copies that predated this run untouched.
    static func rollback(_ plan: Plan) {
        let manager = FileManager.default
        var profileFolders = Set<URL>()
        for relative in plan.createdDestinationDirectories {
            let url = plan.destinationRoot.appendingPathComponent(relative, isDirectory: true)
            profileFolders.insert(url.deletingLastPathComponent())
            try? manager.removeItem(at: url)
        }
        for profile in profileFolders {
            if let remaining = try? manager.contentsOfDirectory(atPath: profile.path), remaining.isEmpty {
                try? manager.removeItem(at: profile)
            }
        }
    }

    /// Removes staging directories left by an interrupted copy. Only Astrid's
    /// own hidden migration prefix is touched; the old library remains intact.
    static func cleanupStaleStaging(in destination: URL) {
        let manager = FileManager.default
        guard let entries = try? manager.contentsOfDirectory(
            at: destination, includingPropertiesForKeys: [.isDirectoryKey], options: []
        ) else { return }
        for entry in entries where entry.lastPathComponent.hasPrefix(stagingPrefix) {
            try? manager.removeItem(at: entry)
        }
    }

    static func availableCapacity(at url: URL) -> Int64? {
        let manager = FileManager.default
        var probe = url
        while !manager.fileExists(atPath: probe.path), probe.path != "/" {
            probe = probe.deletingLastPathComponent()
        }
        guard let values = try? probe.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey
        ]) else { return nil }
        if let important = values.volumeAvailableCapacityForImportantUsage, important >= 0 {
            return Int64(important)
        }
        if let available = values.volumeAvailableCapacity, available >= 0 {
            return Int64(available)
        }
        return nil
    }

    private static func ensureDestination(_ destination: URL) throws {
        do {
            try FileManager.default.createDirectory(
                at: destination, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        } catch {
            throw MigrationError.copyFailed("destination")
        }
    }

}
