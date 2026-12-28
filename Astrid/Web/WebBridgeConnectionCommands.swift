//
//  WebBridgeConnectionCommands.swift
//  Astrid
//
//  Connection and connection-interruption command names, and the parts of the
//  connection payload, kept beside the other bridge definitions but split out
//  to keep them within the file-length limit.
//

import Foundation

nonisolated extension WebBridgeCommands {
    static let connect = "connection.connect"
    static let connectCancel = "connection.cancel"
    static let connectPreview = "connection.preview"
    static let connectionCheck = "connection.check"
    /// Manual check from the connection banner.
    static let connectionRetry = "connection.retry"
}

nonisolated struct WebConnectionAttempt: Codable, Equatable, Sendable {
    let address: String
    let outcome: String
    let summary: String
}

nonisolated struct WebConnectedServer: Codable, Equatable, Sendable {
    let baseURL: String
    let serverID: String?
    let needsSetup: Bool
    let isEncrypted: Bool
}
