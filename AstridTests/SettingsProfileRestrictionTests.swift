//
//  SettingsProfileRestrictionTests.swift
//  AstridTests
//
//  Profile content-rating, advisory-age and library-restriction settings.
//

import Foundation
import Testing

@testable import Astrid

@Suite("Settings profile restrictions")
@MainActor
struct SettingsProfileRestrictionTests {
    private let base = URL(string: "http://10.10.0.2:8090")!

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    private func record() -> ProfileRecord {
        ProfileRecord(
            id: "p1", name: "Laura", hasPIN: false, isChild: false, isPrimary: false,
            avatar: "", avatarSource: "none", avatarURL: nil)
    }

    @Test
    func settingTheContentRatingSendsTheTrimmedValue() async {
        let stub = ProfileSettingsStub(profile: record())
        let model = AccountPreferencesModel(client: stub, scope: { self.scope() })
        await model.load()
        let saved = await model.setProfileMaxContentRating(" PG-13 ")
        #expect(saved)
        #expect(stub.lastUpdate?.maxContentRating == .value("PG-13"))
    }

    @Test
    func clearingTheContentRatingSendsNull() async {
        let stub = ProfileSettingsStub(profile: ProfileRecord(
            id: "p1", name: "Laura", hasPIN: false, isChild: false, isPrimary: false,
            avatar: "", avatarSource: "none", avatarURL: nil, maxContentRating: "PG-13"))
        let model = AccountPreferencesModel(client: stub, scope: { self.scope() })
        await model.load()
        let saved = await model.setProfileMaxContentRating("")
        #expect(saved)
        #expect(stub.lastUpdate?.maxContentRating == .clear)
    }

    @Test
    func advisoryAgeIsClampedAndCleared() async {
        let stub = ProfileSettingsStub(profile: record())
        let model = AccountPreferencesModel(client: stub, scope: { self.scope() })
        await model.load()
        let saved = await model.setProfileMaxAdvisoryAge(99)
        #expect(saved)
        #expect(stub.lastUpdate?.maxAdvisoryAge == .value(21))
        let cleared = await model.setProfileMaxAdvisoryAge(nil)
        #expect(cleared)
        #expect(stub.lastUpdate?.maxAdvisoryAge == .clear)
    }

    @Test
    func requestsAllowedAndLibraryRestrictionsWriteTheBooleanMembers() async {
        let stub = ProfileSettingsStub(profile: record())
        let model = AccountPreferencesModel(client: stub, scope: { self.scope() })
        await model.load()
        #expect(await model.setProfileRequestsAllowed(false))
        #expect(stub.lastUpdate?.requestsAllowed == false)
        #expect(await model.setProfileLibraryRestrictions(enabled: true))
        #expect(stub.lastUpdate?.libraryRestrictionsEnabled == true)
    }

    @Test
    func allowedLibrariesAreDeduplicated() async {
        let stub = ProfileSettingsStub(profile: record())
        let model = AccountPreferencesModel(client: stub, scope: { self.scope() })
        await model.load()
        #expect(await model.setProfileAllowedLibraries(["3", "1", "3"]))
        #expect(stub.lastUpdate?.allowedLibraryIDs == ["3", "1"])
    }
}
