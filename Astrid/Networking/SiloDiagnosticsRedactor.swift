//
//  SiloDiagnosticsRedactor.swift
//  Astrid
//
//  What must never be recorded in a diagnostic exchange, and how a request is
//  described for it.
//

import Foundation

// MARK: - Body representation

/// A body as it may be recorded or logged.
nonisolated struct SiloRedactedBody: Equatable, Sendable {
    let text: String?
    /// True when the body is binary/multipart and only its size is kept.
    let omitted: Bool
    let byteCount: Int?
}

/// What must never appear in a diagnostic record.
nonisolated enum SiloRedactor {
    static let placeholder = "<redacted>"

    /// Header names whose value is a credential or session secret.
    private static let sensitiveHeaderNames: Set<String> = [
        "authorization", "proxy-authorization", "cookie", "set-cookie",
        "x-profile-token", "x-api-key", "x-auth-token", "x-session-token"
    ]

    /// JSON member names whose value is a credential. Matched on the
    /// lowercased name, either exactly or by a known substring.
    private static let sensitiveRequestSubstrings: [String] = [
        "password", "passcode", "passphrase", "secret", "token", "authorization",
        "cookie", "credential", "api_key", "apikey", "api-key", "code_verifier",
        "code_challenge", "private_key", "signature"
    ]

    private static let sensitiveResponseSubstrings: [String] = [
        "device_code", "user_code", "match_code", "verification_uri_complete",
        "password", "passcode", "passphrase", "secret", "token", "authorization",
        "cookie", "credential", "api_key", "apikey", "api-key", "private_key",
        // A live TV session's address carries its grant in the path.
        "master_url", "stream_url"
    ]

    /// Exact JSON member names that are sensitive even though they are short
    /// (an OAuth `code`, a PIN).
    private static let sensitiveRequestExactNames: Set<String> = [
        "device_code", "user_code", "match_code", "verification_uri_complete", "pin", "code", "otp", "one_time_code", "verification_code"
    ]

    private static let sensitiveQueryNames: [String] = [
        "token", "access_token", "refresh_token", "sig", "signature", "key",
        "api_key", "apikey", "secret", "password", "auth", "authorization",
        "x-amz-signature", "x-amz-credential", "x-amz-security-token",
        "verify", "policy", "x-goog-signature", "x-goog-credential",
        "x-goog-security-token", "awsaccesskeyid", "awssecretaccesskey"
    ]

    /// Whether a header's value must be withheld.
    static func isSensitive(header name: String) -> Bool {
        sensitiveHeaderNames.contains(name.lowercased())
    }

    /// Headers as they may be recorded: credential values replaced.
    static func headers(from request: URLRequest) -> [String: String] {
        var result: [String: String] = [:]
        for (name, value) in request.allHTTPHeaderFields ?? [:] {
            result[name] = isSensitive(header: name) ? placeholder : value
        }
        return result
    }

    /// Query items with token-like values redacted.
    static func queryItems(from url: URL) -> [String: String]? {
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems, !items.isEmpty else {
            return nil
        }
        var result: [String: String] = [:]
        for item in items {
            result[item.name] = isSensitive(queryName: item.name) ? placeholder : (item.value ?? "")
        }
        return result
    }

    static func isSensitive(queryName: String) -> Bool {
        let lowered = queryName.lowercased()
        if sensitiveQueryNames.contains(lowered) { return true }
        if lowered.hasPrefix("x-amz-") { return true }
        if lowered.hasPrefix("x-goog-") { return true }
        return sensitiveRequestSubstrings.contains { lowered.contains($0) }
    }

    /// A URL safe for an exported diagnostic: user info is removed, the
    /// fragment is dropped, and query parameters that carry a signature,
    /// credential or token have their values replaced by the placeholder.
    /// Non-sensitive parameters and their encoding are left untouched.
    static func redactedURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        let withoutFragment: String
        if let hash = trimmed.firstIndex(of: "#") {
            withoutFragment = String(trimmed[..<hash])
        } else {
            withoutFragment = trimmed
        }
        let baseAndQuery = splitQuery(withoutFragment)
        let base = stripUserInfo(baseAndQuery.base)
        guard let query = baseAndQuery.query else { return base }
        if let url = URL(string: base), ArtworkURLResolver.isSignedPreset(url) { return base }
        let redactedQuery = query.split(separator: "&", omittingEmptySubsequences: false).map { pair -> String in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let rawName = String(parts[0])
            let name = rawName.removingPercentEncoding ?? rawName
            guard isSensitive(queryName: name) else { return String(pair) }
            return "\(rawName)=\(placeholder)"
        }.joined(separator: "&")
        return base + "?" + redactedQuery
    }

    private static func splitQuery(_ value: String) -> (base: String, query: String?) {
        if let question = value.firstIndex(of: "?") {
            let query = String(value[value.index(after: question)...])
            return (String(value[..<question]), query.isEmpty ? nil : query)
        }
        return (value, nil)
    }

    private static func stripUserInfo(_ value: String) -> String {
        guard let scheme = value.range(of: "://") else { return value }
        let authorityStart = scheme.upperBound
        let authorityEnd = value[authorityStart...].firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" })
            ?? value.endIndex
        let authority = value[authorityStart..<authorityEnd]
        guard let atIndex = authority.lastIndex(of: "@") else { return value }
        return String(value[..<authorityStart]) + String(authority[authority.index(after: atIndex)...]) + String(value[authorityEnd...])
    }

    /// Whether a JSON member must be redacted.
    static func isSensitive(key: String, inRequest: Bool) -> Bool {
        let lowered = key.lowercased()
        if inRequest {
            if sensitiveRequestExactNames.contains(lowered) { return true }
            return sensitiveRequestSubstrings.contains { lowered.contains($0) }
        }
        return sensitiveResponseSubstrings.contains { lowered.contains($0) }
    }

    /// A request or response body as it may be recorded: JSON is pretty
    /// printed with credentials redacted; multipart/binaries are described by
    /// size only; long bodies are truncated.
    static func body(_ data: Data?, contentType: String?, inRequest: Bool) -> SiloRedactedBody {
        guard let data, !data.isEmpty else { return SiloRedactedBody(text: nil, omitted: false, byteCount: nil) }
        let byteCount = data.count
        let loweredType = (contentType ?? "").lowercased()
        if loweredType.contains("multipart/") || loweredType.contains("octet-stream") {
            return SiloRedactedBody(text: nil, omitted: true, byteCount: byteCount)
        }
        if let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
           let redacted = redactedJSONText(object, inRequest: inRequest) {
            return truncate(redacted, byteCount: byteCount)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            return SiloRedactedBody(text: nil, omitted: true, byteCount: byteCount)
        }
        return truncate(text, byteCount: byteCount)
    }

    /// Redacts a JSON tree from `JSONSerialization` and renders it pretty
    /// printed, or nil when it cannot be encoded.
    private static func redactedJSONText(_ object: Any, inRequest: Bool) -> String? {
        let redacted = redact(object, inRequest: inRequest)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let encoded = try? encoder.encode(AnyJSON(value: redacted)) else { return nil }
        return String(data: encoded, encoding: .utf8)
    }

    /// Recursively redacts a JSON tree from `JSONSerialization`.
    static func redact(_ value: Any, inRequest: Bool) -> Any {
        if let dictionary = value as? [String: Any] {
            return redactDictionary(dictionary, inRequest: inRequest)
        }
        if let array = value as? [Any] {
            return array.map { redact($0, inRequest: inRequest) }
        }
        if let string = value as? String, string.contains("/profile-avatars/"), string.contains("?") {
            return redactedURL(string)
        }
        return value
    }

    private static func redactDictionary(_ dictionary: [String: Any], inRequest: Bool) -> [String: Any] {
        var result: [String: Any] = [:]
        for (key, member) in dictionary {
            result[key] = isSensitive(key: key, inRequest: inRequest)
                ? placeholder
                : redact(member, inRequest: inRequest)
        }
        return result
    }

    private static func truncate(_ text: String, byteCount: Int) -> SiloRedactedBody {
        let maximum = SiloDiagnostics.maximumStoredBodyCharacters
        if text.count <= maximum {
            return SiloRedactedBody(text: text, omitted: false, byteCount: byteCount)
        }
        let prefix = String(text.prefix(maximum))
        let text = prefix + "\n… (truncated; \(text.count) characters total)"
        return SiloRedactedBody(text: text, omitted: true, byteCount: byteCount)
    }

    /// A JSON encoder wrapper for a `JSONSerialization` tree (which may contain
    /// fragments such as a bare string or array).
    private struct AnyJSON: Encodable {
        let value: Any

        func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            if let string = value as? String {
                try container.encode(string)
            } else if let number = value as? NSNumber {
                try encode(number: number, in: &container)
            } else if let dictionary = value as? [String: Any] {
                try encode(dictionary: dictionary, in: encoder)
            } else if let array = value as? [Any] {
                try encode(array: array, in: encoder)
            } else if value is NSNull {
                try container.encodeNil()
            } else {
                try container.encode(String(describing: value))
            }
        }

        private func encode(number: NSNumber, in container: inout SingleValueEncodingContainer) throws {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                try container.encode(number.boolValue)
                return
            }
            let double = number.doubleValue
            let isWholeNumber = double.rounded() == double && abs(double) < 1e15
            if isWholeNumber {
                try container.encode(number.int64Value)
            } else {
                try container.encode(double)
            }
        }

        private func encode(dictionary: [String: Any], in encoder: any Encoder) throws {
            var nested = encoder.container(keyedBy: SiloDynamicCodingKey.self)
            for (key, member) in dictionary {
                try nested.encode(AnyJSON(value: member), forKey: SiloDynamicCodingKey(key))
            }
        }

        private func encode(array: [Any], in encoder: any Encoder) throws {
            var nested = encoder.unkeyedContainer()
            for member in array { try nested.encode(AnyJSON(value: member)) }
        }
    }
}

/// A coding key from a JSON member name.
nonisolated struct SiloDynamicCodingKey: CodingKey {
    let stringValue: String
    let intValue: Int? = nil

    init(_ value: String) { stringValue = value }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

nonisolated extension SiloDiagnosticRequestInfo {
    static func metadata(method: String) -> Self {
        Self(method: method, url: SiloRedactor.placeholder, path: SiloRedactor.placeholder,
             queryParameters: nil, headers: [:], body: nil, bodyByteCount: nil, omittedBody: true)
    }
}
