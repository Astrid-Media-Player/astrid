import SwiftData

enum AstridSchemaV8PhoneRemotePreference {
    /// Only the Mac's discovery preference persists. A phone's approval never does.
    @Model
    final class PhoneRemotePreference {
        @Attribute(.unique) var key: String
        var enabled: Bool

        init(enabled: Bool) {
            key = "phoneRemote"
            self.enabled = enabled
        }
    }
}

typealias PhoneRemotePreference = AstridSchemaV8PhoneRemotePreference.PhoneRemotePreference

@MainActor
struct PhoneRemoteStore {
    let container: ModelContainer

    func load() throws -> Bool {
        let context = AstridPersistence.makeContext(for: container)
        do {
            return try context.fetch(FetchDescriptor<PhoneRemotePreference>()).first?.enabled ?? false
        } catch {
            AstridPersistenceDiagnostics.recordReadFailure(
                error, operation: "phoneRemote.load",
                storeURL: AstridPersistence.storeURL(for: container))
            throw error
        }
    }

    func save(_ enabled: Bool) throws {
        let context = AstridPersistence.makeContext(for: container)
        do {
            if let preference = try context.fetch(FetchDescriptor<PhoneRemotePreference>()).first {
                preference.enabled = enabled
            } else {
                context.insert(PhoneRemotePreference(enabled: enabled))
            }
            try context.save()
        } catch {
            AstridPersistenceDiagnostics.recordSaveFailure(
                error, operation: "phoneRemote.save",
                storeURL: AstridPersistence.storeURL(for: container))
            throw error
        }
    }
}
