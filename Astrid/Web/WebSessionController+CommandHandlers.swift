//
//  WebSessionController+CommandHandlers.swift
//  Astrid
//
//  Command payload validation and the connection / sign-in / profile handlers
//  for the session controller. Split out of WebSessionController+Commands.swift
//  so each file stays within the lint file-length limit.
//

import AppKit
import Foundation
import Observation
import SwiftData

extension WebSessionController {

    // MARK: - Payload validation

    static func validateObject(
        _ payload: [String: WebJSON]?, allowed: Set<String>
    ) throws -> [String: WebJSON] {
        if payload == nil, allowed.isEmpty { return [:] }
        guard let payload else {
            throw WebBridgeError.invalidPayload("payload must be a JSON object")
        }
        let unknown = payload.keys.filter { !allowed.contains($0) }.sorted()
        if !unknown.isEmpty {
            throw WebBridgeError.invalidPayload(
                "unknown payload field\(unknown.count == 1 ? "" : "s"): \(unknown.joined(separator: ", "))")
        }
        return payload
    }

    static func requireObject(
        _ payload: [String: WebJSON]?, allowed: Set<String>
    ) throws -> [String: WebJSON] {
        try validateObject(payload, allowed: allowed)
    }

    static func stringField(_ fields: [String: WebJSON], _ name: String) throws -> String {
        guard let value = fields[name]?.stringValue, !value.isEmpty else {
            throw WebBridgeError.invalidPayload("\"\(name)\" must be a non-empty string")
        }
        return value
    }

    static func doubleField(_ fields: [String: WebJSON], _ name: String) throws -> Double {
        guard let value = fields[name] else {
            throw WebBridgeError.invalidPayload("missing \"\(name)\"")
        }
        switch value {
        case .number(let number): return number
        case .string(let string): if let number = Double(string) { return number }
        default: break
        }
        throw WebBridgeError.invalidPayload("\"\(name)\" must be a number")
    }

    static func intField(_ fields: [String: WebJSON], _ name: String) throws -> Int {
        guard let value = fields[name] else {
            throw WebBridgeError.invalidPayload("missing \"\(name)\"")
        }
        switch value {
        case .number(let number): if let whole = Int(exactly: number.rounded(.towardZero)) { return whole }
        case .string(let string): if let number = Int(string) { return number }
        default: break
        }
        throw WebBridgeError.invalidPayload("\"\(name)\" must be a number")
    }

    static func boolField(_ fields: [String: WebJSON], _ name: String) throws -> Bool {
        guard let value = fields[name]?.boolValue() else {
            throw WebBridgeError.invalidPayload("\"\(name)\" must be a boolean")
        }
        return value
    }

    // MARK: - Connection handlers

    func emptyConnectionModel() -> ServerConnectionModel {
        ServerConnectionModel()
    }

    func handleConnectPreview(_ payload: [String: WebJSON]?) throws -> WebConnectionState {
        let input = try Self.connectionInput(payload)
        guard let model = connectionModel else { throw WebBridgeError(.internalError, "not on the connection screen") }
        model.input = input
        model.refreshPreview()
        return connectionState(model)
    }

    func handleConnect(_ payload: [String: WebJSON]?) throws -> WebConnectionState {
        let input = try Self.connectionInput(payload)
        guard let model = connectionModel else { throw WebBridgeError(.internalError, "not on the connection screen") }
        model.input = input
        model.refreshPreview()
        model.connect(modelContext: modelContext)
        return connectionState(model)
    }

    static func connectionInput(_ payload: [String: WebJSON]?) throws -> ServerAddressFormatter.Input {
        let fields = try requireObject(payload, allowed: ["address", "transport", "port"])
        // A blank address is for the connection model to explain.
        guard let address = fields["address"]?.stringValue else {
            throw WebBridgeError.invalidPayload("\"address\" must be a string")
        }
        let transportRaw = fields["transport"]?.stringValue ?? "auto"
        let transport: ServerProtocol = switch transportRaw {
        case "https": .https
        case "http": .http
        default: .auto
        }
        let port = fields["port"]?.stringValue ?? ""
        return ServerAddressFormatter.Input(address: address, transport: transport, port: port)
    }

    // MARK: - Sign-in handlers

    func emptySignInModel() -> SignInModel {
        SignInModel(
            flow: SignInFlow(client: AuthenticationClient(), openBrowser: SystemBrowser.open),
            baseURL: savedServer?.baseURL ?? Self.fallbackBaseURL,
            serverID: savedServer?.serverID
        )
    }

