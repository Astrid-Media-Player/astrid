//
//  CatalogChangeCoalescer.swift
//  Astrid
//

import Foundation

/// Folds bursts of catalog events into spaced refreshes.
///
/// A scan publishes up to about 320 item events a second for as long as it
/// runs, so refreshing per event would re-read the open pages constantly. The
/// first event after a quiet period is delivered almost at once; later ones
/// share one delivery per window, and the window widens while they keep coming.
///
/// Once the events stop, a few more deliveries follow. Silo rebuilds its cached
/// Home and library rows after a scan at most once every 30 seconds, and only
/// when they are next read, answering that read with the old rows. A read made
/// straight after the last event can therefore miss the change it announced.
@MainActor
final class CatalogChangeCoalescer {
    enum Pass: Equatable, Sendable {
        /// Events arrived.
        case changed
        /// Events stopped: re-read what the server may have answered from cache.
        case settled
    }

    /// Joins the several events Silo publishes for one change.
    static let leadDelay = Duration.milliseconds(250)
    static let window = Duration.seconds(2)
    /// The window once events have kept coming for `burstRounds` deliveries.
    static let sustainedWindow = Duration.seconds(10)
    static let burstRounds = 3
    /// Waits before each settled delivery, one after the other: the first
    /// covers a server free to rebuild at once, the second starts a rebuild
    /// that had to wait its turn, and the third collects it.
    static let settleDelays: [Duration] = [.seconds(5), .seconds(30), .seconds(5)]

    private let sleep: @Sendable (Duration) async throws -> Void
    private let deliver: @MainActor (CatalogChange, Pass) -> Void
    /// Reports the libraries that events are still arriving for, whenever they
    /// change, for an activity indicator.
    private let report: @MainActor (Set<String>) -> Void
    private var active: Set<String> = [] {
        didSet { if active != oldValue { report(active) } }
    }
    /// The libraries named since the last delivery. Kept apart from `pending`,
    /// which forgets them once it holds a change that names none.
    private var named: Set<String> = []
    private var pending: CatalogChange?
    /// Everything delivered since the last settled pass finished.
    private var unsettled: CatalogChange?
    private var burstTask: Task<Void, Never>?
    private var settleTask: Task<Void, Never>?

    init(
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        deliver: @escaping @MainActor (CatalogChange, Pass) -> Void,
        report: @escaping @MainActor (Set<String>) -> Void = { _ in }
    ) {
        self.sleep = sleep
        self.deliver = deliver
        self.report = report
    }

    deinit {
        burstTask?.cancel()
        settleTask?.cancel()
    }

    func note(_ change: CatalogChange) {
        pending = pending?.union(change) ?? change
        named.formUnion(change.libraryIDs ?? [])
        settleTask?.cancel()
        settleTask = nil
        guard burstTask == nil else { return }
        burstTask = Task { [weak self] in await self?.runBurst() }
    }

    /// Drops everything queued (profile change, sign-out).
    func reset() {
        burstTask?.cancel()
        burstTask = nil
        settleTask?.cancel()
        settleTask = nil
        pending = nil
        unsettled = nil
        named = []
        active = []
    }

    private func runBurst() async {
        do {
            try await sleep(Self.leadDelay)
            var round = 0
            while let change = pending {
                try Task.checkCancellation()
                pending = nil
                active = named
                named = []
                unsettled = unsettled?.union(change) ?? change
                deliver(change, .changed)
                round += 1
                try await sleep(round < Self.burstRounds ? Self.window : Self.sustainedWindow)
            }
            try Task.checkCancellation()
        } catch {
            // Reset: a later note starts its own burst.
            return
        }
        burstTask = nil
        active = []
        settleTask = Task { [weak self] in await self?.runSettle() }
    }

    private func runSettle() async {
        for delay in Self.settleDelays {
            do {
                try await sleep(delay)
                try Task.checkCancellation()
            } catch {
                return
            }
            if let unsettled { deliver(unsettled, .settled) }
        }
        unsettled = nil
        settleTask = nil
    }
}
