import SwiftData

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

@MainActor
struct PhoneRemoteStore {
    let container: ModelContainer

    func load() throws -> Bool {
        let context = ModelContext(container)
        return try context.fetch(FetchDescriptor<PhoneRemotePreference>()).first?.enabled ?? false
    }

    func save(_ enabled: Bool) throws {
        let context = ModelContext(container)
        if let preference = try context.fetch(FetchDescriptor<PhoneRemotePreference>()).first {
            preference.enabled = enabled
        } else {
            context.insert(PhoneRemotePreference(enabled: enabled))
        }
        try context.save()
    }
}
