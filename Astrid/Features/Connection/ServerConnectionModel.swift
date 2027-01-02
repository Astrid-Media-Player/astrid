//
//  ServerConnectionModel.swift
//  Astrid
//

import Foundation
import Observation
import SwiftData

/// Drives the "Connect to your server" screen: the typed fields, the candidate
/// addresses they produce, the verification against Silo, and saving the
/// address that worked.
@MainActor
@Observable
final class ServerConnectionModel {
    /// Changing a field withdraws what was said about the previous value.
    var input = ServerAddressFormatter.Input() {
        didSet {
            guard input != oldValue, !isConnecting else { return }
            inputFailure = nil
            showsAddressConflict = false
            attempts = []
            connectedServer = nil
        }
    }

    /// Why the address was not accepted or did not connect.
    private(set) var inputFailure: InputFailure?
    var errorMessage: String? { inputFailure?.message }
    nonisolated enum TransportNotice: String, Codable, Sendable {
        case automaticHTTP
        case unencryptedHTTP
    }

    private(set) var transportNotice: TransportNotice?
    private(set) var isConnecting = false
    /// The verified server, saved only once its setup is complete.
    private(set) var connectedServer: VerifiedServer?
    /// Set when the address belongs to a different Silo deployment than a
    /// server already saved, so the two cannot share one local record.
    private(set) var showsAddressConflict = false

    /// The saved address being corrected, or nil when connecting to a server.
    @ObservationIgnored var editedAddress: String?
    /// Runs just before local data moves to an edited address, so nothing still
    /// writes under the old one.
    @ObservationIgnored var willMoveData: () -> Void = {}
    @ObservationIgnored var addressHistory = ServerAddressHistory()
    @ObservationIgnored private let retireAddress: (String) throws -> Void
    @ObservationIgnored private let connector: ServerConnector
    @ObservationIgnored var saveHandler: (ModelContext) throws -> Void = { try $0.save() }
    @ObservationIgnored private var connectTask: Task<Void, Never>?
    /// Stops outstanding requests and closes the client's connections when the
    /// screen goes away, instead of leaving them to be torn down implicitly.
    @ObservationIgnored private let invalidateConnector: @Sendable () -> Void

    /// Candidate addresses for what is currently typed, for the preview line.
    private(set) var candidateURLs: [URL] = []
    /// What each candidate answered in the last attempt, so a failure is not
    /// indistinguishable from an address that was never tried.
    private(set) var attempts: [ConnectionAttempt] = []

    /// Takes what is typed. A correction retires the last attempt's failure,
    /// and nothing is judged again until the next attempt.
    func edit(_ next: ServerAddressFormatter.Input) {
        input = next
        refreshPreview()
    }

    /// Re-derives everything that depends on the typed fields. Called when they
    /// change and before connecting, never while a view is being drawn.
    func refreshPreview() {
        candidateURLs = (try? ServerAddressFormatter.candidateURLs(for: input)) ?? []
        if candidateURLs.first?.scheme == "http" {
            transportNotice = .unencryptedHTTP
        } else if candidateURLs.contains(where: ServerAddressFormatter.isUnencrypted) {
            transportNotice = .automaticHTTP
        } else {
            transportNotice = nil
        }
    }

    /// The connector owns the probe, so there is one way to talk to a server
    /// and nothing can bypass the verification it performs.
    init() {
        retireAddress = { key in
            try MigratingCredentials().remove(for: key)
            RememberedProfileStore().remove(forServerKey: key)
        }
        let client = SiloAPIClient()
        connector = ServerConnector(probe: client)
        invalidateConnector = { client.invalidate() }
    }

    init(connector: ServerConnector, retireAddress: @escaping (String) throws -> Void = { _ in }) {
        self.retireAddress = retireAddress
        self.connector = connector
        invalidateConnector = {}
    }

    deinit {
        connectTask?.cancel()
        invalidateConnector()
    }

