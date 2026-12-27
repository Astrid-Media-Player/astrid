import Foundation
import Network
import Observation
import Security

/// One opt-in listener per title. The protocol's public TLS key is for
/// interoperability only. Consent belongs to a single live connection.
@MainActor
@Observable
final class PhoneRemote {
    typealias Wire = PhoneRemoteProtocol

    struct Request: Identifiable {
        let id = UUID()
        let address: String
    }

    var request: Request?
    var failed = false
    private(set) var enabled = false
    var preferenceFailed = false
    var connected: Bool { peer != nil }
    private var store: PhoneRemoteStore?
    private var listener: NWListener?
    private var peer: NWConnection?
    private var timer: Task<Void, Never>?
    private weak var model: PlayerModel?
    private var server = ""
    private var device = ""
    enum Access: Equatable {
        case waiting
        case pending(UUID)
        case approved

        mutating func approve(_ id: UUID) {
            if self == .pending(id) { self = .approved }
        }
    }

    /// Anyone on the network can ask to connect. After a request that was not
    /// approved, further ones wait, so repeated prompts cannot wear the viewer
    /// down into allowing one.
    struct ConsentPause: Equatable {
        static let length: TimeInterval = 30
        private var until = Date.distantPast

        mutating func begin(at now: Date = .now) { until = now.addingTimeInterval(Self.length) }

        func admits(at now: Date = .now) -> Bool { now >= until }
    }

    private var access = Access.waiting
    private var consentPause = ConsentPause()
    private var approved: Bool { access == .approved }
    private var outstanding = 0
    private var budget = 40
    private var missed = 0

    func restore(from store: PhoneRemoteStore) {
        self.store = store
        do {
            enabled = try store.load()
        } catch {
            enabled = false
            preferenceFailed = true
        }
    }

    func setEnabled(_ value: Bool) {
        guard let store else { return }
        if !value {
            enabled = false
            stop()
        }
        consentPause = ConsentPause()
        do {
            try store.save(value)
            enabled = value
        } catch {
            preferenceFailed = true
        }
    }

    /// Keep the same listener across pauses, seeks and replans for one title.
    func target(for model: PlayerModel?) -> ObjectIdentifier? {
        guard enabled, let model, model.plan != nil,
              model.stage.isActivePlayback || model.stage == .paused else { return nil }
        return ObjectIdentifier(model)
    }

    func start(model: PlayerModel, url: URL) {
        stop()
        guard enabled else { return }
        self.model = model
        server = Wire.serverID(url)
        device = UUID().uuidString
        do {
            guard server.utf8.count <= 248 else { throw URLError(.badURL) }
            let service = try NWListener(using: Self.parameters())
            listener = service
            let record = ["v": "2", "name": "Astrid", "id": device, "server": server,
                          "serverName": url.host ?? "Silo", "playing": "1"]
            service.service = NWListener.Service(name: "Astrid", type: "_silocast._tcp", txtRecord: NWTXTRecord(record))
            service.newConnectionHandler = { [weak self, weak service] connection in
                Task { @MainActor [weak self, service] in
                    guard let self, let service, listener === service, peer == nil, consentPause.admits() else {
                        connection.cancel()
                        return
                    }
                    accept(connection)
                }
            }
            service.stateUpdateHandler = { [weak self, weak service] state in
                if case .failed = state {
                    Task { @MainActor [weak self, service] in
                        guard let self, let service, listener === service else { return }
                        stop()
                        failed = true
                    }
                }
            }
            service.start(queue: .main)
        } catch {
            stop()
            failed = true
        }
    }

    private static func parameters() -> NWParameters {
        let options = NWProtocolTLS.Options()
        let key = Data("silo-cast-v1".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data("silo-cast".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(options.securityProtocolOptions, key as __DispatchData, identity as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(options.securityProtocolOptions, tls_ciphersuite_t.AES_128_GCM_SHA256)
        let parameters = NWParameters(tls: options, tcp: NWProtocolTCP.Options())
        parameters.acceptLocalOnly = true
        return parameters
    }

    func stop() {
        disconnect()
        listener?.cancel()
        listener = nil
        model = nil
    }

    func disconnect() {
        if case .pending = access { consentPause.begin() }
        timer?.cancel()
        timer = nil
        peer?.cancel()
        peer = nil
        access = .waiting
        request = nil
        outstanding = 0
        missed = 0
        budget = 40
    }

    func respond(to id: UUID, allow: Bool) {
        guard access == .pending(id) else { return }
        request = nil
        guard allow else { return disconnect() }
        access.approve(id)
        publish()
    }

    private func accept(_ connection: NWConnection) {
        peer = connection
        connection.start(queue: .main)
        receive(connection)
        timer = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self else { return }
                tick += 1
                budget = min(40, budget + 10)
                if !approved, tick >= (access == .waiting ? 10 : 60) { return disconnect() }
                if tick.isMultiple(of: 6) {
                    guard missed < 4 else { return disconnect() }
                    missed += 1
                    send(Wire.Reply(type: "ping"))
                }
                if approved, outstanding == 0 { publish() }
            }
        }
    }

    private func receive(_ connection: NWConnection, bodySize: Int? = nil) {
        let count = bodySize ?? 4
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self, weak connection] data, _, _, error in
            Task { @MainActor [weak self, connection] in
                guard let self, let connection, peer === connection else { return }
                guard error == nil, let data, data.count == count else { return disconnect() }
                if bodySize == nil {
                    guard let length = Wire.length(data) else { return disconnect() }
                    return receive(connection, bodySize: length)
                }
                guard budget > 0, let message = try? JSONDecoder().decode(Wire.Message.self, from: data),
                      message.version == 2 else { return disconnect() }
                budget -= 1
                handle(message, connection)
                if peer === connection { receive(connection) }
            }
        }
    }

    private func handle(_ message: Wire.Message, _ connection: NWConnection) {
        switch message.type {
        case "hello":
            guard access == .waiting, message.hello?.accepts(server: server) == true,
                  case let .hostPort(host, _) = connection.endpoint else { return disconnect() }
            let prompt = Request(address: String(describing: host))
            access = .pending(prompt.id)
            request = prompt
            send(Wire.Reply(type: "hello", hello: Wire.Greeting(role: "tv", deviceName: "Astrid",
                deviceId: device, serverId: server, supportedVersions: [2])))
        case "ping": send(Wire.Reply(type: "pong"))
        case "pong": missed = 0
        case "close": disconnect()
        case "control":
            guard approved, let model else { return }
            message.control?.apply(to: model)
        case "handoff_offer":
            guard let offer = message.handoffOffer else { return }
            send(Wire.Reply(type: "handoff_cancel", handoffCancel: [
                "requestId": offer.requestId, "reason": "unsupported",
                "message": L10n.string("Start the title in Astrid, then connect the remote.")
            ]))
        default: break
        }
    }

    private func publish() {
        guard let model else { return stop() }
        send(Wire.Reply(type: "state", state: Wire.State(model: model, item: model.itemID)))
    }

    private func send(_ reply: Wire.Reply) {
        guard let peer, outstanding < 8, let data = try? reply.frame() else { return disconnect() }
        outstanding += 1
        peer.send(content: data, completion: .contentProcessed { [weak self, weak peer] error in
            Task { @MainActor [weak self, peer] in
                guard let self, let peer, self.peer === peer else { return }
                outstanding -= 1
                if error != nil { disconnect() }
            }
        })
    }
}
