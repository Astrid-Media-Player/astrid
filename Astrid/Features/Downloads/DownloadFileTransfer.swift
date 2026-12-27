//
//  DownloadFileTransfer.swift
//  Astrid
//
//  Streams a managed download's bytes into a local partial file with HTTP
//  Range resume. Plain `/downloads/{id}/file` never redirects, so credentials
//  are only ever sent to the configured server.
//

import Darwin
import Foundation

/// What a completed media transfer produced.
nonisolated struct DownloadFileResult: Equatable, Sendable {
    let totalBytes: Int64
    let contentType: String?
    let suggestedExtension: String?
}

/// Transfer failures the manager acts on beyond `SiloAPIError`.
nonisolated enum DownloadFileTransferError: Error, Equatable, Sendable {
    /// The server's range did not start where the partial file ended.
    case invalidRange
    /// The stream ended before the promised total.
    case incomplete(expected: Int64, written: Int64)
    /// The partial file could not be opened or written.
    case localFile
    /// The disk filled up while writing the partial file.
    case insufficientSpace
    /// The downloaded bytes did not match the manifest's recognised content hash.
    case corrupted

    /// Names a full disk, which the viewer can act on, apart from other local
    /// write failures.
    init(writing error: any Error) {
        self = DownloadManager.isOutOfSpaceError(error) ? .insufficientSpace : .localFile
    }
}

/// Transfers one download row's media bytes.
nonisolated protocol DownloadFileTransferring: Sendable {
    func transfer(
        downloadID: String,
        scope: ProfileScope,
        partialURL: URL,
        onProgress: @escaping @Sendable (_ written: Int64, _ total: Int64?) -> Void
    ) async throws -> DownloadFileResult
}

/// The live transfer client over URLSession.
final class DownloadFileClient: DownloadFileTransferring, @unchecked Sendable {
    private let session: URLSession
    private let diagnostics: SiloDiagnostics

