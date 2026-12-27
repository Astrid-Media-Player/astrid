//
//  LiveTVModel.swift
//  Astrid
//
//  The acting profile's TV for one session: whether the server offers it, the
//  profile's TV settings, and the lists the Live TV page and Home show. A
//  profile change retires it with the session's other page caches, so no channel
//  or programme outlives the profile it was read for.
//

import Foundation

/// Everything Live TV asks of the server, for browsing and for playing.
typealias LiveTVClient = PlaybackStarting & PreferencesReading & TVServing

@MainActor
final class LiveTVModel {
    enum Availability: Equatable {
        case unknown
        case known(TVCapability)
        /// The server predates the TV API.
        case unsupported
        case failed(LoadFailure)
    }

    struct Settings: Equatable {
        /// The zone the guide shows times in: this Mac's until the viewer picks one.
        var timeZone = TimeZone.current.identifier
        var showsScreenLogos = false
        var lastChannelID: String?
    }

    static let timeZoneKey = "tv.timezone"
    static let lastChannelKey = "tv.last_channel"
    static let screenLogosKey = "tv.on_screen_logos"
    static let liveBufferKey = "tv.live_buffer_seconds"
    /// The server cuts a summary's description to this many characters.
    static let longestSummaryOverview = 280
    /// A guide read covers at most this much time.
    static let longestWindow: TimeInterval = 6 * 60 * 60

    /// Wide enough for a card on a Retina display.
    private static let cardArtwork = URLQueryItem(name: "backdrop_width", value: "640")

    private(set) var availability: Availability = .unknown
    private(set) var settings: Settings?
    /// The lineup the held lists belong to.
    private(set) var lineupRevision: String?
    /// The catalogue's words for programmes on the lists read last.
    private var summaries: [String: TVProgramSummary] = [:]
    var onAvailability: ((Availability) -> Void)?

    /// The server did not answer: the connection monitor confirms it.
    var onUnreachable: ((any Error) -> Void)?

    let client: any LiveTVClient
    private let scope: @MainActor () async -> ProfileScope?
    private var etag: String?
    private var capabilityRead: Task<Void, Never>?
    /// Something changed while the capability was being read.
    private var readsCapabilityAgain = false
    private var isRetired = false

    init(client: any LiveTVClient, scope: @escaping @MainActor () async -> ProfileScope?) {
        self.client = client
        self.scope = scope
    }

    var capability: TVCapability? {
        if case .known(let capability) = availability { return capability }
        return nil
    }

    var isAvailable: Bool { capability?.isAvailable == true }

    func retire() {
        isRetired = true
        capabilityRead?.cancel()
        onAvailability = nil
        onUnreachable = nil
    }

    // MARK: - Capability and settings

    /// Reads the capability again. Callers during a read share it, and one that
    /// knows of a change has it followed by another: its answer may be older.
    @discardableResult
    func refreshCapability(mayHaveChanged: Bool = false) async -> Availability {
        if let capabilityRead {
            if mayHaveChanged { readsCapabilityAgain = true }
            await capabilityRead.value
            return availability
        }
        let read = Task { [weak self] in
            guard let self else { return }
            repeat {
                self.readsCapabilityAgain = false
                let next = await self.readCapability()
                guard !self.isRetired else { return }
                if let next, next != self.availability {
                    self.availability = next
                    self.onAvailability?(next)
                }
            } while self.readsCapabilityAgain
        }
        capabilityRead = read
        await read.value
        capabilityRead = nil
        return availability
    }

    private func readCapability() async -> Availability? {
        do {
            let scope = try await acting()
            let answer = try await client.tvCapability(etag: capability == nil ? nil : etag, scope)
            etag = answer.etag
            return answer.capability.map(Availability.known)
        } catch SiloAPIError.problem(let problem) where [404, 501].contains(problem.status) {
            return .unsupported
        } catch SiloAPIError.malformedProblem(statusCode: 404) {
            return .unsupported
        } catch {
            onUnreachable?(error)
            // What the server said last stands until it says otherwise: a read
            // that failed in passing takes no page away.
            return capability == nil ? .failed(LoadFailure.describe(error)) : nil
        }
    }

    func currentSettings() async -> Settings {
        if let settings { return settings }
        guard let scope = await scope(), let effective = try? await client.effectiveSettings(scope) else {
            return Settings()
        }
        let next = Self.settings(from: effective)
        settings = next
        return next
    }

    func forgetSettings() { settings = nil }

    static func settings(from effective: EffectiveSettings) -> Settings {
        func item(_ key: String) -> EffectiveSettingValue? { effective.items.first { $0.key == key } }
        var settings = Settings()
        // `UTC` is the server's default, which says nothing about the viewer.
        if let zone = item(timeZoneKey), (zone.source ?? "default") != "default",
           let name = zone.value?.stringValue, TimeZone(identifier: name) != nil {
            settings.timeZone = name
        }
        settings.showsScreenLogos = item(screenLogosKey)?.value?.boolValue() ?? false
        settings.lastChannelID = item(lastChannelKey)?.value?.stringValue
        return settings
    }

    /// Remembers the channel for this Mac. A failed write costs only the shortcut.
    func remember(channelID: String) {
        guard settings?.lastChannelID != channelID else { return }
        settings?.lastChannelID = channelID
        Task {
            guard let scope = await scope() else { return }
            _ = try? await client.setSetting(
                key: Self.lastChannelKey, value: .string(channelID), scopeName: "profile_device", scope)
        }
    }

