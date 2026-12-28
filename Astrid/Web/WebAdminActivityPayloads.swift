//
//  WebAdminActivityPayloads.swift
//  Astrid
//
//  The server activity (streams + jobs) wire shapes for the toolbar's admin
//  activity button, in lockstep with Frontend/src/bridge/types.ts.
//

import Foundation

/// The admin reads behind the activity button: live playback
/// and the retained jobs. `HomeClient` is the live implementation; tests can
/// inject a scripted one through `WebSessionController.adminActivityClient`.
nonisolated protocol WebAdminActivityClient: Sendable {
    func playbackSummary(_ scope: ProfileScope) async throws -> PlaybackSummary
    func playbackSessions(_ scope: ProfileScope) async throws -> [PlaybackSession]
    func jobs(_ scope: ProfileScope) async throws -> AdminJobsPage
}

extension HomeClient: WebAdminActivityClient {}

nonisolated struct WebAdminStream: Codable, Equatable, Sendable {
    let itemID: String?
    /// The title's poster, resolved against the acting server for the web view.
    let posterURL: String?
    let mediaTitle: String
    let mediaType: String
    let seriesTitle: String?
    let seasonNumber: Int?
    let episodeNumber: Int?
    let isPaused: Bool
    /// The series · S1 E2 line print, or the kind for a film.
    let detail: String
}

nonisolated struct WebAdminJob: Codable, Equatable, Sendable {
    let id: String
    let kind: String
    let title: String
    let state: String
    let terminal: Bool
    /// Progress 0–1 when the job reported a total, else nil.
    let progress: Double?
    let progressLabel: String?
}

nonisolated struct WebAdminActivityState: Codable, Equatable, Sendable {
    static let schemaVersion = "admin.activity.v1"

    let schema: String
    /// Whether the signed-in account is acting as administrator (the admin
    /// role on the household's primary profile) and the activity is readable.
    let available: Bool
    let failure: WebLoadFailure?
    /// Every live playback session on the server (the summary's bounded sample).
    let streams: [WebAdminStream]
    /// Jobs still working (queued or running), newest first.
    let jobs: [WebAdminJob]
    /// Total live streams on the server (the summary's count: streams may be capped).
    let watchingCount: Int
    /// Whether `admin.activityChanged` announces every change right now.
    let isLive: Bool

    init(
        available: Bool,
        failure: WebLoadFailure?,
        streams: [WebAdminStream],
        jobs: [WebAdminJob],
        watchingCount: Int,
        isLive: Bool = false
    ) {
        schema = Self.schemaVersion
        self.available = available
        self.failure = failure
        self.streams = streams
        self.jobs = jobs
        self.watchingCount = watchingCount
        self.isLive = isLive
    }
}
