//
//  ServerDiagnosticStore.swift
//  Astrid
//
//  The only server facts diagnostics keep: the API major seen in an existing
//  `getSystemInfo` answer and a sanitised server version string. No address,
//  deployment identity or request metadata is stored.
//

import Foundation

nonisolated struct AstridServerDiagnosticInfo: Equatable, Sendable {
    let apiMajor: Int?
    let serverVersion: String?

    var apiCompatibility: AstridDiagnosticsAPICompatibility {
        switch apiMajor {
        case 2: .compatible(major: 2)
        case let major?: .unsupported(major: major)
        case nil: .unknown
        }
    }
}

nonisolated final class ServerDiagnosticStore: @unchecked Sendable {
    static let shared = ServerDiagnosticStore()

    private let lock = NSLock()
    private var info = AstridServerDiagnosticInfo(apiMajor: nil, serverVersion: nil)

    func record(apiMajor: Int? = nil, serverVersion: String? = nil) {
        let major = apiMajor.flatMap { (1...999).contains($0) ? $0 : nil }
        lock.lock()
        defer { lock.unlock() }
        let updatedMajor = major ?? info.apiMajor
        let updatedVersion = serverVersion.map(AstridDiagnosticsSanitizer.safeServerVersion) ?? info.serverVersion
        info = AstridServerDiagnosticInfo(apiMajor: updatedMajor, serverVersion: updatedVersion)
    }

    func current() -> AstridServerDiagnosticInfo {
        lock.lock()
        defer { lock.unlock() }
        return info
    }

    func reset() {
        lock.lock()
        info = AstridServerDiagnosticInfo(apiMajor: nil, serverVersion: nil)
        lock.unlock()
    }
}
