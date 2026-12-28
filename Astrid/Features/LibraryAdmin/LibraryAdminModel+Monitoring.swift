//
//  LibraryAdminModel+Monitoring.swift
//  Astrid
//
//  Scan and refresh-job monitoring for `LibraryAdminModel`: the
//  `last_scanned_at` scan monitor and the `getLibraryJob` conditional poller.
//

import Foundation

@MainActor
extension LibraryAdminModel {
    // MARK: - Scan monitoring

    /// Whether a scan is still shown as running for `libraryID` (the
    /// `last_scanned_at` monitor stops once the realtime channel already
    /// cleared or failed it).
    func scanStillRunning(_ libraryID: String) -> Bool {
        if case .accepted = states[libraryID]?.scan ?? .idle { return true }
        return false
    }

    func monitorScan(libraryID: String, baseline: String?) async {
        var started = ContinuousClock.now
        let limit = Duration.seconds(Self.scanMonitorMaximumSeconds)
        var failures = 0
        // When the monitor starts without a pre-scan baseline (for example
        // after a realtime reconnect), its first successful read becomes the
        // baseline.
        var baselineValue = baseline
        while !Task.isCancelled {
            if !scanStillRunning(libraryID) { return }
            if ContinuousClock.now - started >= limit {
                setScan(libraryID, .idle)
                return
            }
            do {
                try await sleep(.seconds(hasLiveScanEvents ? Self.liveScanCheckSeconds : Self.defaultPollSeconds))
            } catch {
                return
            }
            if Task.isCancelled || !scanStillRunning(libraryID) { return }
            if hasLiveScanEvents {
                // Events say when it ends, however long it takes. A run that
                // finished meanwhile may have moved the timestamp.
                started = .now
                baselineValue = nil
                continue
            }
            guard let scope = await scope() else {
                setScan(libraryID, .idle)
                return
            }
            let outcome = await scanPollOutcome(libraryID: libraryID, scope: scope, baseline: &baselineValue)
            if outcome == .stop { return }
            if outcome == .failure {
                failures += 1
                if failures >= Self.maxConsecutivePollFailures {
                    // The monitor cannot read the library any more: stop the
                    // indicator rather than showing it indefinitely.
                    setScan(libraryID, .idle)
                    return
                }
            } else {
                failures = 0
            }
        }
    }

    enum ScanPollOutcome: Equatable {
        case continueMonitoring
        case stop
        case failure
    }

    func scanPollOutcome(
        libraryID: String, scope: ProfileScope, baseline: inout String?
    ) async -> ScanPollOutcome {
        do {
            let libraries = try await client.adminLibraries(scope)
            guard let library = libraries.first(where: { $0.id == libraryID }) else {
                // The library is gone: nothing left to scan.
                setScan(libraryID, .idle)
                return .stop
            }
            if baseline == nil {
                baseline = library.lastScannedAt
                return .continueMonitoring
            }
            if library.lastScannedAt != baseline {
                // `last_scanned_at` advanced: the full library scan finished.
                setScan(libraryID, .idle)
                return .stop
            }
            return .continueMonitoring
        } catch let error as SiloAPIError where Self.isForbidden(error) {
            setScan(libraryID, .idle)
            return .stop
        } catch {
            return .failure
        }
    }

}
