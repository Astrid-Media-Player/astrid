//
//  SavedServer.swift
//  Astrid
//

import Foundation
import SwiftData

/// Frozen entity definitions for released schema V8. Never edit these to match
/// newer app models; add a new `AstridSchemaV<N>...` snapshot instead. The
/// top-level typealiases below point the live app at the current snapshot.
enum AstridSchemaV8SavedServer {
    /// A Silo server this Mac has connected to.
    ///
    /// Only public connection facts are stored here. Credentials never are: they
    /// belong in the Keychain, keyed by this record.
    @Model
    final class SavedServer {
        /// Silo's stable deployment identity (`getServerIdentity`). Two addresses
        /// of one deployment share it; it authorizes nothing on its own. Absent
        /// when the server did not offer one, which older builds do not.
        var serverID: String?
        /// The verified base URL every request is made against, path prefix included.
        var baseURL: String
        var addressKey: String
        /// The profile last watched as on this server, so the next launch can go
        /// straight there instead of asking again. Stored as an id only: the
        /// profile's name, profile photo and PIN live on the server, and a record that
        /// remembers them could disagree with it.
        var lastProfileID: String?
        var isLastUsed: Bool
        var createdAt: Date
        var lastUsedAt: Date

        init(verified: VerifiedServer, now: Date = .now) {
            serverID = verified.serverID
            baseURL = verified.address.displayString
            addressKey = verified.address.identityKey
            isLastUsed = false
            createdAt = now
            lastUsedAt = now
        }

        /// The deployment this record belongs to. Derived rather than stored: a
        /// stored grouping key would be a new mandatory field, which SwiftData
        /// cannot migrate existing records into.
        var deploymentKey: String { serverID ?? "address:\(addressKey)" }

        /// Whether this record is the same deployment as `verified`.
        func belongsToSameDeployment(as verified: VerifiedServer) -> Bool {
            deploymentKey == verified.deploymentKey
        }
    }
}

typealias SavedServer = AstridSchemaV8SavedServer.SavedServer
