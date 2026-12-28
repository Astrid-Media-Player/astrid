//
//  WebSessionController+AdminActivity.swift
//  Astrid
//
//  The acting administrator's server activity: the live playback sessions on
//  the server and which jobs are running. The toolbar's activity button reads
//  this on `admin.activityChanged`, and on a timer in case an event was lost,
//  only while the signed-in account is acting as administrator — the
//  admin role on the household's primary profile, Silo's `acting_admin` rule.
//

import Foundation

extension WebSessionController {

    /// Whether the session is acting as administrator right now: the admin
    /// role and the selected profile is the household's primary profile.
    ///
    /// Silo's web client's `isActingAdmin(user, profile)` policy: every other
    /// profile on an admin's account is treated as a regular viewer by the
    /// server's `acting_admin` gate, so admin options are not offered there.
    var isActingAdministrator: Bool {
        guard signInModel?.signedInAccount?.isAdministrator == true else { return false }
        guard let profile = homeModel?.profile else { return false }
        return profile.isPrimary
    }

    func makeAdminEvents() -> AdminRealtimeEvents {
        let events = AdminRealtimeEvents()
        events.isConnected = { [weak self] in self?.realtimeEvents?.isConnected == true }
        events.onActivityChanged = { [weak self] in
            guard let self, self.isActingAdministrator else { return }
            self.emitEvent(WebBridgeEvents.adminActivityChanged, [String: String]())
        }
        return events
    }

    /// `admin.activity`: the server activity for an acting administrator.
    /// Anyone else — a regular account, or an admin on a non-primary profile —
    /// gets `available: false` without a request, rather than an error.
    func handleAdminActivity(_ payload: [String: WebJSON]?) async throws -> WebAdminActivityState {
        let fields = try Self.requireObject(payload ?? [:], allowed: ["includeSessions"])
        let includeSessions = fields["includeSessions"] == nil ? false : try Self.boolField(fields, "includeSessions")
        guard let home = homeModel else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        guard isActingAdministrator else {
            return Self.unavailableActivity
        }
        guard let scope = await home.scope() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        do {
            let client = adminActivityClient ?? HomeClient()
            async let summaryRead = client.playbackSummary(scope)
            async let jobsRead = client.jobs(scope)
            let (summary, page) = try await (summaryRead, jobsRead)
            // Keep the summary count and fall back to its read-only rows if
            // the detailed list is unavailable. Never join sessions by title.
            var sessions = summary.sessions
            if includeSessions && summary.watching > 0 {
                do {
                    sessions = try await client.playbackSessions(scope)
                } catch let error as SiloAPIError where Self.isNotActingAdministrator(error) {
                    return Self.unavailableActivity
                } catch {
                    // The summary is still usable without navigation.
                }
            }
            return WebAdminActivityState(
                available: true,
                failure: nil,
                streams: sessions.map { adminStream($0, baseURL: scope.baseURL) },
                jobs: page.items.filter(\.isActive).map(Self.adminJob),
                watchingCount: summary.watching,
                isLive: adminEvents.isLive
            )
        } catch let error as SiloAPIError where Self.isNotActingAdministrator(error) {
            // The server refused the acting-admin read (the role or profile
            // changed behind the UI): the activity is not available.
            return Self.unavailableActivity
        } catch {
            return WebAdminActivityState(
                available: true,
                failure: WebLoadFailure(LoadFailure.describe(error)),
                streams: [],
                jobs: [],
                watchingCount: 0
            )
        }
    }

    static var unavailableActivity: WebAdminActivityState {
        WebAdminActivityState(
            available: false,
            failure: nil,
            streams: [],
            jobs: [],
            watchingCount: 0
        )
    }

    /// The admin routes answer `403` to a caller that is not an acting
    /// administrator.
    static func isNotActingAdministrator(_ error: SiloAPIError) -> Bool {
        if case .problem(let problem) = error { return problem.status == 403 }
        return false
    }

    func adminStream(_ session: PlaybackSession, baseURL: URL) -> WebAdminStream {
        let posterURL: String? = session.posterURL.flatMap { raw -> String? in
            guard let resolved = Self.resolvedStreamPosterURL(raw, baseURL: baseURL) else { return nil }
            guard let itemID = session.itemID else { return resolved }
            return stampedArtworkURL(resolved, for: itemID)
        }
        return WebAdminStream(
            itemID: session.itemID,
            posterURL: posterURL,
            mediaTitle: session.mediaTitle,
            mediaType: session.mediaType,
            seriesTitle: session.seriesTitle,
            seasonNumber: session.seasonNumber,
            episodeNumber: session.episodeNumber,
            isPaused: session.isPaused,
            detail: session.detail
        )
    }

    /// Resolves the detailed session row's `poster_url` against the acting
    /// server so the web view can load it, keeping any reverse-proxy prefix.
    nonisolated static func resolvedStreamPosterURL(_ path: String, baseURL: URL) -> String? {
        ArtworkURLResolver.displayString(path, against: baseURL)
    }

    static func adminJob(_ job: AdminJob) -> WebAdminJob {
        var label: String?
        if let progress = job.progress, progress.total > 0 {
            label = progress.unit.isEmpty
                ? "\(progress.current)/\(progress.total)"
                : "\(progress.current)/\(progress.total) \(progress.unit)"
        }
        return WebAdminJob(
            id: job.id,
            kind: job.kind,
            title: job.title,
            state: job.state,
            terminal: job.terminal,
            progress: job.fraction,
            progressLabel: label
        )
    }
}
