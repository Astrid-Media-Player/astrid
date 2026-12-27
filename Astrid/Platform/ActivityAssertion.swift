//
//  ActivityAssertion.swift
//  Astrid
//

import Foundation

/// Tells macOS that Astrid is busy, so it neither naps the app nor lets the
/// Mac sleep under it. Held only while the work runs.
@MainActor
final class ActivityAssertion {
    private let options: ProcessInfo.ActivityOptions
    private let reason: String
    private var token: NSObjectProtocol?

    init(_ options: ProcessInfo.ActivityOptions, reason: String) {
        self.options = options
        self.reason = reason
    }

    /// Keeps the display, and the Mac, awake while a picture moves.
    static func video() -> ActivityAssertion {
        ActivityAssertion([.userInitiated, .idleDisplaySleepDisabled], reason: "Video is playing")
    }

    var isHeld: Bool { token != nil }

    func hold() {
        guard token == nil else { return }
        token = ProcessInfo.processInfo.beginActivity(options: options, reason: reason)
    }

    func release() {
        guard let token else { return }
        ProcessInfo.processInfo.endActivity(token)
        self.token = nil
    }
}
