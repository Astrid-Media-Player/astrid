//  WebNotificationQueueTests.swift
//  AstridTests

import SwiftData
import Testing

@testable import Astrid

@MainActor
struct WebNotificationQueueTests {
    private func entry(
        _ id: Int, _ tone: NotificationTone, operation: String? = nil, actionable: Bool = false
    ) -> WebNotificationQueue.Entry {
        .init(id: id, tone: tone, message: "Notice \(id)", operation: operation, actionable: actionable)
    }

    @Test func deadlines() {
        #expect(entry(1, .success).durationMS == 4000)
        #expect(entry(2, .neutral).durationMS == 5000)
        #expect(entry(3, .warning).durationMS == 8000)
        #expect(entry(4, .progress).durationMS == nil)
        #expect(entry(5, .error).durationMS == nil)
        #expect(entry(6, .success, actionable: true).durationMS == nil)
    }

    @Test func burstsKeepDecisionsAndDiscardStaleConfirmations() {
        var queue = WebNotificationQueue()
        queue.show(entry(1, .success, actionable: true))
        for id in 2...100 { queue.show(entry(id, .success)) }
        #expect(queue.snapshot.retained == [1, 100])
        queue.show(entry(101, .error))
        queue.show(entry(102, .error))
        queue.show(entry(103, .neutral))
        #expect(queue.snapshot.visible.map(\.id) == [1, 101])
        queue.dismiss(1)
        #expect(queue.snapshot.retained == [101, 102])
    }

    @Test func progressYieldsToFailuresAndSettlesInPlace() {
        var queue = WebNotificationQueue()
        queue.show(entry(1, .progress, operation: "a"))
        queue.show(entry(2, .progress, operation: "b"))
        queue.show(entry(3, .error))
        #expect(queue.snapshot.visible.map(\.id) == [3, 1])
        queue.show(entry(4, .error, operation: "b"))
        queue.dismiss(3)
        #expect(queue.snapshot.retained == [4, 1])
        queue.show(entry(5, .success, operation: "a"))
        queue.dismiss(1)
        #expect(queue.snapshot.retained == [4, 5])
    }

    @Test func duplicateEventsKeepTheirIdentity() {
        var queue = WebNotificationQueue()
        queue.show(entry(1, .error))
        queue.show(.init(id: 2, tone: .error, message: "Notice 1", operation: nil, actionable: false))
        #expect(queue.snapshot.retained == [1])
    }

    @Test func bridgeRejectsInvalidDataBeforeChangingState() throws {
        let container = try ModelContainer(
            for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        defer { controller.stop() }
        let show: [String: WebJSON] = ["kind": .string("show"), "tone": .string("error"),
                                      "message": .string("Failed."), "id": .number(1), "actionable": .bool(false)]
        _ = try controller.updateNotifications(show)
        for invalid in [["tone": WebJSON.string("unexpected")], ["id": .number(1.1)], ["extra": .bool(true)]] {
            #expect(throws: WebBridgeError.self) {
                try controller.updateNotifications(show.merging(invalid) { _, new in new })
            }
        }
        #expect(controller.notifications.snapshot.retained == [1])
        _ = try controller.updateNotifications(["kind": .string("reset")])
        #expect(controller.notifications.snapshot.retained.isEmpty)
    }
}
