//
//  ChannelPlayback.swift
//  Astrid
//
//  Watches one TV channel after another in the player. The tuner says what is
//  on, a scheduled programme plays through Astrid's ordinary Silo playback, and
//  a tuner or playlist channel plays through a live session.
//

import AppKit
import Foundation

typealias ChannelServing = PlaybackStarting & TVServing

@MainActor
final class ChannelPlayback {
    /// What the picture on the stage belongs to.
    enum Showing: Equatable {
        case nothing
        case program(playKey: Int)
        case live(load: Int)
    }

    /// The scope the live session belongs to, held apart from the player so that
    /// a stop still reaches the server after a profile switch or the player's end.
    final class SessionOwner {
        var scope: ProfileScope?
    }

    static let programRetries: [TimeInterval] = [5, 15, 30, 60]
    static let lineupLimit = 50

    let info: PlayerChannel
    weak var stage: PlaybackStage?
    let client: any ChannelServing
    let scope: @MainActor () async -> ProfileScope?
    let capability: @MainActor () -> TVCapability?
    private(set) var filter: TVListFilter
    /// The viewer settled on a channel.
    var onTuned: ((String) -> Void)?
    var onSetFavorite: ((_ channelID: String, _ favorite: Bool) async throws -> Void)?

    var tuner: ChannelTuner?
    lazy var live = LiveSessionController(service: liveService())
    var showing = Showing.nothing
    var programTask: Task<Void, Never>?
    var retryTask: Task<Void, Never>?
    var infoTask: Task<Void, Never>?
    var programFailures = 0
    /// A programme that came on while the viewer had the last one paused.
    var waitingForPlay = false
    var isStopped = false
    var isServerUnavailable = false
    let owner = SessionOwner()
    var sessionCapabilities: TVClientCapabilities?
    var artworkServer: ArtworkServerContext?
    var backdrop: URL?

    init(
        channelID: String, filter: TVListFilter, stage: PlaybackStage, client: any ChannelServing,
        scope: @escaping @MainActor () async -> ProfileScope?,
        capability: @escaping @MainActor () -> TVCapability?
    ) {
        info = PlayerChannel(id: channelID)
        self.filter = filter
        self.stage = stage
        self.client = client
        self.scope = scope
        self.capability = capability
        info.onWatch = { [weak self] in self?.watch($0) }
        info.onRetry = { [weak self] in self?.retry() }
        info.onToggleFavorite = { [weak self] in self?.toggleFavorite() }
        live.onState = { [weak self] in self?.apply($0) }
        // The stream can turn out to carry more captions while it plays.
        // Its rewind can be taken away too, by a setting or a programme's rating.
        live.onSession = { [weak self] in
            self?.info.captionCount = $0.inventory?.captions.count ?? 0
            self?.stage?.liveStream?.update(windowSeconds: $0.timeshiftWindowSeconds)
        }
    }

    // MARK: - The viewer

    /// Starts on a channel, or changes to it.
    func watch(_ channelID: String, filter: TVListFilter? = nil) {
        if let filter { self.filter = filter }
        tuner?.stop()
        programTask?.cancel()
        retryTask?.cancel()
        programFailures = 0
        waitingForPlay = false
        showing = .nothing
        let known = info.lineup.first { $0.channel.id == channelID }
        info.adopt(id: channelID, item: known, serverOffset: serverOffset, baseURL: artworkServer?.baseURL ?? Self.noURL)
        backdrop = known.flatMap(backdrop(of:))
        present()
        refreshInfo()
        let tuner = ChannelTuner(channelID: channelID, tune: { [weak self] id in
            guard let self, let scope = await self.scope() else { throw CancellationError() }
            return try await self.client.tuneTVChannel(id, scope)
        })
        self.tuner = tuner
        tuner.onState = { [weak self] in self?.apply($0) }
        tuner.onFailure = { [weak self] in self?.noteFailure($0) }
        tuner.start()
    }

    func retry() {
        retryTask?.cancel()
        programFailures = 0
        if let back = info.message?.returnsTo, back.id != info.id, case .refused = live.state {
            // "Try again" is about the channel on screen, not the one before it.
            present()
            return live.retry()
        }
        present()
        switch live.state {
        case .idle: tuner?.retry()
        default: live.retry()
        }
    }

