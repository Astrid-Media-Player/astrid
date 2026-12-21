//
//  SettingsAccountTests.swift
//  Astrid
//
//  The account-level Settings integration: the documented Silo API v2
//  operations behind Account (password), Sessions & Sign-in (login sessions
//  and linked identities) and Devices (settings devices), their decoding from
//  the official contract fixtures, and the profile restriction writes.
//

import Foundation
import Testing

@testable import Astrid

/// The official contract fixture `contracts/api/v2/fixtures/login_session_list.json`
/// from https://github.com/Silo-Server/silo-server (inspected 2026-12-16).
private let loginSessionListFixture = Data(#"""
{
  "items": [
    {
      "binding": "Zmh6rfhivXdsj8GLjp-OIAiXFIVu4jOzkCpZHQ1fKSU",
      "id": "s3",
      "device_name": "Living Room Apple TV",
      "ip_address": "127.0.0.1",
      "created_at": "2026-01-02T04:04:05.678Z",
      "expires_at": "2026-02-01T03:04:05.678Z",
      "device_id": "8d2f6a4e-3c1b-4e5f-9a7d-0b1c2d3e4f50",
      "device_platform": "tvOS",
      "last_seen_at": null,
      "current": false,
      "device_key_id": null
    },
    {
      "id": "s1",
      "device_name": "",
      "ip_address": "",
      "created_at": "2026-01-02T03:04:05.678Z",
      "expires_at": "2026-02-01T03:04:05.678Z",
      "last_seen_at": null,
      "current": true,
      "device_key_id": null
    }
  ],
  "page": { "has_more": false },
  "current_session": null
}
"""#.utf8)

/// `contracts/api/v2/fixtures/get_account_password_capability_ok.json`.
private let passwordCapabilityFixture = Data(#"""
{
  "revision": "9e76f8bcb5eea951c99c3b6acc2f288efb5ac3cd9e623069f7dbfe8690938194",
  "state": "available",
  "allowed": true,
  "requires_current_password": true,
  "minimum_password_length": 8,
  "maximum_password_bytes": 72,
  "sign_out_other_sessions": true,
  "add_password": false
}
"""#.utf8)

/// `contracts/api/v2/fixtures/list_account_identities_ok.json`.
private let identitiesFixture = Data(#"""
{
  "items": [
    {
      "id": "4",
      "installation_id": "3",
      "provider_id": "plugin:3:oidc",
      "provider_name": "Company SSO",
      "username": "alice",
      "email": "alice@example.test",
      "display_name": "Alice Example",
      "linked_at": "2026-01-02T03:04:05.000Z",
      "last_sign_in_at": "2026-01-03T04:05:06.000Z",
      "last_checked_at": "2026-01-03T16:07:08.000Z"
    }
  ],
  "can_unlink": false,
  "can_link": true
}
"""#.utf8)

/// `contracts/api/v2/fixtures/get_password_policy_ok.json`.
private let passwordPolicyFixture = Data(#"""
{ "minimum_length": 8, "maximum_bytes": 72, "require_uppercase": false, "require_special": false }
"""#.utf8)

/// A `DeviceSettingsCollection` shaped from the `DeviceSettings` schema.
private let devicesFixture = Data(#"""
{
  "items": [
    {
      "device_id": "astrid-1111",
      "device_name": "Laura's MacBook (Astrid)",
      "device_platform": "macOS",
      "custom_name": "Living Room Mac",
      "profile_id": "p-owner",
      "profile_name": "Laura",
      "is_current_device": true,
      "changed_count": 3,
      "last_seen_at": "2026-01-02T03:04:05.678Z"
    }
  ]
}
"""#.utf8)

@Suite("Account settings contract")
struct AccountSettingsContractTests {
    private let scope = ProfileScope(
        baseURL: URL(string: "http://10.10.0.2:8090")!,
        accessToken: "token", profileID: "p-owner", profileToken: nil
    )

    @Test
    func entryPointsAreDocumentedV2Paths() {
        let paths: [(SiloAPIEntryPoint, String)] = [
            (.accountPasswordCapability, "/api/v2/account/password/capability"),
            (.changePassword, "/api/v2/account/password"),
            (.addAccountPassword, "/api/v2/account/password/add"),
            (.loginSessions, "/api/v2/auth/sessions"),
            (.loginSessionCapabilities, "/api/v2/auth/sessions/capabilities"),
            (.loginSession, "/api/v2/auth/sessions/{id}"),
            (.accountIdentities, "/api/v2/account/identities"),
            (.accountIdentity, "/api/v2/account/identities/{id}"),
            (.devices, "/api/v2/devices"),
            (.device, "/api/v2/devices/{device_id}"),
            (.deviceSettings, "/api/v2/devices/{device_id}/settings"),
            (.passwordPolicy, "/api/v2/auth/password-policy"),
            (.userLibrariesCapabilities, "/api/v2/user/libraries/capabilities"),
            (.requestsStatus, "/api/v2/requests/status"),
            (.userLibraries, "/api/v2/user/libraries")
        ]
        for (entryPoint, path) in paths {
            #expect(entryPoint.path == path)
            #expect(entryPoint.path.hasPrefix("/api/v2/"))
        }
    }

    @Test
    func passwordCapabilityDecodesFromTheContractFixture() throws {
        let capability = try JSONDecoder().decode(AccountPasswordCapability.self, from: passwordCapabilityFixture)
        #expect(capability.state == "available")
        #expect(capability.canChange)
        #expect(capability.requiresCurrentPassword)
        #expect(capability.minimumPasswordLength == 8)
        #expect(capability.maximumPasswordBytes == 72)
        #expect(capability.signOutOtherSessions)
        #expect(!capability.canAdd)
    }

    @Test
    func passwordPolicyDecodesFromTheContractFixture() throws {
        let policy = try JSONDecoder().decode(PasswordPolicy.self, from: passwordPolicyFixture)
        #expect(policy.minimumLength == 8)
        #expect(policy.maximumBytes == 72)
        #expect(!policy.requireUppercase)
        #expect(!policy.requireSpecial)
    }

    @Test
    func loginSessionsDecodeFromTheContractFixture() throws {
        let collection = try JSONDecoder().decode(LoginSessionCollection.self, from: loginSessionListFixture)
        #expect(collection.items.count == 2)
        #expect(collection.items.first?.id == "s3")
        #expect(collection.items.first?.devicePlatform == "tvOS")
        #expect(collection.items.first?.current == false)
        #expect(collection.items.last?.current == true)
        #expect(!collection.hasMore)
        #expect(collection.nextCursor == nil)
    }

    @Test
    func identitiesDecodeFromTheContractFixture() throws {
        let collection = try JSONDecoder().decode(AccountIdentityCollection.self, from: identitiesFixture)
        #expect(collection.items.count == 1)
        #expect(collection.items.first?.providerName == "Company SSO")
        #expect(collection.items.first?.displayName == "Alice Example")
        #expect(!collection.canUnlink)
        #expect(collection.canLink)
    }

    @Test
    func devicesDecodeFromTheContractShape() throws {
        let collection = try JSONDecoder().decode(SettingsDeviceCollection.self, from: devicesFixture)
        let device = try #require(collection.items.first)
        #expect(device.deviceID == "astrid-1111")
        #expect(device.customName == "Living Room Mac")
        #expect(device.displayName == "Living Room Mac")
        #expect(device.isCurrentDevice)
        #expect(device.changedCount == 3)
    }

    @Test
    func changingThePasswordPostsTheDocumentedBody() async throws {
        let sent = try await WireRecorder.capture { scope in
            let client = HomeClient(session: WireRecorder.session())
            try? await client.changePassword(current: "old-pw", new: "New-password1", signOutOthers: true, scope)
        }
        let request = try #require(sent)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/v2/account/password")
        let payload = try #require(SettingsBody.payload(request))
        #expect(payload["current_password"] as? String == "old-pw")
        #expect(payload["new_password"] as? String == "New-password1")
        #expect(payload["sign_out_other_sessions"] as? Bool == true)
    }

    @Test
    func omittingSignOutOtherSessionsLeavesItOutOfTheBody() async throws {
        let sent = try await WireRecorder.capture { scope in
            let client = HomeClient(session: WireRecorder.session())
            try? await client.changePassword(current: "old-pw", new: "New-password1", signOutOthers: nil, scope)
        }
        let request = try #require(sent)
        let payload = try #require(SettingsBody.payload(request))
        #expect(payload["sign_out_other_sessions"] == nil)
    }

    @Test
    func addingAFirstPasswordPostsTheNewPassword() async throws {
        let sent = try await WireRecorder.capture { scope in
            let client = HomeClient(session: WireRecorder.session())
            try? await client.addAccountPassword("first-password", scope)
        }
        let request = try #require(sent)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/v2/account/password/add")
        let payload = try #require(SettingsBody.payload(request))
        #expect(payload["new_password"] as? String == "first-password")
    }

    @Test
    func listingSessionsCarriesTheLimitAndCursor() async throws {
        let sent = try await WireRecorder.capture { scope in
            let client = HomeClient(session: WireRecorder.session())
            _ = try? await client.loginSessions(cursor: "abc123", limit: 50, scope)
        }
        let request = try #require(sent)
        #expect(request.url?.path == "/api/v2/auth/sessions")
        let query = URLComponents(url: try #require(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(query.first(where: { $0.name == "limit" })?.value == "50")
        #expect(query.first(where: { $0.name == "cursor" })?.value == "abc123")
    }

    @Test
    func revokingASessionDeletesTheDocumentedPath() async throws {
        let sent = try await WireRecorder.capture { scope in
            let client = HomeClient(session: WireRecorder.session())
            try? await client.revokeLoginSession(id: "s3", scope)
        }
        let request = try #require(sent)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/api/v2/auth/sessions/s3")
    }

    @Test
    func unlinkingAnIdentityDeletesTheDocumentedPath() async throws {
        let sent = try await WireRecorder.capture { scope in
            let client = HomeClient(session: WireRecorder.session())
            try? await client.unlinkAccountIdentity(id: "4", scope)
        }
        let request = try #require(sent)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/api/v2/account/identities/4")
    }

    @Test
    func renamingADevicePatchesItsCustomName() async throws {
        let sent = try await WireRecorder.capture { scope in
            let client = HomeClient(session: WireRecorder.session())
            _ = try? await client.renameSettingsDevice(deviceID: "astrid-1111", customName: "Desk Mac", scope)
        }
        let request = try #require(sent)
        #expect(request.httpMethod == "PATCH")
        #expect(request.url?.path == "/api/v2/devices/astrid-1111")
        let payload = try #require(SettingsBody.payload(request))
        #expect(payload["custom_name"] as? String == "Desk Mac")
    }

    @Test
    func clearingADeviceNameSendsNull() async throws {
        let sent = try await WireRecorder.capture { scope in
            let client = HomeClient(session: WireRecorder.session())
            _ = try? await client.renameSettingsDevice(deviceID: "astrid-1111", customName: nil, scope)
        }
        let request = try #require(sent)
        let payload = try #require(SettingsBody.payload(request))
        #expect(payload["custom_name"] is NSNull)
    }

    @Test
    func forgettingADeviceDeletesItsRoute() async throws {
        let sent = try await WireRecorder.capture { scope in
            let client = HomeClient(session: WireRecorder.session())
            try? await client.forgetSettingsDevice(deviceID: "astrid-1111", scope)
        }
        let request = try #require(sent)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/api/v2/devices/astrid-1111")
    }

    @Test
    func clearingDeviceSettingsDeletesTheSettingsRoute() async throws {
        let sent = try await WireRecorder.capture { scope in
            let client = HomeClient(session: WireRecorder.session())
            try? await client.clearSettingsDeviceSettings(deviceID: "astrid-1111", scope)
        }
        let request = try #require(sent)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/api/v2/devices/astrid-1111/settings")
    }

    @Test
    func appKeysOperationsUseTheDocumentedRoutes() async throws {
        let sent = try await WireRecorder.capture { scope in
            let client = HomeClient(session: WireRecorder.session())
            _ = try? await client.appKeySessionAccess(scope)
        }
        #expect(sent?.url?.path == "/api/v2/auth/keys/session")

        let listSent = try await WireRecorder.capture { scope in
            let client = HomeClient(session: WireRecorder.session())
            _ = try? await client.appKeys(scope)
        }
        #expect(listSent?.url?.path == "/api/v2/auth/keys")

        let revokeSent = try await WireRecorder.capture { scope in
            let client = HomeClient(session: WireRecorder.session())
            try? await client.revokeAppKey(id: "key-1", scope)
        }
        #expect(revokeSent?.httpMethod == "DELETE")
        #expect(revokeSent?.url?.path == "/api/v2/auth/keys/devices/key-1")
    }

    @Test
    func appKeyListDecodesTheContractShape() throws {
        let list = try JSONDecoder().decode(AppKeyList.self, from: Data(#"""
        {"devices": [{"id": "k1", "kid": "zT321tSgcB7emUH9k0B0oA", "kind": "device", "name": "Sam's iPhone",
         "platform": "ios", "status": "active", "enrolled_at": "2026-01-02T03:04:05.678Z",
         "last_used_at": null}]}
        """#.utf8))
        #expect(list.devices.first?.name == "Sam's iPhone")
        #expect(list.devices.first?.kind == "device")
        #expect(list.devices.first?.status == "active")
    }

    @Test
    func bridgeCarriesCamelCaseKeysForTheAccountMaterial() throws {
        // The domain shapes decode the server's snake_case documents, but the
        // bridge payload the frontend reads is camelCase (matching
        // Frontend/src/bridge/types.ts). A CodingKeys enum leaking into the
        // encoded JSON would leave the frontend reading undefined fields.
        let root = try Self.encodeAccountSecurityBridge()
        try Self.assertPasswordAndSessionKeys(root)
        try Self.assertIdentityDeviceAndAppKeyFields(root)
    }

    @Test
    func requestsStatusAndLibrariesDecodeTolerantDocuments() throws {
        let status = try JSONDecoder().decode(RequestsStatus.self, from: Data(#"""
        {"requests_enabled": true, "watchlist_requests": false, "state": "available", "allowed": true,
         "some_future_member": {"nested": 1}}
        """#.utf8))
        #expect(status.requestsEnabled)
        #expect(!status.watchlistRequests)
        #expect(!status.watchlistAutoRequestAvailable)

        let libraries = try JSONDecoder().decode(UserLibraryCollection.self, from: Data(#"""
        {"items": [{"id": "12", "name": "Movies", "type": "movies", "sort_order": 2}]}
        """#.utf8))
        #expect(libraries.items.first?.name == "Movies")
    }
}

// MARK: - Account security bridge helpers

extension AccountSettingsContractTests {
    private static func encodeAccountSecurityBridge() throws -> [String: Any] {
        let capability = try JSONDecoder().decode(AccountPasswordCapability.self, from: passwordCapabilityFixture)
        let policy = try JSONDecoder().decode(PasswordPolicy.self, from: passwordPolicyFixture)
        let sessions = try JSONDecoder().decode(LoginSessionCollection.self, from: loginSessionListFixture)
        let identities = try JSONDecoder().decode(AccountIdentityCollection.self, from: identitiesFixture)
        let state = WebAccountSecurityState(
            password: WebAccountPasswordState(capability: capability, policy: policy),
            sessions: WebLoginSessionsState(
                capabilities: WebLoginSessionCapabilities(LoginSessionCapabilities(
                    state: "available", available: true, lastSeen: true, revokeOtherSessions: true, revision: "r1")),
                sessions: sessions.items.map(WebSessionController.loginSession),
                currentSession: nil, hasMore: false, nextCursor: nil
            ),
            identities: WebAccountIdentitiesState(
                items: identities.items.map {
                    WebAccountIdentity(
                        id: $0.id, providerID: $0.providerID, providerName: $0.providerName,
                        username: $0.username, email: $0.email, displayName: $0.displayName,
                        linkedAt: $0.linkedAt, lastSignInAt: $0.lastSignInAt)
                },
                canUnlink: identities.canUnlink, canLink: identities.canLink
            ),
            devices: [
                WebSettingsDeviceState(
                    deviceID: "d1", deviceName: "Mac", devicePlatform: "macOS", customName: nil,
                    profileID: "p1", profileName: "Laura", isCurrentDevice: true, changedCount: 2,
                    lastSeenAt: "2026-01-02T03:04:05.678Z")
            ],
            appKeys: WebAppKeysState(
                canList: true, canManage: true,
                keys: [WebAppKey(
                    id: "k1", kind: "device", name: "Phone", platform: "ios", status: "active",
                    enrolledAt: "2026-01-02T03:04:05.678Z", lastUsedAt: nil)]
            ),
            failures: [:]
        )
        let data = try JSONEncoder().encode(state)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private static func assertPasswordAndSessionKeys(_ root: [String: Any]) throws {
        let password = try #require(root["password"] as? [String: Any])
        let cap = try #require(password["capability"] as? [String: Any])
        #expect(cap["minimumPasswordLength"] as? Int == 8)
        #expect(cap["maximumPasswordBytes"] as? Int == 72)
        #expect(cap["requiresCurrentPassword"] as? Bool == true)
        #expect(cap["signOutOtherSessions"] as? Bool == true)
        #expect(cap["addPassword"] as? Bool == false)
        #expect((cap["minimum_password_length"] as? Int) == nil)
        let policyObject = try #require(password["policy"] as? [String: Any])
        #expect(policyObject["minimumLength"] as? Int == 8)
        #expect(policyObject["maximumBytes"] as? Int == 72)
        #expect(policyObject["requireUppercase"] as? Bool == false)
        #expect(policyObject["requireSpecial"] as? Bool == false)
        let sessionState = try #require(root["sessions"] as? [String: Any])
        let sessionCaps = try #require(sessionState["capabilities"] as? [String: Any])
        #expect(sessionCaps["revokeOtherSessions"] as? Bool == true)
        #expect(sessionCaps["lastSeen"] as? Bool == true)
        let firstSession = try #require((sessionState["sessions"] as? [[String: Any]])?.first)
        #expect(firstSession["deviceName"] as? String == "Living Room Apple TV")
        #expect(firstSession["devicePlatform"] as? String == "tvOS")
        #expect(firstSession["ipAddress"] as? String == "127.0.0.1")
        #expect(firstSession["createdAt"] as? String == "2026-01-02T04:04:05.678Z")
        #expect(firstSession["expiresAt"] as? String == "2026-02-01T03:04:05.678Z")
        #expect((firstSession["device_name"] as? String) == nil)
    }

    private static func assertIdentityDeviceAndAppKeyFields(_ root: [String: Any]) throws {
        let identity = try #require((root["identities"] as? [String: Any])?["items"] as? [[String: Any]])?.first
        #expect(identity?["providerName"] as? String == "Company SSO")
        #expect(identity?["displayName"] as? String == "Alice Example")
        #expect(identity?["lastSignInAt"] as? String == "2026-01-03T04:05:06.000Z")
        let device = try #require((root["devices"] as? [[String: Any]])?.first)
        #expect(device["deviceID"] as? String == "d1")
        #expect(device["isCurrentDevice"] as? Bool == true)
        #expect(device["changedCount"] as? Int == 2)
        #expect(device["lastSeenAt"] as? String == "2026-01-02T03:04:05.678Z")
        let appKeys = try #require(root["appKeys"] as? [String: Any])
        #expect(appKeys["canList"] as? Bool == true)
        let key = try #require((appKeys["keys"] as? [[String: Any]])?.first)
        #expect(key["enrolledAt"] as? String == "2026-01-02T03:04:05.678Z")
    }
}
