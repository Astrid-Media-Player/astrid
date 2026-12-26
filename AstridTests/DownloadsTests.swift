//
//  DownloadsTests.swift
//  AstridTests
//
//  Downloads: the documented `getDownloadCapability` read, the policy that
//  interprets it for a profile and an item, when it is read again, and what
//  crosses the bridge.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

/// The official contract fixture `contracts/api/v2/fixtures/download_capability.json`
/// from https://github.com/Silo-Server/silo-server (inspected 2026-12-23 at bbc1ae08).
private let officialCapabilityFixture = Data(#"""
{
  "revision": "320314e115aea81028873c8f40b8929eb63c75e2b740032428b746a34aafa2af",
  "state": "available",
  "allowed": true,
  "bounded_creation": true,
  "subscription_mutations": true,
  "bounded_subscription_sync": true,
  "subscription_reads": true,
  "bounded_manifests": true,
  "file_delivery": false,
  "enabled": true,
  "download_allowed": true,
  "proxy_delivery": false,
  "ordered_status": true,
  "quality_presets": ["original", "10mbps", "2mbps"],
  "quality_options": [
    { "preset": "original" },
    { "preset": "10mbps", "bitrate_kbps": 10000, "max_height": 1080 },
    { "preset": "2mbps", "bitrate_kbps": 2000, "max_height": 720 }
  ],
  "transcode_enabled": true,
  "transcode_user_allowed": true,
  "season_download": false,
  "series_monitoring": false,
  "monitoring_modes": [],
  "bulk_quality": true,
  "monitor_quality": true,
  "batch_version": true,
  "preparation_progress": true,
  "direct_download_links": false,
  "prepare_again": true,
  "revoked_removes_local": true
}
"""#.utf8)

@Suite("Downloads capability")
struct DownloadsCapabilityTests {
    @Test
    func entryPointIsTheDocumentedPath() {
        #expect(SiloAPIEntryPoint.downloadCapability.path == "/api/v2/capabilities/downloads")
    }

    @Test
    func decodesTheOfficialContractFixture() throws {
        let capability = try JSONDecoder().decode(DownloadCapability.self, from: officialCapabilityFixture)
        #expect(capability.state == "available")
        #expect(capability.enabled == true)
        #expect(capability.downloadAllowed == true)
        #expect(capability.allowed == true)
        #expect(capability.qualityPresets == ["original", "10mbps", "2mbps"])
        #expect(capability.seasonDownload == false)
        #expect(capability.seriesMonitoring == false)
        #expect(capability.fileDelivery == false)
        #expect(capability.qualityOptions?[1] == DownloadQualityOption(
            preset: "10mbps", bitrateKbps: 10000, maxHeight: 1080
        ))
        #expect(capability.monitoringModes == [])
        #expect(capability.batchVersion == true)
        #expect(capability.boundedCreation == true)
        #expect(capability.boundedManifests == true)
        #expect(capability.revision == "320314e115aea81028873c8f40b8929eb63c75e2b740032428b746a34aafa2af")
    }

    @Test
    func toleratesUnknownAndMissingFutureMembers() throws {
        let data = Data(#"{"enabled": false, "state": "disabled", "future_flag": {"nested": true}}"#.utf8)
        let capability = try JSONDecoder().decode(DownloadCapability.self, from: data)
        #expect(capability.enabled == false)
        #expect(capability.state == "disabled")
        #expect(capability.allowed == nil)
        #expect(capability.qualityPresets == nil)
    }

    /// `getDownloadCapability` is an authenticated, profile-scoped read: the
    /// request goes to the documented path with the profile header.
    @Test
    func theClientReadsTheCapabilityForTheActingProfile() async throws {
        let response = SiloStubResponse(
            status: 200, headers: ["Content-Type": "application/json"], body: officialCapabilityFixture
        )
        let request = try await WireRecorder.capture(response: response) { client, scope in
            let capability = try await client.downloadCapability(scope)
            #expect(capability.allowed == true)
            #expect(capability.qualityPresets == ["original", "10mbps", "2mbps"])
        }
        #expect(request.method == "GET")
        #expect(request.url.path == "/api/v2/capabilities/downloads")
        #expect(request.header("X-Profile-Id") == "p-owner")
        #expect(request.header("Authorization") == "Bearer token")
    }
}

/// A server that offers everything, for tests to take members away from.
private func fullCapability(_ change: (inout DownloadCapability) -> Void = { _ in }) -> DownloadCapability {
    var capability = DownloadCapability(
        state: "available", enabled: true, downloadAllowed: true, allowed: true,
        qualityPresets: ["original", "10mbps"],
        qualityOptions: [
            DownloadQualityOption(preset: "original"),
            DownloadQualityOption(preset: "10mbps", bitrateKbps: 10000, maxHeight: 1080)
        ],
        seasonDownload: true, bulkQuality: true, batchVersion: true,
        seriesMonitoring: true, monitoringModes: ["all"],
        subscriptionReads: true, subscriptionMutations: true,
        boundedCreation: true, fileDelivery: true
    )
    change(&capability)
    return capability
}

private let movie = DownloadSubject(target: .movie(contentID: "movie:heat"), hasMediaFile: true)
private let season = DownloadSubject(target: .season(seriesID: "series:1", seasonNumber: 1), hasMediaFile: nil)
private let series = DownloadSubject(target: .series(seriesID: "series:1"), hasMediaFile: true)

@Suite("Download policy")
struct DownloadPolicyTests {
    /// Every combination of the server switch, account permission, effective
    /// answer and preset list: only all four together offer a download.
    @Test
    func onlyTheFullPermissionCombinationIsAllowed() {
        for bits in 0..<16 {
            let capability = fullCapability {
                $0.enabled = bits & 1 != 0
                $0.downloadAllowed = bits & 2 != 0
                $0.allowed = bits & 4 != 0
                if bits & 8 == 0 { $0.qualityPresets = [] }
            }
            let policy = DownloadPolicy(capability: capability)
            let expected: DownloadRefusal? = bits == 15 ? nil : bits & 1 == 0 ? .serverDisabled : .accountNotAllowed
            #expect(policy.refusal == expected, "combination \(bits)")
            #expect(policy.eligibility(for: movie).isEligible == (bits == 15), "combination \(bits)")
            #expect(policy.qualities.isEmpty == (bits != 15), "combination \(bits)")
        }
    }

    @Test(arguments: [
        ("disabled", DownloadRefusal.serverDisabled), ("not_configured", .serverDisabled),
        ("unsupported", .unsupported), ("something_new", .error), (nil, .error)
    ] as [(String?, DownloadRefusal)])
    func aStateOtherThanAvailableIsRefusedWhateverTheFlagsSay(state: String?, refusal: DownloadRefusal) {
        let policy = DownloadPolicy(capability: fullCapability { $0.state = state })
        #expect(policy.refusal == refusal)
        #expect(policy.eligibility(for: movie).refusal == refusal)
    }

    @Test
    func missingMembersAreRefused() {
        #expect(DownloadPolicy(capability: DownloadCapability(state: "available")).refusal == .serverDisabled)
        #expect(DownloadPolicy(capability: fullCapability { $0.allowed = nil }).refusal == .accountNotAllowed)
        #expect(DownloadPolicy(capability: fullCapability { $0.qualityPresets = nil }).refusal == .accountNotAllowed)
    }

    /// Demo mode: the account is permitted but the effective answer is no.
    @Test
    func theEffectiveAnswerOverridesTheAccountPermission() {
        let policy = DownloadPolicy(capability: fullCapability { $0.allowed = false })
        #expect(policy.eligibility(for: movie).refusal == .accountNotAllowed)
    }

    @Test
    func creationAndDeliveryAreBothNeeded() {
        for capability in [fullCapability { $0.fileDelivery = false }, fullCapability { $0.boundedCreation = nil }] {
            let policy = DownloadPolicy(capability: capability)
            #expect(policy.refusal == nil)
            #expect(policy.eligibility(for: movie).refusal == .operationUnavailable)
            #expect(policy.eligibility(for: season).refusal == .operationUnavailable)
        }
    }

    @Test
    func batchesFollowTheSeasonFlagAndSingleTitlesDoNot() {
        let policy = DownloadPolicy(capability: fullCapability { $0.seasonDownload = false })
        #expect(policy.eligibility(for: movie).isEligible)
        #expect(policy.eligibility(for: season).refusal == .operationUnavailable)
        #expect(policy.eligibility(for: series).refusal == .operationUnavailable)
    }

    @Test
    func batchesWithoutBulkQualityOfferOnlyTheOriginal() {
        let policy = DownloadPolicy(capability: fullCapability {
            $0.bulkQuality = false
            $0.batchVersion = false
        })
        #expect(policy.eligibility(for: movie).qualities.map(\.preset) == ["original", "10mbps"])
        #expect(policy.eligibility(for: movie).acceptsVersion)
        #expect(policy.eligibility(for: season).qualities.map(\.preset) == ["original"])
        #expect(!policy.eligibility(for: season).acceptsVersion)
    }

    /// The preset list decides; an option the list does not name is not offered.
    @Test
    func presetsAreAuthoritativeOverOptions() {
        let policy = DownloadPolicy(capability: fullCapability { $0.qualityPresets = ["original", "2mbps"] })
        #expect(policy.qualities == [DownloadQualityOption(preset: "original"), DownloadQualityOption(preset: "2mbps")])
    }

    @Test
    func aSingleItemNeedsAKnownFileAndABatchOnlyNeedsNotToBeEmpty() {
        let policy = DownloadPolicy(capability: fullCapability())
        let target = DownloadTarget.episode(seriesID: "series:1", episodeID: "episode:1")
        #expect(policy.eligibility(for: DownloadSubject(target: target, hasMediaFile: false)).refusal == .noFile)
        #expect(policy.eligibility(for: DownloadSubject(target: target, hasMediaFile: nil)).refusal == .unknown)
        #expect(policy.eligibility(for: DownloadSubject(target: target, hasMediaFile: true)).isEligible)
        #expect(policy.eligibility(for: season).isEligible)
        #expect(policy.eligibility(for: DownloadSubject(target: season.target, hasMediaFile: false)).refusal == .noFile)
    }

    @Test
    func monitoringNeedsItsOperationsAndModes() {
        #expect(DownloadPolicy(capability: fullCapability()).canMonitorSeries)
        #expect(!DownloadPolicy(capability: fullCapability { $0.subscriptionMutations = false }).canMonitorSeries)
        #expect(!DownloadPolicy(capability: fullCapability { $0.monitoringModes = [] }).canMonitorSeries)
        #expect(!DownloadPolicy(capability: fullCapability { $0.allowed = false }).canMonitorSeries)
    }
}

/// Answers capability reads from a script, holding them when asked so a test
/// can change the session while a read is in flight.
private actor ScriptedDownloadReader: DownloadCapabilityReading {
    private var answers: [Result<DownloadCapability, SiloAPIError>]
    private(set) var profiles: [String] = []
    private var isHeld = false
    private var held: CheckedContinuation<Void, Never>?
    private var arrival: CheckedContinuation<Void, Never>?

    init(_ answers: Result<DownloadCapability, SiloAPIError>...) { self.answers = answers }

    func hold() { isHeld = true }

    func waitForRead() async {
        if held == nil { await withCheckedContinuation { arrival = $0 } }
    }

    func release() {
        isHeld = false
        held?.resume()
        held = nil
    }

    func downloadCapability(_ scope: ProfileScope) async throws -> DownloadCapability {
        profiles.append(scope.profileID)
        let answer = answers.count > 1 ? answers.removeFirst() : answers[0]
        if isHeld {
            await withCheckedContinuation {
                held = $0
                arrival?.resume()
                arrival = nil
            }
        }
        return try answer.get()
    }
}

private func problem(_ status: Int) -> SiloAPIError {
    .problem(SiloProblem(
        type: "https://siloserver.org/docs/api/v2/problems/test",
        title: "Refused", status: status, detail: "refused", instance: "urn:silo:request:1"
    ))
}

private let offline = SiloAPIError.network(URLError(.cannotConnectToHost))

@Suite("Download capability model")
@MainActor
struct DownloadCapabilityModelTests {
    private func makeModel(_ reader: ScriptedDownloadReader) throws -> DownloadCapabilityModel {
        let base = try #require(URL(string: "http://10.0.0.2:8090"))
        return DownloadCapabilityModel(reader: reader) {
            ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
        }
    }

    @Test
    func changesInBothDirectionsAreAppliedAndAnnouncedOnce() async throws {
        let denied = fullCapability { $0.allowed = false }
        let model = try makeModel(ScriptedDownloadReader(
            .success(fullCapability()), .success(fullCapability()), .success(denied), .success(fullCapability())
        ))
        var changes = 0
        model.onChange = { _ in changes += 1 }
        #expect(await model.eligibility(for: movie).isEligible)
        await model.refresh()
        #expect(changes == 1)
        await model.refresh()
        #expect(await model.eligibility(for: movie).refusal == .accountNotAllowed)
        await model.refresh()
        #expect(await model.eligibility(for: movie).isEligible)
        #expect(changes == 3)
    }

    /// A permission that can no longer be confirmed is not offered.
    @Test(arguments: [offline, problem(401), problem(403), problem(500), problem(503)])
    func aFailedReadWithdrawsAnEarlierYes(error: SiloAPIError) async throws {
        let model = try makeModel(ScriptedDownloadReader(.success(fullCapability()), .failure(error)))
        await model.refresh()
        await model.refresh()
        #expect(await model.eligibility(for: movie).refusal == .error)
    }

    @Test(arguments: [404, 501])
    func aServerWithoutTheDocumentIsUnsupported(status: Int) async throws {
        let model = try makeModel(ScriptedDownloadReader(.failure(problem(status))))
        #expect(await model.eligibility(for: movie).refusal == .unsupported)
    }

    @Test
    func aFailureIsReadAgainWhenNextNeeded() async throws {
        let model = try makeModel(ScriptedDownloadReader(.failure(offline), .success(fullCapability())))
        await model.refresh()
        #expect(await model.eligibility(for: movie).isEligible)
    }

    @Test
    func aSignedOutSessionIsRefusedWithoutARequest() async {
        let reader = ScriptedDownloadReader(.success(fullCapability()))
        let model = DownloadCapabilityModel(reader: reader) { nil }
        #expect(await model.eligibility(for: movie).refusal == .error)
        #expect(await reader.profiles.isEmpty)
    }

    /// A change noticed during a read must not settle on the older answer.
    @Test
    func aRefreshDuringAReadRunsItAgainAndEveryCallerGetsTheLastAnswer() async throws {
        let reader = ScriptedDownloadReader(
            .success(fullCapability()), .success(fullCapability { $0.allowed = false })
        )
        let model = try makeModel(reader)
        var states: [DownloadCapabilityModel.State] = []
        model.onChange = { states.append($0) }
        await reader.hold()
        let first = Task { await model.refresh() }
        await reader.waitForRead()
        let second = Task { await model.refresh() }
        await Task.yield()
        await reader.release()
        let expected = DownloadCapabilityModel.State.known(
            DownloadPolicy(capability: fullCapability { $0.allowed = false })
        )
        #expect(await first.value == expected)
        #expect(await second.value == expected)
        #expect(states == [expected])
        #expect(await reader.profiles.count == 2)
    }

    @Test
    func retiringForgetsTheAnswerAndDropsALateOne() async throws {
        let reader = ScriptedDownloadReader(.success(fullCapability()))
        let model = try makeModel(reader)
        await model.refresh()
        await reader.hold()
        let late = Task { await model.refresh() }
        await reader.waitForRead()
        model.retire()
        #expect(model.state == .unknown)
        await reader.release()
        #expect(await late.value == .unknown)
        #expect(await model.eligibility(for: movie).refusal == .unknown)
        #expect(await reader.profiles.count == 2)
    }
}
