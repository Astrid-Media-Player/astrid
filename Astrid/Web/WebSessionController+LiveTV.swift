//
//  WebSessionController+LiveTV.swift
//  Astrid
//
//  Live TV on the bridge. The model is made with the acting profile and retired
//  with its page caches; the frontend names channels, programmes and filters and
//  never sees an address it could play.
//

import AppKit
import Foundation

extension WebSessionController {
    /// The most channels one read asks for: On Now and the guide have their own.
    private static let onNowLimit = 100
    private static let guideLimit = 50

    // MARK: - Lifetime

    func makeLiveTVModelIfNeeded() -> LiveTVModel? {
        if let liveTVModel { return liveTVModel }
        guard let home = homeModel else { return nil }
        let model = LiveTVModel(client: HomeClient(), scope: { [home] in await home.scope() })
        model.onAvailability = { [weak self] availability in
            self?.emitEvent(WebBridgeEvents.liveTVStateChanged, WebLiveTVState(availability))
        }
        model.onUnreachable = { [weak self] in self?.noteUnreachableFailure($0) }
        liveTVModel = model
        return model
    }

    /// Retires the profile's TV. A live session belongs to the profile that
    /// started it, so watching a channel ends here too.
    func retireLiveTV() {
        if playback.channel != nil { playback.stop() }
        liveTVModel?.retire()
        liveTVModel = nil
    }

    func refreshLiveTVCapability() {
        guard let model = makeLiveTVModelIfNeeded(), !isServerUnavailable else { return }
        Task { await model.refreshCapability(mayHaveChanged: true) }
    }

    /// The server is back, or the Mac woke: what is on has moved on, and no
    /// event said so. The open lists read again.
    func liveTVMayHaveMoved() {
        guard liveTVModel != nil else { return }
        refreshLiveTVCapability()
        emitEvent(WebBridgeEvents.liveTVChanged, WebLiveTVChanged(lineupChanged: false))
    }

    func handleTVEvent(_ event: TVRealtimeEvent) {
        // The profile's first channel can arrive with no Live TV on screen.
        guard let model = makeLiveTVModelIfNeeded() else { return }
        var lineupChanged = false
        switch event {
        case .sessionEnded: break
        case .snapshot(let revision):
            // Anything may have moved while the socket was away.
            lineupChanged = model.lineupChanged(to: revision)
            emitEvent(WebBridgeEvents.liveTVChanged, WebLiveTVChanged(lineupChanged: lineupChanged))
        case .guideChanged(let revision):
            lineupChanged = model.lineupChanged(to: revision)
            refreshLiveTVCapability()
            emitEvent(WebBridgeEvents.liveTVChanged, WebLiveTVChanged(lineupChanged: lineupChanged))
        case .collectionsChanged(let revision):
            lineupChanged = model.lineupChanged(to: revision)
            guard lineupChanged else { return }
            refreshLiveTVCapability()
            emitEvent(WebBridgeEvents.liveTVChanged, WebLiveTVChanged(lineupChanged: true))
        }
        playback.channel?.handle(event, lineupChanged: lineupChanged)
    }

    // MARK: - Commands

    // Answers a `tv.*` command: one case each, like the dispatcher it extends.
    // swiftlint:disable:next cyclomatic_complexity
    func handleLiveTVCommand(_ command: String, _ payload: [String: WebJSON]?) async throws -> WebJSON? {
        guard let model = makeLiveTVModelIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        do {
            switch command {
            case WebBridgeCommands.liveTVState:
                _ = try Self.validateObject(payload, allowed: [])
                return try WebJSON.encode(WebLiveTVState(await model.refreshCapability()))
            case WebBridgeCommands.liveTVLineup:
                _ = try Self.validateObject(payload, allowed: [])
                return try WebJSON.encode(await liveTVLineup(model))
            case WebBridgeCommands.liveTVOnNow:
                return try WebJSON.encode(await liveTVOnNow(payload, model))
            case WebBridgeCommands.liveTVGuide:
                return try WebJSON.encode(await liveTVGuide(payload, model))
            case WebBridgeCommands.liveTVProgram:
                return try WebJSON.encode(await liveTVProgram(payload, model))
            case WebBridgeCommands.liveTVWatch:
                try watchLiveTV(payload, model)
            case WebBridgeCommands.liveTVSetFavorite:
                let fields = try Self.requireObject(payload, allowed: ["channelID", "favorite"])
                try await setLiveTVFavorite(
                    Self.boolField(fields, "favorite"), channelID: Self.stringField(fields, "channelID"), model)
            case WebBridgeCommands.liveTVSetCollectionHidden:
                let fields = try Self.requireObject(payload, allowed: ["collectionID", "hidden"])
                let id = try Self.stringField(fields, "collectionID")
                let hidden = try Self.boolField(fields, "hidden")
                try await model.reading { try await model.client.setTVCollection(hidden: hidden, collectionID: id, $0) }
                emitEvent(WebBridgeEvents.liveTVChanged, WebLiveTVChanged(lineupChanged: true))
            case WebBridgeCommands.liveTVHomeRows:
                return try WebJSON.encode(await liveTVHomeRows(payload, model))
            case WebBridgeCommands.liveTVSaveHomeRows:
                try await saveLiveTVHomeRows(payload, model)
            default:
                throw WebBridgeError(.unknownCommand, "unknown command \"\(command)\"")
            }
            return nil
        } catch let error as WebBridgeError {
            throw error
        } catch {
            noteUnreachableFailure(error)
            throw WebBridgeError(.internalError, LoadFailure.describe(error).message)
        }
    }

