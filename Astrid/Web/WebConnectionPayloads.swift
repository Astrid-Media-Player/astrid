//
//  WebConnectionPayloads.swift
//  Astrid
//
//  What the server connection screen draws. Mirrors `ConnectionState` in
//  Frontend/src/bridge/types.ts.
//

import Foundation

nonisolated struct WebConnectionState: Codable, Equatable, Sendable {
    static let schemaVersion = "connection.state.v1"
    var hasSavedServers = false
    /// The fields `errorMessage` belongs to; empty for the whole form.
    var errorFields: [InputField] = []

    let schema: String
    let address: String
    let transport: String
    let port: String
    let isConnecting: Bool
    let errorMessage: String?
    let transportNotice: ServerConnectionModel.TransportNotice?
    let candidates: [String]
    let attempts: [WebConnectionAttempt]
    let connectedServer: WebConnectedServer?

    init(
        address: String,
        transport: String,
        port: String,
        isConnecting: Bool,
        errorMessage: String?,
        transportNotice: ServerConnectionModel.TransportNotice?,
        candidates: [String],
        attempts: [WebConnectionAttempt],
        connectedServer: WebConnectedServer?
    ) {
        schema = Self.schemaVersion
        self.address = address
        self.transport = transport
        self.port = port
        self.isConnecting = isConnecting
        self.errorMessage = errorMessage
        self.transportNotice = transportNotice
        self.candidates = candidates
        self.attempts = attempts
        self.connectedServer = connectedServer
    }
}
