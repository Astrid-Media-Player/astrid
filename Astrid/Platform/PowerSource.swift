//
//  PowerSource.swift
//  Astrid
//

import Foundation
import IOKit.ps
import notify

/// Whether the Mac is running from its battery, and when that changes.
@MainActor
final class PowerSource {
    static var isOnBattery: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return source as String == kIOPMBatteryPowerKey
    }

    private var token = NOTIFY_TOKEN_INVALID

    /// Calls back on the main actor each time the Mac is plugged in or unplugged.
    func observe(_ onChange: @escaping @MainActor () -> Void) {
        stop()
        notify_register_dispatch(kIOPSNotifyPowerSource, &token, .main) { _ in
            MainActor.assumeIsolated { onChange() }
        }
    }

    func stop() {
        guard token != NOTIFY_TOKEN_INVALID else { return }
        notify_cancel(token)
        token = NOTIFY_TOKEN_INVALID
    }
}