    private static let filterFields: Set<String> = [
        "collectionID", "group", "favoritesOnly", "programKind", "search"
    ]

    private func liveTVFilter(_ fields: [String: WebJSON]) throws -> TVListFilter {
        let search = try optionalString(fields, "search")?.trimmingCharacters(in: .whitespacesAndNewlines)
        return TVListFilter(
            collectionID: try optionalString(fields, "collectionID"), group: try optionalString(fields, "group"),
            favoritesOnly: try optionalBool(fields, "favoritesOnly") ?? false,
            programKind: try optionalString(fields, "programKind"),
            // The server takes at most 200 characters.
            search: search.flatMap { $0.isEmpty ? nil : String($0.prefix(200)) })
    }

    private func pageBounds(_ fields: [String: WebJSON], limit most: Int) throws -> (offset: Int, limit: Int) {
        let offset = try optionalInt(fields, "offset") ?? 0
        let limit = try optionalInt(fields, "limit") ?? most
        guard offset >= 0, (1...most).contains(limit) else {
            throw WebBridgeError.invalidPayload("invalid Live TV page")
        }
        return (offset, limit)
    }

    private func liveTVLineup(_ model: LiveTVModel) async throws -> WebLiveTVLineup {
        async let collections = model.reading { try await model.client.tvCollections($0) }
        // Groups are a convenience beside the collections: a server that keeps
        // them to itself, or fails to read them, still has a lineup.
        async let groups = try? model.reading { try await model.client.tvGroups($0) }
        let settings = await model.currentSettings()
        var last: TVOnNowPage?
        if let id = settings.lastChannelID { last = try? await model.onNow(channelID: id) }
        let baseURL = try await model.acting().baseURL
        return try await WebLiveTVLineup(
            collections: collections.items.map {
                .init(id: $0.id, name: $0.name, channelCount: $0.channelCount, isHidden: $0.hidden)
            },
            groups: (groups?.items ?? []).map { .init(name: $0.name, channelCount: $0.channelCount) },
            lastWatched: last?.items.first.map { WebLiveTVItem($0, baseURL: baseURL) },
            clockOffsetMs: Self.clockOffset(last?.serverTime), timeZone: settings.timeZone)
    }

    private func liveTVOnNow(_ payload: [String: WebJSON]?, _ model: LiveTVModel) async throws -> WebLiveTVOnNow {
        let fields = try Self.requireObject(payload, allowed: Self.filterFields.union(["offset", "limit"]))
        let bounds = try pageBounds(fields, limit: Self.onNowLimit)
        let page = try await model.onNow(liveTVFilter(fields), offset: bounds.offset, limit: bounds.limit)
        let settings = await model.currentSettings()
        let baseURL = try await model.acting().baseURL
        return WebLiveTVOnNow(
            items: page.items.map { WebLiveTVItem($0, baseURL: baseURL) },
            page: WebLiveTVPage(
                offset: page.position?.offset ?? bounds.offset, total: page.position?.total ?? page.items.count,
                hasMore: page.page.hasMore, revision: page.lineupRevision + (page.searchRevision ?? ""),
                isPartial: page.searchPartial ?? false, clockOffsetMs: Self.clockOffset(page.serverTime),
                timeZone: settings.timeZone))
    }

