//
//  ServerDiscovery.swift
//  Astrid
//
//  Lists the Silo servers advertised on the local network, following Silo's
//  `docs/architecture/server-discovery.md`.
//
//  Anyone on the network can advertise any identity, so a found server is only
//  a suggestion: picking one is the same as typing its address.
//

import Foundation
import Network
import Observation

/// A server on the local network that answered with the identity it advertised.
nonisolated struct DiscoveredServer: Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let address: URL
}

/// One `_silo._tcp` advertisement. A deployment can have several.
nonisolated struct ServerAdvertisement: Hashable, Sendable {
    let serverID: String
    let instanceName: String
    let endpoint: NWEndpoint

    init(serverID: String, instanceName: String, endpoint: NWEndpoint) {
        self.serverID = serverID
        self.instanceName = instanceName
        self.endpoint = endpoint
    }

    init?(_ result: NWBrowser.Result) {
        guard case .service(let name, _, _, _) = result.endpoint,
              case .bonjour(let record) = result.metadata else { return nil }
        self.init(name: name, record: record.dictionary, endpoint: result.endpoint)
    }

    /// `v` changes only when an existing key changes meaning. Unknown keys are ignored.
    init?(name: String, record: [String: String], endpoint: NWEndpoint) {
        guard record["v"] == "1", let id = record["id"], !id.isEmpty, id.count <= 128 else { return nil }
        self.init(serverID: id, instanceName: name, endpoint: endpoint)
    }
}

/// Turns an advertisement into a server Astrid could connect to.
nonisolated protocol ServerAdvertisementChecking: Sendable {
    func check(_ advertisement: ServerAdvertisement) async -> DiscoveredServer?
}

@MainActor
final class ServerDiscovery {
    /// More than a home network has, and few enough to probe.
    static let limit = 16

    private(set) var servers: [DiscoveredServer] = []
    /// The person refused Astrid access to the local network.
    private(set) var isDenied = false
    var onChange: (() -> Void)?

    private let checker: any ServerAdvertisementChecking
    private var browser: NWBrowser?
    private var restartTask: Task<Void, Never>?
    private var checks: [ServerAdvertisement: Task<Void, Never>] = [:]
    private var confirmed: [ServerAdvertisement: DiscoveredServer] = [:]

    init(checker: any ServerAdvertisementChecking = LiveServerAdvertisementChecker()) {
        self.checker = checker
    }

    func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_silo._tcp", domain: nil), using: NWParameters())
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let found = Set(results.compactMap(ServerAdvertisement.init))
            MainActor.assumeIsolated { self?.update(found) }
        }
        browser.stateUpdateHandler = { [weak self, weak browser] state in
            MainActor.assumeIsolated {
                guard let self, let browser, self.browser === browser else { return }
                self.noteState(state)
            }
        }
        self.browser = browser
        browser.start(queue: .main)
    }

    func stop() {
        restartTask?.cancel()
        restartTask = nil
        browser?.cancel()
        browser = nil
        checks.values.forEach { $0.cancel() }
        checks = [:]
        confirmed = [:]
        servers = []
        isDenied = false
    }

    /// Checks new advertisements and drops the ones that went away.
    func update(_ found: Set<ServerAdvertisement>) {
        for gone in checks.keys where !found.contains(gone) { checks.removeValue(forKey: gone)?.cancel() }
        for gone in confirmed.keys where !found.contains(gone) { confirmed.removeValue(forKey: gone) }
        for new in found where checks[new] == nil && checks.count < Self.limit {
            checks[new] = Task { [weak self, checker] in
                let server = await checker.check(new)
                guard let self, !Task.isCancelled, let server else { return }
                self.confirmed[new] = server
                self.publish()
            }
        }
        publish()
    }

    /// A failed browser never recovers, for example after macOS restarts its
    /// Bonjour service, so a new one takes over.
    private func restart() {
        browser?.cancel()
        browser = nil
        restartTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            self?.start()
        }
    }

    private func noteState(_ state: NWBrowser.State) {
        if case .failed = state { return restart() }
        let denied = if case .waiting(.dns(let code)) = state { code == kDNSServiceErr_PolicyDenied } else { false }
        guard denied != isDenied else { return }
        isDenied = denied
        onChange?()
    }

    private func publish() {
        // Each process and network interface of one deployment advertises itself.
        let next = Dictionary(grouping: confirmed.values, by: \.id)
            .compactMap { _, copies in copies.min { $0.address.absoluteString < $1.address.absoluteString } }
            .sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        guard next != servers else { return }
        servers = next
        onChange?()
    }
}

/// Resolves the advertised service and keeps it only if the server there
/// reports the same identity.
nonisolated struct LiveServerAdvertisementChecker: ServerAdvertisementChecking {
    func check(_ advertisement: ServerAdvertisement) async -> DiscoveredServer? {
        let client = SiloAPIClient(timeoutSeconds: 4)
        defer { client.invalidate() }
        for version in [NWProtocolIP.Options.Version.v4, .v6] {
            guard let address = await ServiceAddress.resolve(advertisement.endpoint, version: version),
                  let identity = try? await client.fetchServerIdentity(baseURL: address) else { continue }
            guard identity == advertisement.serverID else { return nil }
            let name = try? await client.fetchServerName(baseURL: address)
            return DiscoveredServer(
                id: identity, name: Self.displayName(name ?? advertisement.instanceName) ?? "Silo", address: address)
        }
        return nil
    }

    static func displayName(_ raw: String) -> String? {
        let visible = raw.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let name = String(String.UnicodeScalarView(visible)).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : String(name.prefix(80))
    }
}

/// The address behind a Bonjour service. `.local` names are avoided, as Silo asks.
nonisolated enum ServiceAddress {
    static func resolve(_ endpoint: NWEndpoint, version: NWProtocolIP.Options.Version) async -> URL? {
        let parameters = NWParameters.tcp
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = version
        let connection = NWConnection(to: endpoint, using: parameters)
        defer { connection.cancel() }
        let states = AsyncStream<NWConnection.State> { continuation in
            connection.stateUpdateHandler = { continuation.yield($0) }
        }
        connection.start(queue: .global(qos: .userInitiated))
        return await withTaskGroup(of: URL?.self) { group in
            group.addTask {
                for await state in states {
                    switch state {
                    case .ready: return connection.currentPath?.remoteEndpoint.flatMap(url)
                    case .failed, .cancelled: return nil
                    default: continue
                    }
                }
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(3))
                return nil
            }
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
    }

    static func url(_ endpoint: NWEndpoint) -> URL? {
        guard case .hostPort(let host, let port) = endpoint else { return nil }
        let text: String
        switch host {
        // The description can name the interface after a percent sign.
        case .ipv4(let address): text = "\(address)".prefix { $0 != "%" }.description
        // A link-local address means nothing without its interface.
        case .ipv6(let address) where !address.isLinkLocal: text = "[" + "\(address)".prefix { $0 != "%" } + "]"
        default: return nil
        }
        return URL(string: "http://\(text):\(port.rawValue)")
    }
}