    init(session: URLSession? = nil, diagnostics: SiloDiagnostics = .shared) {
        self.diagnostics = diagnostics
        if let session {
            self.session = session
            return
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 7 * 24 * 60 * 60
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.waitsForConnectivity = false
        self.session = URLSession(configuration: configuration)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    func transfer(
        downloadID: String,
        scope: ProfileScope,
        partialURL: URL,
        onProgress: @escaping @Sendable (_ written: Int64, _ total: Int64?) -> Void
    ) async throws -> DownloadFileResult {
        var request = URLRequest(
            url: DownloadRequestURL.file(id: downloadID, baseURL: scope.baseURL))
        request.httpMethod = "GET"
        Self.applyHeaders(&request, scope: scope)
        let existing = Self.fileSize(partialURL)
        let validator = existing > 0 ? DownloadPartialValidator.read(from: partialURL) : nil
        if existing > 0 {
            request.setValue("bytes=\(existing)-", forHTTPHeaderField: "Range")
            request.setValue(validator?.value, forHTTPHeaderField: "If-Range")
        }
        let exchange = diagnostics.begin(
            request: request, operation: nil,
            context: .profile(scope, client: "downloads"), operationName: "downloadFile")
        let transfer = TransferState(
            partialURL: partialURL, existingBytes: existing, validator: validator, exchange: exchange,
            onProgress: onProgress)
        let delegate = DownloadTransferDelegate(state: transfer)
        let task = session.dataTask(with: request)
        task.delegate = delegate
        transfer.install(task: task, delegate: delegate)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                transfer.install(continuation: continuation)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private static func applyHeaders(_ request: inout URLRequest, scope: ProfileScope) {
        request.setValue("Bearer \(scope.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(scope.profileID, forHTTPHeaderField: "X-Profile-Id")
        if let token = scope.profileToken {
            request.setValue(token, forHTTPHeaderField: "X-Profile-Token")
        }
        SiloClientIdentity.apply(to: &request)
        request.setValue(SiloClientIdentity.family, forHTTPHeaderField: "X-Silo-Client-Family")
        request.setValue(PlaybackDeviceIdentity.id, forHTTPHeaderField: "X-Silo-Device-Id")
        request.setValue(PlaybackDeviceIdentity.name, forHTTPHeaderField: "X-Silo-Device-Name")
        request.setValue(PlaybackDeviceIdentity.platform, forHTTPHeaderField: "X-Silo-Device-Platform")
    }

    private static func fileSize(_ url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }
}

/// Shared mutable state between the async caller and URLSession's delegate
/// queue. Every field is guarded by `lock`.
private final class TransferState: @unchecked Sendable {
    let partialURL: URL
    let existingBytes: Int64
    let validator: DownloadPartialValidator?
    let exchange: SiloDiagnosticExchange
    let onProgress: @Sendable (Int64, Int64?) -> Void
    let lock = NSLock()
    var task: URLSessionDataTask?
    var delegate: DownloadTransferDelegate?
    var continuation: CheckedContinuation<DownloadFileResult, Error>?
    var handle: FileHandle?
    var written: Int64 = 0
    var total: Int64?
    var responseEnd: Int64?
    var status = 0
    var contentType: String?
    var suggestedExtension: String?
    var problemBody = Data()
    var lastReport = Date.distantPast
    var finished = false

    init(
        partialURL: URL, existingBytes: Int64, validator: DownloadPartialValidator?,
        exchange: SiloDiagnosticExchange,
        onProgress: @escaping @Sendable (Int64, Int64?) -> Void
    ) {
        self.partialURL = partialURL
        self.existingBytes = existingBytes
        self.validator = validator
        self.exchange = exchange
        self.onProgress = onProgress
    }

    func install(task: URLSessionDataTask, delegate: DownloadTransferDelegate) {
        lock.lock(); defer { lock.unlock() }
        self.task = task
        self.delegate = delegate
    }

    func install(continuation: CheckedContinuation<DownloadFileResult, Error>) {
        lock.lock(); defer { lock.unlock() }
        self.continuation = continuation
    }
}

private final class DownloadTransferDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let state: TransferState

    init(state: TransferState) {
        self.state = state
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            return
        }
        if let limit = DownloadRateLimit.from(
            status: http.statusCode, retryAfter: http.value(forHTTPHeaderField: "Retry-After")
        ) {
            state.exchange.completeHTTPFailure(
                status: http.statusCode, body: Data(), problem: nil,
                contentType: http.value(forHTTPHeaderField: "Content-Type"))
            completionHandler(.cancel)
            finish(error: limit)
            return
        }
        state.lock.lock()
        state.status = http.statusCode
        state.contentType = http.value(forHTTPHeaderField: "Content-Type")
        state.suggestedExtension = Self.fileExtension(from: http.value(forHTTPHeaderField: "Content-Disposition"))
        let status = http.statusCode
        let contentLength = http.value(forHTTPHeaderField: "Content-Length").flatMap { Int64($0) }
        if Self.isMediaResponse(status) {
            if status == 206 {
                guard let range = Self.range(from: http.value(forHTTPHeaderField: "Content-Range")),
                      range.start == state.existingBytes,
                      contentLength.map({ $0 == range.end - range.start + 1 }) ?? true,
                      state.validator?.matches(http) ?? true
                else {
                    state.lock.unlock()
                    completionHandler(.cancel)
                    finish(error: DownloadFileTransferError.invalidRange)
                    return
                }
                state.total = range.total
                state.responseEnd = range.end + 1
            } else {
                state.total = contentLength
                state.responseEnd = contentLength
            }
            do {
                try openPartialFile(http)
            } catch {
                state.lock.unlock()
                completionHandler(.cancel)
                finish(error: DownloadFileTransferError(writing: error))
                return
            }
            let total = state.total
            let written = state.written
            state.lock.unlock()
            completionHandler(.allow)
            state.onProgress(written, total)
            return
        }
        state.lock.unlock()
        completionHandler(.allow)
    }

    /// Called under the transfer lock after validating the response headers.
    private func openPartialFile(_ response: HTTPURLResponse) throws {
        let manager = FileManager.default
        try manager.createDirectory(
            at: state.partialURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !manager.fileExists(atPath: state.partialURL.path) {
            manager.createFile(atPath: state.partialURL.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: state.partialURL)
        let appends = response.statusCode == 206 && state.existingBytes > 0
        if appends {
            try handle.seekToEnd()
            state.written = state.existingBytes
        } else {
            try handle.truncate(atOffset: 0)
            state.written = 0
        }
        let validator = DownloadPartialValidator(response) ?? (appends ? state.validator : nil)
        DownloadPartialValidator.write(validator, to: handle.fileDescriptor)
        state.handle = handle
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        state.lock.lock()
        let status = state.status
        if !Self.isMediaResponse(status) {
            if state.problemBody.count < 64 * 1024 {
                state.problemBody.append(data.prefix(64 * 1024 - state.problemBody.count))
            }
            state.lock.unlock()
            return
        }
        if let end = state.responseEnd, Int64(data.count) > end - state.written {
            state.lock.unlock()
            dataTask.cancel()
            finish(error: DownloadFileTransferError.invalidRange)
            return
        }
        do {
            try state.handle?.write(contentsOf: data)
        } catch {
            state.lock.unlock()
            dataTask.cancel()
            finish(error: DownloadFileTransferError(writing: error))
            return
        }
        state.written += Int64(data.count)
        let written = state.written
        let total = state.total
        let now = Date()
        let report = now.timeIntervalSince(state.lastReport) >= 0.2
        if report { state.lastReport = now }
        state.lock.unlock()
        if report { state.onProgress(written, total) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        defer {
            state.lock.lock()
            state.task = nil
            state.delegate = nil
            state.lock.unlock()
        }
        state.lock.lock()
        let handle = state.handle
        state.handle = nil
        let status = state.status
        let written = state.written
        let total = state.total
        let contentType = state.contentType
        let extensionName = state.suggestedExtension
        let problemBody = state.problemBody
        state.lock.unlock()
        try? handle?.close()
        if let error {
            if (error as? URLError)?.code == .cancelled || Task.isCancelled {
                state.exchange.completeTransportFailure(URLError(.cancelled))
                finish(error: CancellationError())
            } else {
                state.exchange.completeTransportFailure(error)
                finish(error: siloAPIError(for: error))
            }
            return
        }
        if !Self.isMediaResponse(status) {
            let problem = try? JSONDecoder().decode(SiloProblem.self, from: problemBody)
            state.exchange.completeHTTPFailure(
                status: status, body: problemBody, problem: problem, contentType: contentType)
            if status == 416, state.existingBytes > 0 {
                finish(error: DownloadFileTransferError.invalidRange)
            } else if let problem, problem.status == status {
                finish(error: SiloAPIError.problem(problem))
            } else {
                finish(error: SiloAPIError.malformedProblem(statusCode: status))
            }
            return
        }
        if let total, written < total {
            state.exchange.completeTransportFailure(URLError(.networkConnectionLost))
            finish(error: DownloadFileTransferError.incomplete(expected: total, written: written))
            return
        }
        state.exchange.complete(status: status, body: Data(), contentType: contentType)
        state.onProgress(written, total ?? written)
        finish(DownloadFileResult(
            totalBytes: written, contentType: contentType, suggestedExtension: extensionName))
    }

    private func finish(error: Error) {
        state.lock.lock()
        guard !state.finished else {
            state.lock.unlock()
            return
        }
        state.finished = true
        let continuation = state.continuation
        state.continuation = nil
        state.lock.unlock()
        continuation?.resume(throwing: error)
    }

    private func finish(_ result: DownloadFileResult) {
        state.lock.lock()
        guard !state.finished else {
            state.lock.unlock()
            return
        }
        state.finished = true
        let continuation = state.continuation
        state.continuation = nil
        state.lock.unlock()
        continuation?.resume(returning: result)
    }

    private static func isMediaResponse(_ status: Int) -> Bool {
        status == 200 || status == 206
    }

    private static func range(from value: String?) -> DownloadContentRange? {
        guard let value, value.hasPrefix("bytes ") else { return nil }
        let spec = value.dropFirst("bytes ".count)
        let parts = spec.split(separator: "/", maxSplits: 1)
        let bounds = parts.first?.split(separator: "-", maxSplits: 1) ?? []
        guard parts.count == 2, bounds.count == 2,
              let start = Int64(bounds[0]), let end = Int64(bounds[1]), let total = Int64(parts[1]),
              start >= 0, end >= start, total > end
        else { return nil }
        return DownloadContentRange(start: start, end: end, total: total)
    }

    private static func fileExtension(from disposition: String?) -> String? {
        guard let disposition else { return nil }
        let value: String
        if let range = disposition.range(of: "filename*=UTF-8''") {
            let encoded = disposition[range.upperBound...].prefix { $0 != ";" }
            value = String(encoded).removingPercentEncoding ?? String(encoded)
        } else if let range = disposition.range(of: "filename=\"") {
            value = String(disposition[range.upperBound...].prefix { $0 != "\"" })
        } else if let range = disposition.range(of: "filename=") {
            value = String(disposition[range.upperBound...].prefix { $0 != ";" })
                .trimmingCharacters(in: .whitespaces)
        } else {
            return nil
        }
        let ext = (value as NSString).pathExtension.lowercased()
        guard !ext.isEmpty, ext.count <= 8, ext.allSatisfy({ $0.isLetter || $0.isNumber }) else {
            return nil
        }
        return ext
    }
}

/// The parsed `Content-Range` of a partial response; `end` is inclusive.
nonisolated private struct DownloadContentRange {
    let start: Int64
    let end: Int64
    let total: Int64
}

/// Stores the HTTP validator with its partial bytes so moving or deleting the
/// file also moves or deletes its validator. Some download volumes do not
/// support extended attributes, so the metadata is best effort.
nonisolated private struct DownloadPartialValidator {
    private static let attribute = "lewislarsen.Astrid.download-validator"
    private static let maximumLength = 1024

    let value: String

    private var header: String {
        value.hasPrefix("\"") ? "ETag" : "Last-Modified"
    }

    init?(_ response: HTTPURLResponse) {
        if let tag = response.value(forHTTPHeaderField: "ETag"),
           tag.hasPrefix("\""), tag.hasSuffix("\""), let validator = Self(value: tag) {
            self = validator
        } else if let modified = response.value(forHTTPHeaderField: "Last-Modified"),
                  let validator = Self(value: modified) {
            self = validator
        } else {
            return nil
        }
    }

    private init?(value: String) {
        guard !value.isEmpty, value.utf8.count <= Self.maximumLength,
              !value.utf8.contains(where: { $0 == 0 || $0 == 10 || $0 == 13 })
        else { return nil }
        self.value = value
    }

    func matches(_ response: HTTPURLResponse) -> Bool {
        response.value(forHTTPHeaderField: header).map { $0 == value } ?? true
    }

    static func read(from url: URL) -> Self? {
        var bytes = [UInt8](repeating: 0, count: maximumLength)
        let count = url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return -1 }
            return bytes.withUnsafeMutableBytes { buffer in
                getxattr(path, attribute, buffer.baseAddress, buffer.count, 0, 0)
            }
        }
        guard count > 0, let validator = String(bytes: bytes.prefix(count), encoding: .utf8) else { return nil }
        return Self(value: validator)
    }

    static func write(_ validator: Self?, to fileDescriptor: Int32) {
        if let validator {
            let result = Data(validator.value.utf8).withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
                fsetxattr(fileDescriptor, attribute, buffer.baseAddress, buffer.count, 0, 0)
            }
            if result == 0 { return }
        }
        _ = fremovexattr(fileDescriptor, attribute, 0)
    }
}
