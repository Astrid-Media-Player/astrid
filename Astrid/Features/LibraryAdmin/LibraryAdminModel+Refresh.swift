//
//  LibraryAdminModel+Refresh.swift
//  Astrid
//
//  Metadata refresh submission, job polling and refresh state application
//  for `LibraryAdminModel`.
//

import Foundation

@MainActor
extension LibraryAdminModel {
    // MARK: - Refresh

    /// Per-library refresh state. `phase` values: `idle`, `starting`,
    /// `running`, `canceling`, `succeeded`, `failed`, `canceled`.
    enum LibraryAdminRefreshState: Equatable {
        case idle
        /// The `POST …/refresh-metadata` request is in flight.
        case starting
        /// A job is queued or running; `job` is the last read of it.
        case running(LibraryJob)
        /// Cancellation requested (the job reports `canceling`).
        case canceling(LibraryJob)
        case succeeded(LibraryJob)
        case canceled(LibraryJob)
        case failed(String)
    }

    func performRefresh(_ libraryID: String, mode: LibraryRefreshBody.Mode) async -> LibraryAdminOutcome {
        setRefresh(libraryID, .starting)
        guard let scope = await scope() else {
            let message = LoadFailure(kind: .signedOut).message
            setRefresh(libraryID, .failed(message))
            return .failed(message: message)
        }
        do {
            let job = try await client.refreshLibraryMetadata(libraryID: libraryID, mode: mode, scope)
            setRefresh(libraryID, .running(job))
            // Monitor until terminal; this does not block the caller's answer
            // (the accepted job is reported straight away), it runs in a
            // separate task so the bridge reply lands immediately.
            startPolling(jobID: job.id, libraryID: libraryID)
            return .accepted
        } catch let error as SiloAPIError where Self.isForbidden(error) {
            let message = L10n.string("Only the server administrator can refresh library metadata.")
            setRefresh(libraryID, .failed(message))
            return .failed(message: message)
        } catch let error as SiloAPIError where Self.isConflict(error) {
            // Silo's per-library refresh lock: a refresh is already queued or
            // running for this library. Report that state, not a fault.
            let message = L10n.string("A metadata refresh is already in progress for this library.")
            setRefresh(libraryID, .failed(message))
            return .failed(message: message)
        } catch {
            let message = Self.message(for: error)
            setRefresh(libraryID, .failed(message))
            return .failed(message: message)
        }
    }

    func startPolling(jobID: String, libraryID: String) {
        pollTasks[libraryID]?.cancel()
        pollTasks[libraryID] = Task { [weak self] in
            await self?.poll(jobID: jobID, libraryID: libraryID, etag: nil)
        }
    }

    /// Polls `getLibraryJob` until the job is terminal, or until the task is
    /// cancelled (profile change, reset). Honours `Retry-After` and sends the
    /// last `ETag` as `If-None-Match` so an unchanged job answers `304`.
    func poll(jobID: String, libraryID: String, etag: String?) async {
        var currentETag = etag
        var delaySeconds = Self.defaultPollSeconds
        var failures = 0
        while !Task.isCancelled {
            do {
                try await AdminRealtimeEvents.wait(
                    for: jobID, delay: .seconds(delaySeconds), events: jobEvents, sleep: sleep)
            } catch {
                return
            }
            if Task.isCancelled { return }
            let resolvedScope = await scope()
            guard !Task.isCancelled else { return }
            guard let scope = resolvedScope else {
                let message = LoadFailure(kind: .signedOut).message
                setRefresh(libraryID, .failed(message))
                return
            }
            switch await pollOnce(
                jobID: jobID, libraryID: libraryID, scope: scope,
                etag: &currentETag, delaySeconds: &delaySeconds
            ) {
            case .continuePolling:
                failures = 0
            case .stop:
                return
            case .failure:
                // A failed read: keep the last known state for a few tries, then
                // stop claiming the job is running rather than showing an
                // indicator indefinitely. A later state read re-syncs from
                // `listAdminJobs`.
                failures += 1
                if failures >= Self.maxConsecutivePollFailures {
                    pollGaveUp(libraryID)
                    return
                }
                delaySeconds = Self.defaultPollSeconds
            }
        }
    }

    enum PollOutcome {
        case continuePolling
        case stop
        case failure
    }

    func pollOnce(
        jobID: String, libraryID: String, scope: ProfileScope,
        etag: inout String?, delaySeconds: inout Int
    ) async -> PollOutcome {
        do {
            let result = try await client.libraryJob(jobID: jobID, ifNoneMatch: etag, scope)
            guard !Task.isCancelled else { return .stop }
            etag = result.etag ?? etag
            if let job = result.job {
                apply(job: job, libraryID: libraryID)
                if job.terminal { return .stop }
            }
            delaySeconds = max(result.retryAfter ?? Self.defaultPollSeconds, Self.minimumPollSeconds)
            return .continuePolling
        } catch let error as SiloAPIError where Self.isForbidden(error) || Self.isNotFound(error) {
            guard !Task.isCancelled else { return .stop }
            // The job is hidden or gone (the administrator role or profile
            // changed, or the job was pruned). Stop polling; the state no
            // longer claims the refresh is running.
            let message = L10n.string("This metadata refresh is no longer available.")
            setRefresh(libraryID, .failed(message))
            needsRestore = true
            return .stop
        } catch is CancellationError {
            return .stop
        } catch {
            return Task.isCancelled ? .stop : .failure
        }
    }

    func pollGaveUp(_ libraryID: String) {
        switch states[libraryID]?.refresh ?? .idle {
        case .running, .canceling: setRefresh(libraryID, .idle)
        default: break
        }
        cancelRequested.remove(libraryID)
        needsRestore = true
    }

    /// Applies a read of the refresh job to the library's state.
    func apply(job: LibraryJob, libraryID: String) {
        setRefresh(libraryID, refreshState(for: job, libraryID: libraryID))
        if job.terminal { cancelRequested.remove(libraryID) }
    }

    /// The refresh state a job read implies for `libraryID`.
    func refreshState(for job: LibraryJob, libraryID: String) -> LibraryAdminRefreshState {
        if job.didSucceed { return .succeeded(job) }
        if job.didFail { return .failed(Self.jobFailureMessage(job)) }
        if job.wasCanceled { return .canceled(job) }
        if job.state == "canceling" || cancelRequested.contains(libraryID) {
            // Once cancellation was requested, a read that raced it and still
            // says `running` must not walk the phase back from `canceling`.
            return .canceling(job)
        }
        return .running(job)
    }
}
