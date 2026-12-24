import SwiftData

enum AstridSchemaV8DockProgressPreference {
    /// Shared by profiles on this Mac. Existing installations show progress by default.
    @Model
    final class DockProgressPreference {
        @Attribute(.unique) var key: String
        var enabled: Bool

        init(enabled: Bool) {
            key = "dockProgress"
            self.enabled = enabled
        }
    }
}

typealias DockProgressPreference = AstridSchemaV8DockProgressPreference.DockProgressPreference

extension WebSessionController {
    func handleDockProgress(_ command: String, _ payload: [String: WebJSON]?) throws -> WebJSON? {
        let change: Bool?
        switch command {
        case WebBridgeCommands.playbackGetDockProgress:
            _ = try Self.validateObject(payload, allowed: [])
            change = nil
        case WebBridgeCommands.playbackSetDockProgress:
            let fields = try Self.requireObject(payload, allowed: ["enabled"])
            change = try Self.boolField(fields, "enabled")
        default:
            return nil
        }

        let existing = try modelContext.fetch(FetchDescriptor<DockProgressPreference>()).first
        if let change {
            let preference = existing ?? DockProgressPreference(enabled: change)
            let previous = preference.enabled
            if existing == nil { modelContext.insert(preference) }
            preference.enabled = change
            do {
                try modelContext.save()
            } catch {
                if existing == nil { modelContext.delete(preference) } else { preference.enabled = previous }
                AstridPersistenceDiagnostics.recordSaveFailure(
                    error, operation: "dockProgress.save",
                    storeURL: AstridPersistence.storeURL(for: modelContext.container))
                throw error
            }
        }
        return try WebJSON.encode(WebEnabledPreference(enabled: change ?? existing?.enabled ?? true))
    }
}
