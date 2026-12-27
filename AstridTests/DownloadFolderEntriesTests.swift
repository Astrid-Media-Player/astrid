//
//  DownloadFolderEntriesTests.swift
//  AstridTests
//
//  Unknown files and folders placed inside the managed download root are ignored by
//  the library, excluded from storage usage, and never deleted by sync or
//  download removal.
//

import Foundation
import Testing

@testable import Astrid

@Suite("Download folder unknown entries")
@MainActor
struct DownloadFolderEntriesTests {
    @Test
    func unknownFilesAndFoldersInTheDownloadFolderAreIgnoredAndPreserved() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        service.setListPages([[DownloadEntry(
            id: "dl-1", contentID: "movie:heat", status: "ready", revision: 1)]])
        service.setManifest(try downloadTestManifest(downloadID: "dl-1", expectedBytes: 12), for: "dl-1")
        let manager = try makeTestDownloadManager(root: root, service: service, transfer: transfer)
        defer { manager.retire() }
        manager.sync()
        await waitForDownload {
            manager.records.first?.isPlayable == true
                && manager.records.first?.hasReportedCompletion == true
        }
        let store = manager.store
        let profileDir = store.profileDirectory(
            serverURL: manager.serverURL, profileID: manager.profileID)
        try FileManager.default.createDirectory(at: profileDir, withIntermediateDirectories: true)
        let before = manager.profileBytes()
        let notes = root.appending(path: "My Notes.txt")
        let userFolder = root.appending(path: "My Videos")
        let profileExtra = profileDir.appending(path: "Not A Download.txt")
        try Data("keep me".utf8).write(to: notes)
        try FileManager.default.createDirectory(at: userFolder, withIntermediateDirectories: true)
        try Data("also keep".utf8).write(to: userFolder.appending(path: "Holiday.mkv"))
        try Data("profile extra".utf8).write(to: profileExtra)

        #expect(manager.profileBytes() == before)
        manager.sync()
        try await Task.sleep(for: .milliseconds(30))
        #expect(manager.records.count == 1)
        #expect(FileManager.default.fileExists(atPath: notes.path))
        #expect(FileManager.default.fileExists(atPath: userFolder.appending(path: "Holiday.mkv").path))
        #expect(FileManager.default.fileExists(atPath: profileExtra.path))
        #expect(manager.profileBytes() == before)

        await manager.deleteDownload("dl-1")
        #expect(manager.records.isEmpty)
        #expect(manager.profileBytes() == 0)
        #expect(FileManager.default.fileExists(atPath: notes.path))
        #expect(FileManager.default.fileExists(atPath: userFolder.appending(path: "Holiday.mkv").path))
        #expect(FileManager.default.fileExists(atPath: profileExtra.path))
    }

    /// Two transfers used to report twice as often as one, each time with the
    /// state of both.
    @Test func transfersShareOneProgressCadence() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = try makeTestDownloadManager(root: root, service: ScriptedDownloadService())
        defer { manager.retire() }
        var reports = 0
        manager.onChange = { reports += 1 }
        for _ in 0..<20 { manager.reportProgress(isComplete: false) }
        #expect(reports == 1)
        manager.reportProgress(isComplete: true)
        #expect(reports == 2)
        manager.lastProgressNotify = Date(timeIntervalSinceNow: -0.6)
        manager.reportProgress(isComplete: false)
        #expect(reports == 3)
    }

    /// macOS can take tens of milliseconds to answer, so a report never waits.
    @Test func freeSpaceArrivesAfterTheReportThatAsksForIt() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = try makeTestDownloadManager(root: root, service: ScriptedDownloadService())
        defer { manager.retire() }
        var reported: [Int64?] = []
        manager.onChange = { [weak manager] in reported.append(manager?.reportedDiskBytes()) }
        #expect(manager.reportedDiskBytes() == nil)
        await waitForDownload { !reported.isEmpty }
        #expect(try #require(reported.first ?? nil) > 0)
        try await Task.sleep(for: .milliseconds(50))
        #expect(reported.count == 1)
    }

    /// A finished download is measured once, and again when its row changes or
    /// the library is reloaded.
    @Test func finishedDownloadsAreNotMeasuredOnEveryReport() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        service.setListPages([[DownloadEntry(
            id: "dl-1", contentID: "movie:heat", status: "ready", revision: 1)]])
        service.setManifest(try downloadTestManifest(downloadID: "dl-1", expectedBytes: 12), for: "dl-1")
        let manager = try makeTestDownloadManager(root: root, service: service)
        defer { manager.retire() }
        manager.sync()
        await waitForDownload { manager.records.first?.hasReportedCompletion == true }
        let record = try #require(manager.records.first)
        let measured = manager.profileBytes()
        let added = manager.store.directory(
            serverURL: manager.serverURL, profileID: manager.profileID, downloadID: "dl-1"
        ).appending(path: "extra.vtt")
        try Data(count: 100).write(to: added)
        #expect(manager.profileBytes() == measured)
        record.updatedAt = Date(timeIntervalSinceNow: 1)
        #expect(manager.profileBytes() == measured + 100)
        try Data(count: 150).write(to: added)
        #expect(manager.profileBytes() == measured + 100)
        manager.reloadLocal()
        #expect(manager.profileBytes() == measured + 150)
    }
}
