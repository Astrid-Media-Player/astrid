//
//  BandwidthProbeMeter.swift
//  Astrid
//

import Foundation

/// The connection speed test's arithmetic, apart from any I/O.
///
/// This is Silo's "Measuring" rule (`docs/design/2026-10-17-buffering-quality.md`)
/// as the official Apple client implements it: times are milliseconds after the
/// first byte of the body; window `k` covers `[500k, 500k + 500)`; window 0 is
/// TCP ramp-up and never counts; a window counts once the clock passes its end,
/// at 0 if nothing arrived in it, so a stalled transfer lowers the result.
///
/// - A quick test with a target stops at the end of the first window after
///   window 0 whose rate reaches the target, reporting the target as a lower
///   bound.
/// - Otherwise it reports the settled rate over the last complete windows after
///   window 0 that fill the span (2 quick, 6 accurate), or all of them when
///   there are fewer.
/// - A transfer that delivers every requested byte before a window after
///   window 0 completes is measured over the whole transfer, which includes the
///   ramp and so can only read low: a lower bound, or the target when a quick
///   test's average reaches it.
///
/// Kept pure so the arithmetic can be tested against the contract's cases
/// without a network.
nonisolated struct BandwidthProbeMeter: Equatable, Sendable {
    /// Bytes count in the window they arrive in (`PROBE_WINDOW_MS`).
    static let windowMilliseconds = 500
    static let quickBytes = 100_000_000
    static let quickMaxMilliseconds = 3_000
    static let quickSettleWindows = 2
    static let accurateBytes = 1_000_000_000
    static let accurateMaxMilliseconds = 10_000
    static let accurateSettleWindows = 6
    static let minimumKbps = 100
    static let maximumKbps = 1_000_000

    enum Mode: Equatable, Sendable {
        /// Automatic quick test. `targetKbps` is the server's
        /// `bandwidth_probe_target_kbps`.
        case quick(targetKbps: Int?)
        /// **Test speed** only.
        case accurate
    }

    struct Measurement: Equatable, Sendable {
        let kbps: Int
        let lowerBound: Bool
        let bytes: Int
        let durationMilliseconds: Int
    }

    let mode: Mode
    /// The quick test's target, held to a range the server accepts.
    var targetKbps: Int? {
        guard case .quick(let target?) = mode else { return nil }
        return min(max(target, Self.minimumKbps), Self.maximumKbps)
    }
    var requestedBytes: Int {
        switch mode {
        case .quick: Self.quickBytes
        case .accurate: Self.accurateBytes
        }
    }
    var maxMilliseconds: Int {
        switch mode {
        case .quick: Self.quickMaxMilliseconds
        case .accurate: Self.accurateMaxMilliseconds
        }
    }
    private var settleWindows: Int {
        switch mode {
        case .quick: Self.quickSettleWindows
        case .accurate: Self.accurateSettleWindows
        }
    }

    /// Bytes per window, by index.
    private var windowBytes: [Int] = []
    /// Every byte that counted.
    private(set) var receivedBytes = 0
    /// Whether the transfer's end, not a limit or the target, stopped the test.
    private var transferDidEnd = false
    /// Windows whose end the clock has passed.
    private(set) var closedWindows = 0
    /// When the test stopped reading; nil while it runs.
    private(set) var stoppedAtMilliseconds: Int?
    /// The window that reached the quick test's target.
    private var targetWindow: Int?

    init(mode: Mode) {
        self.mode = mode
    }

    /// The clock reached `milliseconds`: closes every window that ended by
    /// then, which can stop a quick test on its target, and stops any test at
    /// its limit. Returns true once the test has stopped.
    @discardableResult
    mutating func advance(to milliseconds: Int) -> Bool {
        guard stoppedAtMilliseconds == nil else { return true }
        let now = min(milliseconds, maxMilliseconds)
        while (closedWindows + 1) * Self.windowMilliseconds <= now {
            let window = closedWindows
            closedWindows += 1
            if window > 0, let target = targetKbps, rate(of: window) >= target {
                targetWindow = window
                stoppedAtMilliseconds = closedWindows * Self.windowMilliseconds
                return true
            }
        }
        if milliseconds >= maxMilliseconds {
            stoppedAtMilliseconds = maxMilliseconds
            return true
        }
        return false
    }

    /// `bytes` arrived at `milliseconds`. Bytes after the test stopped do not
    /// count.
    mutating func receive(_ bytes: Int, at milliseconds: Int) {
        guard !advance(to: milliseconds) else { return }
        let window = milliseconds / Self.windowMilliseconds
        if windowBytes.count <= window {
            windowBytes.append(contentsOf: repeatElement(0, count: window + 1 - windowBytes.count))
        }
        windowBytes[window] += bytes
        receivedBytes += bytes
    }

    /// The transfer ended at `milliseconds`. A window it cut short does not
    /// count.
    mutating func transferEnded(at milliseconds: Int) {
        guard !advance(to: milliseconds) else { return }
        stoppedAtMilliseconds = milliseconds
        transferDidEnd = true
    }

    /// What the test measured once it stopped; nil when it measured nothing.
    var result: Measurement? {
        guard stoppedAtMilliseconds != nil else { return nil }
        if let targetWindow, let target = targetKbps {
            return Measurement(
                kbps: target, lowerBound: true,
                bytes: bytes(of: targetWindow), durationMilliseconds: Self.windowMilliseconds)
        }
        let complete = closedWindows - 1
        guard complete > 0 else { return wholeTransfer }
        let count = min(settleWindows, complete)
        let bytes = (closedWindows - count..<closedWindows).reduce(0) { $0 + self.bytes(of: $1) }
        let durationMilliseconds = count * Self.windowMilliseconds
        let kbps = bytes * 8 / durationMilliseconds
        guard kbps >= Self.minimumKbps else { return nil }
        if kbps > Self.maximumKbps {
            return Measurement(
                kbps: Self.maximumKbps, lowerBound: true,
                bytes: bytes, durationMilliseconds: durationMilliseconds)
        }
        return Measurement(
            kbps: kbps, lowerBound: false,
            bytes: bytes, durationMilliseconds: durationMilliseconds)
    }

    /// `floor(bytes × 8 / ms)` from the first byte to the last, when the
    /// transfer delivered every requested byte; nil otherwise.
    private var wholeTransfer: Measurement? {
        guard transferDidEnd, receivedBytes >= requestedBytes,
              let durationMilliseconds = stoppedAtMilliseconds, durationMilliseconds > 0 else {
            return nil
        }
        let kbps = receivedBytes * 8 / durationMilliseconds
        if let target = targetKbps, kbps >= target {
            return Measurement(
                kbps: target, lowerBound: true,
                bytes: receivedBytes, durationMilliseconds: durationMilliseconds)
        }
        return Measurement(
            kbps: min(kbps, Self.maximumKbps), lowerBound: true,
            bytes: receivedBytes, durationMilliseconds: durationMilliseconds)
    }

    private func bytes(of window: Int) -> Int {
        window < windowBytes.count ? windowBytes[window] : 0
    }

    /// `floor(bytes × 8 / 500)` kbps.
    private func rate(of window: Int) -> Int {
        bytes(of: window) * 8 / Self.windowMilliseconds
    }
}
