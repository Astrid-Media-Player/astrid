//
//  DownloadActivity.swift
//  Astrid
//

import Foundation

/// Keeps downloads moving while Astrid is in the background. A plugged-in Mac
/// stays awake until they finish. On battery it may still sleep, and they pick
/// up again on wake.
@MainActor
final class DownloadActivity {
    private let isOnBattery: @MainActor () -> Bool
    private let power = PowerSource()
    private(set) var assertion: ActivityAssertion?
    private(set) var keepsMacAwake = false

    init(isOnBattery: @escaping @MainActor () -> Bool = { PowerSource.isOnBattery }) {
        self.isOnBattery = isOnBattery
    }

    func update(isTransferring: Bool) {
        guard isTransferring != (assertion != nil) else { return }
        if isTransferring {
            hold()
            power.observe { [weak self] in self?.powerSourceChanged() }
        } else {
            power.stop()
            assertion?.release()
            assertion = nil
            keepsMacAwake = false
        }
    }

    func powerSourceChanged() {
        guard assertion != nil, keepsMacAwake == isOnBattery() else { return }
        hold()
    }

    private func hold() {
        keepsMacAwake = !isOnBattery()
        let next = ActivityAssertion(
            keepsMacAwake ? .userInitiated : .userInitiatedAllowingIdleSystemSleep,
            reason: "Downloading for offline playback")
        next.hold()
        assertion?.release()
        assertion = next
    }
}
