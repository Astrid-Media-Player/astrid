//
//  DownloadRateLimit.swift
//  Astrid
//

import Foundation

/// Silo refused a download action without starting it.
nonisolated struct DownloadRateLimit: Error, Equatable, Sendable {
    let seconds: Int

    init(seconds: Int) {
        self.seconds = max(seconds, 1)
    }

    init(retryAfter: String?) {
        let seconds = retryAfter.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        self.init(seconds: seconds.flatMap { $0 > 0 ? $0 : nil } ?? 30)
    }

    static func from(status: Int, retryAfter: String?) -> Self? {
        guard status == 429 else { return nil }
        return Self(retryAfter: retryAfter)
    }
}