    private func liveTVGuide(_ payload: [String: WebJSON]?, _ model: LiveTVModel) async throws -> WebLiveTVGuide {
        let fields = try Self.requireObject(
            payload, allowed: Self.filterFields.union(["offset", "limit", "startMs", "endMs"]))
        let bounds = try pageBounds(fields, limit: Self.guideLimit)
        let start = Date(epochMilliseconds: try Self.doubleField(fields, "startMs"))
        let end = Date(epochMilliseconds: try Self.doubleField(fields, "endMs"))
        guard end > start else { throw WebBridgeError.invalidPayload("invalid guide window") }
        let page = try await model.guide(
            liveTVFilter(fields), from: start, to: end, offset: bounds.offset, limit: bounds.limit)
        let settings = await model.currentSettings()
        let baseURL = try await model.acting().baseURL
        return WebLiveTVGuide(
            rows: page.items.map { row in
                .init(channel: WebLiveTVChannel(row.channel, baseURL: baseURL),
                      cells: row.cells.map { WebLiveTVGuide.cell($0, baseURL: baseURL) })
            },
            startMs: start.epochMilliseconds, endMs: end.epochMilliseconds,
            page: WebLiveTVPage(
                offset: page.position?.offset ?? bounds.offset, total: page.position?.total ?? page.items.count,
                hasMore: page.page.hasMore, revision: page.lineupRevision + (page.searchRevision ?? ""),
                isPartial: page.searchPartial ?? false, clockOffsetMs: Self.clockOffset(page.serverTime),
                timeZone: settings.timeZone))
    }

    private func liveTVProgram(
        _ payload: [String: WebJSON]?, _ model: LiveTVModel
    ) async throws -> WebLiveTVProgramDetail {
        let fields = try Self.requireObject(payload, allowed: ["programID"])
        let answer = try await model.program(Self.stringField(fields, "programID"))
        return WebLiveTVProgramDetail(
            answer.program, summary: answer.summary, baseURL: try await model.acting().baseURL)
    }

    /// Server time minus this Mac's, or zero when nothing said.
    private static func clockOffset(_ serverTime: TVInstant?) -> Double {
        serverTime.map { ($0.date.timeIntervalSinceNow * 1000).rounded() } ?? 0
    }

    // MARK: - Watching

    private func watchLiveTV(_ payload: [String: WebJSON]?, _ model: LiveTVModel) throws {
        let fields = try Self.requireObject(payload, allowed: Self.filterFields.union(["channelID"]))
        let channelID = try Self.stringField(fields, "channelID")
        var filter = try liveTVFilter(fields)
        // A programme kind passes with the programme: it is no lineup to zap through.
        filter.programKind = nil
        playbackClaim.claim()
        resumePrompt = nil
        if let watching = playback.channel {
            if watching.info.id == channelID, watching.info.message == nil { return playback.expand() }
            watching.watch(channelID, filter: filter)
            return playback.expand()
        }
        let channel = ChannelPlayback(
            channelID: channelID, filter: filter, stage: playback, client: model.client,
            scope: { [weak self] in await self?.scope() },
            capability: { [weak model] in model?.capability })
        channel.onTuned = { [weak self, weak model] in
            model?.remember(channelID: $0)
            // Again with each channel and programme, in case an earlier read failed.
            self?.updateScreenLogos()
        }
        channel.info.resumesAtLive = { [weak self] in
            self.map { WebPreferenceItem.resumesAtLive(in: $0.localPreferences) } ?? false
        }
        channel.onSetFavorite = { [weak self, weak model] id, favorite in
            guard let self, let model else { return }
            try await self.setLiveTVFavorite(favorite, channelID: id, model)
        }
        channel.watch(channelID)
        updateScreenLogos()
    }

    private func updateScreenLogos() {
        guard let model = liveTVModel, let channel = playback.channel else { return }
        Task { channel.info.showsScreenLogo = await model.currentSettings().showsScreenLogos }
    }

    private func setLiveTVFavorite(_ favorite: Bool, channelID: String, _ model: LiveTVModel) async throws {
        try await model.reading { try await model.client.setTVFavorite(favorite, channelID: channelID, $0) }
        if playback.channel?.info.id == channelID { playback.channel?.info.isFavorite = favorite }
        emitEvent(WebBridgeEvents.liveTVChanged, WebLiveTVChanged(lineupChanged: true))
    }

