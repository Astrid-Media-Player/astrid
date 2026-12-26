//
//  SeasonalDecoration.swift
//  Astrid
//
//  The seasonal calendar: which decoration, if any, suits a date. The hosted
//  frontend only draws what this decides (`AppStateSnapshot.seasonalDecoration`).
//

import Foundation

/// A decoration the browsing interface can draw. The raw values are the wire
/// values mirrored by `SeasonalDecoration` in Frontend/src/bridge/types.ts.
nonisolated enum SeasonalDecoration: String, Codable, Sendable {
    case christmas
    case newYear
    case halloween
}

/// An inclusive run of days that returns every year.
nonisolated struct Season: Equatable, Sendable {
    /// A day of the year, ordered by month and then day.
    struct Day: Comparable, Sendable {
        let month: Int
        let day: Int

        static func < (lhs: Day, rhs: Day) -> Bool {
            (lhs.month, lhs.day) < (rhs.month, rhs.day)
        }
    }

    let decoration: SeasonalDecoration
    let first: Day
    let last: Day

    func contains(_ day: Day) -> Bool {
        // A season that starts later in the year than it ends runs over New Year.
        first <= last ? (first...last).contains(day) : day >= first || day <= last
    }

    /// Every season Astrid decorates for. They must not overlap. To add one, add
    /// its entry here and its artwork in the frontend's `SeasonalDecorations`.
    static let all = [
        Season(decoration: .halloween, first: Day(month: 10, day: 25), last: Day(month: 10, day: 31)),
        Season(decoration: .christmas, first: Day(month: 12, day: 1), last: Day(month: 12, day: 26)),
        Season(decoration: .newYear, first: Day(month: 12, day: 31), last: Day(month: 1, day: 2))
    ]

    /// The decoration for the local day `date` falls on. The dates are Gregorian
    /// whichever calendar the Mac displays.
    static func decoration(
        on date: Date, timeZone: TimeZone = .autoupdatingCurrent
    ) -> SeasonalDecoration? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = Day(
            month: calendar.component(.month, from: date),
            day: calendar.component(.day, from: date))
        return all.first { $0.contains(day) }?.decoration
    }
}
