//
//  WebSessionController+DownloadStorage.swift
//  Astrid
//
//  Choosing and migrating the managed download folder. The React settings
//  screen only asks for the picker and confirms the migration; the native
//  controller owns folder access, the security-scoped bookmark, file moves,
//  progress events and the preference that makes the folder persist.
//

import AppKit
import Foundation
import SwiftData

nonisolated struct PendingDownloadDirectory: Sendable {
    let url: URL
    let bookmark: Data?
    let scoped: Bool
    let isDefault: Bool
}

extension WebSessionController {
    /// The store currently used for the acting library. Tests inject
    /// `downloadsStore`; production resolves the persisted bookmark or the
    /// default Application Support/Astrid/Downloads folder.
    func activeDownloadStore() -> OfflineDownloadStore {
        if let downloadsStore { return downloadsStore }
        if let productionDownloadStore { return productionDownloadStore }
        let resolved = OfflineDownloadStore(root: resolveDownloadStorageRoot())
        productionDownloadStore = resolved
        return resolved
    }

    var defaultDownloadDirectoryURL: URL {
        (downloadsDefaultDirectoryOverride ?? OfflineDownloadStore.defaultRoot).standardizedFileURL
    }

    func downloadsLibraryState(_ manager: DownloadManager) -> WebDownloadsLibraryState {
        let root = activeDownloadStore().root.standardizedFileURL
        return WebDownloadsLibraryState(
            manager,
            downloadDirectory: root.path,
            downloadDirectoryIsDefault: root.path == defaultDownloadDirectoryURL.path,
            migration: downloadDirectoryMigration)
    }

    private func resolveDownloadStorageRoot() -> URL {
        resolveStoredDownloadRoot() ?? defaultDownloadDirectoryURL
    }

