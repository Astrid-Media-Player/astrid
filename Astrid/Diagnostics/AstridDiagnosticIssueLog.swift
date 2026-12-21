//
//  AstridDiagnosticIssueLog.swift
//  Astrid
//
//  A bounded, deduplicated history of safe diagnostic categories. Production
//  call sites record only typed issue codes; raw errors, messages and
//  identifiers never enter this log.
//

import Foundation

nonisolated final class AstridDiagnosticIssueLog: @unchecked Sendable {
    static let shared = AstridDiagnosticIssueLog()

    private struct Entry {
        var summary: AstridDiagnosticIssueSummary
        var lastSeen: Date
    }

    private let lock = NSLock()
    private var entries: [Entry] = []
    private let maximumStoredEntries: Int

    init(maximumStoredEntries: Int = AstridDiagnosticsLimits.maximumStoredIssueEntries) {
        self.maximumStoredEntries = max(1, maximumStoredEntries)
    }

    func record(
        _ code: AstridDiagnosticIssueCode,
        operation: String? = nil,
        status: Int? = nil,
        urlErrorCode: Int? = nil,
        at date: Date = Date()
    ) {
        record(
            AstridDiagnosticIssueSummary(
                code: code, operation: operation, status: status, urlErrorCode: urlErrorCode),
            at: date)
    }

    func record(_ raw: AstridDiagnosticIssueSummary, at date: Date = Date()) {
        var summary = raw.normalized()
        summary.count = min(max(summary.count, 1), AstridDiagnosticsLimits.maximumDisplayedCount)
        let key = summary.key
        lock.lock()
        defer { lock.unlock() }
        if let index = entries.firstIndex(where: { $0.summary.key == key }) {
            let current = entries[index].summary.count
            entries[index].summary.count = min(
                AstridDiagnosticsLimits.maximumDisplayedCount,
                current + summary.count)
            entries[index].lastSeen = date
            return
        }
        if entries.count >= maximumStoredEntries {
            entries.removeFirst(entries.count - maximumStoredEntries + 1)
        }
        entries.append(Entry(summary: summary, lastSeen: date))
    }

    /// Aggregated issues seen within the recent-error window.
    func snapshot(since date: Date) -> [AstridDiagnosticIssueSummary] {
        lock.lock()
        defer { lock.unlock() }
        return entries
            .filter { $0.lastSeen >= date }
            .map(\.summary)
    }

    func snapshot() -> [AstridDiagnosticIssueSummary] {
        lock.lock()
        defer { lock.unlock() }
        return entries.map(\.summary)
    }

    func clear() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
    }
}

// MARK: - Existing API record mapping

nonisolated enum AstridDiagnosticIssueMapper {
    /// Maps recent failed `SiloDiagnostics` records to safe, deduplicated
    /// issue summaries. Only kind, operation-name allowlist membership, HTTP
    /// status and transport classification are read; URLs, headers, bodies,
    /// server text and identifiers are never touched.
    static func issues(
        from records: [SiloDiagnosticRecord],
        now: Date = Date()
    ) -> [AstridDiagnosticIssueSummary] {
        let cutoff = now.addingTimeInterval(-AstridDiagnosticsLimits.recentErrorWindow)
        return records.compactMap { record in
            guard let timestamp = parseTimestamp(record.timestamp), timestamp >= cutoff else {
                return nil
            }
            return issue(from: record)
        }
    }

    static func issue(from record: SiloDiagnosticRecord) -> AstridDiagnosticIssueSummary? {
        let operation = AstridDiagnosticsSanitizer.safeOperation(record.operation)
        switch record.kind {
        case .success:
            return nil
        case .httpFailure:
            return AstridDiagnosticIssueSummary(
                code: .httpFailure,
                operation: operation,
                status: AstridDiagnosticsSanitizer.safeStatus(record.httpStatus ?? record.failure?.httpStatus))
        case .transportFailure:
            let failure = record.failure
            let code = transportCode(failure?.transport)
            return AstridDiagnosticIssueSummary(
                code: code,
                operation: operation,
                urlErrorCode: AstridDiagnosticsSanitizer.safeURLErrorCode(failure?.underlyingCode))
        case .decodingFailure:
            return AstridDiagnosticIssueSummary(
                code: .responseDecodeFailure,
                operation: operation,
                status: AstridDiagnosticsSanitizer.safeStatus(record.httpStatus ?? record.failure?.httpStatus))
        case .serializationFailure:
            return AstridDiagnosticIssueSummary(
                code: .requestEncodingFailure,
                operation: operation)
        case .resolutionFailure:
            return AstridDiagnosticIssueSummary(
                code: .invalidURL,
                operation: operation)
        }
    }

    private static func transportCode(_ kind: SiloTransportFailureKind?) -> AstridDiagnosticIssueCode {
        switch kind {
        case .timeout: .networkTimeout
        case .connection: .networkConnection
        case .tls: .networkTLS
        case .cancelled: .networkCancelled
        case .other, nil: .networkOther
        }
    }

    private static func parseTimestamp(_ raw: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: raw)
    }
}
