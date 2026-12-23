import Foundation
import SwiftData

enum AstridSchemaV8SubtitleDelay {
    @Model
    final class SubtitleDelay {
        #Unique<SubtitleDelay>([\.server, \.profile, \.item])
        var server: String
        var profile: String
        var item: String
        var seconds: Double

        init(server: String, profile: String, item: String, seconds: Double) {
            self.server = server
            self.profile = profile
            self.item = item
            self.seconds = seconds
        }
    }
}

typealias SubtitleDelay = AstridSchemaV8SubtitleDelay.SubtitleDelay

/// A personal adjustment shared by the overlay tracks of one title.
@MainActor
struct SubtitleDelayStore {
    let container: ModelContainer
    let server: String
    let profile: String
    let item: String

    private func record(in context: ModelContext) throws -> SubtitleDelay? {
        let server = self.server, profile = self.profile, item = self.item
        let query = FetchDescriptor<SubtitleDelay>(predicate: #Predicate {
            $0.server == server && $0.profile == profile && $0.item == item
        })
        return try context.fetch(query).first
    }

    func load() -> Double {
        do {
            return try record(in: AstridPersistence.makeContext(for: container))?.seconds ?? 0
        } catch {
            AstridPersistenceDiagnostics.recordReadFailure(
                error, operation: "subtitleDelay.load",
                storeURL: AstridPersistence.storeURL(for: container))
            return 0
        }
    }

    @discardableResult
    func save(_ seconds: Double) -> Bool {
        let context = AstridPersistence.makeContext(for: container)
        do {
            if let existing = try record(in: context) {
                if seconds == 0 {
                    context.delete(existing)
                } else {
                    existing.seconds = seconds
                }
            } else if seconds != 0 {
                context.insert(SubtitleDelay(server: server, profile: profile, item: item, seconds: seconds))
            }
            try context.save()
            return true
        } catch {
            AstridPersistenceDiagnostics.recordSaveFailure(
                error, operation: "subtitleDelay.save",
                storeURL: AstridPersistence.storeURL(for: container))
            return false
        }
    }
}
