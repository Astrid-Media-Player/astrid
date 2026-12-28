//  NotificationTone.swift
//  Astrid

/// How long a passive notice stays visible. Actions always wait for a decision.
nonisolated enum NotificationTone: String {
    case success, neutral, warning, error, progress

    var durationMS: Int? {
        switch self {
        case .success: 4000
        case .neutral: 5000
        case .warning: 8000
        case .progress, .error: nil
        }
    }
}
