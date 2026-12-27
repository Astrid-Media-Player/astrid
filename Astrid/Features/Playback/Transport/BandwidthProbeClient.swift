//
//  BandwidthProbeClient.swift
//  Astrid
//

import Foundation
import Network

/// Runs Silo's connection speed test on the media path (`connection_speed_v1`,
/// design doc "Connection speed test › Measuring").
///
/// One HTTP request to the advertised `bandwidth_probe_url` with `size=`
/// (quick: 100 MB, accurate: 1 GB). The clock starts at the first byte; bytes
/// are counted in 500 ms windows from that moment, window 0 is TCP ramp-up and
/// never counts, and a window cut short by the end of the transfer does not
/// count either. A quick test stops at the end of the first window after
/// window 0 whose rate reaches `bandwidth_probe_target_kbps` (reporting the
/// target as a lower bound) or 3 s after the first byte; an accurate test runs
/// 10 s and settles over the final 3 s. The result is reported to
/// `POST /playback/bandwidth-probe/results` so the server keeps it as this
/// device's reading on the connection.
///
/// **Timing happens where the bytes arrive.** The delegate lives on a private
/// serial queue and times every chunk with a monotonic clock inside the
/// callback, exactly like the official Apple client's probe: a hop to the main
/// actor before reading the clock would charge the app's UI work to the
/// transfer and make a fast local link look slow. The arithmetic is the pure
/// `BandwidthProbeMeter`; this type only does I/O.
///
/// Automatic quick tests run only when the server holds no current reading for
/// this device and connection (or when a first-strike learned limit's
/// `retest_after` has passed), never continuously.
nonisolated enum BandwidthProbeError: Error, Equatable {
    /// The server (or proxy) answered `429`; automatic tests wait `retryAfter`.
    case rateLimited(retryAfterSeconds: Int?)
    /// No complete window after window 0, or a rate under 100 kbps.
    case noMeasurement
    /// The server answered something other than `200`/`204`.
    case failed(status: Int)
}

/// One probe run's outcome: the result to keep and report.
nonisolated struct BandwidthProbeOutcome: Sendable {
    let result: BandwidthProbeResult
    /// Whether the test proved the target (a lower bound at the target).
    let reachedTarget: Bool
}

/// The transport the test runs over, as the report names it: `wifi`,
/// `ethernet`, `cellular` or `other`. Read from the system's current network
/// path (a monitor kept alive for the app's lifetime).
nonisolated enum BandwidthProbeTransport {
    static func current() -> String {
        TransportMonitor.shared.current
    }
}

