//
//  WebSessionController+SeasonalDecorations.swift
//  Astrid
//
//  Decides whether the hosted interface is decorated, and keeps that answer
//  current while Astrid stays open.
//

import Foundation

extension WebSessionController {
    var currentSeasonalEffects: WebSeasonalEffectsState? {
        guard let decoration = Season.decoration(on: seasonalDate()) else { return nil }
        return WebSeasonalEffectsState(
            decoration: decoration,
            enabled: WebPreferenceItem.seasonalDecorationsEnabled(in: localPreferences),
            canDraw: playback.mode == .hidden
        )
    }

    /// Reports a seasonal boundary without sending duplicate snapshots.
    func refreshSeasonalDecoration() {
        guard currentSeasonalEffects != lastSnapshot?.seasonalEffects else { return }
        emitSnapshotIfChanged()
    }

    /// This command is available before there is an account or server.
    func handleSetSeasonalDecorations(_ payload: [String: WebJSON]?) throws -> WebJSON? {
        let fields = try Self.requireObject(payload, allowed: ["value"])
        try saveLocalBooleanPreference(key: WebPreferenceItem.seasonalDecorationsKey, fields: fields)
        return nil
    }

    /// Follows the local date. macOS posts these at midnight, on waking to a new
    /// day, and when the clock or time zone is changed, so no timer is needed.
    func observeSeasonalDate() {
        guard seasonalDateObservers.isEmpty else { return }
        seasonalDateObservers = [
            .NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange
        ].map { name in
            NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshSeasonalDecoration() }
            }
        }
    }

    func stopObservingSeasonalDate() {
        seasonalDateObservers.forEach(NotificationCenter.default.removeObserver)
        seasonalDateObservers = []
    }
}
