//
//  LiveTVModelTests.swift
//  AstridTests
//
//  The profile's TV for one session: what it keeps when reads fail, and how a
//  guide the server cuts short is completed.
//

import Foundation
import Testing

@testable import Astrid

@Suite("Live TV model") @MainActor
struct LiveTVModelTests {
    private let client = LiveTVTestClient()

    private func makeModel() -> LiveTVModel {
        LiveTVModel(client: client, scope: { LiveTVTestClient.scope })
    }

    @Test func aFailedReadTakesNoWorkingPageAway() async {
        let model = makeModel()
        var changes: [LiveTVModel.Availability] = []
        var unreachable = 0
        model.onAvailability = { changes.append($0) }
        model.onUnreachable = { _ in unreachable += 1 }
        await model.refreshCapability()
        #expect(model.isAvailable && changes.count == 1)

        client.capability = { throw LiveTVTestClient.offline }
        await model.refreshCapability()
        #expect(model.isAvailable && changes.count == 1)
        #expect(unreachable == 1)

        // What the server does say still counts.
        client.capability = {
            TVCapabilityAnswer(capability: TVCapability(state: "disabled", allowed: false), etag: nil)
        }
        await model.refreshCapability()
        #expect(!model.isAvailable && changes.count == 2)
    }

    @Test func aFirstReadThatFailsIsAskedAgain() async {
        let model = makeModel()
        client.capability = { throw LiveTVTestClient.offline }
        guard case .failed(let failure) = await model.refreshCapability() else {
            return #expect(Bool(false), "nothing is known yet")
        }
        #expect(failure.kind == .unreachable)
        client.capability = {
            TVCapabilityAnswer(capability: TVCapability(state: "available", allowed: true), etag: nil)
        }
        await model.refreshCapability()
        #expect(model.isAvailable)
    }

    @Test func anUnchangedCapabilityIsNotSentAgain() async {
        let model = makeModel()
        var changes = 0
        model.onAvailability = { _ in changes += 1 }
        await model.refreshCapability()
        client.capability = { TVCapabilityAnswer(capability: nil, etag: "\"1\"") }
        await model.refreshCapability()
        #expect(client.capabilityETags == [nil, "\"1\""])
        #expect(model.isAvailable && changes == 1)
    }

    /// The first channel, the last one, and channels back after an outage.
    @Test func aChangeDuringAReadIsReadAfterIt() async {
        let model = makeModel()
        var second: Task<Void, Never>?
        var allowed = false
        client.capability = {
            let answer = TVCapability(state: "available", allowed: allowed)
            if second == nil {
                // Granted once this answer was already on its way.
                second = Task { await model.refreshCapability(mayHaveChanged: true) }
                allowed = true
                return TVCapabilityAnswer(capability: answer, etag: nil)
            }
            return TVCapabilityAnswer(capability: answer, etag: nil)
        }
        client.beforeCapability = { await Task.yield(); await Task.yield() }
        await model.refreshCapability()
        await second?.value
        #expect(model.isAvailable)
        allowed = false
        await model.refreshCapability(mayHaveChanged: true)
        #expect(!model.isAvailable)
    }

    @Test func onlyAnAvailableServerWithAChannelShowsLiveTV() {
        #expect(TVCapability(state: "available", allowed: true).isAvailable)
        #expect(!TVCapability(state: "available", allowed: false).isAvailable)
        #expect(!TVCapability(state: "disabled", allowed: true).isAvailable)
        #expect(!TVCapability(state: "not_configured", allowed: true).isAvailable)
    }

    @Test func anOlderServerHasNoLiveTV() async {
        let model = makeModel()
        client.capability = { throw SiloAPIError.problem(LiveTVTestClient.problem(404)) }
        #expect(await model.refreshCapability() == .unsupported)
    }

    @Test func aRetiredModelSaysNothingMore() async {
        let model = makeModel()
        var changes = 0
        model.onAvailability = { _ in changes += 1 }
        model.retire()
        await model.refreshCapability()
        #expect(changes == 0)
        await #expect(throws: LiveTVError.self) { try await model.onNow(TVListFilter(), offset: 0, limit: 10) }
    }

