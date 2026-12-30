//
//  AstridPersistence.swift
//  Astrid
//
//  Opens Astrid's local SwiftData store and turns any initialisation failure
//  into a logged, inspectable startup state instead of terminating the app.
//  Only explicit recovery can replace a store. Production never falls back
//  to an in-memory container.
//

import CoreData
import Darwin
import Foundation
import OSLog
import SQLite3
import SwiftData

/// The result of opening Astrid's local SwiftData store at launch.
enum AstridPersistenceStartup {
    case ready(ModelContainer)
    case failed(AstridPersistenceFailure)

    var container: ModelContainer? {
        guard case .ready(let container) = self else { return nil }
        return container
    }

    var failure: AstridPersistenceFailure? {
        guard case .failed(let failure) = self else { return nil }
        return failure
    }
}

/// Why a local store could not be opened, and the underlying error evidence.
nonisolated struct AstridPersistenceFailure: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case newerOrUnknownSchema
        case backupFailed
        case storeLocked
        case storeUnavailable
        case unknown
    }

    let kind: Kind
    let errorType: String
    let errorDescription: String
    let localizedDescription: String
    let errorDomain: String
    let errorCode: Int
    let userInfoDescription: String?
    let storeURL: URL?
    let schemaVersion: String

    init(error: Error, storeURL: URL?, schemaVersion: String) {
        let nsError = error as NSError
        self.errorType = String(reflecting: type(of: error))
        self.errorDescription = String(describing: error)
        self.localizedDescription = error.localizedDescription
        self.errorDomain = nsError.domain
        self.errorCode = nsError.code
        self.userInfoDescription = nsError.userInfo.isEmpty
            ? nil : String(describing: nsError.userInfo)
        self.storeURL = storeURL
        self.schemaVersion = schemaVersion
        self.kind = Self.classify(error)
    }

    /// A complete, user-copyable description of the failure for bug reports.
    var diagnosticDetails: String {
        var lines = [
            "Astrid persistence failure",
            "Schema: \(schemaVersion)",
            "Store: \(storeURL?.path ?? "unknown")",
            "Kind: \(kind)",
            "Error type: \(errorType)",
            "Error: \(errorDescription)",
            "Localized: \(localizedDescription)",
            "Domain: \(errorDomain) (\(errorCode))"
        ]
        if let userInfoDescription {
            lines.append("User info: \(userInfoDescription)")
        }
        return lines.joined(separator: "\n")
    }

    static func classify(_ error: Error) -> Kind {
        if let preflightError = error as? AstridPersistencePreflightError {
            switch preflightError {
            case .storeLocked: return .storeLocked
            case .backupFailed: return .backupFailed
            case .unsupportedStoreVersion: return .newerOrUnknownSchema
            case .storeUnreadable, .storeProbeFailed, .invalidStore: return .storeUnavailable
            }
        }
        if let swiftDataError = error as? SwiftDataError {
            if #available(macOS 27, *), swiftDataError == .unknownDataStoreSchema {
                return .newerOrUnknownSchema
            }
            if swiftDataError == .unknownSchema || swiftDataError == .backwardMigration {
                return .newerOrUnknownSchema
            }
            if swiftDataError == .loadIssueModelContainer || swiftDataError == .modelValidationFailure {
                return .storeUnavailable
            }
        }
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain, (1024...1400).contains(nsError.code) {
            return .storeUnavailable
        }
        return .unknown
    }
}

/// A non-destructive startup check performed before SwiftData opens the
/// store. It uses SQLite's read-only API with a short busy timeout, so a
/// locked, unreadable, corrupt or newer-schema store fails with an actionable
/// error instead of reaching SwiftData's migration/open path.
nonisolated enum AstridPersistencePreflightError: LocalizedError, Equatable {
    case storeLocked
    case storeUnreadable(errno: Int32)
    case storeProbeFailed(message: String)
    case invalidStore(message: String)
    case unsupportedStoreVersion(found: String, supported: String)
    case backupFailed(message: String)

    var errorDescription: String? {
        switch self {
        case .storeLocked:
            "The local database is locked by another process. Quit the other Astrid instance and try again."
        case .storeUnreadable(let code):
            "The local database could not be opened: \(String(cString: strerror(code)))."
        case .storeProbeFailed(let message), .invalidStore(let message):
            "The local database could not be read: \(message)"
        case .unsupportedStoreVersion(let found, let supported):
            "This local database uses schema \(found), but this Astrid build supports schema \(supported). "
                + "Install the newer Astrid version or restore a compatible backup."
        case .backupFailed(let message):
            "Could not back up the local database before migration: \(message)"
        }
    }
}