    func handleSignInStart(_ payload: [String: WebJSON]?) async throws -> WebSignInState {
        if let method = payload?["method"]?.stringValue, let model = signInModel {
            switch method {
            case "password":
                let fields = try Self.requireObject(payload, allowed: ["method", "username", "password", "provider"])
                let provider = fields["provider"]?.stringValue
                guard provider == nil || model.offer?.credentialProviders.contains(where: { $0.id == provider }) == true else {
                    throw WebBridgeError.invalidPayload("no such sign-in provider")
                }
                model.passwordLogin(
                    username: try Self.stringField(fields, "username"),
                    password: try Self.stringField(fields, "password"), provider: provider)
            case "resetPassword":
                let fields = try Self.requireObject(payload, allowed: ["method", "username"])
                guard await model.requestPasswordReset(login: try Self.stringField(fields, "username")) else {
                    throw WebBridgeError(.internalError, L10n.string("The reset email could not be requested. Try again."))
                }
            case "device":
                _ = try Self.validateObject(payload, allowed: ["method"])
                model.deviceLogin()
            case "retry":
                _ = try Self.validateObject(payload, allowed: ["method"])
                await model.retry()
            default: throw WebBridgeError.invalidPayload("Unknown sign-in method")
            }
            reconcile()
            return Self.signInState(model)
        }
        let fields = try Self.requireObject(payload, allowed: ["providerID"])
        let providerID = try Self.stringField(fields, "providerID")
        guard let model = signInModel else { throw WebBridgeError(.internalError, "not on the sign-in screen") }
        guard let provider = model.offer?.providers.first(where: { $0.id == providerID }) else {
            throw WebBridgeError.invalidPayload("no such sign-in provider \"\(providerID)\"")
        }
        await model.begin(provider: provider)
        reconcile()
        return Self.signInState(model)
    }

    func signOut() async {
        let model = signInModel
        let departingPicker = profileModel
        await model?.signOut { [weak self] url in
            self?.openExternal(url)
        }
        guard signInModel === model else { return }
        profileModel = nil
        forgetRememberedProfile()
        await departingPicker?.photoCache.retain([])
        if let baseURL = model?.baseURL { await artworkPipeline.removeCache(forServer: baseURL) }
        homeModel = nil
        didResumeProfile = false
        clearPageCaches()
        // No profile remains: the interface follows the device language again.
        resetAppLanguageToDevice()
        reconcile()
        // The home and picker callers unmount on sign-out. The new sign-in
        // screen needs its own final event even if it mounted while loading.
        emitSignInChanged()
    }

    // MARK: - Profile handlers

    func emptyProfileModel() -> ProfilePickerModel {
        ProfilePickerModel(
            client: ProfileClient(),
            baseURL: savedServer?.baseURL ?? Self.fallbackBaseURL,
            accountName: "",
            accessToken: { nil },
            endSession: { _ in }
        )
    }

    func handleProfileList(_ payload: [String: WebJSON]?) async throws -> WebProfilePickerState {
        _ = try Self.requireObject(payload, allowed: [])
        guard let model = profileModel else { throw WebBridgeError(.internalError, "not on the profile picker") }
        if model.activeProfileID != nil, model.stage == .choosing {
            // Switching back to the household is a chance to see changes from other clients.
            await model.refreshProfilesInBackground()
        } else {
            await model.load()
        }
        if profileModel === model, model.serverUnreachable {
            startWatchingAvailability()
            _ = await interruption.monitor?.checkNow(reportFailure: true)
        }
        // Avoid a second round of token refresh and photo requests after failure.
        if model.listLoadFailed { return profileState(model) }
        // Resolve the remembered choice before answering the picker. Returning
        // "choosing" first would flash the grid on the way to Home.
        if profileModel === model, !didResumeProfile, model.stage == .choosing, !model.profiles.isEmpty {
            didResumeProfile = true
            await model.resumeRememberedProfile(savedServer?.rememberedProfileID)
        }
        // A profile already selected (an offline launch entered the remembered
        // profile) leaves the picker: nothing on it is needed any more.
        if case .selected = model.stage {
            reconcile()
            return profileState(model)
        }
        await model.loadProfilePhotoCatalog()
        reconcile()
        return profileState(model)
    }

    /// `profile.create`: adds a household profile (name, optional child flag)
    /// and answers the picker state with the new profile in the list.
    func handleProfileCreate(_ payload: [String: WebJSON]?) async throws -> WebProfilePickerState {
        let fields = try Self.requireObject(payload, allowed: ["name", "isChild"])
        let name = try Self.stringField(fields, "name")
        let isChild = fields["isChild"]?.boolValue() ?? false
        guard let model = profileModel else { throw WebBridgeError(.internalError, "not on the profile picker") }
        await model.createProfile(name: name, isChild: isChild)
        reconcile()
        return profileState(model)
    }

