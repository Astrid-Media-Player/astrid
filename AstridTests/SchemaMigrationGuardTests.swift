import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct SchemaMigrationGuardTests {
    @Test
    func migrationPlanCoversEveryReleasedSchemaInOrder() {
        let schemas = AstridMigration.schemas
        let stages = AstridMigration.stages

        #expect(schemas.count >= 1)
        #expect(stages.count == schemas.count - 1)
        #expect(schemas.first?.versionIdentifier == Schema.Version(1, 0, 0))
        #expect(schemas.last?.versionIdentifier == AstridPersistence.schema.version)

        for index in 1..<schemas.count {
            let previous = schemas[index - 1].versionIdentifier
            let current = schemas[index].versionIdentifier
            #expect(current.major == previous.major + 1)
            #expect(current.minor == 0)
            #expect(current.patch == 0)
        }

        for (index, stage) in stages.enumerated() {
            let expectedFrom = schemas[index].versionIdentifier
            let expectedTo = schemas[index + 1].versionIdentifier
            switch stage {
            case .lightweight(let fromSchema, let toSchema),
                 .custom(let fromSchema, let toSchema, _, _):
                #expect(fromSchema.versionIdentifier == expectedFrom)
                #expect(toSchema.versionIdentifier == expectedTo)
            }
        }
    }

    @Test
    func currentSchemaMatchesLiveModelTypes() {
        let current = AstridPersistence.schema
        let liveModels: [any PersistentModel.Type] = [
            SavedServer.self, SubtitleDelay.self, EpisodeAudio.self, PhoneRemotePreference.self,
            DockProgressPreference.self, OfflineDownloadRecord.self, OfflineProgressRecord.self,
            DownloadSubscriptionRecord.self, DownloadQueuePriorityRecord.self,
            DownloadStoragePreference.self, DownloadReplacementRecord.self, DownloadWaitRecord.self
        ]
        let liveSchema = Schema(liveModels, version: current.version)

        #expect(current.version == AstridCurrentSchema.versionIdentifier)
        #expect(
            schemaFingerprint(current) == schemaFingerprint(liveSchema),
            """
            The current persistence schema no longer matches the live model types.
            Add a new versioned schema, a migration stage and new model snapshots before
            changing live models.

            Current schema:
            \(schemaFingerprint(current))

            Live models:
            \(schemaFingerprint(liveSchema))
            """
        )
    }

    @Test
    func releasedSchemaFingerprintsAreLocked() {
        for schema in AstridMigration.schemas {
            let version = schema.versionIdentifier
            let fingerprint = schemaFingerprint(Schema(versionedSchema: schema))
            let digest = stableHash(fingerprint)
            #expect(
                Self.expectedFingerprints[version.major] == digest,
                """
                Released schema V\(version.major) changed unexpectedly.
                Never edit a released schema or one of its frozen model snapshots.
                Add the next versioned schema and migration stage instead.

                \(fingerprint)
                """
            )
        }
    }

    private static let expectedFingerprints: [Int: String] = [
        1: "2ca19c59958588bc",
        2: "44e28824c3d0b247",
        3: "c14c352d778e42a0",
        4: "ab23c21b8d827813",
        5: "1671e549ec4ead2e",
        6: "1508207b241ab795",
        7: "d45bd2c1e6f4e64b",
        8: "9950e139525f4a5e",
        9: "bff071a92424f027",
        10: "a5b947341b4c31c4"
    ]

    private func schemaFingerprint(_ schema: Schema) -> String {
        var lines = ["version=\(schema.version)"]
        for entity in schema.entities.sorted(by: { $0.name < $1.name }) {
            let unique = entity.uniquenessConstraints
                .map { $0.sorted().joined(separator: ",") }
                .sorted()
                .joined(separator: ";")
            lines.append("entity=\(entity.name) unique=\(unique)")
            for attribute in entity.attributes.sorted(by: { $0.name < $1.name }) {
                lines.append(
                    "attribute=\(attribute.name) original=\(attribute.originalName) "
                        + "type=\(String(reflecting: attribute.valueType)) "
                        + "optional=\(attribute.isOptional) unique=\(attribute.isUnique)"
                )
            }
            for relationship in entity.relationships.sorted(by: { $0.name < $1.name }) {
                lines.append("relationship=\(relationship.name)")
            }
        }
        return lines.joined(separator: "\n")
    }

    private func stableHash(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