enum AstridPersistence {
    private static let logger = Logger(subsystem: "lewislarsen.Astrid", category: "persistence")

    static var schema: Schema { Schema(versionedSchema: AstridCurrentSchema.self) }

    nonisolated static var schemaVersion: String {
        let version = AstridCurrentSchema.versionIdentifier
        return "\(version.major).\(version.minor).\(version.patch)"
    }

    /// The production configuration opens SwiftData's default on-disk store.
    /// Passing a URL is for tests and verification only.
    static func configuration(storeURL: URL? = nil) -> ModelConfiguration {
        let schema = self.schema
        if let storeURL {
            return ModelConfiguration(schema: schema, url: storeURL)
        }
        return ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
    }

    /// Creates a context with implicit autosave disabled. Every persistence
    /// owner (the session, the download manager and short-lived preference
    /// transactions) must save explicitly so a failed operation can roll back
    /// only its own mutations.
    @MainActor
    static func makeContext(for container: ModelContainer) -> ModelContext {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return context
    }

    static func openForLaunch() -> AstridPersistenceStartup {
        guard ProcessInfo.processInfo.isRunningAstridTests else { return open() }
        let memory = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return open(configurations: [memory], storeURL: nil)
    }

    // Hold the production lease through recovery and the lifetime of the
    // container. A second process must never resolve an in-flight journal.
    private static var launchLease: FileHandle?

    static var ownsStore: Bool { launchLease != nil }

    static func acquireLease(for store: URL) throws -> FileHandle {
        let directory = store.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let lock = directory.appending(path: ".\(store.lastPathComponent).lock")
        let descriptor = Darwin.open(lock.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw AstridPersistencePreflightError.storeUnreadable(errno: errno) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            throw AstridPersistencePreflightError.storeLocked
        }
        return handle
    }

    static func open(storeURL: URL? = nil) -> AstridPersistenceStartup {
        let configuration = configuration(storeURL: storeURL)
        return open(configurations: [configuration], storeURL: configuration.url, production: storeURL == nil)
    }

    static func open(
        configurations: [ModelConfiguration],
        storeURL: URL?, production: Bool = false
    ) -> AstridPersistenceStartup {
        let storePath = storeURL?.path ?? "unknown"
        do {
            if let storeURL, configurations.contains(where: { !$0.isStoredInMemoryOnly }) {
                if production, launchLease == nil {
                    launchLease = try acquireLease(for: storeURL)
                }
                try AstridPersistenceRecovery.finishInterruptedRecovery(for: storeURL)
                let existingVersion = try preflight(storeURL: storeURL)
                if let existingVersion,
                   existingVersion < AstridCurrentSchema.versionIdentifier {
                    do {
                        let backup = try AstridPersistenceBackup.createBackup(
                            of: storeURL,
                            label: "v\(describe(existingVersion))-to-v\(schemaVersion)")
                        logger.notice(
                            "Created pre-migration backup at \(backup.path, privacy: .public)"
                        )
                    } catch {
                        throw AstridPersistencePreflightError.backupFailed(
                            message: error.localizedDescription)
                    }
                }
                // Backup can take long enough for another process to acquire
                // the store; probe again immediately before SwiftData opens
                // so the common race is a bounded, controlled failure. A lock
                // taken after this check is still serialized by SQLite.
                if existingVersion != nil {
                    let rechecked = try preflight(storeURL: storeURL)
                    guard rechecked == existingVersion else {
                        throw AstridPersistencePreflightError.storeProbeFailed(
                            message: "The store changed during startup.")
                    }
                }
            }
            let container = try ModelContainer(
                for: schema,
                migrationPlan: AstridMigration.self,
                configurations: configurations
            )
            logger.info(
                "Opened SwiftData store at \(storePath, privacy: .public) with schema \(schemaVersion, privacy: .public)"
            )
            return .ready(container)
        } catch {
            let failure = AstridPersistenceFailure(
                error: error, storeURL: storeURL, schemaVersion: schemaVersion)
            log(failure, storePath: storePath)
            AstridDiagnosticIssueLog.shared.record(.persistenceUnavailable)
            return .failed(failure)
        }
    }