    func handleProfileSelect(_ payload: [String: WebJSON]?) async throws -> WebProfilePickerState {
        let fields = try Self.requireObject(payload, allowed: ["profileID"])
        let profileID = try Self.stringField(fields, "profileID")
        guard let model = profileModel else { throw WebBridgeError(.internalError, "not on the profile picker") }
        guard let profile = model.profiles.first(where: { $0.id == profileID }) else {
            throw WebBridgeError.invalidPayload("no such profile \"\(profileID)\"")
        }
        await model.choose(profile)
        reconcile()
        return profileState(model)
    }

    func handleProfileSubmitPIN(_ payload: [String: WebJSON]?) async throws -> WebProfilePickerState {
        let fields = try Self.requireObject(payload, allowed: ["pin"])
        let pin = fields["pin"]?.stringValue ?? ""
        guard let model = profileModel else { throw WebBridgeError(.internalError, "not on the profile picker") }
        model.updatePIN(pin)
        await model.submitPIN()
        reconcile()
        return profileState(model)
    }

    /// `profile.update`: edits one household profile (`updateProfile`): its
    /// name, child flag, PIN (set or clear), preset profile photo and/or
    /// restrictions. Each member
    /// is optional; absent members stay unchanged. Answers the picker state
    /// carrying the server's list and any refusal in `errorMessage`.
    func handleProfileUpdate(_ payload: [String: WebJSON]?) async throws -> WebProfilePickerState {
        let fields = try Self.requireObject(payload, allowed: Self.profileRestrictionFields.union(
            ["profileID", "name", "isChild", "pin", "profilePhotoPreset"]))
        let profileID = try Self.stringField(fields, "profileID")
        guard let model = profileModel else { throw WebBridgeError(.internalError, "not on the profile picker") }
        guard let profile = model.profiles.first(where: { $0.id == profileID }) else {
            throw WebBridgeError.invalidPayload("no such profile \"\(profileID)\"")
        }
        let name = fields["name"]?.stringValue
        let isChild = fields["isChild"]?.boolValue()
        // `"pin": null` removes the PIN; a string sets a new one.
        var clearPIN = false
        var pin: String?
        if let raw = fields["pin"] {
            switch raw {
            case .null: clearPIN = true
            case .string(let value): pin = value
            default: throw WebBridgeError.invalidPayload("\"pin\" must be a string or null")
            }
        }
        // `"profilePhotoPreset": null` clears the profile photo; a string
        // picks a preset.
        var profilePhotoPreset: String??
        if let raw = fields["profilePhotoPreset"] {
            switch raw {
            case .null: profilePhotoPreset = .some(nil)
            case .string(let value): profilePhotoPreset = .some(.some(value))
            default: throw WebBridgeError.invalidPayload("\"profilePhotoPreset\" must be a string or null")
            }
        }
        await model.updateProfile(
            profile, name: name, isChild: isChild, pin: pin, clearPIN: clearPIN,
            profilePhotoPreset: profilePhotoPreset, restrictions: try Self.profileRestrictions(from: fields)
        )
        reconcile()
        return profileState(model)
    }

    /// `profile.submitManagerPIN`: checks the primary profile's PIN
    /// (`verifyProfilePIN`) and keeps the proof for the household writes that
    /// follow (creating, editing or deleting a profile).
    func handleProfileSubmitManagerPIN(_ payload: [String: WebJSON]?) async throws -> WebProfilePickerState {
        let fields = try Self.requireObject(payload, allowed: ["pin"])
        let pin = fields["pin"]?.stringValue ?? ""
        guard let model = profileModel else { throw WebBridgeError(.internalError, "not on the profile picker") }
        model.updateManagerPIN(pin)
        await model.submitManagerPIN()
        reconcile()
        return profileState(model)
    }

    /// `profile.delete`: removes a household profile (`deleteProfile`). The
    /// server's primary profile cannot be deleted, and the household keeps at
    /// least one profile; the refusal is reported in `errorMessage`.
    func handleProfileDelete(_ payload: [String: WebJSON]?) async throws -> WebProfilePickerState {
        let fields = try Self.requireObject(payload, allowed: ["profileID"])
        let profileID = try Self.stringField(fields, "profileID")
        guard let model = profileModel else { throw WebBridgeError(.internalError, "not on the profile picker") }
        guard let profile = model.profiles.first(where: { $0.id == profileID }) else {
            throw WebBridgeError.invalidPayload("no such profile \"\(profileID)\"")
        }
        await model.deleteProfile(profile)
        reconcile()
        return profileState(model)
    }

}
