//  WebNotificationQueue.swift
//  Astrid

import Foundation

/// A window owns one queue. The page retains presentation data and callbacks
/// by ID. Only visible entries start a timer or reach VoiceOver.
struct WebNotificationQueue {
    struct Entry {
        let id: Int
        let tone: NotificationTone
        let message: String
        let operation: String?
        let actionable: Bool

        var durationMS: Int? { actionable ? nil : tone.durationMS }
        var priority: Int {
            if actionable || tone == .error { return 2 }
            return tone == .progress ? 1 : 0
        }
    }

    struct Presentation: Encodable {
        let id: Int
        let durationMS: Int?
    }

    struct Snapshot: Encodable {
        let visible: [Presentation]
        let retained: [Int]
    }

    private var entries: [Entry] = []
    private static let capacity = 2

    var snapshot: Snapshot {
        Snapshot(visible: entries.prefix(Self.capacity).map { Presentation(id: $0.id, durationMS: $0.durationMS) },
                 retained: entries.map(\.id))
    }

    mutating func show(_ entry: Entry) {
        if let index = entries.firstIndex(where: {
            if let operation = entry.operation { return $0.operation == operation }
            return $0.operation == nil && $0.message == entry.message && $0.tone == entry.tone
        }) {
            let previous = entries[index]
            // A repeated event must not restart speech, focus or a deadline.
            guard previous.message != entry.message || previous.tone != entry.tone ||
                previous.actionable != entry.actionable else { return }
            entries[index] = entry
        } else {
            entries.append(entry)
        }
        // Keep decisions reachable even if two long-running jobs are visible.
        // Transient confirmations never form a backlog after a burst.
        while entries.count > Self.capacity, let index = entries.firstIndex(where: { $0.priority == 0 }) {
            entries.remove(at: index)
        }
        if entries.count > Self.capacity {
            entries.sort { $0.priority > $1.priority }
        }
    }

    mutating func dismiss(_ id: Int) {
        entries.removeAll { $0.id == id }
    }
}

extension WebSessionController {
    func updateNotifications(_ payload: [String: WebJSON]?) throws -> WebJSON {
        let fields = try Self.requireObject(payload, allowed: ["kind", "id", "message", "tone", "operation", "actionable"])
        switch try Self.stringField(fields, "kind") {
        case "reset":
            _ = try Self.validateObject(fields, allowed: ["kind"])
            notifications = WebNotificationQueue()
        case "dismiss":
            _ = try Self.validateObject(fields, allowed: ["kind", "id"])
            notifications.dismiss(try Self.notificationID(fields))
        case "show":
            guard let tone = NotificationTone(rawValue: try Self.stringField(fields, "tone")),
                  case .bool(let actionable) = fields["actionable"] else {
                throw WebBridgeError.invalidPayload("invalid notification tone or action")
            }
            let operation = try fields["operation"].map { _ in try Self.stringField(fields, "operation") }
            notifications.show(try .init(id: Self.notificationID(fields), tone: tone,
                                         message: Self.stringField(fields, "message"),
                                         operation: operation, actionable: actionable))
        default:
            throw WebBridgeError.invalidPayload("invalid notification kind")
        }
        return try WebJSON.encode(notifications.snapshot)
    }

    private static func notificationID(_ fields: [String: WebJSON]) throws -> Int {
        guard case .number(let number) = fields["id"], let id = Int(exactly: number), id > 0 else {
            throw WebBridgeError.invalidPayload("invalid notification id")
        }
        return id
    }
}
