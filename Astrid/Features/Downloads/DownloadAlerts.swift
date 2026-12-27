//
//  DownloadAlerts.swift
//  Astrid
//
//  macOS notifications for downloads that finish or stop while the viewer is
//  in another app.
//

import AppKit
import Foundation
import UserNotifications

/// How the transfers since the last alert ended.
nonisolated struct DownloadOutcomes: Equatable, Sendable {
    var finished = 0
    var failed = 0

    var isEmpty: Bool { finished == 0 && failed == 0 }
}

/// What an alert says. It never names a title: notifications show on the lock
/// screen, and other profiles share this Mac.
nonisolated struct DownloadAlert: Equatable, Sendable {
    let title: String
    let body: String

    init?(_ outcomes: DownloadOutcomes) {
        guard !outcomes.isEmpty else { return nil }
        title = outcomes.failed > 0 ? L10n.string("Downloads need attention") : L10n.string("Downloads finished")
        var lines: [String] = []
        if outcomes.finished == 1 {
            lines.append(L10n.string("1 download is ready to watch offline."))
        } else if outcomes.finished > 1 {
            lines.append(L10n.string(
                "{count} downloads are ready to watch offline.",
                arguments: ["count": L10nFormat.count(outcomes.finished)]))
        }
        if outcomes.failed == 1 {
            lines.append(L10n.string("1 download couldn’t finish."))
        } else if outcomes.failed > 1 {
            lines.append(L10n.string(
                "{count} downloads couldn’t finish.", arguments: ["count": L10nFormat.count(outcomes.failed)]))
        }
        body = lines.joined(separator: " ")
    }
}

/// The system's notification centre, behind a boundary for tests.
@MainActor
protocol DownloadAlertPosting {
    /// Asks once. macOS answers later calls from the person's saved choice.
    func requestPermission() async -> Bool
    func post(_ alert: DownloadAlert)
}

@MainActor
struct SystemDownloadAlerts: DownloadAlertPosting {
    static let identifier = "astrid.downloads"

    func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func post(_ alert: DownloadAlert) {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        // One identifier, so a newer alert replaces the last.
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: Self.identifier, content: content, trigger: nil))
    }
}

/// Opens Downloads when its alert is clicked.
extension MainWindowDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard response.notification.request.identifier == SystemDownloadAlerts.identifier,
              response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        await MainActor.run { openDownloads() }
    }
}