/// Runs one test on its own ephemeral session, reading bytes as they arrive
/// and timing them with `BandwidthProbeMeter`. Every piece of state below is
/// confined to `queue`.
nonisolated final class BandwidthProbeClient: NSObject, @unchecked Sendable {
    /// The first byte must arrive within 10 s of sending.
    static let firstByteTimeoutMilliseconds = 10_000

    private let queue = DispatchQueue(label: "astrid.bandwidth-probe")
    private let clock: @Sendable () -> Int
    private let diagnostics: SiloDiagnostics
    private var exchange: SiloDiagnosticExchange?
    private var meter: BandwidthProbeMeter = BandwidthProbeMeter(mode: .quick(targetKbps: nil))
    private var targetKbps: Int?
    private var manual = false
    private var transport = "other"
    private var firstByteAt: Int?
    private var tick: DispatchSourceTimer?
    private var session: URLSession?
    private var continuation: CheckedContinuation<BandwidthProbeOutcome, Error>?
    private var isFinished = false

    /// What one `run` was asked for, handed to the queue-confined `begin`.
    private struct Run {
        let request: URLRequest
        let configuration: URLSessionConfiguration
        let targetKbps: Int?
        let manual: Bool
        let transport: String
    }

    init(
        clock: @escaping @Sendable () -> Int = {
            Int(DispatchTime.now().uptimeNanoseconds / 1_000_000)
        },
        diagnostics: SiloDiagnostics = .shared
    ) {
        self.clock = clock
        self.diagnostics = diagnostics
    }

    /// Runs a quick test (automatic) or, with `manual: true`, the accurate
    /// "Test speed" test. Throws `CancellationError` when the caller's task is
    /// cancelled.
    func run(
        probeURL: URL,
        targetKbps: Int?,
        manual: Bool,
        authorization: [String: String],
        deviceID: String?,
        transport: String = "other"
    ) async throws -> BandwidthProbeOutcome {
        var components = URLComponents(url: probeURL, resolvingAgainstBaseURL: false)
        let size = manual ? BandwidthProbeMeter.accurateBytes : BandwidthProbeMeter.quickBytes
        var items = components?.queryItems ?? []
        items.removeAll { $0.name == "size" }
        items.append(URLQueryItem(name: "size", value: String(size)))
        components?.queryItems = items
        guard let url = components?.url else { throw BandwidthProbeError.failed(status: 0) }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        for (name, value) in authorization { request.setValue(value, forHTTPHeaderField: name) }
        if let deviceID { request.setValue(deviceID, forHTTPHeaderField: "X-Silo-Device-Id") }
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")

        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.urlCache = nil
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = TimeInterval(Self.firstByteTimeoutMilliseconds) / 1000
        configuration.timeoutIntervalForResource = 60

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<BandwidthProbeOutcome, Error>) in
                let run = Run(request: request, configuration: configuration,
                              targetKbps: targetKbps, manual: manual, transport: transport)
                queue.async { [self] in
                    begin(run, continuation: continuation)
                }
            }
        } onCancel: {
            queue.async { [self] in finish(.failure(CancellationError())) }
        }
    }

    /// Stops a probe in progress. It measured nothing.
    func cancel() {
        queue.async { [self] in finish(.failure(CancellationError())) }
    }

    // MARK: - Queue-confined run

    private func begin(
        _ run: Run,
        continuation: CheckedContinuation<BandwidthProbeOutcome, Error>
    ) {
        guard !isFinished else {
            continuation.resume(throwing: CancellationError())
            return
        }
        self.continuation = continuation
        self.manual = run.manual
        self.targetKbps = run.manual ? nil : run.targetKbps
        self.transport = run.transport
        lastStatus = nil
        firstByteAt = nil
        self.meter = BandwidthProbeMeter(mode: run.manual ? .accurate : .quick(targetKbps: run.targetKbps))
        firstByteAt = nil
        let delegateQueue = OperationQueue()
        delegateQueue.underlyingQueue = queue
        delegateQueue.maxConcurrentOperationCount = 1
        let requestContext = SiloDiagnosticContext(
            server: SiloDiagnosticContext.describe(baseURL: run.request.url ?? URL(fileURLWithPath: "/")),
            profileID: run.request.value(forHTTPHeaderField: "X-Profile-Id"),
            hasAccessToken: run.request.value(forHTTPHeaderField: "Authorization") != nil,
            hasProfileToken: run.request.value(forHTTPHeaderField: "X-Profile-Token") != nil,
            client: "bandwidth-probe"
        )
        exchange = diagnostics.begin(
            request: run.request, operation: nil, context: requestContext, operationName: "bandwidthProbe"
        )
        let session = URLSession(configuration: run.configuration, delegate: self, delegateQueue: delegateQueue)
        self.session = session
        session.dataTask(with: run.request).resume()
        queue.asyncAfter(deadline: .now() + .milliseconds(Self.firstByteTimeoutMilliseconds)) { [weak self] in
            guard let self, !self.isFinished, self.firstByteAt == nil else { return }
            self.finish(.failure(BandwidthProbeError.noMeasurement))
        }
    }

    /// Milliseconds since the first byte, by the monotonic clock.
    private var elapsedMilliseconds: Int {
        clock() - (firstByteAt ?? clock())
    }

    private func startTick() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let window = DispatchTimeInterval.milliseconds(BandwidthProbeMeter.windowMilliseconds)
        timer.schedule(deadline: .now() + window, repeating: window, leeway: .milliseconds(10))
        timer.setEventHandler { [weak self] in
            guard let self, !self.isFinished else { return }
            if self.meter.advance(to: self.elapsedMilliseconds) {
                self.finishMeasured()
            }
        }
        tick = timer
        timer.resume()
    }

    private func finishMeasured() {
        guard let measurement = meter.result else {
            finish(.failure(BandwidthProbeError.noMeasurement))
            return
        }
        let result = BandwidthProbeResult(
            kbps: measurement.kbps,
            bytes: Int64(measurement.bytes),
            durationMilliseconds: measurement.durationMilliseconds,
            transport: transport,
            lowerBound: measurement.lowerBound,
            manual: manual,
            connectionReceipt: connectionReceipt)
        let reachedTarget: Bool
        if case .quick = meter.mode {
            reachedTarget = measurement.lowerBound && measurement.kbps == targetKbps
        } else {
            reachedTarget = false
        }
        finish(.success(BandwidthProbeOutcome(result: result, reachedTarget: reachedTarget)))
    }

    private func finish(_ outcome: Result<BandwidthProbeOutcome, Error>) {
        guard !isFinished else { return }
        isFinished = true
        tick?.cancel()
        tick = nil
        switch outcome {
        case .success:
            if let status = lastStatus {
                exchange?.complete(status: status, body: Data(), contentType: "application/octet-stream")
            }
        case .failure(let error):
            if let urlError = error as? URLError {
                exchange?.completeTransportFailure(urlError)
            } else if let probeError = error as? BandwidthProbeError,
                      case .failed(let status) = probeError {
                exchange?.completeHTTPFailure(status: status, body: Data(), problem: nil)
            } else if error is CancellationError {
                exchange?.completeTransportFailure(URLError(.cancelled))
            } else if let status = lastStatus {
                exchange?.complete(status: status, body: Data(), contentType: "application/octet-stream")
            }
        }
        session?.invalidateAndCancel()
        session = nil
        if let continuation {
            self.continuation = nil
            continuation.resume(with: outcome)
        }
    }

    private var lastStatus: Int?

    private var connectionReceipt: String?
    private var expectedBytes: Int64?

    /// The error's domain and code, safe to log: a description can name the
    /// host, as a certificate error's does.
    static func describe(_ error: Error) -> String {
        let error = error as NSError
        return "\(error.domain) \(error.code)"
    }
}

