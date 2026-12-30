import AetherEngine
import Foundation

/// One forward-only response per demuxer. Reopening in place would splice two
/// unrelated MPEG clocks together. The session controller owns the next open.
/// The condition protects all mutable state across the serial URLSession delegate
/// queue, Aether's blocking demux thread and cancellation from the player.
nonisolated final class DirectLiveReader: NSObject, IOReader, URLSessionDataDelegate, @unchecked Sendable {
    enum End: Equatable, Sendable {
        case eof, unsupported, denied, expired, jump, decoder
        case retry(TimeInterval)
    }

    let hardwareDecode: Bool
    private let condition = NSCondition()
    private var task: URLSessionDataTask?
    private var bytes = Data()
    private var acceptedStream = false
    private var closed = false
    private var result: End?
    private let onEnd: @MainActor @Sendable (End) -> Void

    init(hardwareDecode: Bool = true, onEnd: @escaping @MainActor @Sendable (End) -> Void) {
        self.hardwareDecode = hardwareDecode
        self.onEnd = onEnd
    }

    var termination: End? { condition.withLock { result } }
    var discImageProbeEnabled: Bool { false }

    func open(_ url: URL, configuration: URLSessionConfiguration = .ephemeral) {
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        let request = session.dataTask(with: url)
        condition.withLock {
            if closed { request.cancel() } else {
                task = request
                request.resume()
            }
        }
        session.finishTasksAndInvalidate()
    }

    func read(_ buffer: UnsafeMutablePointer<UInt8>?, size: Int32) -> Int32 {
        guard let buffer, size > 0 else { return -1 }
        return condition.withLock {
            while bytes.isEmpty, !closed, result == nil { condition.wait() }
            guard !closed, !bytes.isEmpty else { return 0 }
            let count = min(Int(size), bytes.count)
            bytes.copyBytes(to: buffer, count: count)
            bytes.removeFirst(count)
            condition.signal()
            return Int32(count)
        }
    }

    func seek(offset: Int64, whence: Int32) -> Int64 { -1 }
    func close() { cancel() }

    func cancel() {
        let active = condition.withLock {
            closed = true
            condition.broadcast()
            defer { task = nil }
            return task
        }
        active?.cancel()
    }

    private func end(_ reason: End) {
        condition.withLock {
            guard !closed, result == nil else { return }
            result = reason
            condition.broadcast()
            Task { @MainActor [onEnd] in onEnd(reason) }
        }
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            end(Self.refusal(response as? HTTPURLResponse))
            return completionHandler(.cancel)
        }
        condition.withLock { acceptedStream = true }
        completionHandler(.allow)
    }

    static func refusal(_ response: HTTPURLResponse?) -> End {
        switch response?.statusCode {
        case 401, 403: .denied
        case 410: .expired
        case 503, 429, 502, 504:
            .retry(response?.value(forHTTPHeaderField: "Retry-After").flatMap(UInt32.init).map(Double.init) ?? 0)
        default: .unsupported
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        condition.withLock {
            // Bound the handoff. Aether's DVR owns the pause and rewind buffer.
            while bytes.count >= 1024 * 1024, !closed { condition.wait() }
            guard !closed else { return }
            bytes.append(data)
            condition.signal()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        // Once Silo accepted the stream, a broken connection ends the body
        // just as a clean EOF does. Earlier failures use transport backoff.
        let receivedResponse = condition.withLock { acceptedStream }
        end(receivedResponse ? .eof : .retry(0))
    }
}
