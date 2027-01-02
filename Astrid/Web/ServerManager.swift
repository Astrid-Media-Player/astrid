import Foundation
import SwiftData

@MainActor
struct ServerRegistry {
    let context: ModelContext
    var credentials: any CredentialStoring = MigratingCredentials()

    func select(_ server: SavedServer) throws {
        let records = try context.fetch(FetchDescriptor<SavedServer>())
        guard records.contains(where: { $0 === server }) else { throw CredentialStoreError.unreadable }
        for record in records { record.isLastUsed = record === server }
        server.lastUsedAt = .now
        try save()
    }

    /// Returns the session this Mac held, for the caller to end at the server.
    @discardableResult
    func forget(_ server: SavedServer) throws -> ForgottenSession? {
        let records = try context.fetch(FetchDescriptor<SavedServer>(sortBy: [SortDescriptor(\SavedServer.lastUsedAt, order: .reverse)]))
        // Credentials go first. If the Keychain refuses, the server stays listed
        // and can be forgotten again; the other order would strand the session.
        let stored = try? credentials.credentials(for: server.addressKey)
        try credentials.remove(for: server.addressKey)
        let session = stored.flatMap { stored in
            URL(string: server.baseURL).map {
                ForgottenSession(credentials: stored, baseURL: $0, serverID: server.serverID)
            }
        }
        if server.isLastUsed {
            records.first(where: { $0 !== server })?.isLastUsed = true
        }
        context.delete(server)
        try save()
        return session
    }

    private func save() throws {
        do {
            try context.save()
        } catch {
            AstridPersistenceDiagnostics.recordSaveFailure(
                error, operation: "servers.save",
                storeURL: AstridPersistence.storeURL(for: context.container))
            context.rollback()
            throw error
        }
    }
}

extension WebSessionController {
    struct SavedServerRef {
        let baseURL: URL
        let serverID: String?
        var rememberedProfileID: String?
    }

    private struct ServerRow: Encodable {
        let address: String
        let active: Bool
    }

    private func serverList() throws -> WebJSON {
        let records = try modelContext.fetch(FetchDescriptor<SavedServer>(
            sortBy: [SortDescriptor(\SavedServer.lastUsedAt, order: .reverse)]))
        return try WebJSON.encode(records.map {
            ServerRow(address: $0.baseURL, active: $0.baseURL == savedServer?.baseURL.absoluteString)
        })
    }

    func manageServers(_ payload: [String: WebJSON]?) async throws -> WebJSON? {
        let fields = try Self.requireObject(payload, allowed: ["action", "address", "transport", "port", "server"])
        let action = try Self.stringField(fields, "action")
        switch action {
        case "list":
            return try serverList()
        case "preview", "connect":
            var input = fields
            input.removeValue(forKey: "action")
            input.removeValue(forKey: "server")
            return try await draftConnection(input, preview: action == "preview")
        case "edit":
            var input = fields
            input.removeValue(forKey: "action")
            input.removeValue(forKey: "server")
            return try await draftConnection(
                input, preview: false, editing: try Self.stringField(fields, "server"))
        case "cancel":
            serverDraft?.stop()
            serverDraft = nil
            return nil
        case "name", "switch", "forget":
            let address = try Self.stringField(fields, "address")
            let records = try modelContext.fetch(FetchDescriptor<SavedServer>())
            guard let server = records.first(where: { $0.baseURL == address }) else {
                throw WebBridgeError.invalidPayload("Unknown server")
            }
            if action == "name" { return await serverName(for: server) }
            try requireDownloadsSettled()
            let registry = ServerRegistry(context: modelContext)
            ServerDiagnosticStore.shared.reset()
            if action == "forget" {
                guard try forget(server, in: registry) else { return try serverList() }
            } else {
                try registry.select(server)
                signInModel?.detach()
            }
            reloadServer = true
            return nil
        default:
            throw WebBridgeError.invalidPayload("Unknown server action")
        }
    }

    /// Branding is optional. Never let a slow server delay listing or switching.
    private func serverName(for server: SavedServer) async -> WebJSON {
        let address = server.baseURL
        if let name = serverNames[address] { return .string(name) }
        guard let url = URL(string: address), ServerAddress(url) != nil,
              let raw = try? await readServerName(url),
              let name = LiveServerAdvertisementChecker.displayName(raw),
              server.modelContext != nil, server.baseURL == address else { return .null }
        serverNames[address] = name
        return .string(name)
    }

    /// Forgets a server and signs out of it. Returns whether it was the one in
    /// use, which then has to be left.
    private func forget(_ server: SavedServer, in registry: ServerRegistry) throws -> Bool {
        let address = server.baseURL
        let key = server.addressKey
        let session = try registry.forget(server)
        serverNames[address] = nil
        rememberedProfiles.remove(forServerKey: key)
        if let baseURL = URL(string: address) { removeCachedArtwork(forServer: baseURL) }
        let isActive = savedServer?.baseURL.absoluteString == address
        if isActive { signInModel?.detach() }
        if let session {
            Task {
                await session.end(client: AuthenticationClient()) {
                    try await SiloAPIClient().fetchServerIdentity(baseURL: $0)
                }
            }
        }
        return isActive
    }

    /// Removes the household photos and artwork fetched from a server whose
    /// session is over. Downloads are kept: they belong to the viewer.
    func removeCachedArtwork(forServer baseURL: URL) {
        Task { [artworkPipeline] in
            await artworkPipeline.removeCache(forServer: baseURL)
            await ProfilePhotoCache(server: baseURL).retain([])
        }
    }

    private func draftConnection(_ fields: [String: WebJSON], preview: Bool, editing: String? = nil) async throws -> WebJSON? {
        let input = try Self.connectionInput(fields)
        let model = serverDraft ?? ServerConnectionModel()
        model.edit(input)
        serverDraft = model
        if preview { return try WebJSON.encode(connectionState(model)) }
        try requireDownloadsSettled()
        let editsActiveServer = editing != nil && editing == savedServer?.baseURL.absoluteString
        model.editedAddress = editing
        model.addressHistory = ServerAddressHistory(defaults: localPreferences)
        model.willMoveData = { [weak self] in
            if editsActiveServer { self?.retireDownloadsModel() }
        }
        model.connect(modelContext: modelContext)
        await model.waitForResult()
        guard serverDraft === model else { return nil }
        serverDraft = nil
        if model.connectedServer?.needsSetup == false, let editing { serverNames[editing] = nil }
        // Correcting another server's address leaves the current one in use.
        if model.connectedServer?.needsSetup == false, editing == nil || editsActiveServer {
            signInModel?.detach()
            reloadServer = true
        }
        return try WebJSON.encode(connectionState(model))
    }
}
