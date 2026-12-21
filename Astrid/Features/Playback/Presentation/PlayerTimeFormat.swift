import Foundation

/// Silo's profile clock preference affects wall time, never media durations.
nonisolated enum PlayerTimeFormat: String, Sendable {
    case auto
    case twelveHour = "12h"
    case twentyFourHour = "24h"

    static let key = "ui.time_format"

    func format(
        _ date: Date,
        locale: Locale = L10nFormat.locale, timeZone: TimeZone = .autoupdatingCurrent
    ) -> String {
        var components = Locale.Components(locale: locale)
        switch self {
        case .auto: components.hourCycle = Locale.autoupdatingCurrent.hourCycle
        case .twelveHour: components.hourCycle = .oneToTwelve
        case .twentyFourHour: components.hourCycle = .zeroToTwentyThree
        }
        let style = Date.FormatStyle(
            date: .omitted, time: .shortened, locale: Locale(components: components), timeZone: timeZone)
        return date.formatted(style)
    }
}

nonisolated extension EffectiveSettings {
    var playerTimeFormat: PlayerTimeFormat {
        let raw = items.first { $0.key == PlayerTimeFormat.key }?.value?.stringValue
        return raw.flatMap(PlayerTimeFormat.init(rawValue:)) ?? .auto
    }
}
