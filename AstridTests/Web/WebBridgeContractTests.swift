//
//  WebBridgeContractTests.swift
//  AstridTests
//
//  Serialization round-trips and wire-shape locks for the bridge contract,
//  mirroring Frontend/tests/bridge.types.test.ts. Wire keys are camelCase.
//

import Foundation
import Testing

@testable import Astrid

struct WebBridgeContractTests {
    // MARK: - Envelope

    @Test
    func successResponseSerializesToIDOKResult() throws {
        let response = WebBridgeResponse.success(id: "r1", result: .string("done"))
        let object = try Self.asObject(try Self.encode(response))
        #expect(object["id"] as? String == "r1")
        #expect(object["ok"] as? Bool == true)
        #expect(object["result"] as? String == "done")
        #expect(object["error"] == nil)
    }

    @Test
    func failureResponseSerializesToIDOKError() throws {
        let response = WebBridgeResponse.failure(id: "r1", error: WebBridgeError(.unknownCommand, "nope"))
        let object = try Self.asObject(try Self.encode(response))
        #expect(object["id"] as? String == "r1")
        #expect(object["ok"] as? Bool == false)
        #expect(object["result"] == nil)
        let error = object["error"] as? [String: Any]
        #expect(error?["code"] as? String == "unknown_command")
        #expect(error?["message"] as? String == "nope")
    }

    @Test
    func eventSerializesToEventAndPayload() throws {
        let event = WebBridgeEvent(event: "app.snapshot", payload: .object(["stage": .string("connection")]))
        let object = try Self.asObject(try Self.encode(event))
        #expect(object["event"] as? String == "app.snapshot")
        #expect((object["payload"] as? [String: Any])?["stage"] as? String == "connection")
    }

    @Test
    func errorCodeRawValuesMatchTheTSContract() {
        #expect(WebBridgeErrorCode.invalidMessage.rawValue == "invalid_message")
        #expect(WebBridgeErrorCode.invalidPayload.rawValue == "invalid_payload")
        #expect(WebBridgeErrorCode.unknownCommand.rawValue == "unknown_command")
        #expect(WebBridgeErrorCode.notImplemented.rawValue == "not_implemented")
        #expect(WebBridgeErrorCode.invalidURL.rawValue == "invalid_url")
        #expect(WebBridgeErrorCode.internalError.rawValue == "internal_error")
    }

    // MARK: - App state snapshot

    @Test
    func appStateSnapshotRoundTrips() throws {
        let snapshot = WebAppStateSnapshot(
            stage: .profilePicker,
            server: .init(baseURL: "http://10.0.0.2:8090", serverID: "deployment-1"),
            account: .init(id: "a1", username: "sam", isAdministrator: false, canCurateMetadata: false),
            profile: .init(id: "p1", name: "Sam", hasPIN: true, isChild: false),
            smoothScrolling: false, posterGlow: true,
            seasonalEffects: .init(decoration: .newYear, enabled: false, canDraw: true)
        )
        let decoded = try Self.roundTrip(snapshot)
        #expect(decoded == snapshot)
        let object = try Self.asObject(try Self.encode(snapshot))
        let seasonal = try #require(object["seasonalEffects"] as? [String: Any])
        #expect(Set(seasonal.keys) == ["decoration", "enabled", "canDraw"])
        #expect(seasonal["decoration"] as? String == "newYear")
        #expect(seasonal["enabled"] as? Bool == false)
        #expect(seasonal["canDraw"] as? Bool == true)
        #expect(WebBridgeCommands.implemented.contains("preferences.setSeasonalDecorations"))
    }

    @Test
    func appStateSnapshotUsesCamelCaseKeys() throws {
        let snapshot = WebAppStateSnapshot(
            stage: .profilePicker,
            server: .init(baseURL: "http://silo.local", serverID: "deployment-1"),
            account: .init(id: "a1", username: "sam", isAdministrator: false, canCurateMetadata: false),
            profile: .init(id: "p1", name: "Sam", hasPIN: true, isChild: false)
        )
        let object = try Self.asObject(try Self.encode(snapshot))
        #expect(Set(object.keys) == ["schema", "stage", "server", "account", "profile"])
        #expect(object["schema"] as? String == "app.state.v1")
        #expect(object["stage"] as? String == "profilePicker")
        let server = object["server"] as? [String: Any]
        #expect(server.map { Set($0.keys) } ?? [] == ["baseURL", "serverID"])
        #expect(server?["baseURL"] as? String == "http://silo.local")
        let account = object["account"] as? [String: Any]
        #expect(account.map { Set($0.keys) } ?? [] == ["id", "username", "isAdministrator", "canCurateMetadata"])
        let profile = object["profile"] as? [String: Any]
        #expect(profile.map { Set($0.keys) } ?? [] == ["id", "name", "hasPIN", "isChild", "isPrimary"])
        #expect(profile?["isPrimary"] as? Bool == false)
        #expect(profile?["profilePhotoURL"] == nil)
    }

