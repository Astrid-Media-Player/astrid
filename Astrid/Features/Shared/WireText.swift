//
//  WireText.swift
//  Astrid
//
//  Text forms used in payloads and on disk. Both run once per row of a list,
//  where `ISO8601DateFormatter` and `String(format:)` cost far more than the
//  work around them.
//

import Foundation

nonisolated extension Date {
    /// ISO 8601 in UTC with milliseconds: `2026-01-02T03:04:05.678Z`.
    var iso8601Milliseconds: String {
        // The style drops what is left of a millisecond, so round to it first.
        addingTimeInterval(0.0005).formatted(ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    /// ISO 8601 in UTC to the second: `2026-01-02T03:04:05Z`.
    var iso8601Seconds: String { formatted(.iso8601) }
}

nonisolated extension Sequence where Element == UInt8 {
    /// Two lowercase hexadecimal digits for each byte.
    var hexString: String {
        let digits = Array("0123456789abcdef".utf8)
        var text: [UInt8] = []
        text.reserveCapacity(underestimatedCount * 2)
        for byte in self {
            text.append(digits[Int(byte >> 4)])
            text.append(digits[Int(byte & 0xF)])
        }
        return String(bytes: text, encoding: .ascii) ?? ""
    }
}
