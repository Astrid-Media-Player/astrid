import Foundation
import Testing

@testable import Astrid

@MainActor
struct DeviceLoginTests {
    @Test
    func keepsTheOriginalRequestWhileTheApproverSignsIn() async throws {
        let start = try JSONDecoder().decode(DeviceStart.self, from: SiloContractFixture.deviceStart.data())
        let approved = try JSONDecoder().decode(DevicePoll.self, from: SiloContractFixture.deviceApproval.data())
        let base = try #require(URL(string: "http://server.local:8090"))
        let client = ApprovalClient(start: start, approved: approved)
        let login = DeviceLogin(client: client, baseURL: base, canCancel: true, wait: { _ in })
        var prompts: [DevicePrompt] = []
        let session = try await login.run { prompts.append($0) }

        #expect(session == approved.tokens)
        #expect(await client.starts == 1)
        #expect(await client.polls == [base, base, base])
        #expect(prompts.map(\.opened) == [false, true])
        for prompt in prompts {
            #expect(prompt.address == "https://silo.example.test/activate")
            #expect(prompt.activationURL == "https://silo.example.test/activate?code=48217730")
            #expect(prompt.code == "4821 7730")
            let payload = try JSONEncoder().encode(prompt)
            let json = try #require(String(data: payload, encoding: .utf8))
            #expect(!json.contains(start.secret))
        }
    }

    @Test
    func respectsServerBackoffAndStopsAtCancellation() async throws {
        let start = try JSONDecoder().decode(DeviceStart.self, from: SiloContractFixture.deviceStart.data())
        let approved = try JSONDecoder().decode(DevicePoll.self, from: SiloContractFixture.deviceApproval.data())
        let client = ApprovalClient(start: start, approved: approved, rateLimited: true)
        var delays: [Duration] = []
        let login = DeviceLogin(client: client, baseURL: start.address, canCancel: false) { duration in
            delays.append(duration)
            if delays.count == 2 { throw CancellationError() }
        }
        await #expect(throws: CancellationError.self) { _ = try await login.run { _ in } }
        #expect(delays == [.seconds(start.interval), .seconds(45)])
        #expect(await client.polls.count == 1)
    }

    @Test(arguments: [
        "https://other.test/activate?code=48217730",
        "https://silo.example.test/activate?code=00000000",
        "https://silo.example.test/activate?code=48217730&next=other",
        "https://silo.example.test/other?code=48217730"
    ])
    func rejectsMismatchedActivationLinks(_ link: String) throws {
        let address = try #require(URL(string: "https://silo.example.test/activate"))
        let complete = try #require(URL(string: link))
        let start = DeviceStart(secret: "dev-1", code: "4821-7730", address: address,
                                completeAddress: complete, lifetime: 900, interval: 5)
        #expect(throws: DeviceFailure.invalid) { try DevicePrompt(start: start) }
    }
}

private actor ApprovalClient: InteractiveLogin {
    let start: DeviceStart
    let approved: DevicePoll
    private(set) var starts = 0
    private(set) var polls: [URL] = []

    let rateLimited: Bool

    init(start: DeviceStart, approved: DevicePoll, rateLimited: Bool = false) {
        self.rateLimited = rateLimited
        self.start = start
        self.approved = approved
    }

    func startDevice(baseURL: URL) async throws -> DeviceStart {
        starts += 1
        return start
    }

    func pollDevice(_ code: String, baseURL: URL) async throws -> DevicePoll {
        guard code == start.secret else { throw DeviceFailure.invalid }
        polls.append(baseURL)
        if rateLimited { throw DevicePollLimit(seconds: 45) }
        if polls.count >= 3 { return approved }
        return DevicePoll(status: "pending", tokens: nil, delay: 5, expiry: nil, opened: polls.count == 2)
    }
}