    @Test
    func appStateSnapshotCarriesProfilePhotoURL() throws {
        let snapshot = WebAppStateSnapshot(
            stage: .home,
            profile: .init(
                id: "p1", name: "Sam", hasPIN: false, isChild: false, isPrimary: true,
                profilePhotoURL: "http://silo.local/profile-avatars/sam.png")
        )
        let decoded = try Self.roundTrip(snapshot)
        #expect(decoded == snapshot)
        #expect(decoded.profile?.isPrimary == true)
        #expect(decoded.profile?.profilePhotoURL == "http://silo.local/profile-avatars/sam.png")
    }

    @Test
    func appStateSnapshotCarriesDefaultLibraryTabAndCollectionAvailability() throws {
        let snapshot = WebAppStateSnapshot(
            stage: .home,
            defaultLibraryTab: "collections",
            collectionsAvailable: true
        )
        let decoded = try Self.roundTrip(snapshot)
        #expect(decoded == snapshot)
        #expect(decoded.defaultLibraryTab == "collections")
        #expect(decoded.collectionsAvailable == true)
        let object = try Self.asObject(try Self.encode(snapshot))
        #expect(object["defaultLibraryTab"] as? String == "collections")
        #expect(object["collectionsAvailable"] as? Bool == true)
    }

    @Test
    func appStateSnapshotOmitsNilOptionals() throws {
        let snapshot = WebAppStateSnapshot.signIn(baseURL: "http://silo.local", serverID: nil)
        let object = try Self.asObject(try Self.encode(snapshot))
        #expect(Set(object.keys) == ["schema", "stage", "server"])
        #expect(object["account"] == nil)
        #expect(object["profile"] == nil)
        let server = object["server"] as? [String: Any]
        #expect(server.map { Set($0.keys) } ?? [] == ["baseURL"])
        #expect(server?["serverID"] == nil)
    }

    @Test
    func connectionSnapshotIsCoarse() throws {
        let snapshot = WebAppStateSnapshot.connection
        #expect(snapshot.stage == .connection)
        #expect(snapshot.server == nil)
        #expect(snapshot.account == nil)
        #expect(snapshot.profile == nil)
    }

    // MARK: - Playback state snapshot

    @Test
    func playbackStateSnapshotRoundTrips() throws {
        let snapshot = Self.makePlaybackSnapshot()
        let decoded = try Self.roundTrip(snapshot)
        #expect(decoded == snapshot)
    }

    @Test
    func playbackStateSnapshotUsesCamelCaseKeys() throws {
        let snapshot = Self.makePlaybackSnapshot()
        let object = try Self.asObject(try Self.encode(snapshot))
        let expected: Set<String> = [
            "schema", "mode", "stage", "title", "subtitle", "seriesTitle", "itemID", "seriesID",
            "positionSeconds", "durationSeconds", "isPlaying", "wantsToPlay", "bufferedAheadSeconds",
            "volume", "isMuted", "speed", "canRetry", "hasVideo", "isPictureInPicturePossible",
            "isPictureInPictureActive", "notice", "audioOptions", "selectedAudio", "subtitleChoices",
            "qualityChoices", "activeQuality", "finishTime"
        ]
        #expect(Set(object.keys) == expected)
        #expect(object["schema"] as? String == "playback.state.v1")
    }

    // MARK: - Helpers

    private static func makePlaybackSnapshot() -> WebPlaybackStateSnapshot {
        WebPlaybackStateSnapshot(
            mode: .full,
            stage: .playing,
            title: "The Movie",
            subtitle: "S1 E1",
            seriesTitle: "The Series",
            itemID: "item-1",
            seriesID: "series-1",
            positionSeconds: 42.5,
            durationSeconds: 5400,
            isPlaying: true,
            wantsToPlay: true,
            bufferedAheadSeconds: 12,
            volume: 1,
            isMuted: false,
            speed: 1.5,
            canRetry: false,
            hasVideo: true,
            isPictureInPicturePossible: true,
            isPictureInPictureActive: false,
            notice: .init(kind: .information, message: "The audio is being converted.", actionLabel: nil),
            audioOptions: [
                .init(index: 0, id: "audio-0", name: "English 5.1", language: "en", isSelected: true)
            ],
            selectedAudio: .init(id: "audio-0", index: 0),
            subtitleChoices: [],
            qualityChoices: [
                .init(label: "1080p", displayName: "1080p", height: 1080, bitrateKbps: 8000, preservesSource: false)
            ],
            activeQuality: "1080p",
            finishTime: "2026-01-01T00:00:00Z"
        )
    }

    private static func encode<T: Encodable>(_ value: T) throws -> Data {
        try JSONEncoder().encode(value)
    }

    private static func asObject(_ data: Data) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: data)
        return object as? [String: Any] ?? [:]
    }

    private static func roundTrip<T: Codable & Equatable>(_ value: T) throws -> T {
        let data = try JSONEncoder().encode(value)
        return try JSONDecoder().decode(T.self, from: data)
    }
}
