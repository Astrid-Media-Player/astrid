//
//  InputFailureTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// Which field a refusal belongs to, and what the person is told. The problem
/// documents follow Silo's `contracts/api/v2/fixtures`.
@MainActor
struct InputFailureTests {
    private func problem(
        _ code: String, status: Int, detail: String = "", errors: [ProblemError] = []
    ) -> SiloAPIError {
        .problem(SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/\(code)",
            title: "Refused", status: status, detail: detail, instance: "", errors: errors))
    }

    /// `change_password_current_password_incorrect.json`
    private var wrongCurrentPassword: SiloAPIError {
        problem("validation_failed", status: 422, detail: "Current password is incorrect.", errors: [
            ProblemError(location: "body.current_password", code: "invalid", detail: "Current password is incorrect.")
        ])
    }

    @Test
    func aWrongCurrentPasswordCrossesTheBridgeWithItsField() {
        let error = WebBridgeError(describing: wrongCurrentPassword)
        #expect(error.message == "Incorrect password. Please try again.")
        #expect(error.fields == [.currentPassword])
        #expect(WebBridgeResponse.failure(id: "r1", error: error).json == .object([
            "id": .string("r1"), "ok": .bool(false),
            "error": .object([
                "code": .string("internal_error"), "message": .string(error.message),
                "fields": .array([.string("currentPassword")])
            ])
        ]))
    }

    @Test
    func aPolicyRefusalKeepsSilosSentenceWithoutItsLocationOrCode() {
        let error = WebBridgeError(describing: problem("validation_failed", status: 422, errors: [
            ProblemError(location: "body.new_password", code: "password_too_short", detail: "Use at least 12 characters.")
        ]))
        #expect(error.message == "Use at least 12 characters.")
        #expect(error.fields == [.newPassword])
    }

    @Test
    func failuresThatNameNoFieldBelongToTheForm() {
        let limited = WebBridgeError(describing: problem("rate_limited", status: 429, detail: "Try again in 30 seconds."))
        #expect(limited.message == "Try again in 30 seconds.")
        #expect(limited.fields == nil)

        let offline = WebBridgeError(describing: SiloAPIError.network(URLError(.cannotConnectToHost)))
        #expect(offline.message.contains("Check that the server is running"))
        #expect(offline.fields == nil)
    }

    /// `login_invalid_credentials.json` answers `invalid_token` with a 401.
    @Test
    func refusedCredentialsMarkBothFieldsWithoutSayingWhichWasWrong() async {
        let model = await signIn(failing: problem(
            "invalid_token", status: 401, detail: "Invalid username or password."))
        #expect(model.stage == .ready)
        #expect(model.errorMessage == "Incorrect username or password. Please try again.")
        #expect(model.inputFailure?.fields == [.username, .password])
        #expect(WebSessionController.signInState(model).errorFields == [.username, .password])
    }

    @Test
    func aServerOrConnectionFailureNeverBlamesTheCredentials() async {
        for failure in [problem("internal_error", status: 500), .network(URLError(.cannotConnectToHost))] {
            let model = await signIn(failing: failure)
            #expect(model.errorMessage?.isEmpty == false)
            #expect(model.errorMessage?.contains("account") == false)
            #expect(model.inputFailure?.fields == [])
        }
    }

    @Test
    func onlyFailuresTheAddressCanCauseMarkIt() throws {
        let url = try #require(URL(string: "http://silo.test"))
        func fields(_ failure: SiloAPIError) -> [InputField] {
            ServerConnectionMessage.failure(for: .connectionFailed(url: url, failure: failure)).fields
        }
        #expect(fields(.network(URLError(.cannotFindHost))) == [.address])
        #expect(fields(.malformedProblem(statusCode: 404)) == [.address])
        #expect(fields(.network(URLError(.timedOut))) == [])
        #expect(fields(problem("internal_error", status: 500)) == [])
    }

    @Test
    func aPINTheUnlockPromptCouldNotAcceptIsRefused() {
        #expect(ProfilePINFormat.accepts("1234"))
        for pin in ["", "123", "12345", "12a4", "١٢٣٤"] { #expect(!ProfilePINFormat.accepts(pin)) }
        #expect(InputFailure.invalidPIN.message == "Use a PIN of 4 digits.")
        #expect(InputFailure.invalidPIN.fields == [.pin])
    }

    private func signIn(failing error: SiloAPIError) async -> SignInModel {
        let model = SignInModel(
            flow: SignInFlow(client: StubAuthenticator(loginError: error), openBrowser: { _ in true }),
            baseURL: URL(fileURLWithPath: "/"), serverID: "s", store: StubCredentialStore())
        await model.loadOffer()
        await withCheckedContinuation { done in
            var finished = false
            model.onChange = {
                guard !finished, model.stage == .ready else { return }
                finished = true
                done.resume()
            }
            model.passwordLogin(username: "laura", password: "wrong")
        }
        return model
    }
}