    /// Validates the fields and starts a connection attempt.
    func connect(modelContext: ModelContext) {
        guard !isConnecting else { return }
        let candidates: [URL]
        do {
            candidates = try ServerAddressFormatter.candidateURLs(for: input)
        } catch {
            inputFailure = ServerConnectionMessage.validationFailure(for: error)
            showsAddressConflict = false
            return
        }
        refreshPreview()
        inputFailure = nil
        showsAddressConflict = false
        attempts = candidates.map { ConnectionAttempt(address: $0, outcome: .notTried) }
        ServerDiagnosticStore.shared.reset()
        let connector = connector
        isConnecting = true
        connectTask = Task {
            let outcome = await connector.attempt(candidates: candidates)
            await run(outcome, candidates: candidates, modelContext: modelContext)
        }
    }

    /// Records what each candidate answered, in the order they were tried.
    func recordAttempts(_ results: [FailedAttempt]) {
        guard !attempts.isEmpty else { return }
        for result in results {
            guard let index = attempts.firstIndex(where: { $0.address == result.address }) else { continue }
            if case .notTried = attempts[index].outcome {
                switch result.error {
                case .connectionFailed(_, let failure):
                    attempts[index].outcome = .failed(failure)
                default:
                    attempts[index].outcome = .refused
                }
            }
        }
    }

    /// Marks the candidate that answered and the ones after it, which were
    /// never asked. A candidate before it that failed keeps its failure: the
    /// connector does not report those, but nothing may claim it was skipped
    /// when it was actually tried and refused.
    func recordSuccess(at address: URL) {
        guard let answered = attempts.firstIndex(where: { $0.address == address }) else { return }
        attempts[answered].outcome = .connected
        for index in attempts.indices where index > answered {
            if attempts[index].isNotTried { attempts[index].outcome = .skipped }
        }
    }

    func waitForResult() async {
        await connectTask?.value
    }

    func cancel() {
        connectTask?.cancel()
        connectTask = nil
        isConnecting = false
    }

    /// Cleaning up for a screen that is going away: stops the attempt and any
    /// request already waiting on the network.
    func stop() {
        cancel()
        invalidateConnector()
    }

    private func run(_ outcome: ConnectionOutcome, candidates: [URL], modelContext: ModelContext) async {
        // Cancelling already reset the screen, and another attempt may own it.
        guard !Task.isCancelled else { return }
        defer {
            isConnecting = false
            connectTask = nil
        }
        guard !outcome.stopped else { return }
        recordAttempts(outcome.failures)
        if let verified = outcome.verified {
            recordSuccess(at: verified.address.url)
            if verified.needsSetup {
                connectedServer = verified
            } else {
                connectedServer = nil
                finishSaving(verified, modelContext: modelContext)
            }
        } else if let refusal = outcome.refusal {
            connectedServer = nil
            inputFailure = ServerConnectionMessage.failure(for: refusal)
        }
    }

    private func finishSaving(_ verified: VerifiedServer, modelContext: ModelContext) {
        do {
            try save(verified, modelContext: modelContext)
            guard !Task.isCancelled else { return }
            connectedServer = verified
        } catch ServerSaveError.addressBelongsToAnotherServer {
            showsAddressConflict = true
            inputFailure = InputFailure(L10n.string(
                "This address now belongs to a different Silo server than the one saved for it. "
                    + "Remove the saved server first, then connect again."
            ), fields: [.address])
        } catch ServerSaveError.notTheEditedServer {
            inputFailure = InputFailure(L10n.string(
                "Astrid couldn’t confirm that this is the same Silo server. "
                    + "To use a different server, add it instead."), fields: [.address])
        } catch {
            AstridDiagnosticIssueLog.shared.record(.persistenceSaveFailure)
            inputFailure = InputFailure(L10n.string("Astrid could not save this server. Try again."))
        }
    }

