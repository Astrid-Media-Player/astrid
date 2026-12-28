import Foundation

nonisolated protocol InteractiveLogin: Sendable {
    func deviceCapability(baseURL: URL) async throws -> DeviceCapability
    /// - Parameter provider: the credential provider to ask, or nil to let
    ///   Silo find the account's own.
    func passwordLogin(_ username: String, password: String, provider: String?, baseURL: URL) async throws -> AuthSession
    func offersPasswordReset(baseURL: URL) async -> Bool
    func requestPasswordReset(login: String, baseURL: URL) async throws
    func startDevice(baseURL: URL) async throws -> DeviceStart
    func pollDevice(_ code: String, baseURL: URL) async throws -> DevicePoll
    func cancelDevice(_ code: String, baseURL: URL) async throws
}

extension InteractiveLogin {
    func deviceCapability(baseURL: URL) async throws -> DeviceCapability { throw SignInError.nothingToOffer }
    func passwordLogin(_ username: String, password: String, provider: String?, baseURL: URL) async throws -> AuthSession {
        throw SignInError.nothingToOffer
    }

    func offersPasswordReset(baseURL: URL) async -> Bool { false }
    func requestPasswordReset(login: String, baseURL: URL) async throws { throw SignInError.nothingToOffer }
    func startDevice(baseURL: URL) async throws -> DeviceStart { throw SignInError.nothingToOffer }
    func pollDevice(_ code: String, baseURL: URL) async throws -> DevicePoll { throw SignInError.nothingToOffer }
    func cancelDevice(_ code: String, baseURL: URL) async throws {}
}

nonisolated struct DeviceCapability: Decodable, Equatable, Sendable {
    let state: String
    let allowed: Bool?
    let cancel: Bool
    let versions: [Int]
    var available: Bool { state == "available" && allowed != false && versions.contains(2) }
    enum CodingKeys: String, CodingKey {
        case state, allowed, cancel
        case versions = "protocol_versions"
    }
}

nonisolated struct DeviceStart: Decodable, Sendable {
    let secret: String
    let code: String
    let address: URL
    let completeAddress: URL
    let lifetime: Int
    let interval: Int
    enum CodingKeys: String, CodingKey {
        case interval
        case secret = "device_code"
        case code = "user_code"
        case completeAddress = "verification_uri_complete"
        case address = "verification_uri"
        case lifetime = "expires_in"
    }
}

nonisolated struct DevicePoll: Decodable, Sendable {
    let status: String
    let tokens: AuthSession?
    let delay: Int
    let expiry: String?
    let opened: Bool

    func session() throws -> AuthSession? {
        switch status {
        case "approved":
            guard let tokens else { throw DeviceFailure.invalid }
            return tokens
        case "pending": return nil
        case "denied": throw DeviceFailure.denied
        case "expired": throw DeviceFailure.expired
        default: throw DeviceFailure.invalid
        }
    }

    enum CodingKeys: String, CodingKey {
        case status, tokens, opened
        case delay = "poll_after"
        case expiry = "expires_at"
    }
}

nonisolated struct DevicePrompt: Codable, Equatable, Sendable {
    let address: String
    let code: String
    let activationURL: String
    var opened = false

    init(start: DeviceStart) throws {
        // Silo may use a public origin other than the address we poll.
        // The two verification links must agree except for the public user code.
        let digits = start.code.replacingOccurrences(of: "-", with: "")
        guard digits.utf8.count == 8, digits.utf8.allSatisfy({ (48...57).contains($0) }),
              ["http", "https"].contains(start.address.scheme?.lowercased()),
              start.address.host?.isEmpty == false, start.address.user == nil, start.address.password == nil,
              start.address.fragment == nil, start.address.query == nil,
              var link = URLComponents(url: start.completeAddress, resolvingAgainstBaseURL: false),
              link.queryItems == [URLQueryItem(name: "code", value: digits)] else { throw DeviceFailure.invalid }
        link.query = nil
        guard link.url == start.address else { throw DeviceFailure.invalid }
        address = start.address.absoluteString
        activationURL = start.completeAddress.absoluteString
        code = "\(digits.prefix(4)) \(digits.dropFirst(4))"
    }
}

nonisolated enum DeviceFailure: Error {
    case expired, denied, invalid

    var message: String {
        switch self {
        case .expired: L10n.string("This code has expired. Request a new code.")
        case .denied: L10n.string("Sign-in was denied on the other device.")
        case .invalid: L10n.string("This code can’t be used. Request a new code.")
        }
    }
}

nonisolated struct DevicePollLimit: Error {
    let seconds: Int
}

@MainActor
struct DeviceLogin {
    let client: any InteractiveLogin
    let baseURL: URL
    let canCancel: Bool
    var wait: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    func run(show: (DevicePrompt) -> Void) async throws -> AuthSession {
        let maximumDeadline = Date.now.addingTimeInterval(1800)
        let start = try await client.startDevice(baseURL: baseURL)
        do {
            try Task.checkCancellation()
            guard !start.secret.isEmpty, start.interval > 0, (1...1800).contains(start.lifetime) else { throw DeviceFailure.invalid }
            var prompt = try DevicePrompt(start: start)
            show(prompt)
            var deadline = Date.now.addingTimeInterval(Double(start.lifetime))
            var delay = start.interval
            while deadline > .now {
                try await wait(.seconds(min(Double(max(delay, 1)), max(0, deadline.timeIntervalSinceNow))))
                try Task.checkCancellation()
                guard deadline > .now else { break }
                let result: DevicePoll
                do {
                    guard let response = try await poll(start.secret) else { continue }
                    result = response
                } catch let limit as DevicePollLimit {
                    delay = max(delay, limit.seconds)
                    continue
                }
                try Task.checkCancellation()
                if let session = try result.session() { return session }
                if result.opened, !prompt.opened {
                    prompt.opened = true
                    show(prompt)
                }
                delay = result.delay
                if let expiry = result.expiry {
                    deadline = min(try Self.expiration(expiry), maximumDeadline)
                }
            }
            throw DeviceFailure.expired
        } catch {
            if canCancel { Task { try? await client.cancelDevice(start.secret, baseURL: baseURL) } }
            throw error
        }
    }

    private static func expiration(_ value: String) throws -> Date {
        if let date = try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
            return date
        }
        guard let date = try? Date(value, strategy: .iso8601) else { throw DeviceFailure.invalid }
        return date
    }

    private func poll(_ secret: String) async throws -> DevicePoll? {
        do {
            return try await client.pollDevice(secret, baseURL: baseURL)
        } catch SiloAPIError.network(let error) where [
            .timedOut, .cannotFindHost, .cannotConnectToHost, .notConnectedToInternet, .networkConnectionLost, .dnsLookupFailed
        ].contains(error.code) {
            return nil
        } catch SiloAPIError.problem(let problem) where problem.status == 429 || problem.status >= 500 {
            return nil
        } catch SiloAPIError.problem(let problem) where problem.status == 404 {
            throw DeviceFailure.expired
        }
    }
}
