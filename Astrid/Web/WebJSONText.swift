//
//  WebJSONText.swift
//  Astrid
//
//  Turns a `WebJSON` tree into the text handed to the page, and builds the
//  tree from encoded bytes. A library page can hold thousands of cards and
//  all of this runs on the main actor, where `Codable` spends most of its time
//  finding out which case each value is.
//

import Foundation

/// A message for `window.__astridReceive`.
nonisolated protocol WebBridgeMessage: Encodable {
    var json: WebJSON { get }
}

nonisolated extension WebBridgeMessage {
    func encode(to encoder: Encoder) throws {
        try json.encode(to: encoder)
    }
}

nonisolated extension WebJSON {
    /// Builds the tree from a value `JSONSerialization` read.
    init(foundation value: Any) {
        switch value {
        case let text as String:
            self = .string(text)
        case let number as NSNumber:
            // JSON booleans arrive as `NSNumber` too.
            self = CFGetTypeID(number) == CFBooleanGetTypeID() ? .bool(number.boolValue) : .number(number.doubleValue)
        case let object as [String: Any]:
            self = .object(object.mapValues(WebJSON.init(foundation:)))
        case let array as [Any]:
            self = .array(array.map(WebJSON.init(foundation:)))
        default:
            self = .null
        }
    }

    /// The tree as JSON that is also a valid JavaScript expression, or nil when
    /// it holds a number JSON cannot write.
    var javaScriptText: String? {
        var text: [UInt8] = []
        guard write(to: &text) else { return nil }
        return String(bytes: text, encoding: .utf8)
    }

    private func write(to text: inout [UInt8]) -> Bool {
        switch self {
        case .null:
            text += "null".utf8
        case .bool(let value):
            text += (value ? "true" : "false").utf8
        case .number(let value):
            guard value.isFinite else { return false }
            text += (Int64(exactly: value)?.description ?? value.description).utf8
        case .string(let value):
            Self.write(value, to: &text)
        case .array(let values):
            return Self.write(values, between: "[", and: "]", to: &text) { $0.write(to: &$1) }
        case .object(let values):
            return Self.write(values, between: "{", and: "}", to: &text) { member, text in
                Self.write(member.key, to: &text)
                text.append(UInt8(ascii: ":"))
                return member.value.write(to: &text)
            }
        }
        return true
    }

    private static func write<Members: Collection>(
        _ members: Members, between open: Unicode.Scalar, and close: Unicode.Scalar, to text: inout [UInt8],
        _ writeMember: (Members.Element, inout [UInt8]) -> Bool
    ) -> Bool {
        text.append(UInt8(ascii: open))
        var isFirst = true
        for member in members {
            if !isFirst { text.append(UInt8(ascii: ",")) }
            isFirst = false
            guard writeMember(member, &text) else { return false }
        }
        text.append(UInt8(ascii: close))
        return true
    }

    /// Writes a quoted string. Copies the runs between characters that need
    /// escaping, which in titles and addresses is nearly all of the text.
    private static func write(_ string: String, to text: inout [UInt8]) {
        var string = string
        text.append(UInt8(ascii: "\""))
        string.withUTF8 { bytes in
            var copied = 0
            var index = 0
            while index < bytes.count {
                guard let escape = escape(at: index, in: bytes) else {
                    index += 1
                    continue
                }
                text += bytes[copied..<index]
                text += escape.text.utf8
                index += escape.length
                copied = index
            }
            text += bytes[copied...]
        }
        text.append(UInt8(ascii: "\""))
    }

    private static func escape(at index: Int, in bytes: UnsafeBufferPointer<UInt8>) -> (text: String, length: Int)? {
        switch bytes[index] {
        case UInt8(ascii: "\""): return ("\\\"", 1)
        case UInt8(ascii: "\\"): return ("\\\\", 1)
        case 0..<0x20: return ("\\u00" + CollectionOfOne(bytes[index]).hexString, 1)
        case 0xE2 where index + 2 < bytes.count && bytes[index + 1] == 0x80:
            // U+2028 and U+2029 are valid JSON but historically end a line in
            // JavaScript, which would break the call the text is placed in.
            switch bytes[index + 2] {
            case 0xA8: return ("\\u2028", 3)
            case 0xA9: return ("\\u2029", 3)
            default: return nil
            }
        default: return nil
        }
    }
}
