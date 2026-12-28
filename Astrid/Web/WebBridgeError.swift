//
//  WebBridgeError.swift
//  Astrid
//

import Foundation

/// The typed error codes shared with `BridgeErrorCode` in the TS contract.
nonisolated enum WebBridgeErrorCode: String, Codable, Sendable {
    case invalidMessage = "invalid_message"
    case invalidPayload = "invalid_payload"
    case unknownCommand = "unknown_command"
    case notImplemented = "not_implemented"
    case invalidURL = "invalid_url"
    case internalError = "internal_error"
}

nonisolated struct WebBridgeError: Error, Equatable, Sendable {
    let code: WebBridgeErrorCode
    let message: String
    /// The form fields to correct. Absent when the failure names none.
    let fields: [InputField]?

    init(_ code: WebBridgeErrorCode, _ message: String, fields: [InputField] = []) {
        self.code = code
        self.message = message
        self.fields = fields.isEmpty ? nil : fields
    }

    /// Any error a command raised, worded for the person who caused it.
    init(describing error: Error) {
        switch error {
        case let error as WebBridgeError:
            self = error
        case is SiloAPIError:
            let failure = InputFailure(AccountPreferencesModel.describeWriteFailure(error), refusedBy: error)
            self.init(.internalError, failure.message, fields: failure.fields)
        default:
            self.init(.internalError, L10n.string("Something went wrong. Try again."))
        }
    }

    static func invalidMessage(_ message: String) -> WebBridgeError {
        WebBridgeError(.invalidMessage, message)
    }

    static func invalidPayload(_ message: String) -> WebBridgeError {
        WebBridgeError(.invalidPayload, message)
    }
}

extension WebBridgeError: Codable {
    private enum CodingKeys: String, CodingKey {
        case code
        case message
        case fields
    }
}
