//  PlaybackTermination.swift
//  Astrid

import Foundation

/// Bridges the single window's asynchronous playback stops to AppKit's quit
/// reply. A window can already be gone when the app is asked to terminate.
@MainActor
final class PlaybackTermination {
    static let shared = PlaybackTermination()

    weak var activeStage: PlaybackStage?
    private var pendingStops = 0
    private var reply: (() -> Void)?
    private var deadline: Task<Void, Never>?

    func stopStarted() {
        pendingStops += 1
    }

    func stopSettled() {
        pendingStops -= 1
        if pendingStops == 0 { complete() }
    }

    /// Return true only when AppKit must wait for an asynchronous reply.
    func deferQuit(upTo timeout: Duration = .seconds(2), reply: @escaping () -> Void) -> Bool {
        if self.reply != nil { return true }
        activeStage?.stop()
        guard pendingStops > 0 else { return false }

        self.reply = reply
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: timeout) } catch { return }
            self?.complete()
        }
        return true
    }

    private func complete() {
        deadline?.cancel()
        deadline = nil
        let completion = reply
        reply = nil
        completion?()
    }
}