    /// A TV setting was written: drop the held values and tell the open pages.
    func liveTVPreferenceDidChange(_ key: String) {
        guard key.hasPrefix("tv."), let model = liveTVModel else { return }
        model.forgetSettings()
        Task { [weak self] in
            let settings = await model.currentSettings()
            self?.playback.channel?.info.showsScreenLogo = settings.showsScreenLogos
            self?.emitEvent(WebBridgeEvents.liveTVChanged, WebLiveTVChanged(lineupChanged: false))
        }
    }

    // MARK: - Home rows

    private func liveTVHomeRows(
        _ payload: [String: WebJSON]?, _ model: LiveTVModel
    ) async throws -> WebLiveTVHomeRows {
        let fields = try Self.validateObject(payload ?? [:], allowed: ["editing"])
        if try optionalBool(fields, "editing") == true {
            let answer = try await model.reading { try await model.client.tvHomeRows(editing: true, $0) }
            return WebLiveTVHomeRows(
                rows: answer.rows.items.map { WebLiveTVHomeRow($0) }, clockOffsetMs: 0, etag: answer.etag)
        }
        if model.capability == nil { await model.refreshCapability() }
        guard model.isAvailable, model.capability?.homeRows == true else {
            return WebLiveTVHomeRows(rows: [], clockOffsetMs: 0)
        }
        let rows = try await model.reading { try await model.client.tvHomeRows(editing: false, $0) }.rows.items
        let baseURL = try await model.acting().baseURL
        var filled: [WebLiveTVHomeRow] = []
        var offset = 0.0
        for row in rows {
            var filter = TVListFilter()
            switch row.source {
            case "favorites": filter.favoritesOnly = true
            case "collection": filter.collectionID = row.collectionID
            case "group": filter.group = row.group
            default: continue
            }
            let page: TVOnNowPage
            do {
                page = try await model.onNow(filter, offset: 0, limit: min(Self.onNowLimit, row.itemLimit))
            } catch where !SiloTransportFailure.isUnreachable(error) {
                // One row that cannot be read leaves the others on the page. A
                // server that is gone says nothing about any of them.
                continue
            }
            guard !page.items.isEmpty else { continue }
            offset = Self.clockOffset(page.serverTime)
            filled.append(WebLiveTVHomeRow(row, items: page.items.map { WebLiveTVItem($0, baseURL: baseURL) }))
        }
        return WebLiveTVHomeRows(rows: filled, clockOffsetMs: offset)
    }

    private func saveLiveTVHomeRows(_ payload: [String: WebJSON]?, _ model: LiveTVModel) async throws {
        let fields = try Self.requireObject(payload, allowed: ["etag", "rows"])
        let etag = try Self.stringField(fields, "etag")
        guard case .array(let rows) = fields["rows"] else { throw WebBridgeError.invalidPayload("missing \"rows\"") }
        let body = try rows.map { row in
            guard let row = row.objectValue else { throw WebBridgeError.invalidPayload("invalid Home row") }
            return try liveTVHomeRowBody(row)
        }
        do {
            try await model.reading { try await model.client.replaceTVHomeRows(body, etag: etag, $0) }
        } catch SiloAPIError.problem(let problem) where problem.status == 412 {
            throw WebBridgeError(
                .internalError, L10n.string("Your Home rows were changed on another device. This is the latest version."))
        }
        await model.refreshCapability()
        emitEvent(WebBridgeEvents.liveTVChanged, WebLiveTVChanged(lineupChanged: false))
    }

    /// The profile owns its rows whole; of the administrator's it keeps only
    /// whether each shows and where it stands.
    private func liveTVHomeRowBody(_ row: [String: WebJSON]) throws -> WebJSON {
        let isOwn = try Self.boolField(row, "isOwn")
        var body: [String: WebJSON] = [
            "own": .bool(isOwn), "hidden": .bool(try Self.boolField(row, "isHidden")),
            "after": try optionalString(row, "after").map(WebJSON.string) ?? .null
        ]
        if let id = try optionalString(row, "id") { body["id"] = .string(id) }
        guard isOwn else { return .object(body) }
        body["title"] = .string(row["title"]?.stringValue ?? "")
        body["source"] = .string(try Self.stringField(row, "source"))
        body["item_limit"] = .number(Double(try Self.intField(row, "itemLimit")))
        if let collectionID = try optionalString(row, "collectionID") { body["collection_id"] = .string(collectionID) }
        if let group = try optionalString(row, "group") { body["group"] = .string(group) }
        return .object(body)
    }
}
