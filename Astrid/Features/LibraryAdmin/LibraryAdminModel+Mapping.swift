//
//  LibraryAdminModel+Mapping.swift
//  Astrid
//
//  Snapshot mapping and error mapping for `LibraryAdminModel`.
//

import Foundation

@MainActor
extension LibraryAdminModel {
// MARK: - Snapshot mapping

static func operation(_ state: ScanState) -> LibraryAdminSnapshot.Operation {
    switch state {
    case .idle:
        return .idle
    case .starting:
        return .init(
            phase: "starting", progress: nil, detail: nil, message: nil, isBusy: true
        )
    case .accepted:
        return .init(
            phase: "running", progress: nil, detail: nil, message: nil, isBusy: true
        )
    // (`.accepted` matches `.accepted(baseline:)` with any baseline; the
    // snapshot reports the scan as running while it runs.)
    case .failed(let message):
        return .init(
            phase: "failed", progress: nil, detail: nil, message: message, isBusy: false
        )
    }
}

static func operation(_ state: LibraryAdminModel.LibraryAdminRefreshState) -> LibraryAdminSnapshot.Operation {
    switch state {
    case .idle:
        return .idle
    case .starting:
        return .init(
            phase: "starting", progress: nil, detail: nil, message: nil, isBusy: true
        )
    case .running(let job):
        return .init(
            phase: "running", progress: fraction(of: job), detail: nil, message: nil, isBusy: true
        )
    case .canceling(let job):
        return .init(
            phase: "canceling", progress: fraction(of: job), detail: nil, message: nil, isBusy: true
        )
    case .succeeded(let job):
        return .init(
            phase: "succeeded", progress: 1, detail: refreshDetail(job), message: nil, isBusy: false,
            isPartial: (job.refreshResult?.failed ?? 0) > 0
        )
    case .canceled:
        return .init(
            phase: "canceled", progress: nil, detail: nil, message: nil, isBusy: false
        )
    case .failed(let message):
        return .init(
            phase: "failed", progress: nil, detail: nil, message: message, isBusy: false
        )
    }
}

static func fraction(of job: LibraryJob) -> Double? {
    guard let progress = job.progress, progress.total > 0 else { return nil }
    return min(max(Double(progress.current) / Double(progress.total), 0), 1)
}

static func refreshDetail(_ job: LibraryJob) -> String? {
    guard let result = job.refreshResult else { return nil }
    if result.refreshed == 0 && result.failed == 0 {
        return L10n.string("No items needed refreshing.")
    }
    let refreshed = result.refreshed == 1
        ? L10n.string("1 item was refreshed.")
        : L10n.string("{count} items were refreshed.", arguments: ["count": L10nFormat.count(result.refreshed)])
    guard result.failed > 0 else { return refreshed }
    let failed = result.failed == 1
        ? L10n.string("1 item could not be refreshed.")
        : L10n.string("{count} items could not be refreshed.", arguments: ["count": L10nFormat.count(result.failed)])
    return refreshed + " " + failed
}

static func jobFailureMessage(_ job: LibraryJob) -> String {
    if let failure = job.failure {
        let detail = failure.detail.trimmingCharacters(in: .whitespacesAndNewlines)
        if !detail.isEmpty { return detail }
        if !failure.title.isEmpty { return failure.title }
    }
    return L10n.string("The metadata refresh failed.")
    }
}