    /// Keeps the verified address. The deployment identity groups a server
    /// reached by several addresses; the address is what requests use.
    /// One address belongs to one deployment. Replacing the record would
    /// silently drop the other server's local state.
    private func save(_ verified: VerifiedServer, modelContext: ModelContext) throws {
        let existing: [SavedServer]
        do {
            existing = try modelContext.fetch(FetchDescriptor<SavedServer>())
        } catch {
            AstridPersistenceDiagnostics.recordReadFailure(
                error, operation: "connection.save.fetch",
                storeURL: AstridPersistence.storeURL(for: modelContext.container))
            throw error
        }
        if let editedAddress {
            try saveEdit(of: editedAddress, as: verified, existing: existing, modelContext: modelContext)
            return
        }
        let current: SavedServer
        var retiredAddressKey: String?
        let deployment = existing.first { $0.belongsToSameDeployment(as: verified) }
        let holder = existing.first { $0.addressKey == verified.address.identityKey }
        // Older address keys fold case. A proxy path may be case-sensitive.
        if let holder, URL(string: holder.baseURL)?.path != URL(string: verified.address.displayString)?.path {
            throw ServerSaveError.addressBelongsToAnotherServer
        }
        if let holder, let heldID = holder.serverID, heldID != verified.serverID {
            throw ServerSaveError.addressBelongsToAnotherServer
        }
        if let deployment, let holder, deployment !== holder {
            throw ServerSaveError.addressBelongsToAnotherServer
        }
        if let server = deployment ?? holder {
            // A public identity alone cannot authorize moving tokens to a new origin.
            if server.addressKey != verified.address.identityKey {
                retiredAddressKey = server.addressKey
                server.lastProfileID = nil
            }
            server.addressKey = verified.address.identityKey
            server.baseURL = verified.address.displayString
            server.lastUsedAt = .now
            server.serverID = verified.serverID ?? server.serverID
            current = server
        } else {
            let server = SavedServer(verified: verified)
            modelContext.insert(server)
            current = server
        }
        // Exactly one server is the current one.
        for server in existing + [current] where server !== current {
            server.isLastUsed = false
        }
        current.isLastUsed = true
        try commit(modelContext, retiring: retiredAddressKey)
    }

    /// Points a saved server at a new address and takes its local data along.
    /// The tokens stay behind: Silo's identity is self-asserted, which is not
    /// enough to send them to another origin, so the person signs in again.
    private func saveEdit(
        of address: String, as verified: VerifiedServer, existing: [SavedServer], modelContext: ModelContext
    ) throws {
        guard let server = existing.first(where: { $0.baseURL == address }),
              server.serverID == nil || server.serverID == verified.serverID else {
            throw ServerSaveError.notTheEditedServer
        }
        let key = verified.address.identityKey
        guard !existing.contains(where: {
            $0 !== server && ($0.addressKey == key || $0.belongsToSameDeployment(as: verified))
        }) else { throw ServerSaveError.addressBelongsToAnotherServer }
        let newAddress = verified.address.displayString
        let retiredAddressKey = server.addressKey == key ? nil : server.addressKey
        if newAddress != address {
            willMoveData()
            addressHistory.record(address, replacedBy: newAddress)
            do {
                try ServerAddressMove.carryLocalData(from: address, to: newAddress, in: modelContext)
            } catch {
                AstridPersistenceDiagnostics.recordReadFailure(
                    error, operation: "connection.edit.carry",
                    storeURL: AstridPersistence.storeURL(for: modelContext.container))
                modelContext.rollback()
                throw error
            }
        }
        if retiredAddressKey != nil { server.lastProfileID = nil }
        server.addressKey = key
        server.baseURL = newAddress
        server.serverID = verified.serverID ?? server.serverID
        try commit(modelContext, retiring: retiredAddressKey)
    }

    private func commit(_ modelContext: ModelContext, retiring retiredAddressKey: String?) throws {
        do {
            try saveHandler(modelContext)
        } catch {
            AstridPersistenceDiagnostics.recordSaveFailure(
                error, operation: "connection.save",
                storeURL: AstridPersistence.storeURL(for: modelContext.container))
            modelContext.rollback()
            throw error
        }
        if let retiredAddressKey {
            do {
                try retireAddress(retiredAddressKey)
            } catch {
                SignInLog.signOutStepFailed("keychain credential retirement", error: error)
            }
        }
    }
}