    func toggleFavorite() {
        let id = info.id
        let next = !info.isFavorite
        info.isFavorite = next
        Task { [weak self] in
            do {
                try await self?.onSetFavorite?(id, next)
            } catch {
                guard let self, self.info.id == id else { return }
                self.info.isFavorite = !next
            }
        }
    }

    /// The stage closed the player: the live session is stopped too.
    func stop() {
        guard !isStopped else { return }
        isStopped = true
        tuner?.stop()
        programTask?.cancel()
        retryTask?.cancel()
        infoTask?.cancel()
        live.onState = nil
        live.onSession = nil
        live.leave()
    }

    // MARK: - The world

    func handle(_ event: TVRealtimeEvent, lineupChanged: Bool) {
        switch event {
        case .sessionEnded(let ended): live.sessionEnded(ended)
        case .collectionsChanged where !lineupChanged: break
        default:
            tuner?.scheduleMayHaveChanged(lineupChanged: lineupChanged)
            refreshInfo()
        }
    }

    /// The Mac woke, or the server answers again: a slot may have ended meanwhile.
    func recheck() {
        tuner?.recheck()
        live.connectionRestored()
        refreshInfo()
    }

    /// The monitor confirmed the server is down. A live stream plays on until
    /// what it loaded runs out; the player says why nothing else happens.
    func connectionLost() {
        isServerUnavailable = true
        stage?.model?.isServerUnavailable = true
    }

    func connectionRestored() {
        isServerUnavailable = false
        stage?.model?.isServerUnavailable = false
        recheck()
    }

    /// A request got no answer. The monitor finds out whether the server is gone.
    func noteFailure(_ error: any Error) {
        if SiloTransportFailure.isUnreachable(error) { stage?.onServerUnreachable?() }
    }

    /// The window moved to a display that shows something else.
    func outputChanged() {
        Task { [weak self] in
            guard let self, let held = self.sessionCapabilities else { return }
            if self.measuredCapabilities() != held { self.live.outputChanged() }
        }
    }

    /// The file on air played to its end.
    func programEnded() {
        guard case .program(let playKey) = showing else { return }
        tuner?.programEnded(playKey: playKey)
    }

    /// The server gave up a play that stayed paused.
    func programPausedTooLong() {
        showing = .nothing
        present(message: .pausedTooLong)
    }

    // MARK: - What is on

    func apply(_ state: ChannelTuner.State) {
        guard !isStopped else { return }
        switch state {
        case .tuning: break
        case .onAir(let onAir, let playKey):
            live.leave()
            info.livePosition = { onAir.livePosition(at: .now) }
            info.allowsTimeshift = true
            play(onAir, playKey: playKey)
        case .unavailable(let between):
            live.leave()
            showing = .nothing
            present(message: between ? .betweenPrograms : .nothingPlaying)
            refreshInfo()
        case .live(let program):
            info.livePosition = nil
            if let program, let slot = PlayerChannel.slot(program, summary: nil, serverOffset: serverOffset),
               slot != info.now { refreshInfo() }
            live.watch(info.id)
            settled()
        case .notFound:
            live.leave()
            showing = .nothing
            present(message: .unavailableChannel)
        case .failed:
            present(message: .retrying)
        }
    }

