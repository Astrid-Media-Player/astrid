//
//  ProfileClient.swift
//  Astrid
//

import Foundation

/// Whose profiles to read and which one to unlock.
///
/// `accessToken` is the caller's live access token, taken from the session
/// layer each time so a refresh is transparent to this screen.
///
/// `profileID` and `profileToken` are the optional `X-Profile-Id` and
/// `X-Profile-Token` headers: the profile the request acts as, and the proof
/// of its PIN. Household management (creating, editing and deleting profiles
/// once the account has any) requires them to name the account's primary
/// profile — with its PIN proof when that profile has a PIN.
nonisolated struct ProfileCredentials: Sendable {
    let baseURL: URL
    let accessToken: String
    let profileID: String?
    let profileToken: String?

    init(baseURL: URL, accessToken: String, profileID: String? = nil, profileToken: String? = nil) {
        self.baseURL = baseURL
        self.accessToken = accessToken
        self.profileID = profileID
        self.profileToken = profileToken
    }
}

/// The authenticated profile operations the picker needs.
nonisolated protocol ProfileListing: Sendable {
    /// `listProfiles`: the account's household profiles.
    func profiles(_ credentials: ProfileCredentials) async throws -> AccountProfileList
    /// `verifyProfilePIN`: checks the PIN and, on success, returns the token
    /// that selects the profile for this login session.
    func verifyPIN(
        profileID: String,
        pin: String,
        credentials: ProfileCredentials
    ) async throws -> ProfilePINVerification
    /// `createProfile`: adds a household profile and answers the created one.
    func createProfile(
        name: String,
        isChild: Bool,
        credentials: ProfileCredentials
    ) async throws -> AccountProfile
    /// `getAvatarCatalog`: the preset profile photos a profile may choose.
    func profilePhotoCatalog(_ credentials: ProfileCredentials) async throws -> ProfilePhotoCatalog
    /// `listProfiles` with every profile's restrictions.
    func household(_ credentials: ProfileCredentials) async throws -> ProfileCollection
    /// `listUserLibraries` for the household manager: the libraries a profile
    /// can be limited to, including any the manager hides from themselves.
    func libraries(_ credentials: ProfileCredentials) async throws -> [UserLibrary]
    /// `updateProfile` (`PATCH /api/v2/profiles/{id}`): a partial edit, answered
    /// by the updated record. Omitted members are unchanged.
    func updateProfile(
        profileID: String,
        body: ProfileUpdateBody,
        credentials: ProfileCredentials
    ) async throws -> ProfileRecord
    /// `deleteProfile` (`DELETE /api/v2/profiles/{id}`, 204). The primary
    /// profile cannot be deleted; the server refuses it.
    func deleteProfile(profileID: String, credentials: ProfileCredentials) async throws
}

extension ProfileListing {
    /// Stand-ins that only implement the picker's original reads answer the
    /// edit operations with the server's own refusal shape, so a test never
    /// reaches the network by accident.
    func profilePhotoCatalog(_ credentials: ProfileCredentials) async throws -> ProfilePhotoCatalog {
        ProfilePhotoCatalog(categories: [])
    }

    func household(_ credentials: ProfileCredentials) async throws -> ProfileCollection {
        ProfileCollection(items: [])
    }

    func libraries(_ credentials: ProfileCredentials) async throws -> [UserLibrary] { [] }

    func updateProfile(
        profileID: String, body: ProfileUpdateBody, credentials: ProfileCredentials
    ) async throws -> ProfileRecord {
        throw SiloAPIError.problem(SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/forbidden",
            title: "Forbidden", status: 403, detail: "", instance: ""
        ))
    }

    func deleteProfile(profileID: String, credentials: ProfileCredentials) async throws {
        throw SiloAPIError.problem(SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/forbidden",
            title: "Forbidden", status: 403, detail: "", instance: ""
        ))
    }
}

/// `ProfileCreate`: the profile's display name and, for a child profile,
/// `is_child`.
nonisolated struct CreateProfileBody: Encodable, Equatable, Sendable {
    let name: String
    let isChild: Bool?

    private enum CodingKeys: String, CodingKey {
        case name
        case isChild = "is_child"
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        if let isChild { try container.encode(isChild, forKey: .isChild) }
    }
}

