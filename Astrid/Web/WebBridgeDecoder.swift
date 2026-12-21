//
//  WebBridgeDecoder.swift
//  Astrid
//
//  Turns a raw `WKScriptMessage.body` (or JSON data/string) into a validated
//  `WebBridgeRequest`. Pure and dependency-free, so the validation rules are
//  unit-testable without a WKWebView.
//

import Foundation

nonisolated enum WebBridgeDecoder {
    /// Parses a raw body into a JSON tree without validating the envelope.
    /// Used to extract a request id for error responses when the full decode
    /// fails.
    static func parseJSON(_ body: Any) throws -> WebJSON {
        let data: Data
        if let dataBody = body as? Data {
            data = dataBody
        } else if let stringBody = body as? String {
            data = Data(stringBody.utf8)
        } else if JSONSerialization.isValidJSONObject(body) {
            data = try JSONSerialization.data(withJSONObject: body, options: [])
        } else {
            throw WebBridgeError.invalidMessage("message body is not a JSON object")
        }
        do {
            return try JSONDecoder().decode(WebJSON.self, from: data)
        } catch {
            throw WebBridgeError.invalidMessage("message body is not valid JSON")
        }
    }

    /// Decodes a message body into a validated request. `body` is whatever
    /// `WKScriptMessage.body` carried: a bridged object, `Data`, or a JSON
    /// string.
    static func decode(_ body: Any) throws -> WebBridgeRequest {
        let json = try parseJSON(body)
        return try WebBridgeRequest(json: json)
    }

    /// Decodes raw JSON bytes into a validated request.
    static func decode(data: Data) throws -> WebBridgeRequest {
        let json: WebJSON
        do {
            json = try JSONDecoder().decode(WebJSON.self, from: data)
        } catch {
            throw WebBridgeError.invalidMessage("message body is not valid JSON")
        }
        return try WebBridgeRequest(json: json)
    }
}