extension BandwidthProbeClient: URLSessionDataDelegate {
    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(task.originalRequest.flatMap {
            PlaybackAPIClient.redirectedProbe(request, from: $0)
        })
    }

    nonisolated func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        // Called on `queue` (the delegate queue's underlying queue).
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let retryAfter = (response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Retry-After")
            .flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        let receipt = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Silo-Connection-Receipt")
        queue.async { [self] in
            guard !isFinished else { completionHandler(.cancel); return }
            lastStatus = status
            switch status {
            case 200..<300:
                expectedBytes = response.expectedContentLength > 0 ? response.expectedContentLength : nil
                connectionReceipt = receipt
                completionHandler(.allow)
            case 429:
                completionHandler(.cancel)
                finish(.failure(BandwidthProbeError.rateLimited(
                    retryAfterSeconds: max(retryAfter ?? 30, 1))))
            default:
                completionHandler(.cancel)
                finish(.failure(BandwidthProbeError.failed(status: status)))
            }
        }
    }

    nonisolated func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        // Timing happens here, on the delegate queue, at the moment the bytes
        // arrive — never after a hop to the main actor.
        queue.async { [self] in
            guard !isFinished else { return }
            if firstByteAt == nil {
                firstByteAt = clock()
                startTick()
            }
            meter.receive(data.count, at: elapsedMilliseconds)
            if meter.stoppedAtMilliseconds != nil {
                finishMeasured()
            }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        queue.async { [self] in
            guard !isFinished else { return }
            if let error {
                if (error as? URLError)?.code == .cancelled {
                    finish(.failure(CancellationError()))
                    return
                }
                exchange?.completeTransportFailure(error)
                finish(.failure(BandwidthProbeError.noMeasurement))
                return
            }
            guard firstByteAt != nil else {
                finish(.failure(BandwidthProbeError.noMeasurement))
                return
            }
            meter.transferEnded(at: elapsedMilliseconds)
            finishMeasured()
        }
    }
}

/// Tracks the active interface type for probe reports.
final class TransportMonitor: @unchecked Sendable {
    static let shared = TransportMonitor()
    private let lock = NSLock()
    private var value = "other"
    private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let name: String
            if path.usesInterfaceType(.wifi) {
                name = "wifi"
            } else if path.usesInterfaceType(.wiredEthernet) {
                name = "ethernet"
            } else if path.usesInterfaceType(.cellular) {
                name = "cellular"
            } else {
                name = "other"
            }
            self?.lock.lock()
            self?.value = name
            self?.lock.unlock()
        }
        monitor.start(queue: DispatchQueue(label: "astrid.transport-monitor"))
    }

    var current: String {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
