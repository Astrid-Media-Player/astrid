//
//  WebSessionController+SeasonalDecorations.swift
//  Astrid
//
//  Decides whether the hosted interface is decorated, and keeps that answer
//  current while Astrid stays open.
//

import Foundation

extension WebSessionController {
    /// The decoration to draw now. There is none while the player is on screen
    /// in any size, so nothing moves behind or beside a video.
    var currentSeasonalDecoration: SeasonalDecoration? {
        guard playback.mode == .hidden,
              WebPreferenceItem.seasonalDecorationsEnabled(in: localPreferences) else { return nil }
        return Season.decoration(on: seasonalDate())
    }

    /// Reports a decoration that started or ended. Playback calls this on every
    /// player update, so an unchanged answer must stay cheap.
    func refreshSeasonalDecoration() {
        guard currentSeasonalDecoration != lastSnapshot?.seasonalDecoration else { return }
        emitSnapshotIfChanged()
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