    // MARK: - Lists

    func acting() async throws -> ProfileScope {
        guard let scope = await scope(), !isRetired else { throw LiveTVError.noProfile }
        return scope
    }

    func onNow(_ filter: TVListFilter, offset: Int, limit: Int) async throws -> TVOnNowPage {
        let page = try await reading { [client] scope in
            try await client.tvOnNow(filter.queryItems + [
                URLQueryItem(name: "offset", value: String(offset)),
                URLQueryItem(name: "limit", value: String(limit)), Self.cardArtwork
            ], scope)
        }
        keep(page.items.flatMap { [$0.now, $0.next].compactMap { $0 } })
        lineupRevision = page.lineupRevision
        return page
    }

    /// One channel's now and next, listed or not. Nil when the profile may not see it.
    func onNow(channelID: String) async throws -> TVOnNowPage? {
        do {
            let page = try await reading { [client] scope in
                try await client.tvOnNow(
                    [URLQueryItem(name: "channel_id", value: channelID), Self.cardArtwork], scope)
            }
            keep(page.items.flatMap { [$0.now, $0.next].compactMap { $0 } })
            return page
        } catch SiloAPIError.problem(let problem) where problem.status == 404 {
            return nil
        }
    }

    /// A page of the guide over the whole window. The server cuts a very dense
    /// page short in time; the rest is read from where it stopped.
    func guide(
        _ filter: TVListFilter, from start: Date, to end: Date, offset: Int, limit: Int
    ) async throws -> TVGuidePage {
        let end = min(end, start.addingTimeInterval(Self.longestWindow))
        var page = try await guidePart(filter, from: start, to: end, offset: offset, limit: limit)
        var reached = page.end.date
        for _ in 0..<12 where reached < end && !page.items.isEmpty {
            let rest = try await guidePart(filter, from: reached, to: end, offset: offset, limit: page.items.count)
            guard rest.lineupRevision == page.lineupRevision, rest.end.date > reached else { break }
            let cells = Dictionary(rest.items.map { ($0.channel.id, $0.cells) }, uniquingKeysWith: { first, _ in first })
            for index in page.items.indices {
                page.items[index].cells += cells[page.items[index].channel.id] ?? []
            }
            reached = rest.end.date
        }
        lineupRevision = page.lineupRevision
        return page
    }

    private func guidePart(
        _ filter: TVListFilter, from start: Date, to end: Date, offset: Int, limit: Int
    ) async throws -> TVGuidePage {
        try await reading { [client] scope in
            try await client.tvGuide(filter.queryItems + [
                URLQueryItem(name: "start", value: TVInstant.string(start)),
                URLQueryItem(name: "end", value: TVInstant.string(end)),
                URLQueryItem(name: "offset", value: String(offset)),
                URLQueryItem(name: "limit", value: String(limit))
            ], scope)
        }
    }

    /// A programme with everything the server says about it. What is on air
    /// carries the catalogue's own words and artwork.
    func program(_ id: String) async throws -> (program: TVProgram, summary: TVProgramSummary?) {
        let program = try await reading { [client] scope in try await client.tvProgram(id, scope) }
        var summary = program.mediaItemID.flatMap { summaries[$0] }
        if summary == nil, program.mediaItemID != nil {
            // The programme's own read has no catalogue text: the guide does.
            summary = try? await reading { [client] scope in
                try await client.tvGuideSummary(channelID: program.channelID, at: program.startAt.date, scope)
            }
            keepSummary(summary)
        }
        if let cut = summary?.overview, cut.count >= Self.longestSummaryOverview, let id = summary?.mediaItemID {
            let whole = try? await reading { [client] scope in
                try await client.tvTitleOverview(itemID: id, scope)
            }
            summary?.overview = whole.flatMap { $0.isEmpty ? nil : $0 } ?? Self.closed(cut)
        }
        return (program, summary)
    }

    /// Ends a description the server cut mid-word at a whole one.
    private static func closed(_ overview: String) -> String {
        overview.split(separator: " ").dropLast().joined(separator: " ") + "…"
    }

    private func keep(_ slots: [TVOnNowPage.Slot]) {
        for slot in slots { keepSummary(slot.summary) }
    }

    private func keepSummary(_ summary: TVProgramSummary?) {
        guard let summary else { return }
        // Artwork addresses expire, so an old read is not worth holding on to.
        if summaries.count > 500 { summaries.removeAll() }
        summaries[summary.mediaItemID] = summary
    }

    /// Whether a frame's revision moves the lineup the page holds.
    func lineupChanged(to revision: String?) -> Bool {
        defer { if let revision { lineupRevision = revision } }
        return revision == nil || revision != lineupRevision
    }

    /// Runs a read. TV being turned off meanwhile is a change of availability.
    func reading<Value: Sendable>(
        _ read: @MainActor (ProfileScope) async throws -> Value
    ) async throws -> Value {
        do {
            return try await read(acting())
        } catch SiloAPIError.problem(let problem) where problem.code == "capability_disabled" {
            Task { await refreshCapability() }
            throw SiloAPIError.problem(problem)
        }
    }
}

nonisolated enum LiveTVError: Error {
    case noProfile
}