    nonisolated static func preflight(storeURL: URL) throws -> Schema.Version? {
        let descriptor = Darwin.open(storeURL.path, O_RDONLY | O_CLOEXEC)
        if descriptor < 0, errno == ENOENT {
            guard try !AstridPersistenceRecovery.hasStoreFiles(at: storeURL) else {
                throw AstridPersistencePreflightError.storeProbeFailed(
                    message: "SQLite companions remain without a main store.")
            }
            return nil
        }
        guard descriptor >= 0 else {
            throw AstridPersistencePreflightError.storeUnreadable(errno: errno)
        }
        Darwin.close(descriptor)

        // Use SQLite's documented read-only API for the advisory lock/format
        // probe rather than relying on internal byte-range lock offsets. A
        // short busy timeout turns a currently locked store into a fast,
        // recoverable startup failure. A lock taken after this check is still
        // handled by SwiftData/SQLite when the container opens.
        var handle: OpaquePointer?
        let openResult = sqlite3_open_v2(
            storeURL.path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
        guard openResult == SQLITE_OK, let database = handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) }
                ?? "Could not open the local database."
            if let handle { sqlite3_close(handle) }
            throw mapProbeError(openResult, message: message)
        }
        defer { sqlite3_close(database) }
        sqlite3_busy_timeout(database, 250)
        // A first launch interrupted before the schema was written leaves a
        // file with no tables. It holds nothing to protect, and SwiftData can
        // finish creating the store in place.
        if try isEmptyDatabase(database) { return nil }

        return try readVersion(database)
    }

    nonisolated static func readVersion(_ database: OpaquePointer) throws -> Schema.Version {
        var statement: OpaquePointer?
        let prepareResult = sqlite3_prepare_v2(
            database, "SELECT Z_PLIST FROM Z_METADATA LIMIT 1;", -1, &statement, nil)
        guard prepareResult == SQLITE_OK, let statement else {
            let error = mapProbeError(prepareResult, message: String(cString: sqlite3_errmsg(database)))
            // SQLITE_ERROR alone is inconclusive. Confirm the metadata column is absent.
            if prepareResult == SQLITE_ERROR, missingMetadataColumn(database) {
                throw AstridPersistencePreflightError.invalidStore(message: "Missing store metadata.")
            }
            throw error
        }
        defer { sqlite3_finalize(statement) }
        let stepResult = sqlite3_step(statement)
        guard stepResult == SQLITE_ROW || stepResult == SQLITE_DONE else {
            throw mapProbeError(
                sqlite3_extended_errcode(database),
                message: String(cString: sqlite3_errmsg(database)))
        }
        guard stepResult == SQLITE_ROW,
              sqlite3_column_type(statement, 0) == SQLITE_BLOB,
              let bytes = sqlite3_column_blob(statement, 0),
              sqlite3_column_bytes(statement, 0) > 0 else {
            throw AstridPersistencePreflightError.invalidStore(message: "Missing store metadata.")
        }
        let metadata = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
        return try schemaVersion(from: metadata)
    }

    nonisolated private static func missingMetadataColumn(_ database: OpaquePointer) -> Bool {
        var statement: OpaquePointer?
        let sql = "SELECT 1 FROM pragma_table_info('Z_METADATA') WHERE name = 'Z_PLIST' COLLATE NOCASE;"
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return false }
        defer { sqlite3_finalize(statement) }
        return sqlite3_step(statement) == SQLITE_DONE
    }

    nonisolated private static func isEmptyDatabase(_ database: OpaquePointer) throws -> Bool {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(
            database, "SELECT COUNT(*) FROM sqlite_master;", -1, &statement, nil) == SQLITE_OK,
            let statement else {
            throw mapProbeError(
                sqlite3_extended_errcode(database),
                message: String(cString: sqlite3_errmsg(database)))
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw mapProbeError(
                sqlite3_extended_errcode(database),
                message: String(cString: sqlite3_errmsg(database)))
        }
        return sqlite3_column_int(statement, 0) == 0
    }

    nonisolated private static func mapProbeError(
        _ code: Int32, message: String
    ) -> AstridPersistencePreflightError {
        switch code & 0xFF {
        case SQLITE_CORRUPT, SQLITE_NOTADB:
            return .invalidStore(message: message)
        case SQLITE_BUSY, SQLITE_LOCKED:
            return .storeLocked
        default:
            return .storeProbeFailed(message: message)
        }
    }

    // A version number alone cannot distinguish an unrelated model or a
    // changed snapshot using a released identifier. Compare Core Data's
    // entity hashes against the very same schemas used for migration.
    nonisolated private static func schemaVersion(from metadata: Data) throws -> Schema.Version {
        guard let plist = try? PropertyListSerialization.propertyList(
            from: metadata, options: [], format: nil) as? [String: Any],
            let identifiers = plist["NSStoreModelVersionIdentifiers"] as? [String],
            identifiers.count == 1, let raw = identifiers.first,
            let hashes = plist[NSStoreModelVersionHashesKey] as? [String: Data],
            !hashes.isEmpty else {
            throw AstridPersistencePreflightError.invalidStore(message: "Invalid store metadata.")
        }
        let unsupported = AstridPersistencePreflightError.unsupportedStoreVersion(found: raw, supported: schemaVersion)
        guard let snapshot = AstridMigration.schemas.first(where: { describe($0.versionIdentifier) == raw }) else {
            throw unsupported
        }
        guard let model = NSManagedObjectModel.makeManagedObjectModel(for: snapshot.models) else {
            throw AstridPersistencePreflightError.storeProbeFailed(message: "Could not load the local database model.")
        }
        guard model.isConfiguration(withName: nil, compatibleWithStoreMetadata: plist) else { throw unsupported }
        return snapshot.versionIdentifier
    }

    nonisolated private static func describe(_ version: Schema.Version) -> String {
        "\(version.major).\(version.minor).\(version.patch)"
    }

    /// Exercise the real migration plan only against a disposable copy.
    nonisolated static func verifyRecoveryCopy(at url: URL) throws {
        try autoreleasepool {
            let schema = Schema(versionedSchema: AstridCurrentSchema.self)
            _ = try ModelContainer(
                for: schema, migrationPlan: AstridMigration.self,
                configurations: [ModelConfiguration(schema: schema, url: url)])
        }
    }

    static func storeURL(for container: ModelContainer) -> URL? {
        container.configurations.first?.url
    }

    private static func log(_ failure: AstridPersistenceFailure, storePath: String) {
        logger.fault(
            "ModelContainer initialisation failed: schema \(failure.schemaVersion, privacy: .public), store \(storePath, privacy: .public)"
        )
        logger.fault(
            "ModelContainer failure kind: \(String(describing: failure.kind), privacy: .public)"
        )
        logger.fault(
            "ModelContainer error type: \(failure.errorType, privacy: .public), domain \(failure.errorDomain, privacy: .public)"
        )
        logger.fault(
            "ModelContainer error code: \(failure.errorCode, privacy: .public)"
        )
        logger.fault(
            "ModelContainer error description: \(failure.errorDescription, privacy: .public)"
        )
        logger.fault(
            "ModelContainer error localized: \(failure.localizedDescription, privacy: .public)"
        )
        if let userInfo = failure.userInfoDescription {
            logger.fault("ModelContainer error user info: \(userInfo, privacy: .public)")
        }
    }
}
