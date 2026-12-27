//
//  DownloadActivityTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

@MainActor
struct DownloadActivityTests {
    @Test func aPluggedInMacStaysAwakeOnlyWhileDownloading() {
        let activity = DownloadActivity(isOnBattery: { false })
        #expect(activity.assertion == nil)
        activity.update(isTransferring: true)
        #expect(activity.assertion?.isHeld == true)
        #expect(activity.keepsMacAwake)
        activity.update(isTransferring: false)
        #expect(activity.assertion == nil)
        #expect(!activity.keepsMacAwake)
    }

    @Test func unpluggingLetsTheMacSleepAgain() {
        var isOnBattery = false
        let activity = DownloadActivity(isOnBattery: { isOnBattery })
        activity.update(isTransferring: true)
        isOnBattery = true
        activity.powerSourceChanged()
        #expect(!activity.keepsMacAwake)
        #expect(activity.assertion?.isHeld == true)
        isOnBattery = false
        activity.powerSourceChanged()
        #expect(activity.keepsMacAwake)
        activity.update(isTransferring: false)
        activity.powerSourceChanged()
        #expect(activity.assertion == nil)
    }

    @Test func downloadsStayOutOfBackupsButTheChosenFolderDoesNot() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "backup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineDownloadStore(root: root)
        try store.ensureDirectory(serverURL: "http://a.test", profileID: "p1", downloadID: "dl-1")
        func isExcluded(_ url: URL) throws -> Bool? {
            try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        }
        #expect(try isExcluded(store.profileDirectory(serverURL: "http://a.test", profileID: "p1")) == true)
        #expect(try isExcluded(root) == false)
    }
}