    /// The custom folder saved in preferences, or nil when the default is in
    /// use. A resolved bookmark is preferred so a remounted external drive gets
    /// its new mount path instead of a stale path string.
    func resolveStoredDownloadRoot() -> URL? {
        let preference: DownloadStoragePreference?
        do {
            preference = try modelContext.fetch(FetchDescriptor<DownloadStoragePreference>()).first
        } catch {
            AstridPersistenceDiagnostics.recordReadFailure(
                error, operation: "downloadStorage.fetch",
                storeURL: AstridPersistence.storeURL(for: modelContext.container))
            return nil
        }
        if let preference, let bookmark = preference.bookmark, let resolved = resolveBookmark(bookmark) {
            if resolved.isStale { renewBookmark(for: resolved.url, in: preference) }
            return resolved.url
        }
        if let path = preference?.directoryPath, !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        }
        return nil
    }

    /// macOS marks a bookmark stale when the folder moved or the system can no
    /// longer vouch for it. It works once more; without a replacement a later
    /// launch would lose access to the library.
    private func renewBookmark(for url: URL, in preference: DownloadStoragePreference) {
        do {
            preference.bookmark = try url.bookmarkData(
                options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
            preference.directoryPath = url.path
            modelContext.saveReportingFailure(
                operation: "downloadStorage.renewBookmark",
                storeURL: AstridPersistence.storeURL(for: modelContext.container))
        } catch {
            AstridPersistenceDiagnostics.recordSaveFailure(error, operation: "downloadStorage.renewBookmark")
        }
    }

    private func resolveBookmark(_ data: Data) -> (url: URL, isStale: Bool)? {
        var stale = false
        guard let url = try? URL(
            resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else { return nil }
        let standardized = url.standardizedFileURL
        if activeDownloadDirectoryScopeURL?.standardizedFileURL != standardized {
            activeDownloadDirectoryScopeURL?.stopAccessingSecurityScopedResource()
            activeDownloadDirectoryScopeURL = standardized.startAccessingSecurityScopedResource()
                ? standardized
                : nil
        }
        return (standardized, stale)
    }

    private func updateActiveDownloadStore(root: URL) {
        let store = OfflineDownloadStore(root: root)
        if downloadsStore != nil {
            downloadsStore = store
        } else {
            productionDownloadStore = store
        }
    }

    /// A folder move cannot preserve files while the current folder is
    /// unreachable; wait for the drive to reconnect rather than losing track of
    /// existing downloads.
    private func ensureCurrentStorageCanChange() throws {
        try requireDownloadsSettled()
        if let manager = makeDownloadsManagerIfNeeded(),
           !manager.isStorageAvailable, manager.records.contains(where: { !$0.pendingDelete }) {
            throw WebBridgeError(
                .internalError,
                L10n.string(
                    "The current download folder is unavailable. Reconnect the drive before changing the folder."))
        }
    }

    var isMovingDownloads: Bool { downloadDirectoryMigration?.state == "running" }

    /// While the library is being copied, nothing may start another move, delete
    /// or re-download files, or switch to a server whose library would still
    /// point at the old folder.
    func requireDownloadsSettled() throws {
        guard !isMovingDownloads else {
            throw WebBridgeError(
                .internalError,
                L10n.string("Your downloads are being moved. Try again when the move finishes."))
        }
    }

    /// What a move away from `root` would carry.
    private func downloadSnapshot(in root: URL) throws -> DownloadDirectoryMigrator.Snapshot {
        do {
            return try DownloadDirectoryMigrator.snapshot(in: root)
        } catch {
            throw WebBridgeError(
                .internalError,
                L10n.string("The current download folder couldn't be read. Check its permissions and try again."))
        }
    }

    func handleDownloadsChooseDirectory(
        _ payload: [String: WebJSON]?
    ) async throws -> WebDownloadDirectoryChoice {
        _ = try Self.validateObject(payload ?? [:], allowed: [])
        try ensureCurrentStorageCanChange()
        clearPendingDownloadDirectory()
        if downloadDirectoryMigration != nil {
            downloadDirectoryMigration = nil
            notifyDownloadDirectoryChanged()
        }
        let picked: URL?
        if let downloadsDirectoryPicker {
            picked = await downloadsDirectoryPicker()
        } else {
            picked = presentDownloadFolderPanel()
        }
        guard let picked else {
            return WebDownloadDirectoryChoice(
                cancelled: true, path: nil, existingDownloadCount: 0, existingBytes: 0,
                isDefault: false)
        }
        let destination = picked.standardizedFileURL
        let current = activeDownloadStore().root.standardizedFileURL
        guard destination.path != current.path else {
            throw WebBridgeError(
                .internalError, L10n.string("That folder is already the download location."))
        }
        do {
            try FileManager.default.createDirectory(
                at: destination, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        } catch {
            throw WebBridgeError(
                .internalError,
                L10n.string("Astrid couldn't use that folder. Choose another folder and try again."))
        }
        let bookmark: Data
        do {
            bookmark = try destination.bookmarkData(
                options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        } catch {
            throw WebBridgeError(
                .internalError,
                L10n.string(
                    "Astrid couldn't keep access to that folder. Choose it again or pick another folder."))
        }
        let scoped = destination.startAccessingSecurityScopedResource()
        pendingDownloadDirectory = PendingDownloadDirectory(
            url: destination, bookmark: bookmark, scoped: scoped, isDefault: false)
        let snapshot = try downloadSnapshot(in: current)
        return WebDownloadDirectoryChoice(
            cancelled: false, path: destination.path,
            existingDownloadCount: snapshot.count, existingBytes: snapshot.bytes,
            isDefault: false)
    }

    func handleDownloadsResetDirectory(
        _ payload: [String: WebJSON]?
    ) async throws -> WebDownloadDirectoryChoice {
        _ = try Self.validateObject(payload ?? [:], allowed: [])
        try ensureCurrentStorageCanChange()
        clearPendingDownloadDirectory()
        if downloadDirectoryMigration != nil {
            downloadDirectoryMigration = nil
            notifyDownloadDirectoryChanged()
        }
        let destination = defaultDownloadDirectoryURL
        let current = activeDownloadStore().root.standardizedFileURL
        guard destination.path != current.path else {
            throw WebBridgeError(
                .internalError, L10n.string("Downloads are already saved in the default folder."))
        }
        do {
            try FileManager.default.createDirectory(
                at: destination, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        } catch {
            throw WebBridgeError(
                .internalError,
                L10n.string(
                    "Astrid couldn't create the default download folder. Check that Application Support is available and try again."))
        }
        pendingDownloadDirectory = PendingDownloadDirectory(
            url: destination, bookmark: nil, scoped: false, isDefault: true)
        let snapshot = try downloadSnapshot(in: current)
        return WebDownloadDirectoryChoice(
            cancelled: false, path: destination.path,
            existingDownloadCount: snapshot.count, existingBytes: snapshot.bytes,
            isDefault: true)
    }

    func handleDownloadsSetDirectory(
        _ payload: [String: WebJSON]?
    ) async throws -> WebDownloadsLibraryState {
        let fields = try Self.requireObject(payload, allowed: ["migrate"])
        let migrate = fields["migrate"] == nil ? true : try Self.boolField(fields, "migrate")
        guard let pending = pendingDownloadDirectory else {
            throw WebBridgeError(.invalidPayload, "Choose a folder first.")
        }
        guard let manager = makeDownloadsManagerIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        try ensureCurrentStorageCanChange()
        guard !manager.hasActiveDownloadWork else {
            throw WebBridgeError(
                .internalError,
                L10n.string("Pause or cancel active downloads before changing the download folder."))
        }
        let oldRoot = activeDownloadStore().root
        let destination = pending.url.standardizedFileURL
        let snapshot = try downloadSnapshot(in: oldRoot)
        if !migrate, snapshot.hasDownloads {
            throw WebBridgeError(
                .internalError,
                L10n.string("Existing downloads must be moved to the new folder first."))
        }
        if migrate, snapshot.hasDownloads {
            try await migrateDownloadLibrary(
                from: oldRoot, to: destination, pending: pending, snapshot: snapshot, manager: manager)
        } else {
            try commitDownloadDirectory(destination, pending: pending)?.stopAccessingSecurityScopedResource()
            updateActiveDownloadStore(root: destination)
            manager.updateStoreRoot(destination)
            downloadDirectoryMigration = nil
            notifyDownloadDirectoryChanged()
        }
        return downloadsLibraryState(manager)
    }

    func handleDownloadsCancelDirectoryChoice(
        _ payload: [String: WebJSON]?
    ) async throws -> WebDownloadsLibraryState {
        _ = try Self.validateObject(payload ?? [:], allowed: [])
        clearPendingDownloadDirectory()
        guard let manager = makeDownloadsManagerIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        return downloadsLibraryState(manager)
    }

    func handleDownloadsRevealDirectory(_ payload: [String: WebJSON]?) throws {
        _ = try Self.validateObject(payload ?? [:], allowed: [])
        guard let manager = makeDownloadsManagerIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        let root = activeDownloadStore().root
        guard manager.isStorageAvailable,
              FileManager.default.fileExists(atPath: root.path) else {
            throw WebBridgeError(
                .internalError,
                manager.storageIssue ?? L10n.string("The download folder isn't available."))
        }
        revealInFinder([root])
    }

    /// Internal mount/unmount and wake refresh: a custom folder may have been
    /// remounted at a new path (resolved through its bookmark), or become
    /// unavailable without changing the saved preference.
    func handleDownloadVolumeChange() {
        guard !isMovingDownloads, let manager = downloadsManager else { return }
        if let resolved = resolveStoredDownloadRoot() {
            if resolved.path != manager.store.root.standardizedFileURL.path {
                updateActiveDownloadStore(root: resolved)
                manager.updateStoreRoot(resolved)
                notifyDownloadDirectoryChanged()
                return
            }
        }
        manager.reloadLocal()
        manager.notify()
    }

    func revealInFinder(_ urls: [URL]) {
        if let downloadsRevealHandler {
            downloadsRevealHandler(urls)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    func stopDownloadStorageAccess() {
        clearPendingDownloadDirectory()
        activeDownloadDirectoryScopeURL?.stopAccessingSecurityScopedResource()
        activeDownloadDirectoryScopeURL = nil
    }

    private func migrateDownloadLibrary(
        from oldRoot: URL, to destination: URL, pending: PendingDownloadDirectory,
        snapshot: DownloadDirectoryMigrator.Snapshot, manager: DownloadManager
    ) async throws {
        downloadDirectoryMigration = WebDownloadDirectoryMigration(
            state: "running", progress: 0, copiedBytes: 0, totalBytes: snapshot.bytes,
            error: nil)
        lastMigrationProgressEmit = .distantPast
        notifyDownloadDirectoryChanged()
        // The move owns the folder's access from here, so a profile switch that
        // clears the pending choice cannot revoke it halfway through.
        pendingDownloadDirectory = nil
        var movedRoot: URL?
        defer {
            // The profile may have changed during the copy; its library has to
            // follow the files too.
            if let current = downloadsManager, current !== manager { current.endStorageMove(root: movedRoot) }
            manager.endStorageMove(root: movedRoot)
        }
        await manager.beginStorageMove()
        let plan: DownloadDirectoryMigrator.Plan
        do {
            guard !manager.hasActiveDownloadWork else {
                throw DownloadDirectoryMigrator.MigrationError.copyFailed("active")
            }
            plan = try await DownloadDirectoryMigrator.migrate(
                from: oldRoot, to: destination
            ) { [weak self] progress in
                await self?.recordMigrationProgress(progress)
            }
        } catch {
            releaseAccess(to: pending)
            let message = (error as? LocalizedError)?.errorDescription
                ?? L10n.string("The downloads could not be moved. They are still in the current folder.")
            downloadDirectoryMigration = WebDownloadDirectoryMigration(
                state: "failed", progress: 0, copiedBytes: 0, totalBytes: snapshot.bytes,
                error: message)
            notifyDownloadDirectoryChanged()
            throw WebBridgeError(.internalError, message)
        }
        let previousAccess: URL?
        do {
            previousAccess = try commitDownloadDirectory(destination, pending: pending)
        } catch {
            DownloadDirectoryMigrator.rollback(plan)
            releaseAccess(to: pending)
            let message = L10n.string(
                "The new folder couldn't be saved. Your downloads are still in the current folder.")
            downloadDirectoryMigration = WebDownloadDirectoryMigration(
                state: "failed", progress: 0, copiedBytes: 0, totalBytes: snapshot.bytes,
                error: message)
            notifyDownloadDirectoryChanged()
            throw WebBridgeError(.internalError, message)
        }
        updateActiveDownloadStore(root: destination)
        movedRoot = destination
        DownloadDirectoryMigrator.cleanupSources(plan)
        previousAccess?.stopAccessingSecurityScopedResource()
        downloadDirectoryMigration = WebDownloadDirectoryMigration(
            state: "completed", progress: 1, copiedBytes: snapshot.bytes,
            totalBytes: snapshot.bytes, error: nil)
        notifyDownloadDirectoryChanged()
    }

    private func recordMigrationProgress(_ progress: DownloadDirectoryMigrator.Progress) {
        let now = Date()
        guard now.timeIntervalSince(lastMigrationProgressEmit) >= 0.1
            || progress.fraction >= 1 else { return }
        lastMigrationProgressEmit = now
        downloadDirectoryMigration = WebDownloadDirectoryMigration(
            state: "running", progress: progress.fraction,
            copiedBytes: progress.copiedBytes, totalBytes: progress.totalBytes, error: nil)
        notifyDownloadDirectoryChanged()
    }

    /// Returns the previous folder's access for the caller to stop once it has
    /// finished with the files there.
    private func commitDownloadDirectory(
        _ destination: URL, pending: PendingDownloadDirectory
    ) throws -> URL? {
        let preference: DownloadStoragePreference
        if let existing = try modelContext.fetch(FetchDescriptor<DownloadStoragePreference>()).first {
            preference = existing
        } else {
            preference = DownloadStoragePreference()
            modelContext.insert(preference)
        }
        if pending.isDefault {
            preference.directoryPath = nil
            preference.bookmark = nil
        } else {
            preference.directoryPath = destination.path
            preference.bookmark = pending.bookmark
        }
        guard modelContext.saveReportingFailure(
            operation: "downloadStorage.save",
            storeURL: AstridPersistence.storeURL(for: modelContext.container))
        else {
            throw WebBridgeError(
                .internalError,
                L10n.string("The download folder setting couldn't be saved."))
        }
        let previousScoped = activeDownloadDirectoryScopeURL
        activeDownloadDirectoryScopeURL = !pending.isDefault && pending.scoped ? destination : nil
        pendingDownloadDirectory = nil
        return previousScoped
    }

    func clearPendingDownloadDirectory() {
        if let pending = pendingDownloadDirectory { releaseAccess(to: pending) }
        pendingDownloadDirectory = nil
    }

    private func releaseAccess(to pending: PendingDownloadDirectory) {
        if pending.scoped { pending.url.stopAccessingSecurityScopedResource() }
    }

    private func notifyDownloadDirectoryChanged() {
        if let manager = downloadsManager {
            emitEvent(
                WebBridgeEvents.downloadsLibraryChanged,
                downloadsLibraryState(manager))
        }
    }

    private func presentDownloadFolderPanel() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = L10n.string("Choose")
        panel.directoryURL = activeDownloadStore().root
        return panel.runModal() == .OK ? panel.url : nil
    }
}