    @Test func turningTVOffDuringAReadChangesThePage() async {
        let model = makeModel()
        await model.refreshCapability()
        client.onNow = { _ in throw SiloAPIError.problem(LiveTVTestClient.problem(403, "capability_disabled")) }
        client.capability = {
            TVCapabilityAnswer(capability: TVCapability(state: "disabled", allowed: false), etag: nil)
        }
        _ = try? await model.onNow(TVListFilter(), offset: 0, limit: 10)
        await waitUntil { !model.isAvailable }
        #expect(!model.isAvailable)
    }

    @Test func aChannelOutsideTheProfileIsNoError() async throws {
        client.onNow = { _ in throw SiloAPIError.problem(LiveTVTestClient.problem(404)) }
        #expect(try await makeModel().onNow(channelID: "gone") == nil)
    }

    // MARK: - Guide

    private nonisolated static func page(_ from: Date, _ end: Date, revision: String = "a") throws -> TVGuidePage {
        try JSONDecoder().decode(TVGuidePage.self, from: Data("""
        {"items":[{"channel":{"id":"c","name":"C","mode":"scheduled","favorite":false,"listed":true},
          "cells":[{"start_at":"\(TVInstant.string(from))","end_at":"\(TVInstant.string(end))","status":"unavailable"}]}],
         "page":{"has_more":false},"position":{"offset":0,"total":1},"lineup_revision":"\(revision)",
         "start":"\(TVInstant.string(from))","end":"\(TVInstant.string(end))",
         "server_time":"\(TVInstant.string(from))","timezone":"UTC"}
        """.utf8))
    }

    @Test func aGuideCutShortIsReadOnFromWhereItStopped() async throws {
        let start = Date(timeIntervalSince1970: 1_767_376_800)
        var starts: [String?] = []
        client.guide = { query in
            starts.append(query["start"])
            let from = try LiveTVFixture.instant(query["start"] ?? "")
            return try Self.page(from, from.addingTimeInterval(3_600))
        }
        // Eight hours are asked for; the server allows six.
        let page = try await makeModel().guide(
            TVListFilter(), from: start, to: start.addingTimeInterval(8 * 3_600), offset: 0, limit: 10)
        #expect(starts.count == 6 && Set(starts).count == 6)
        #expect(page.items.first?.cells.count == 6)
    }

    @Test func partsOfDifferentLineupsAreNotJoined() async throws {
        let start = Date(timeIntervalSince1970: 1_767_376_800)
        var reads = 0
        client.guide = { query in
            reads += 1
            let from = try LiveTVFixture.instant(query["start"] ?? "")
            return try Self.page(from, from.addingTimeInterval(3_600), revision: reads == 1 ? "a" : "b")
        }
        let page = try await makeModel().guide(
            TVListFilter(), from: start, to: start.addingTimeInterval(3 * 3_600), offset: 0, limit: 10)
        #expect(reads == 2 && page.items.first?.cells.count == 1)
    }

    @Test func aDescriptionTheServerCutsShortIsReadInFull() async throws {
        let page = try LiveTVFixture.decode(TVOnNowPage.self, "tv_on_now")
        var item = try #require(page.items.first)
        let program = try #require(item.now?.program)
        client.program = { program }
        let model = makeModel()
        var asked: [String] = []
        client.titleOverview = { asked.append($0); return "All of it" }
        client.onNow = { _ in page }
        _ = try await model.onNow(TVListFilter(), offset: 0, limit: 1)
        #expect(try await model.program(program.id).summary?.overview?.hasSuffix("coastal catastrophe.") == true)
        #expect(asked.isEmpty)

        item.now?.summary?.overview = String(repeating: "word ", count: 55) + "words"
        let cut = TVOnNowPage(
            items: [item], page: page.page, position: page.position, lineupRevision: page.lineupRevision,
            serverTime: page.serverTime, timezone: page.timezone)
        client.onNow = { _ in cut }
        _ = try await model.onNow(TVListFilter(), offset: 0, limit: 1)
        #expect(try await model.program(program.id).summary?.overview == "All of it")
        #expect(asked == [program.mediaItemID])
        // Without the rest it ends at a whole word and says there is more.
        client.titleOverview = { _ in throw LiveTVTestClient.offline }
        #expect(try await model.program(program.id).summary?.overview?.hasSuffix("word word…") == true)
    }

    @Test func aChannelIsRememberedOnce() async {
        let model = makeModel()
        _ = await model.currentSettings()
        model.remember(channelID: "c")
        await waitUntil { !client.settings.isEmpty }
        #expect(client.settings == ["tv.last_channel": .string("c")])
        #expect(await model.currentSettings().lastChannelID == "c")
    }
}