/// The profile operations over the same rules as the rest of the app: redirects
/// refused, a session invalidated when released, and documented entry points.
final class ProfileClient: ProfileListing, @unchecked Sendable {
    private let session: URLSession
    private let diagnostics: SiloDiagnostics

    init(timeoutSeconds: TimeInterval = 20, diagnostics: SiloDiagnostics = .shared) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeoutSeconds
        configuration.timeoutIntervalForResource = timeoutSeconds * 2
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration, delegate: RedirectRefusal(), delegateQueue: nil)
        self.diagnostics = diagnostics
    }

    /// For tests, which answer requests without a network.
    init(session: URLSession, diagnostics: SiloDiagnostics) {
        self.session = session
        self.diagnostics = diagnostics
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    func profiles(_ credentials: ProfileCredentials) async throws -> AccountProfileList {
        var request = makeRequest(
            url: SiloRequestURL.make(entryPoint: .listProfiles, baseURL: credentials.baseURL),
            accessToken: credentials.accessToken
        )
        request.httpMethod = "GET"
        return try await send(
            request, decoding: AccountProfileList.self, credentials: credentials, operationName: "listProfiles"
        )
    }

    func verifyPIN(
        profileID: String,
        pin: String,
        credentials: ProfileCredentials
    ) async throws -> ProfilePINVerification {
        var request = makeRequest(
            url: ProfileRequestURL.verifyPIN(profileID: profileID, baseURL: credentials.baseURL),
            accessToken: credentials.accessToken
        )
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try diagnostics.encodeBody(
            VerifyPINBody(pin: pin),
            method: "POST", url: request.url ?? credentials.baseURL,
            context: .account(baseURL: credentials.baseURL, hasAccessToken: !credentials.accessToken.isEmpty),
            operationName: "verifyProfilePIN"
        )
        return try await send(
            request, decoding: ProfilePINVerification.self, credentials: credentials, operationName: "verifyProfilePIN"
        )
    }

    func createProfile(
        name: String,
        isChild: Bool,
        credentials: ProfileCredentials
    ) async throws -> AccountProfile {
        var request = makeProfiledRequest(
            url: SiloRequestURL.make(entryPoint: .createProfile, baseURL: credentials.baseURL),
            credentials: credentials
        )
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // `ProfileCreate`: the name is required; `is_child` is sent when set.
        request.httpBody = try diagnostics.encodeBody(
            CreateProfileBody(name: name, isChild: isChild ? true : nil),
            method: "POST", url: request.url ?? credentials.baseURL,
            context: .account(baseURL: credentials.baseURL, hasAccessToken: !credentials.accessToken.isEmpty),
            operationName: "createProfile"
        )
        return try await send(
            request, decoding: AccountProfile.self, credentials: credentials, operationName: "createProfile"
        )
    }

    /// `getAvatarCatalog`: the preset profile photos grouped by category, for
    /// the profile editor.
    func profilePhotoCatalog(_ credentials: ProfileCredentials) async throws -> ProfilePhotoCatalog {
        var request = makeProfiledRequest(
            url: SiloRequestURL.make(entryPoint: .profileAvatarCatalog, baseURL: credentials.baseURL),
            credentials: credentials
        )
        request.httpMethod = "GET"
        return try await send(
            request, decoding: ProfilePhotoCatalog.self, credentials: credentials,
            operationName: "getAvatarCatalog"
        )
    }

    func household(_ credentials: ProfileCredentials) async throws -> ProfileCollection {
        let url = SiloRequestURL.make(entryPoint: .listProfiles, baseURL: credentials.baseURL)
        return try await send(
            makeProfiledRequest(url: url, credentials: credentials), decoding: ProfileCollection.self,
            credentials: credentials, operationName: "listProfiles")
    }

    func libraries(_ credentials: ProfileCredentials) async throws -> [UserLibrary] {
        let capabilityURL = SiloRequestURL.make(entryPoint: .userLibrariesCapabilities, baseURL: credentials.baseURL)
        let capability = try await send(
            makeProfiledRequest(url: capabilityURL, credentials: credentials), decoding: UserLibrariesCapability.self,
            credentials: credentials, operationName: "getUserLibrariesCapabilities")
        var url = SiloRequestURL.make(entryPoint: .userLibraries, baseURL: credentials.baseURL)
        if capability.supportsIncludeHidden { url.append(queryItems: [URLQueryItem(name: "include_hidden", value: "true")]) }
        return try await send(
            makeProfiledRequest(url: url, credentials: credentials), decoding: UserLibraryCollection.self,
            credentials: credentials, operationName: "listUserLibraries").items
    }

    /// `updateProfile`: `PATCH /api/v2/profiles/{id}` with the partial body
    /// (`ProfileUpdate`), answered by the updated `Profile`.
    func updateProfile(
        profileID: String,
        body: ProfileUpdateBody,
        credentials: ProfileCredentials
    ) async throws -> ProfileRecord {
        let url = ProfileRequestURL.profile(profileID: profileID, baseURL: credentials.baseURL)
        var request = makeProfiledRequest(url: url, credentials: credentials)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try diagnostics.encodeBody(
            body,
            method: "PATCH", url: url,
            context: .account(baseURL: credentials.baseURL, hasAccessToken: !credentials.accessToken.isEmpty),
            operationName: "updateProfile"
        )
        return try await send(
            request, decoding: ProfileRecord.self, credentials: credentials, operationName: "updateProfile"
        )
    }

    /// `deleteProfile`: `DELETE /api/v2/profiles/{id}`, answering 204. The
    /// server refuses the primary profile and answers 503 while another
    /// profile photo write holds the account's lock.
    func deleteProfile(profileID: String, credentials: ProfileCredentials) async throws {
        let url = ProfileRequestURL.profile(profileID: profileID, baseURL: credentials.baseURL)
        var request = makeProfiledRequest(url: url, credentials: credentials)
        request.httpMethod = "DELETE"
        let context = SiloDiagnosticContext.account(
            baseURL: credentials.baseURL, hasAccessToken: !credentials.accessToken.isEmpty
        )
        let response = try await diagnostics.send(
            request, session: session, context: context, operationName: "deleteProfile"
        )
        guard (200..<300).contains(response.status) else {
            throw diagnostics.httpFailureError(for: response)
        }
        response.exchange.complete(status: response.status, body: response.data, contentType: response.contentType)
    }

    /// The documented body: the PIN alone.
    private struct VerifyPINBody: Encodable {
        let pin: String
    }

    private func makeRequest(url: URL, accessToken: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        SiloClientIdentity.apply(to: &request)
        return request
    }

    /// A request that acts as a profile: `X-Profile-Id`, plus
    /// `X-Profile-Token` when that profile's PIN has been verified.
    private func makeProfiledRequest(url: URL, credentials: ProfileCredentials) -> URLRequest {
        var request = makeRequest(url: url, accessToken: credentials.accessToken)
        if let profileID = credentials.profileID {
            request.setValue(profileID, forHTTPHeaderField: "X-Profile-Id")
        }
        if let profileToken = credentials.profileToken {
            request.setValue(profileToken, forHTTPHeaderField: "X-Profile-Token")
        }
        return request
    }

    private func send<Value: Decodable>(
        _ request: URLRequest, decoding: Value.Type, credentials: ProfileCredentials, operationName: String
    ) async throws -> Value {
        let context = SiloDiagnosticContext.account(
            baseURL: credentials.baseURL, hasAccessToken: !credentials.accessToken.isEmpty
        )
        let response = try await diagnostics.send(
            request, session: session, context: context, operationName: operationName
        )
        switch response.status {
        case 200..<300:
            do {
                let value = try JSONDecoder().decode(Value.self, from: response.data)
                response.exchange.complete(status: response.status, body: response.data, contentType: response.contentType)
                return value
            } catch {
                // The response body is redacted before recording: a PIN
                // response carries a `profile_token`, replaced with
                // `<redacted>` by the diagnostics.
                response.exchange.completeDecodingFailure(
                    status: response.status, body: response.data, error: error, contentType: response.contentType
                )
                throw SiloAPIError.decodingFailed(
                    statusCode: response.status,
                    detail: SiloDiagnosticExchange.describe(decodingError: error)
                )
            }
        default:
            throw diagnostics.httpFailureError(for: response)
        }
    }
}