    func play(_ onAir: ChannelTuner.OnAir, playKey: Int) {
        guard showing != .program(playKey: playKey) else { return }
        if case .program = showing, let model = stage?.model, model.hasVideo, !model.wantsToPlay {
            // Nothing starts by itself behind a pause. Play picks the channel up.
            waitingForPlay = true
            showing = .program(playKey: playKey)
            model.onPlay = { [weak self] in
                guard let self, self.waitingForPlay else { return }
                self.waitingForPlay = false
                self.showing = .nothing
                self.tuner?.retry()
            }
            return
        }
        showing = .program(playKey: playKey)
        waitingForPlay = false
        refreshInfo()
        present()
        programTask?.cancel()
        programTask = Task { [weak self] in
            do {
                guard let self, let scope = await self.scope() else { return }
                let broadcast = Broadcast(fileID: onAir.fileID, livePosition: { onAir.livePosition(at: .now) })
                let watch = try await self.client.watchState(itemID: onAir.mediaItemID, scope: scope)
                let request = try await PlaybackStarter(client: self.client).prepare(
                    itemID: onAir.mediaItemID, scope: scope, attemptID: UUID().uuidString.lowercased(),
                    watch: watch, queue: [onAir.mediaItemID], broadcast: broadcast)
                guard !Task.isCancelled, self.showing == .program(playKey: playKey), let stage = self.stage else { return }
                self.info.message = nil
                self.info.markers = PlaybackStarter.version(of: watch, for: broadcast)?.markers ?? []
                let model = await stage.start(request, relativeTo: NSApp.keyWindow, channel: self)
                guard !Task.isCancelled, self.showing == .program(playKey: playKey), let model else { return }
                if case .failed = model.stage { return self.programFailed() }
                self.programFailures = 0
                self.settled()
            } catch {
                guard let self, !Task.isCancelled, self.showing == .program(playKey: playKey) else { return }
                self.programFailed()
            }
        }
    }

    /// The schedule may no longer hold a file that did not start, so the channel
    /// is tuned again rather than the file asked for again.
    func programFailed() {
        showing = .nothing
        present(message: .programFailed)
        let wait = Self.programRetries[min(programFailures, Self.programRetries.count - 1)]
        programFailures += 1
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(wait)) } catch { return }
            self?.tuner?.retry()
        }
    }

    func settled() {
        onTuned?(info.id)
    }

    // MARK: - What the player shows

    static let noURL = URL(fileURLWithPath: "/")
    var serverOffset: TimeInterval = 0

    func makeModel() -> PlayerModel {
        let model = PlayerModel(
            title: info.now?.title ?? info.name, subtitle: info.now?.detail, itemID: info.id,
            backdropURL: backdrop, artworkServer: artworkServer)
        model.channel = info
        model.isServerUnavailable = isServerUnavailable
        return model
    }

    /// Covers the picture while a channel is opened, or says why it shows none.
    func present(message: ChannelMessage? = nil, stage next: PlayerModel.Stage = .connecting) {
        info.message = message
        let model = makeModel()
        model.update(stage: message == nil ? next : .paused)
        stage?.present(model, channel: self)
    }

    /// Reads the channels around this one, with what is on and what follows.
    func refreshInfo() {
        infoTask?.cancel()
        let id = info.id
        infoTask = Task { [weak self] in
            guard let self, let scope = await self.scope() else { return }
            self.artworkServer = ArtworkServerContext(scope: scope)
            guard let page = await self.lineupPage(around: id, scope), !Task.isCancelled, self.info.id == id else { return }
            self.serverOffset = page.serverTime.date.timeIntervalSinceNow
            let item = page.items.first { $0.channel.id == id }
            self.info.lineup = page.items
            self.info.adopt(id: id, item: item, serverOffset: self.serverOffset, baseURL: scope.baseURL)
            self.backdrop = item.flatMap(self.backdrop(of:))
        }
    }

    /// The list the viewer came from, else the whole lineup, else the channel
    /// alone: one the profile unlisted still plays but is in no list.
    func lineupPage(around id: String, _ scope: ProfileScope) async -> TVOnNowPage? {
        let around = [URLQueryItem(name: "around", value: id), URLQueryItem(name: "limit", value: String(Self.lineupLimit))]
        let wide = URLQueryItem(name: "backdrop_width", value: "1280")
        if let page = try? await client.tvOnNow(filter.queryItems + around + [wide], scope) { return page }
        if filter != TVListFilter(), let page = try? await client.tvOnNow(around + [wide], scope) { return page }
        return try? await client.tvOnNow([URLQueryItem(name: "channel_id", value: id), wide], scope)
    }

    func backdrop(of item: TVOnNowPage.Item) -> URL? {
        guard let baseURL = artworkServer?.baseURL else { return nil }
        return PlayerChannel.resolve(item.now?.summary?.backdropURL ?? item.now?.program.imageURL, baseURL)
    }
}
