import Foundation

/// Silo settings v1. Only the threshold persists on this Mac. Each viewer
/// start gets a fresh streak, including Play Now on the end card.
struct StillWatching {
    static let key = "player.passout_threshold"
    static let range = 0...20
    static let standard = 3

    static func validated(_ number: Double) -> Int? {
        guard let count = Int(exactly: number), range.contains(count) else { return nil }
        return count
    }

    static func stored(in defaults: UserDefaults = .standard) -> Int? {
        guard let value = defaults.object(forKey: key) as? NSNumber,
              CFGetTypeID(value) != CFBooleanGetTypeID() else { return nil }
        return validated(value.doubleValue)
    }

    var automaticStarts = 0
    var threshold = StillWatching.stored() ?? standard

    var requiresConfirmation: Bool {
        threshold > 0 && automaticStarts >= threshold
    }
}
