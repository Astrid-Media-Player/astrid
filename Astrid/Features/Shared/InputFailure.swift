//
//  InputFailure.swift
//  Astrid
//

import Foundation

/// A form field an error can belong to. Mirrors `InputFieldName` in
/// Frontend/src/bridge/types.ts.
nonisolated enum InputField: String, Codable, Equatable, Sendable {
    case address, port
    case username, password
    case currentPassword, newPassword
    case name, pin

    /// The field a Silo validation problem points at, such as
    /// `body.current_password`.
    init?(problemLocation: String) {
        switch problemLocation {
        case "body.username": self = .username
        case "body.password": self = .password
        case "body.current_password": self = .currentPassword
        case "body.new_password": self = .newPassword
        case "body.name": self = .name
        case "body.pin": self = .pin
        default: return nil
        }
    }
}

/// Why something a person entered was not accepted, and the fields to correct.
/// Without fields the failure belongs to the whole form: a lost connection, a
/// rate limit, or a refusal that names no field.
nonisolated struct InputFailure: Equatable, Sendable {
    let message: String
    let fields: [InputField]

    init(_ message: String, fields: [InputField] = []) {
        self.message = message
        self.fields = fields
    }

    /// The fields the server named, beside a message the caller chose.
    init(_ message: String, refusedBy error: Error) {
        guard case .problem(let problem) = error as? SiloAPIError else {
            self.init(message)
            return
        }
        self.init(message, fields: problem.errors.compactMap { InputField(problemLocation: $0.location) })
    }

    /// A PIN the unlock prompt could never accept is refused before it is set.
    static var invalidPIN: InputFailure {
        InputFailure(
            L10n.string("Use a PIN of {count} digits.", arguments: ["count": String(ProfilePINFormat.length)]),
            fields: [.pin])
    }
}

/// The PIN every Astrid prompt asks for. Silo accepts other lengths, but a
/// profile given one could not be unlocked here.
nonisolated enum ProfilePINFormat {
    static let length = 4

    static func accepts(_ pin: String) -> Bool {
        pin.count == length && pin.allSatisfy { $0.isASCII && $0.isNumber }
    }
}
