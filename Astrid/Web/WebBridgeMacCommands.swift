//
//  WebBridgeMacCommands.swift
//  Astrid
//
//  The bridge names and payloads for what this Mac adds to the interface:
//  servers found on the network, and how downloads behave here.
//

import Foundation

nonisolated extension WebBridgeCommands {
    /// Starts or stops listing Silo servers on the local network.
    static let macDiscoverServers = "mac.discoverServers"
    static let macGetDownloadOptions = "mac.getDownloadOptions"
    static let macSetDownloadOptions = "mac.setDownloadOptions"
    static let macSetCanGoBack = "mac.setCanGoBack"

    static let mac: Set<String> = [
        macDiscoverServers, macGetDownloadOptions, macSetDownloadOptions, macSetCanGoBack
    ]
}

/// `mac.serversFound`: mirrors `DiscoveredServersPayload` in types.ts.
nonisolated struct WebDiscoveredServers: Codable, Equatable, Sendable {
    static let schemaVersion = "mac.servers.v1"

    nonisolated struct Server: Codable, Equatable, Sendable {
        let id: String
        let name: String
        let address: String
    }

    let schema: String
    let servers: [Server]
    /// Astrid may not use the local network until the person allows it in
    /// System Settings.
    let isDenied: Bool

    init(_ servers: [DiscoveredServer], isDenied: Bool) {
        schema = Self.schemaVersion
        self.servers = servers.map { Server(id: $0.id, name: $0.name, address: $0.address.absoluteString) }
        self.isDenied = isDenied
    }
}

/// `mac.getDownloadOptions` and `mac.setDownloadOptions`: mirrors
/// `DownloadOptionsPayload` in types.ts.
nonisolated struct WebDownloadOptions: Codable, Equatable, Sendable {
    static let schemaVersion = "mac.downloadOptions.v1"

    let schema: String
    let sendsAlerts: Bool
    let usesLimitedNetworks: Bool
    /// The person asked for alerts, but macOS does not let Astrid send them.
    let alertsDenied: Bool

    init(sendsAlerts: Bool, usesLimitedNetworks: Bool, alertsDenied: Bool = false) {
        schema = Self.schemaVersion
        self.sendsAlerts = sendsAlerts
        self.usesLimitedNetworks = usesLimitedNetworks
        self.alertsDenied = alertsDenied
    }
}
