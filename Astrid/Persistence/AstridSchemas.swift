//
//  AstridSchemas.swift
//  Astrid
//
//  Released SwiftData schema versions and their lightweight migration stages.
//
//  Schema versions reference frozen model snapshots (`AstridSchemaV8...`
//  namespaces) directly instead of the live model typealiases. Changing a live
//  model therefore cannot silently rewrite an already-released schema. When a
//  future update changes a schema:
//
//  1. Never edit a released `AstridSchemaV<N>` or a model snapshot it uses.
//  2. Add `AstridSchemaV<N+1>` and snapshot any changed or added model inside a
//     new `AstridSchemaV<N+1>...` namespace, reusing unchanged snapshots.
//  3. Register the schema and its migration stage in `AstridMigration`, point
//     `AstridPersistence` at the new current schema, and update the live model
//     typealiases to the new snapshots.
//  4. Extend `PersistenceMigrationTests` with populated fixtures for the new
//     previous schema and update the schema fingerprint guard.
//

import SwiftData

enum AstridSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        [
            AstridSchemaV8SavedServer.SavedServer.self,
            AstridSchemaV8SubtitleDelay.SubtitleDelay.self
        ]
    }
}

enum AstridSchemaV2: VersionedSchema {
    static let versionIdentifier = Schema.Version(2, 0, 0)
    static var models: [any PersistentModel.Type] {
        AstridSchemaV1.models + [AstridSchemaV8EpisodeAudio.EpisodeAudio.self]
    }
}

enum AstridSchemaV3: VersionedSchema {
    static let versionIdentifier = Schema.Version(3, 0, 0)
    static var models: [any PersistentModel.Type] {
        AstridSchemaV2.models + [AstridSchemaV8PhoneRemotePreference.PhoneRemotePreference.self]
    }
}

enum AstridSchemaV4: VersionedSchema {
    static let versionIdentifier = Schema.Version(4, 0, 0)
    static var models: [any PersistentModel.Type] {
        AstridSchemaV3.models + [AstridSchemaV8DockProgressPreference.DockProgressPreference.self]
    }
}

enum AstridSchemaV5: VersionedSchema {
    static let versionIdentifier = Schema.Version(5, 0, 0)
    static var models: [any PersistentModel.Type] {
        AstridSchemaV4.models + [
            AstridSchemaV8OfflineDownloadRecord.OfflineDownloadRecord.self,
            AstridSchemaV8OfflineProgressRecord.OfflineProgressRecord.self,
            AstridSchemaV8DownloadSubscriptionRecord.DownloadSubscriptionRecord.self
        ]
    }
}

enum AstridSchemaV6: VersionedSchema {
    static let versionIdentifier = Schema.Version(6, 0, 0)
    static var models: [any PersistentModel.Type] {
        AstridSchemaV5.models + [AstridSchemaV8QueuePriorityRecord.DownloadQueuePriorityRecord.self]
    }
}

enum AstridSchemaV7: VersionedSchema {
    static let versionIdentifier = Schema.Version(7, 0, 0)
    static var models: [any PersistentModel.Type] {
        AstridSchemaV6.models + [
            AstridSchemaV8DownloadStoragePreference.DownloadStoragePreference.self
        ]
    }
}

enum AstridSchemaV8: VersionedSchema {
    static let versionIdentifier = Schema.Version(8, 0, 0)
    static var models: [any PersistentModel.Type] {
        AstridSchemaV7.models + [
            AstridSchemaV8DownloadReplacementRecord.DownloadReplacementRecord.self
        ]
    }
}

enum AstridSchemaV9: VersionedSchema {
    static let versionIdentifier = Schema.Version(9, 0, 0)
    static var models: [any PersistentModel.Type] {
        AstridSchemaV8.models + [AstridSchemaV9DownloadWaitRecord.DownloadWaitRecord.self]
    }
}

enum AstridSchemaV10: VersionedSchema {
    static let versionIdentifier = Schema.Version(10, 0, 0)
    static var models: [any PersistentModel.Type] {
        AstridSchemaV9.models.filter { $0 != AstridSchemaV8OfflineProgressRecord.OfflineProgressRecord.self }
            + [AstridSchemaV10OfflineProgressRecord.OfflineProgressRecord.self]
    }
}

/// The schema version the live app opens and migrates to. Advance this alias
/// together with the migration plan and the live model typealiases.
typealias AstridCurrentSchema = AstridSchemaV10

enum AstridMigration: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [
            AstridSchemaV1.self, AstridSchemaV2.self, AstridSchemaV3.self, AstridSchemaV4.self,
            AstridSchemaV5.self, AstridSchemaV6.self, AstridSchemaV7.self, AstridSchemaV8.self,
            AstridSchemaV9.self, AstridSchemaV10.self
        ]
    }

    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: AstridSchemaV1.self, toVersion: AstridSchemaV2.self),
            .lightweight(fromVersion: AstridSchemaV2.self, toVersion: AstridSchemaV3.self),
            .lightweight(fromVersion: AstridSchemaV3.self, toVersion: AstridSchemaV4.self),
            .lightweight(fromVersion: AstridSchemaV4.self, toVersion: AstridSchemaV5.self),
            .lightweight(fromVersion: AstridSchemaV5.self, toVersion: AstridSchemaV6.self),
            .lightweight(fromVersion: AstridSchemaV6.self, toVersion: AstridSchemaV7.self),
            .lightweight(fromVersion: AstridSchemaV7.self, toVersion: AstridSchemaV8.self),
            .lightweight(fromVersion: AstridSchemaV8.self, toVersion: AstridSchemaV9.self),
            .lightweight(fromVersion: AstridSchemaV9.self, toVersion: AstridSchemaV10.self)
        ]
    }
}
