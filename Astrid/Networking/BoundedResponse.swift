//
//  BoundedResponse.swift
//  Astrid
//
//  Response bodies come from servers and image hosts Astrid does not control.
//  `URLSession.data(for:)` buffers a body of any size, so one endless answer
//  could exhaust memory. This reads the body up to a limit instead.
//

import Foundation

/// The largest bodies Astrid holds in memory.
nonisolated enum ResponseLimit {
    /// JSON documents and downloaded artwork.
    static let document = 64 * 1024 * 1024
    /// Subtitle artifacts: `PGSTimeline` accepts a SUP file of up to 128 MiB.
    static let subtitle = 128 * 1024 * 1024
}

nonisolated extension URLSession {
    /// The response and its body, refusing redirects and failing with
    /// `URLError.dataLengthExceedsMaximum` once the body passes `maximumBytes`.
    ///
    /// The refused redirect is returned as the 3xx answer it is, so the caller
    /// decides what to do with it.
    func boundedData(for request: URLRequest, maximumBytes: Int) async throws -> (Data, URLResponse) {
        let collector = BoundedBodyCollector(maximumBytes: maximumBytes)
        let task = dataTask(with: request)
        task.delegate = collector
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                collector.begin(continuation)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }
}

/// Collects one task's body. URLSession calls it on the session's delegate
/// queue; the lock covers the hand-over from the caller.
private nonisolated final class BoundedBodyCollector: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let maximumBytes: Int
    private let lock = NSLock()
    private var continuation: CheckedContinuation<(Data, URLResponse), any Error>?
    private var response: URLResponse?
    private var body = Data()

    init(maximumBytes: Int) {
        self.maximumBytes = maximumBytes
    }

    func begin(_ continuation: CheckedContinuation<(Data, URLResponse), any Error>) {
        lock.withLock { self.continuation = continuation }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard response.expectedContentLength <= Int64(maximumBytes) else {
            completionHandler(.cancel)
            finish(.failure(URLError(.dataLengthExceedsMaximum)))
            return
        }
        lock.withLock { self.response = response }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let fits = lock.withLock {
            guard continuation != nil, data.count <= maximumBytes - body.count else { return false }
            body.append(data)
            return true
        }
        guard !fits else { return }
        dataTask.cancel()
        finish(.failure(URLError(.dataLengthExceedsMaximum)))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let error { return finish(.failure(error)) }
        let received = lock.withLock { response.map { (body, $0) } }
        finish(received.map(Result.success) ?? .failure(URLError(.badServerResponse)))
    }

    /// Only the first outcome counts: a refused body also completes the task
    /// with a cancellation.
    private func finish(_ result: Result<(Data, URLResponse), any Error>) {
        let waiting = lock.withLock {
            defer {
                continuation = nil
                body = Data()
            }
            return continuation
        }
        waiting?.resume(with: result)
    }
}
