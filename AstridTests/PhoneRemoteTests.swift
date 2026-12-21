import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct PhoneRemoteTests {
    typealias Wire = PhoneRemoteProtocol

    @Test func settingsBridgeControlsDiscoveryWithoutPlayback() async throws {
        let container = try ModelContainer(
            for: SavedServer.self, PhoneRemotePreference.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        let store = PhoneRemoteStore(container: container)
        controller.playback.phoneRemote.restore(from: store)
        let read = WebBridgeCommands.playbackGetPhoneRemote
        let write = WebBridgeCommands.playbackSetPhoneRemote
        let disconnect = WebBridgeCommands.playbackDisconnectPhoneRemote
        let initial = try await controller.handlePlaybackCommand(read, [:])
        #expect(initial == .object(["enabled": .bool(false), "connected": .bool(false)]))
        let enabled = try await controller.handlePlaybackCommand(write, ["enabled": .bool(true)])
        #expect(enabled == .object(["enabled": .bool(true), "connected": .bool(false)]))
        #expect(try store.load())
        #expect(throws: WebBridgeError.self) {
            try controller.handlePhoneRemote(write, ["enabled": .string("true")])
        }
        #expect(throws: WebBridgeError.self) {
            try controller.handlePhoneRemote(disconnect, ["enabled": .bool(false)])
        }
        let afterDisconnect = try await controller.handlePlaybackCommand(disconnect, [:])
        #expect(afterDisconnect == enabled)
        _ = try await controller.handlePlaybackCommand(write, ["enabled": .bool(false)])
        #expect(try !store.load())
    }

    @Test func discoveryPersistsAcrossMigrationAndReopening() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = ModelConfiguration(url: directory.appending(path: "remote.store"))
        do {
            let old = try ModelContainer(for: Schema(versionedSchema: AstridSchemaV2.self), configurations: [config])
            SubtitleDelayStore(container: old, server: "s", profile: "p", item: "i").save(2)
        }
        func open() throws -> PhoneRemoteStore {
            let container = try ModelContainer(for: Schema(versionedSchema: AstridSchemaV4.self),
                                               migrationPlan: AstridMigration.self, configurations: [config])
            return PhoneRemoteStore(container: container)
        }
        do {
            let store = try open()
            #expect(try !store.load())
            #expect(SubtitleDelayStore(container: store.container, server: "s", profile: "p", item: "i").load() == 2)
            try store.save(true)
        }
        do {
            let remote = PhoneRemote()
            remote.restore(from: try open())
            #expect(remote.enabled)
            #expect(!remote.connected)
            remote.setEnabled(false)
        }
        #expect(try !open().load())
    }

    @Test func automaticDiscoveryFollowsTheTitle() throws {
        let container = try ModelContainer(for: PhoneRemotePreference.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let remote = PhoneRemote()
        remote.restore(from: PhoneRemoteStore(container: container))
        let model = PlayerModel(title: "Film", subtitle: nil)
        model.update(plan: PlaybackCoordinatorTests.plan(position: 0))
        model.stage = .playing
        #expect(remote.target(for: model) == nil)
        remote.setEnabled(true)
        #expect(remote.target(for: nil) == nil)
        #expect(remote.target(for: model) == ObjectIdentifier(model))
        model.stage = .paused
        #expect(remote.target(for: model) == ObjectIdentifier(model))
        remote.disconnect()
        #expect(remote.enabled)
        model.stage = .ended
        #expect(remote.target(for: model) == nil)
        remote.stop()
        let next = PlayerModel(title: "Next", subtitle: nil)
        next.stage = .playing
        #expect(remote.target(for: next) == nil)
        next.update(plan: PlaybackCoordinatorTests.plan(position: 0))
        #expect(remote.target(for: next) == ObjectIdentifier(next))
        remote.setEnabled(false)
        #expect(remote.target(for: next) == nil)
    }

    @Test func serverAndVersionMustMatch() throws {
        let url = try #require(URL(string: "https://example.org/"))
        let server = Wire.serverID(url)
        #expect(server == "aHR0cHM6Ly9leGFtcGxlLm9yZw")
        let json = """
        {"type":"hello","v":2,"hello":{"role":"phone","deviceName":"Phone","deviceId":"abc",
        "serverId":"aHR0cHM6Ly9leGFtcGxlLm9yZw","supportedVersions":[2],"features":["future"]}}
        """
        let message = try JSONDecoder().decode(Wire.Message.self, from: Data(json.utf8))
        let hello = try #require(message.hello)
        #expect(hello.accepts(server: server))
        #expect(!hello.accepts(server: "other"))
        let legacy = Wire.Greeting(role: "phone", deviceName: "Phone", deviceId: "abc", serverId: server, supportedVersions: [1])
        #expect(!legacy.accepts(server: server))
    }

    @Test func staleApprovalCannotGrantAccess() {
        let token = UUID()
        var access = PhoneRemote.Access.waiting
        access.approve(token)
        #expect(access == .waiting)
        access = .pending(token)
        access.approve(UUID())
        #expect(access == .pending(token))
        access.approve(token)
        #expect(access == .approved)
    }

    @Test func boundedFramesAndState() throws {
        #expect(Wire.length(Data([0, 0, 0])) == nil)
        #expect(Wire.length(Data([0, 0, 0, 0])) == nil)
        #expect(Wire.length(Data([0, 1, 0, 1])) == nil)
        let model = PlayerModel(title: "Film", subtitle: nil)
        model.positionSeconds = 42
        let frame = try Wire.Reply(type: "state", state: Wire.State(model: model, item: "film")).frame()
        #expect(Wire.length(frame.prefix(4)) == frame.count - 4)
        let object = try JSONSerialization.jsonObject(with: frame.dropFirst(4))
        let envelope = try #require(object as? [String: Any])
        #expect(envelope["v"] as? Int == 2)
        let state = try #require(envelope["state"] as? [String: Any])
        #expect(state["currentTime"] as? Double == 42)
        #expect(state["supportsHDRToggle"] as? Bool == false)
        #expect(state["sessionId"] == nil)
    }

    @Test func commandsUsePlayerIntents() throws {
        let model = PlayerModel(title: "Film", subtitle: nil)
        model.durationSeconds = 90
        var seeks: [Double] = []
        var pauses = 0
        model.onSeek = { seeks.append($0) }
        model.onPause = { pauses += 1 }
        func control(_ fields: String) throws {
            let json = "{\"v\":2,\"type\":\"control\",\"control\":{\(fields)}}"
            let message = try JSONDecoder().decode(Wire.Message.self, from: Data(json.utf8))
            message.control?.apply(to: model)
        }
        try control(#""name":"pause""#)
        try control(#""name":"seek","seconds":35"#)
        try control(#""name":"seek","seconds":100"#)
        try control(#""name":"seek""#)
        try control(#""name":"set_volume","volume":0.5"#)
        try control(#""name":"set_volume","volume":2"#)
        try control(#""name":"future""#)
        #expect(pauses == 1)
        #expect(seeks == [35, 90])
        #expect(model.volume == 0.5)
    }
}
