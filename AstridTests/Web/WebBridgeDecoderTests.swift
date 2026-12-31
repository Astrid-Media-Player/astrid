//
//  WebBridgeDecoderTests.swift
//  AstridTests
//
//  The decoder and envelope validation: shape, field types and unknown-field
//  rejection, held to the contract in Frontend/src/bridge/types.ts.
//

import Foundation
import Testing

@testable import Astrid

struct WebBridgeDecoderTests {
    @Test
    func windowFullScreenContract() throws {
        for command in ["window.getFullScreen", "window.toggleFullScreen"] {
            #expect(WebBridgeCommands.implemented.contains(command))
            let request = try WebBridgeDecoder.decode(["id": "r1", "command": command, "payload": [:]] as [String: Any])
            #expect(request.command == command)
        }
        #expect(WebBridgeEvents.fullScreenChanged == "window.fullScreenChanged")
    }

    // MARK: - Valid envelopes

    @Test
    func decodesAValidRequest() throws {
        let body: [String: Any] = ["id": "r1", "command": "app.ready", "payload": ["foo": "bar"]]
        let request = try WebBridgeDecoder.decode(body)
        #expect(request.id == "r1")
        #expect(request.command == "app.ready")
        #expect(request.payload?.objectValue?["foo"]?.stringValue == "bar")
    }

    @Test
    func decodesARequestWithoutPayload() throws {
        let body: [String: Any] = ["id": "r1", "command": "app.getState"]
        let request = try WebBridgeDecoder.decode(body)
        #expect(request.id == "r1")
        #expect(request.command == "app.getState")
        #expect(request.payload == nil)
    }

    @Test
    func decodesANullPayload() throws {
        let body: [String: Any] = ["id": "r1", "command": "app.getState", "payload": NSNull()]
        let request = try WebBridgeDecoder.decode(body)
        #expect(request.payload == nil)
    }

    // MARK: - Shape and field validation

