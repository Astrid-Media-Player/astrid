import Foundation

/// Local to this Mac. The profile still determines whether Next Up is offered.
nonisolated struct PlayerTiming: Codable, Equatable, Sendable {
    enum Controls: String, Codable { case normal, extended, always }
    enum Countdown: String, Codable {
        case standard, extended, manual

        var seconds: Int? {
            switch self {
            case .standard: 10
            case .extended: 30
            case .manual: nil
            }
        }
    }

    var controls: Controls = .normal
    var countdown: Countdown = .standard
}

nonisolated struct PlayerTimingStore {
    var defaults: UserDefaults = .standard
    private let controlsKey = "player.controlsTiming"
    private let countdownKey = "player.nextUpTiming"

    var value: PlayerTiming {
        PlayerTiming(
            controls: defaults.string(forKey: controlsKey).flatMap(PlayerTiming.Controls.init(rawValue:)) ?? .normal,
            countdown: defaults.string(forKey: countdownKey).flatMap(PlayerTiming.Countdown.init(rawValue:)) ?? .standard)
    }

    func save(_ timing: PlayerTiming) {
        defaults.set(timing.controls.rawValue, forKey: controlsKey)
        defaults.set(timing.countdown.rawValue, forKey: countdownKey)
    }
}
