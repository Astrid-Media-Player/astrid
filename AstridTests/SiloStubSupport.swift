//
//  SiloStubSupport.swift
//  AstridTests
//
//  A URLProtocol that answers scripted responses per stub host, so tests can
//  observe the real request a client builds and script statuses, bodies and
//  transport failures.
//

import Foundation
import Testing

@testable import Astrid

// MARK: - Wire stub

/// One scripted answer for a stub host.
struct SiloStubResponse: Sendable {
    var status: Int = 204
    var headers: [String: String] = [:]
    var body: Data = Data()
    /// When set, URLSession is failed with this transport error instead.
    var transportError: URLError?
    /// Offers URLSession this redirect, as a real server's 3xx does. Without it
    /// a scripted 3xx is only a status that nothing would follow.
    var redirect: URL?
    /// Leaves the body unfinished until the test drops the connection.
    var interruption: SiloStubInterruption?

    static func json(_ status: Int, _ text: String, contentType: String = "application/json") -> SiloStubResponse {
        SiloStubResponse(status: status, headers: ["Content-Type": contentType], body: Data(text.utf8))
    }

    static func problem(_ status: Int, _ json: String) -> SiloStubResponse {
        SiloStubResponse(
            status: status,
            headers: ["Content-Type": "application/problem+json"],
            body: Data(json.utf8)
        )
    }

    static let noContent = SiloStubResponse(status: 204)
}

/// Drops a stubbed connection on demand. URLSession discards data it has not
/// delivered when a protocol fails, so the test decides when the prefix arrived.
final class SiloStubInterruption: @unchecked Sendable {
    private let lock = NSLock()
    private var isDropped = false
    private var onDrop: (@Sendable () -> Void)?

    func drop() {
        lock.lock()
        isDropped = true
        let action = onDrop
        onDrop = nil
        lock.unlock()
        action?()
    }

    fileprivate func whenDropped(_ action: @escaping @Sendable () -> Void) {
        lock.lock()
        guard isDropped else {
            onDrop = action
            lock.unlock()
            return
        }
        lock.unlock()
        action()
    }
}

/// A request as it reached the wire, with its body read from either
/// `httpBody` or the body stream URLSession hands a URLProtocol.
struct SiloCapturedRequest: Sendable {
    let method: String
    let url: URL
    let headers: [String: String]
    let body: Data

    var bodyJSON: [String: Any]? {
        (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
    }

    func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}

/// Scripted responses per stub host (`http://<id>.test:8090`), shared safely
/// between tests running in parallel.
final class SiloStubRegistry: @unchecked Sendable {
    static let shared = SiloStubRegistry()

    private final class Entry: @unchecked Sendable {
        var responses: [SiloStubResponse] = []
        var captured: [SiloCapturedRequest] = []
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    func register(_ host: String, _ responses: [SiloStubResponse]) {
        lock.lock()
        defer { lock.unlock() }
        let entry = Entry()
        entry.responses = responses
        entries[host] = entry
    }

    func next(for host: String, request: SiloCapturedRequest) -> SiloStubResponse? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[host] else { return nil }
        entry.captured.append(request)
        guard !entry.responses.isEmpty else { return SiloStubResponse(status: 500) }
        return entry.responses.count == 1 ? entry.responses[0] : entry.responses.removeFirst()
    }

    func captured(host: String) -> [SiloCapturedRequest] {
        lock.lock()
        defer { lock.unlock() }
        return entries[host]?.captured ?? []
    }

    func remove(host: String) {
        lock.lock()
        defer { lock.unlock() }
        entries[host] = nil
    }
}

/// Serves scripted answers for hosts registered in `SiloStubRegistry`.
final class SiloStubProtocol: URLProtocol, @unchecked Sendable {
    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SiloStubProtocol.self]
        return URLSession(configuration: configuration)
    }

    // This protocol is only installed in injected test sessions. Catch every
    // request so an unexpected destination fails in startLoading.
    override static func canInit(with request: URLRequest) -> Bool { true }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let host = url.host else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let captured = SiloCapturedRequest(
            method: request.httpMethod ?? "GET",
            url: url,
            headers: request.allHTTPHeaderFields ?? [:],
            body: Self.body(of: request)
        )
        guard let response = SiloStubRegistry.shared.next(for: host, request: captured) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        if let transportError = response.transportError {
            client?.urlProtocol(self, didFailWithError: transportError)
            return
        }
        if let redirect = response.redirect {
            follow(redirect, from: url, status: response.status)
            return
        }
        let http = HTTPURLResponse(
            url: url, statusCode: response.status, httpVersion: "HTTP/1.1", headerFields: response.headers
        )!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        if !response.body.isEmpty {
            client?.urlProtocol(self, didLoad: response.body)
        }
        if let interruption = response.interruption {
            interruption.whenDropped { [self] in
                client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            }
        } else {
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}

    /// URLSession's own HTTP loader keeps the request's headers and body for a
    /// 307, apart from `Authorization`.
    private func follow(_ target: URL, from url: URL, status: Int) {
        var next = request
        next.url = target
        next.setValue(nil, forHTTPHeaderField: "Authorization")
        guard let answer = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: "HTTP/1.1",
            headerFields: ["Location": target.absoluteString]) else { return }
        client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: answer)
        client?.urlProtocol(self, didReceive: answer, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }

    /// URLSession hands a URLProtocol the body as a stream rather than `httpBody`.
    private static func body(of request: URLRequest) -> Data {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
        }
        return data
    }
}

/// One stub host: a fresh random hostname so tests never collide.
struct SiloStubHost: Sendable {
    let host: String
    let baseURL: URL

    init(_ responses: [SiloStubResponse]) {
        host = "stub-\(UUID().uuidString.lowercased()).test"
        baseURL = URL(string: "http://\(host):8090")!
        SiloStubRegistry.shared.register(host, responses)
    }

    var captured: [SiloCapturedRequest] { SiloStubRegistry.shared.captured(host: host) }

    func tearDown() { SiloStubRegistry.shared.remove(host: host) }
}