    @Test
    func rejectsAMissingID() {
        let body: [String: Any] = ["command": "app.ready"]
        #expect(throws: WebBridgeError.self) {
            _ = try WebBridgeDecoder.decode(body)
        }
    }

    @Test
    func rejectsAMissingCommand() {
        let body: [String: Any] = ["id": "r1"]
        #expect(throws: WebBridgeError.self) {
            _ = try WebBridgeDecoder.decode(body)
        }
    }

    @Test
    func rejectsAnEmptyID() {
        let body: [String: Any] = ["id": "", "command": "app.ready"]
        do {
            _ = try WebBridgeDecoder.decode(body)
            Issue.record("expected an empty id to be refused")
        } catch let error as WebBridgeError {
            #expect(error.code == .invalidMessage)
        } catch {
            Issue.record("unexpected error type: \(error)")
        }
    }

    @Test
    func rejectsAnUnknownTopLevelField() {
        let body: [String: Any] = ["id": "r1", "command": "app.ready", "extra": true]
        do {
            _ = try WebBridgeDecoder.decode(body)
            Issue.record("expected an unknown field to be refused")
        } catch let error as WebBridgeError {
            #expect(error.code == .invalidMessage)
        } catch {
            Issue.record("unexpected error type: \(error)")
        }
    }

    @Test
    func rejectsANonObjectPayload() {
        let body: [String: Any] = ["id": "r1", "command": "app.ready", "payload": "not-an-object"]
        do {
            _ = try WebBridgeDecoder.decode(body)
            Issue.record("expected a non-object payload to be refused")
        } catch let error as WebBridgeError {
            #expect(error.code == .invalidMessage)
        } catch {
            Issue.record("unexpected error type: \(error)")
        }
    }

    @Test
    func rejectsANonStringID() {
        let body: [String: Any] = ["id": 7, "command": "app.ready"]
        do {
            _ = try WebBridgeDecoder.decode(body)
            Issue.record("expected a non-string id to be refused")
        } catch let error as WebBridgeError {
            #expect(error.code == .invalidMessage)
        } catch {
            Issue.record("unexpected error type: \(error)")
        }
    }

    @Test
    func rejectsANonJSONBody() {
        do {
            _ = try WebBridgeDecoder.decode(Data([0xFF, 0xFE, 0x00]))
            Issue.record("expected non-JSON data to be refused")
        } catch let error as WebBridgeError {
            #expect(error.code == .invalidMessage)
        } catch {
            Issue.record("unexpected error type: \(error)")
        }
    }

    @Test
    func rejectsANonObjectMessageBody() {
        do {
            _ = try WebBridgeDecoder.decode(data: Data("[1, 2, 3]".utf8))
            Issue.record("expected a non-object body to be refused")
        } catch let error as WebBridgeError {
            #expect(error.code == .invalidMessage)
        } catch {
            Issue.record("unexpected error type: \(error)")
        }
    }

    // MARK: - Command classification

    @Test
    func implementedAndPendingPartitionsAreDisjoint() {
        #expect(WebBridgeCommands.implemented.isDisjoint(with: WebBridgeCommands.pending))
    }

    @Test
    func theLifecycleAndSystemCommandsAreImplemented() {
        #expect(WebBridgeCommands.implemented.contains(WebBridgeCommands.ready))
        #expect(WebBridgeCommands.implemented.contains(WebBridgeCommands.getState))
        #expect(WebBridgeCommands.implemented.contains(WebBridgeCommands.openExternal))
    }

    @Test
    func theNativeMenuCommandEventIsNamespaced() {
        #expect(WebBridgeEvents.command == "app.command")
    }

    @Test
    func featureCommandsAreImplemented() {
        #expect(WebBridgeCommands.implemented.contains(WebBridgeCommands.homeLayout))
        #expect(WebBridgeCommands.implemented.contains(WebBridgeCommands.playbackPlay))
        #expect(WebBridgeCommands.implemented.contains(WebBridgeCommands.signOut))
        #expect(WebBridgeCommands.implemented.contains(WebBridgeCommands.titlePlay))
        #expect(WebBridgeCommands.implemented.contains(WebBridgeCommands.titleTracks))
        #expect(WebBridgeCommands.implemented.contains(WebBridgeCommands.playbackStartItem))
    }

    @Test
    func searchCommandsAreImplemented() {
        #expect(!WebBridgeCommands.pending.contains(WebBridgeCommands.searchQuery))
        #expect(WebBridgeCommands.implemented.contains(WebBridgeCommands.searchQuery))
        #expect(WebBridgeCommands.implemented.contains(WebBridgeCommands.searchMore))
        #expect(WebBridgeCommands.implemented.contains(WebBridgeCommands.searchSuggestions))
        #expect(WebBridgeEvents.searchPreviewStarted == "search.previewStarted")
    }

    @Test
    func everyCommandNameIsDottedAndNamespaced() {
        let all = WebBridgeCommands.implemented.union(WebBridgeCommands.pending)
        for command in all {
            #expect(command.contains("."), "command \(command) must be namespaced")
            #expect(!command.hasPrefix(".") && !command.hasSuffix("."))
        }
    }

    // MARK: - Payload validation

    @Test
    func payloadlessCommandsAcceptAnEmptyObjectOrNoPayload() async throws {
        _ = try await WebSessionController.validateObject([:], allowed: [])
        _ = try await WebSessionController.validateObject(nil, allowed: [])
    }

    @Test
    func commandsWithFieldsStillRequireAnObject() async {
        do {
            _ = try await WebSessionController.validateObject(nil, allowed: ["libraryID"])
            Issue.record("expected a missing payload to be refused")
        } catch let error as WebBridgeError {
            #expect(error.code == .invalidPayload)
            #expect(error.message == "payload must be a JSON object")
        } catch {
            Issue.record("unexpected error type: \(error)")
        }
    }

    @Test
    func unknownPayloadFieldsAreStillRefused() async {
        let payload: [String: WebJSON] = ["_reactName": .string("onClick"), "type": .string("click")]
        do {
            _ = try await WebSessionController.validateObject(payload, allowed: [])
            Issue.record("expected unknown fields to be refused")
        } catch let error as WebBridgeError {
            #expect(error.code == .invalidPayload)
            #expect(error.message.contains("unknown payload fields: _reactName, type"))
        } catch {
            Issue.record("unexpected error type: \(error)")
        }
    }
}
