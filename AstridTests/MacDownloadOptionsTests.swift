//
//  MacDownloadOptionsTests.swift
//  AstridTests
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
private final class ScriptedAlerts: DownloadAlertPosting {
    var allows = true
    var requests = 0
    var posted: [DownloadAlert] = []

    func requestPermission() async -> Bool {
        requests += 1
        return allows
    }

    func post(_ alert: DownloadAlert) { posted.append(alert) }
}

/// Holds its first transfer until it is cancelled, then finishes later ones.
private final class StallingTransfer: DownloadFileTransferring, @unchecked Sendable {
    private let lock = NSLock()
    private var started = 0
    private let after = ScriptedFileTransfer()

    var starts: Int { lock.withLock { started } }

    func transfer(
        downloadID: String, scope: ProfileScope, partialURL: URL,
        onProgress: @escaping @Sendable (Int64, Int64?) -> Void
    ) async throws -> DownloadFileResult {
        let isFirst = lock.withLock { started += 1; return started == 1 }
        if isFirst { try await Task.sleep(for: .seconds(60)) }
        return try await after.transfer(
            downloadID: downloadID, scope: scope, partialURL: partialURL, onProgress: onProgress)
    }
}

@MainActor
struct MacDownloadOptionsTests {
    private let suite = "MacDownloadOptionsTests.\(UUID().uuidString)"

    private func makeController(_ alerts: ScriptedAlerts) throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        controller.localPreferences = try #require(UserDefaults(suiteName: suite))
        controller.mac.alerts = alerts
        controller.mac.isAppActive = { false }
        return controller
    }

    private func set(_ controller: WebSessionController, _ option: String, _ value: Bool) async throws -> WebDownloadOptions {
        let answer = try await controller.handle(
            command: WebBridgeCommands.macSetDownloadOptions, payload: [option: .bool(value)])
        return try #require(answer).decode(WebDownloadOptions.self)
    }

    @Test func alertsAreOffUntilTheViewerAsksAndMacOSAgrees() async throws {
        let alerts = ScriptedAlerts()
        let controller = try makeController(alerts)
        defer {
            controller.stop()
            controller.localPreferences.removePersistentDomain(forName: suite)
        }
        controller.noteDownloadsSettled(DownloadOutcomes(finished: 1))
        #expect(alerts.posted.isEmpty)
        #expect(alerts.requests == 0)

        alerts.allows = false
        let refused = try await set(controller, "sendsAlerts", true)
        #expect(refused.alertsDenied && !refused.sendsAlerts)

        alerts.allows = true
        #expect(try await set(controller, "sendsAlerts", true).sendsAlerts)
        controller.noteDownloadsSettled(DownloadOutcomes(finished: 1))
        #expect(alerts.posted.count == 1)

        controller.mac.isAppActive = { true }
        controller.noteDownloadsSettled(DownloadOutcomes(finished: 1))
        #expect(alerts.posted.count == 1)
    }

    @Test func anAlertCountsDownloadsWithoutNamingThem() throws {
        #expect(DownloadAlert(DownloadOutcomes()) == nil)
        #expect(try #require(DownloadAlert(DownloadOutcomes(finished: 1))).body == "1 download is ready to watch offline.")
        let mixed = try #require(DownloadAlert(DownloadOutcomes(finished: 3, failed: 1)))
        #expect(mixed.title == "Downloads need attention")
        #expect(mixed.body == "3 downloads are ready to watch offline. 1 download couldn’t finish.")
    }

    @Test func aLimitedNetworkHoldsTransfersUntilItIsGone() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "held-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        service.setManifest(try downloadTestManifest(downloadID: "dl-1", expectedBytes: 12), for: "dl-1")
        let transfer = StallingTransfer()
        let manager = try makeTestDownloadManager(root: root, service: service, transfer: transfer)
        defer { manager.retire() }
        var settled: [DownloadOutcomes] = []
        manager.onSettled = { settled.append($0) }
        manager.modelContext.insert(OfflineDownloadRecord(
            serverURL: manager.serverURL, profileID: manager.profileID,
            entry: DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready"),
            title: "Heat", subtitle: nil, kind: "movie", seriesID: nil, seasonNumber: nil,
            episodeNumber: nil, phase: .waiting))
        try manager.modelContext.save()
        manager.reloadLocal()
        manager.startPendingTransfers()
        await waitForDownload { transfer.starts == 1 }

        manager.setHeldForNetwork(true)
        await waitForDownload { manager.transferTasks.isEmpty }
        #expect(manager.storedRecord("dl-1")?.phase == .waiting)
        #expect(WebDownloadsLibraryState(manager).isHeldForNetwork)
        manager.startPendingTransfers()
        #expect(manager.transferTasks.isEmpty)
        #expect(settled.isEmpty)

        manager.setHeldForNetwork(false)
        await waitForDownload { !settled.isEmpty }
        #expect(manager.storedRecord("dl-1")?.isPlayable == true)
        #expect(settled == [DownloadOutcomes(finished: 1)])
    }
}
