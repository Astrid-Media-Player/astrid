//
//  WatchedDate.swift
//  Astrid
//

import Foundation

/// Formats a `YYYY-MM-DD` air date in the Mac's own locale and date preferences.
///
/// The contract sends dates as `YYYY-MM-DD`, which reads like a database key
/// rather than a date. A Mac user expects `27 Mar 2026`, or whatever their
/// region and date order choose. The value is parsed at noon in the current
/// time zone so a daylight-saving transition can never move it to another day.
nonisolated enum AirDateFormatter {
    /// A date as the interface shows it, or nil when the server sent something
    /// that is not a calendar date.
    static func display(_ raw: String, timeZone: TimeZone = .current) -> String? {
        guard let date = parse(raw, timeZone: timeZone) else { return nil }
        return L10nFormat.date(date, timeZone: timeZone)
    }

    /// The calendar date `raw` names, at noon in `timeZone`.
    static func parse(_ raw: String, timeZone: TimeZone = .current) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = trimmed.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2])
        else { return nil }
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = timeZone
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        guard let date = calendar.date(from: components),
              calendar.component(.year, from: date) == year,
              calendar.component(.month, from: date) == month,
              calendar.component(.day, from: date) == day
        else { return nil }
        return date
    }
}
