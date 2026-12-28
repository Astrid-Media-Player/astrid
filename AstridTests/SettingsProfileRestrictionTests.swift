//
//  SettingsProfileRestrictionTests.swift
//  AstridTests
//
//  What a profile may see and play: how the bridge's fields become a partial
//  update, and who may read and write them.
//

import Foundation
import Testing

@testable import Astrid

@Suite("Profile restrictions")
@MainActor
struct SettingsProfileRestrictionTests {
    private static let primary = AccountProfile(
        id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: true, isChild: false, isPrimary: true)
    private static let kid = AccountProfile(
        id: "p-kid", name: "Sam", avatarURL: nil, hasPIN: false, isChild: true, isPrimary: false)

    private static func record(_ id: String) -> ProfileRecord {
        ProfileRecord(
            id: id, name: "Sam", hasPIN: false, isChild: true, isPrimary: false,
            avatar: "", avatarSource: "none", avatarURL: nil, maxContentRating: "PG")
    }

    private func json(_ body: ProfileUpdateBody) throws -> [String: WebJSON] {
        try #require(try WebJSON.encode(body).objectValue)
    }

    // MARK: - Fields

    @Test
    func fieldsBecomeAPartialUpdate() throws {
        let body = try WebSessionController.profileRestrictions(from: [
            "maxContentRating": .string(" PG-13 "), "maxAdvisoryAge": .number(99),
            "requireAdvisoryAge": .bool(true), "requestsAllowed": .bool(false),
            "libraryRestrictionsEnabled": .bool(true),
            "allowedLibraryIDs": .array([.string("3"), .string("1"), .string("3")]),
            "maxPlaybackQuality": .string("1080p"),
            "excludedTags": .array([.string(" gore "), .string(""), .string("gore")])
        ])
        #expect(try json(body) == [
            "max_content_rating": .string("PG-13"), "max_advisory_age": .number(21),
            "require_advisory_age": .bool(true), "requests_allowed": .bool(false),
            "library_restrictions_enabled": .bool(true),
            "allowed_library_ids": .array([.string("3"), .string("1")]),
            "max_playback_quality": .string("1080p"), "excluded_tags": .array([.string("gore")])
        ])
    }

    @Test
    func nullRemovesALimitAndAbsentFieldsAreNotSent() throws {
        let cleared = try WebSessionController.profileRestrictions(from: [
            "maxContentRating": .null, "maxAdvisoryAge": .null, "maxPlaybackQuality": .null,
            "excludedTags": .array([])
        ])
        #expect(try json(cleared) == [
            "max_content_rating": .null, "max_advisory_age": .null, "max_playback_quality": .null,
            "excluded_tags": .array([])
        ])
        #expect(try json(WebSessionController.profileRestrictions(from: ["name": .string("Sam")])).isEmpty)
    }

    @Test(arguments: [
        ["maxPlaybackQuality": WebJSON.string("720p")], ["requestsAllowed": .string("no")],
        ["allowedLibraryIDs": .array([.number(1)])]
    ])
    func malformedFieldsAreRefused(_ fields: [String: WebJSON]) {
        #expect(throws: WebBridgeError.self) {
            try WebSessionController.profileRestrictions(from: fields)
        }
    }

    // MARK: - The household manager

    private func picker(_ stub: ProfileStub) async -> ProfilePickerModel {
        let model = ProfilePickerModel(
            client: stub, baseURL: URL(string: "http://10.10.0.2:8090")!, accountName: "laura",
            accessToken: { "token" }, endSession: { _ in })
        await model.load()
        return model
    }

    /// Silo accepts these only from the verified primary profile, whoever is
    /// being edited.
    @Test
    func anotherProfilesRestrictionsAreReadAndSavedAsTheManager() async throws {
        let stub = ProfileStub(profiles: [Self.primary, Self.kid])
        stub.household = ProfileCollection(
            items: [Self.record("p-owner"), Self.record("p-kid")],
            restrictionSupport: ProfileRestrictionSupport(excludedTags: true))
        stub.libraries = [UserLibrary(id: "1", name: "Movies")]
        let model = await picker(stub)

        #expect(await model.loadRestrictions(of: "p-kid") == nil)
        #expect(model.managerPINProfile?.id == "p-owner")
        #expect(stub.householdCredentials == nil)
        model.updateManagerPIN("1234")
        #expect(await model.submitManagerPIN())

        let loaded = try #require(await model.loadRestrictions(of: "p-kid"))
        #expect(loaded.record.id == "p-kid")
        #expect(loaded.support.excludedTags)
        #expect(loaded.libraries.map(\.id) == ["1"])
        #expect(stub.householdCredentials?.profileID == "p-owner")
        #expect(stub.householdCredentials?.profileToken == "pvt_test")

        var body = ProfileUpdateBody()
        body.allowedLibraryIDs = ["1"]
        #expect(await model.updateProfile(Self.kid, restrictions: body))
        #expect(stub.lastUpdate?.profileID == "p-kid")
        #expect(stub.lastUpdate?.body == body)
        #expect(stub.updateCredentials?.profileID == "p-owner")
    }

    @Test
    func aProfileDeletedElsewhereIsExplained() async {
        let stub = ProfileStub(profiles: [Self.kid])
        let model = await picker(stub)
        #expect(await model.loadRestrictions(of: "p-kid") == nil)
        #expect(model.errorMessage != nil)
    }

    /// Hidden libraries are asked for only where the server can include them.
    @Test(arguments: [true, false])
    func theManagersLibrariesIncludeHiddenOnes(supported: Bool) async throws {
        let host = "libraries-\(UUID().uuidString.lowercased()).test"
        SiloStubRegistry.shared.register(host, [
            .json(200, #"{"state":"available","available":true,"supports_include_hidden":\#(supported)}"#),
            .json(200, #"{"items":[{"id":"1","name":"Movies","type":"movies"}]}"#)
        ])
        defer { SiloStubRegistry.shared.remove(host: host) }
        let client = ProfileClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())
        let libraries = try await client.libraries(ProfileCredentials(
            baseURL: try #require(URL(string: "http://\(host):8090")), accessToken: "token",
            profileID: "p-owner", profileToken: "proof"))
        #expect(libraries.map(\.name) == ["Movies"])
        let requests = SiloStubRegistry.shared.captured(host: host)
        #expect(requests.last?.url.query == (supported ? "include_hidden=true" : nil))
        #expect(requests.allSatisfy { $0.header("X-Profile-Token") == "proof" })
    }

    // MARK: - Settings

    /// Settings edits by record id, so a missing record must not become
    /// someone else's.
    @Test
    func settingsNeverEditsAnotherProfile() async {
        let stub = ProfileSettingsStub(profile: Self.record("p-kid"))
        let model = AccountPreferencesModel(client: stub, scope: {
            ProfileScope(
                baseURL: URL(string: "http://10.10.0.2:8090")!, accessToken: "token",
                profileID: "p-owner", profileToken: nil)
        })
        await model.load()
        #expect(model.profile == nil)
        #expect(await model.updateProfileName("Laura") == false)
        #expect(stub.lastUpdate == nil)
    }
}
