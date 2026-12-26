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
    /// Manual check from the connection banner.
    static let connectionRetry = "connection.retry"
}
