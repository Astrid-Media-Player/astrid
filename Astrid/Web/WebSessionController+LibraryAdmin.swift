//
//  WebSessionController+LibraryAdmin.swift
//  Astrid
//
//  The bridge handlers for the sidebar's library management actions: scanning
//  a library's files (`libraryAdmin.scan`), refreshing a library's metadata
//  (`libraryAdmin.refresh`), stopping a running refresh (`libraryAdmin.cancel`)
//  and reading the per-library state the menu draws (`libraryAdmin.state`).
//
//  Both operations are acting-admin only (Silo's `acting_admin` gate: the
//  admin role on the household's primary profile). A caller who is not acting
//  as administrator is refused without a request being made; a `403` from the
//  server is reported as the permission it is.
//

import Foundation

extension WebSessionController {

    /// The live library-management model, made on first use. It answers to the
    /// acting-administrator policy and the home model's profile scope.
    func libraryAdminModelIfNeeded() -> LibraryAdminModel {
        if let existing = libraryAdminModel { return existing }
        let model = LibraryAdminModel(
            client: libraryAdminClient ?? HomeClient(),
            isActingAdministrator: { [weak self] in self?.isActingAdministrator == true },
            scope: { [weak self] in
                guard let home = self?.homeModel else { return nil }
                return await home.scope()
            }
        )
        model.isRealtimeConnected = { [weak self] in self?.realtimeEvents?.isConnected == true }
        model.jobEvents = adminEvents
        model.onChange = { [weak self] in
            self?.emitLibraryAdminChanged()
        }
        libraryAdminModel = model
        return model
    }

    /// `libraryAdmin.state`: the per-library operation state. A non-acting
    /// administrator answers `available: false` with no libraries, without
    /// asking the server.
    func handleLibraryAdminState(_ payload: [String: WebJSON]?) async throws -> LibraryAdminSnapshot {
        _ = try Self.requireObject(payload, allowed: [])
        guard isActingAdministrator else {
            return LibraryAdminSnapshot(available: false, libraries: [])
        }
        let model = libraryAdminModelIfNeeded()
        // First read (or after a reconnect): adopt Silo's own active refresh
        // jobs so the indicators reflect the server's actual state, not just
        // what this session started. Active scans arrive from the session
        // events socket's admin-only `scans` channel (or its subscription
        // snapshot).
        await model.restoreActiveJobs()
        return model.snapshot()
    }

    /// `libraryAdmin.scan`: starts a filesystem scan of one library
    /// (`startLibraryScan`).
    func handleLibraryAdminScan(_ payload: [String: WebJSON]?) async throws -> WebLibraryAdminResult {
        let fields = try Self.requireObject(payload, allowed: ["libraryID"])
        let libraryID = try Self.stringField(fields, "libraryID")
        guard isActingAdministrator else {
            throw WebBridgeError(.internalError, "library scanning is available to the acting administrator")
        }
        let model = libraryAdminModelIfNeeded()
        let outcome = await SiloDiagnostics.withOperation("library.scan") {
            await model.scan(libraryID)
        }
        return Self.libraryAdminResult(action: "scan", libraryID: libraryID, outcome: outcome)
    }

    /// `libraryAdmin.refresh`: starts a metadata refresh of one library
    /// (`refreshLibraryMetadata`) and monitors the job. `mode` is `quick` (titles
    /// missing something) or `full` (every matched title).
    func handleLibraryAdminRefresh(_ payload: [String: WebJSON]?) async throws -> WebLibraryAdminResult {
        let fields = try Self.requireObject(payload, allowed: ["libraryID", "mode"])
        let libraryID = try Self.stringField(fields, "libraryID")
        guard isActingAdministrator else {
            throw WebBridgeError(.internalError, "library metadata refresh is available to the acting administrator")
        }
        guard let mode = LibraryRefreshBody.Mode(rawValue: fields["mode"]?.stringValue ?? "") else {
            throw WebBridgeError.invalidPayload("\"mode\" must be quick or full")
        }
        let model = libraryAdminModelIfNeeded()
        let outcome = await SiloDiagnostics.withOperation("library.refreshMetadata") {
            await model.refreshMetadata(libraryID, mode: mode)
        }
        return Self.libraryAdminResult(action: "refresh", libraryID: libraryID, outcome: outcome)
    }

    /// `libraryAdmin.cancel`: requests cancellation of a running metadata
    /// refresh for one library (`cancelLibraryJob`).
    func handleLibraryAdminCancel(_ payload: [String: WebJSON]?) async throws -> WebLibraryAdminResult {
        let fields = try Self.requireObject(payload, allowed: ["libraryID"])
        let libraryID = try Self.stringField(fields, "libraryID")
        guard isActingAdministrator else {
            throw WebBridgeError(.internalError, "cancelling a metadata refresh is available to the acting administrator")
        }
        let model = libraryAdminModelIfNeeded()
        let outcome = await SiloDiagnostics.withOperation("library.cancelRefresh") {
            await model.cancelRefresh(libraryID)
        }
        return Self.libraryAdminResult(action: "cancel", libraryID: libraryID, outcome: outcome)
    }

    static func libraryAdminResult(
        action: String, libraryID: String, outcome: LibraryAdminOutcome
    ) -> WebLibraryAdminResult {
        switch outcome {
        case .accepted:
            return WebLibraryAdminResult(
                action: action, libraryID: libraryID, outcome: .accepted,
                message: nil, jobID: nil
            )
        case .alreadyInProgress:
            return WebLibraryAdminResult(
                action: action, libraryID: libraryID, outcome: .alreadyInProgress,
                message: nil, jobID: nil
            )
        case .failed(let message):
            return WebLibraryAdminResult(
                action: action, libraryID: libraryID, outcome: .failed,
                message: message, jobID: nil
            )
        }
    }

    /// Tells the sidebar that a library's management state changed.
    func emitLibraryAdminChanged() {
        guard isActingAdministrator, let model = libraryAdminModel else { return }
        emitEvent(WebBridgeEvents.libraryAdminChanged, model.snapshot())
    }
}
