//
//  LibraryAdminModel+Realtime.swift
//  Astrid
//
//  Realtime scan state application and state writes for `LibraryAdminModel`.
//

import Foundation

@MainActor
extension LibraryAdminModel {
// MARK: - Realtime scan state (from the session events socket)

/// Applies the active-scan snapshot the `scans` subscription sends when it
/// (re)connects: it is Silo's authoritative list of what is scanning now.
/// Called by the session realtime model through the bridge controller.
func applyRealtimeScanSnapshot(_ runs: [ScanRunEvent]) {
    receivesScanEvents = true
    activeScanRuns = Dictionary(grouping: runs.filter(\.isActive), by: \.libraryID)
        .mapValues { Set($0.map(\.id)) }
    // A library this model showed as scanning that is no longer in the
    // snapshot is not scanning any more.
    for (libraryID, state) in states {
        if case .accepted = state.scan, activeScanRuns[libraryID] == nil {
            setScan(libraryID, .idle)
        }
    }
    for run in runs where run.isActive {
        setScan(run.libraryID, .accepted(baseline: currentScanBaseline(run.libraryID)))
        startFallbackMonitorIfNeeded(run.libraryID)
    }
}

/// Applies one `scan.*` status change from the realtime `scans` channel.
func applyRealtimeScanEvent(_ run: ScanRunEvent) {
    receivesScanEvents = true
    let libraryID = run.libraryID
    if run.isTerminal {
        activeScanRuns[libraryID]?.remove(run.id)
        // Another scan of this library is still queued or running. The one
        // that ended moved `last_scanned_at`, so its baseline is spent.
        if activeScanRuns[libraryID]?.isEmpty == false {
            setScan(libraryID, .accepted(baseline: nil))
            startScanMonitor(libraryID: libraryID, baseline: nil)
            return
        }
        activeScanRuns[libraryID] = nil
        if scanTasks[libraryID] != nil { scansEndedWhileStarting.insert(libraryID) }
    }
    if run.isActive {
        activeScanRuns[libraryID, default: []].insert(run.id)
        setScan(libraryID, .accepted(baseline: currentScanBaseline(libraryID)))
        startFallbackMonitorIfNeeded(libraryID)
    } else if run.isFailed {
        let message = run.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines)
        setScan(
            libraryID,
            .failed(message?.isEmpty == false ? message! : L10n.string("The library scan failed."))
        )
    } else if run.isCompleted || run.isCancelled {
        setScan(libraryID, .idle)
    }
}

/// Keeps the baseline the `last_scanned_at` monitor captured for a library
/// when a realtime event restates that its scan is running.
func currentScanBaseline(_ libraryID: String) -> String? {
    if case .accepted(let baseline) = states[libraryID]?.scan ?? .idle {
        return baseline
    }
    return nil
}

/// Whether the `scans` channel reports every change right now, which leaves
/// nothing to poll for.
var hasLiveScanEvents: Bool { receivesScanEvents && isRealtimeConnected() }

/// Starts the `last_scanned_at` fallback monitor for a library whose scan
/// is shown as running from a realtime update but has no monitor yet (a
/// scan started outside Astrid, or restored from the subscription
/// snapshot). The monitor's first read becomes its baseline.
func startFallbackMonitorIfNeeded(_ libraryID: String) {
    guard scanMonitorTasks[libraryID] == nil else { return }
    startScanMonitor(libraryID: libraryID, baseline: nil)
}

// MARK: - State writes

func setScan(_ libraryID: String, _ value: ScanState) {
    var state = states[libraryID] ?? LibraryState()
    guard state.scan != value else { return }
    state.scan = value
    states[libraryID] = state
    switch value {
    case .starting, .accepted: break
    // The next scan needs a monitor with a baseline of its own.
    case .idle, .failed: scanMonitorTasks.removeValue(forKey: libraryID)?.cancel()
    }
    notifyChange()
}

func setRefresh(_ libraryID: String, _ value: LibraryAdminModel.LibraryAdminRefreshState) {
    var state = states[libraryID] ?? LibraryState()
    guard state.refresh != value else { return }
    state.refresh = value
    states[libraryID] = state
    notifyChange()
}

func notifyChange() {
    onChange?()
}
}
