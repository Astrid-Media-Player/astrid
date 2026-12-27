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

    func forget(_ server: SavedServer) throws {
        let records = try context.fetch(FetchDescriptor<SavedServer>(sortBy: [SortDescriptor(\SavedServer.lastUsedAt, order: .reverse)]))
        // Credentials go first. If the Keychain refuses, the server stays listed
        // and can be forgotten again; the other order would strand the session.
        try credentials.remove(for: server.addressKey)
        if server.isLastUsed {
            records.first(where: { $0 !== server })?.isLastUsed = true
        }
        context.delete(server)
        try save()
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
        case "switch", "forget":
            let address = try Self.stringField(fields, "address")
            let records = try modelContext.fetch(FetchDescriptor<SavedServer>())
            guard let server = records.first(where: { $0.baseURL == address }) else {
                throw WebBridgeError.invalidPayload("Unknown server")
            }
            try requireDownloadsSettled()
            let registry = ServerRegistry(context: modelContext)
            ServerDiagnosticStore.shared.reset()
            if action == "forget" {
                let key = server.addressKey
                try registry.forget(server)
                rememberedProfiles.remove(forServerKey: key)
                if savedServer?.baseURL.absoluteString != address { return try serverList() }
                signInModel?.detach()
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

    private func draftConnection(_ fields: [String: WebJSON], preview: Bool, editing: String? = nil) async throws -> WebJSON? {
        let input = try Self.connectionInput(fields, preview: preview)
        let model = serverDraft ?? ServerConnectionModel()
        model.input = input
        model.refreshPreview()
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
        // Correcting another server's address leaves the current one in use.
        if model.connectedServer != nil, editing == nil || editsActiveServer {
            signInModel?.detach()
            reloadServer = true
        }
        return try WebJSON.encode(connectionState(model))
    }
}
