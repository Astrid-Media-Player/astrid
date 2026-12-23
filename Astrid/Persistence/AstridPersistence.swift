//
//  AstridPersistence.swift
//  Astrid
//
//  Opens Astrid's local SwiftData store and turns any initialisation failure
//  into a logged, inspectable startup state instead of terminating the app.
//  The existing store is never deleted, reset or replaced, and persistence
//  never falls back to an in-memory container.
//

import Darwin
import Foundation
import OSLog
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
        self.kind = Self.classify(error, nsError: nsError)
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

    private static func classify(_ error: Error, nsError: NSError) -> Kind {
        if let preflightError = error as? AstridPersistencePreflightError {
            switch preflightError {
            case .storeLocked:
                return .storeLocked
            case .storeUnreadable:
                return .storeUnavailable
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
        if nsError.domain == NSCocoaErrorDomain, (1024...1400).contains(nsError.code) {
            return .storeUnavailable
        }
        return .unknown
    }
}

/// A non-destructive startup check performed before SwiftData touches the
/// store. It uses only an existing file descriptor and `F_GETLK`, so it never
/// creates, rewrites or deletes the database or its SQLite companion files.
nonisolated enum AstridPersistencePreflightError: LocalizedError, Equatable {
    case storeLocked(processID: Int32)
    case storeUnreadable(errno: Int32)

    var errorDescription: String? {
        switch self {
        case .storeLocked(let processID):
            "The local database is locked by another process (pid \(processID)). Quit the other Astrid instance and try again."
        case .storeUnreadable(let code):
            "The local database could not be opened: \(String(cString: strerror(code)))."
        }
    }
}

enum AstridPersistence {
    private static let logger = Logger(subsystem: "lewislarsen.Astrid", category: "persistence")

    static var schema: Schema { Schema(versionedSchema: AstridCurrentSchema.self) }

    static var schemaVersion: String {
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

    static func open(storeURL: URL? = nil) -> AstridPersistenceStartup {
        let configuration = configuration(storeURL: storeURL)
        return open(configurations: [configuration], storeURL: configuration.url)
    }

    static func open(
        configurations: [ModelConfiguration],
        storeURL: URL?
    ) -> AstridPersistenceStartup {
        let storePath = storeURL?.path ?? "unknown"
        do {
            if let storeURL, configurations.contains(where: { !$0.isStoredInMemoryOnly }) {
                try preflight(storeURL: storeURL)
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

    private static func preflight(storeURL: URL) throws {
        guard FileManager.default.fileExists(atPath: storeURL.path) else { return }
        let descriptor = Darwin.open(storeURL.path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else {
            throw AstridPersistencePreflightError.storeUnreadable(errno: errno)
        }
        defer { Darwin.close(descriptor) }

        // SQLite's Unix VFS takes byte-range locks on the main database file
        // starting at PENDING_BYTE (0x40000000): pending/reserved bytes plus
        // the 510-byte shared range. Check them without acquiring a lock.
        var lock = flock()
        lock.l_type = Int16(F_WRLCK)
        lock.l_whence = Int16(SEEK_SET)
        lock.l_start = off_t(0x4000_0000)
        lock.l_len = 512
        if Darwin.fcntl(descriptor, F_GETLK, &lock) == 0,
           lock.l_type != Int16(F_UNLCK),
           lock.l_pid != getpid() {
            throw AstridPersistencePreflightError.storeLocked(processID: lock.l_pid)
        }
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
