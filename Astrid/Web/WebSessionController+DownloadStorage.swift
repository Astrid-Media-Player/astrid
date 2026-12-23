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
        if let bookmark = preference?.bookmark, let resolved = resolveBookmark(bookmark) {
            return resolved.standardizedFileURL
        }
        if let path = preference?.directoryPath, !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        }
        return nil
    }

    private func resolveBookmark(_ data: Data) -> URL? {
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
        return standardized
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
        if let manager = makeDownloadsManagerIfNeeded(),
           !manager.isStorageAvailable, !manager.records.isEmpty {
            throw WebBridgeError(
                .internalError,
                L10n.string(
                    "The current download folder is unavailable. Reconnect the drive before changing the folder."))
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
        let snapshot = DownloadDirectoryMigrator.snapshot(in: current)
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
        let snapshot = DownloadDirectoryMigrator.snapshot(in: current)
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
        let snapshot = DownloadDirectoryMigrator.snapshot(in: oldRoot)
        if !migrate, snapshot.hasDownloads {
            throw WebBridgeError(
                .internalError,
                L10n.string("Existing downloads must be moved to the new folder first."))
        }
        if migrate, snapshot.hasDownloads {
            try await migrateDownloadLibrary(
                from: oldRoot, to: destination, pending: pending, snapshot: snapshot, manager: manager)
        } else {
            try commitDownloadDirectory(destination, pending: pending)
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
        guard let manager = downloadsManager else { return }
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
        let plan: DownloadDirectoryMigrator.Plan
        do {
            plan = try await DownloadDirectoryMigrator.migrate(
                from: oldRoot, to: destination
            ) { [weak self] progress in
                await self?.recordMigrationProgress(progress)
            }
        } catch {
            clearPendingDownloadDirectory()
            let message = (error as? LocalizedError)?.errorDescription
                ?? L10n.string("The downloads could not be moved. They are still in the current folder.")
            downloadDirectoryMigration = WebDownloadDirectoryMigration(
                state: "failed", progress: 0, copiedBytes: 0, totalBytes: snapshot.bytes,
                error: message)
            notifyDownloadDirectoryChanged()
            throw WebBridgeError(.internalError, message)
        }
        do {
            try commitDownloadDirectory(destination, pending: pending)
        } catch {
            DownloadDirectoryMigrator.rollback(plan)
            clearPendingDownloadDirectory()
            let message = L10n.string(
                "The new folder couldn't be saved. Your downloads are still in the current folder.")
            downloadDirectoryMigration = WebDownloadDirectoryMigration(
                state: "failed", progress: 0, copiedBytes: 0, totalBytes: snapshot.bytes,
                error: message)
            notifyDownloadDirectoryChanged()
            throw WebBridgeError(.internalError, message)
        }
        updateActiveDownloadStore(root: destination)
        manager.updateStoreRoot(destination)
        DownloadDirectoryMigrator.cleanupSources(plan)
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

    private func commitDownloadDirectory(
        _ destination: URL, pending: PendingDownloadDirectory
    ) throws {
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
        previousScoped?.stopAccessingSecurityScopedResource()
        activeDownloadDirectoryScopeURL = !pending.isDefault && pending.scoped ? destination : nil
        pendingDownloadDirectory = nil
    }

    func clearPendingDownloadDirectory() {
        if let pending = pendingDownloadDirectory, pending.scoped {
            pending.url.stopAccessingSecurityScopedResource()
        }
        pendingDownloadDirectory = nil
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
