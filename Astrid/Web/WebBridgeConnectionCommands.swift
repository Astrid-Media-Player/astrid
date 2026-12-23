//
//  WebBridgeConnectionCommands.swift
//  Astrid
//
//  Connection and connection-interruption command names, kept beside the
//  other bridge definitions but split out to keep WebBridgeMessages.swift
//  within the file-length limit.
//

import Foundation

nonisolated extension WebBridgeCommands {
    static let connect = "connection.connect"
    static let connectCancel = "connection.cancel"
    static let connectPreview = "connection.preview"
    static let connectionCheck = "connection.check"
    /// Manual "Retry Connection" from the connection-interruption screen.
    static let connectionRetry = "connection.retry"
    /// The viewer chose the offline Downloads library from the
    /// connection-interruption screen: the screen has gone and native
    /// presentation may return even though the server is still unreachable.
    static let connectionOpenDownloads = "connection.openDownloads"
}
