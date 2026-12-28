//
//  PlayerChannel.swift
//  Astrid
//
//  The channel the player is on, as its controls show it. It outlives the
//  programmes that play on it: each gets a fresh `PlayerModel` and shares this.
//

import Foundation
import Observation

@MainActor
@Observable
final class PlayerChannel {
    /// What is on, or follows, in the words the player shows.
    struct Slot: Equatable {
        let title: String
        var detail: String?
        /// On this Mac's clock.
        let start: Date
        let end: Date
    }

    /// The rewind window of a live session, on the player's clock.
    struct Window: Equatable {
        var start: Double
        var end: Double
        var behind: Double
        var isAtEdge: Bool
        var canRewind: Bool { end - start > Self.shortest }
        /// A window shorter than this is the stream's own buffer, not a rewind.
        static let shortest: Double = 30
    }

    struct Caption: Identifiable, Equatable {
        let id: Int
        let name: String
    }

    /// What tells a channel from the others at a glance.
    struct Mark: Equatable {
        let id: String
        let name: String
        var color: String?
        var logoURL: URL?
        var logoTone: String?

        /// "Movies Marathon" is MM and "Planet" is PL.
        var initials: String {
            let words = name.split { " -_/".contains($0) }.filter { $0.first?.isLetter == true || $0.first?.isNumber == true }
            let letters = words.count > 1 ? String(words.prefix(2).compactMap(\.first)) : String(name.prefix(2))
            return letters.uppercased()
        }
    }

    /// Further behind than this reads as paused or rewound.
    static let behindThreshold: Double = 15

    private(set) var id: String
    private(set) var name = ""
    private(set) var number: String?
    private(set) var mark: Mark
    @ObservationIgnored private var baseURL: URL?
    private(set) var isLive = false
    var isFavorite = false
    var now: Slot?
    var next: Slot?
    var message: ChannelMessage?
    var window: Window?
    var captions: [Caption] = []
    var selectedCaption: Int?
    /// How many captions the session says the stream carries.
    @ObservationIgnored var captionCount = 0
    /// The channels around this one, for the channel list and up and down.
    var lineup: [TVOnNowPage.Item] = []
    private(set) var screenLogo: ScreenLogo?
    var showsScreenLogo = false
    /// The credits and the like of the file on air, which the logo can keep off.
    var markers: [MarkerSpan] = []
    /// Whether the viewer may pause and rewind. Only a live session can say no.
    var allowsTimeshift = true
    /// The viewer's setting: Play after a pause goes to live.
    @ObservationIgnored var resumesAtLive: () -> Bool = { false }
    /// The viewer moved to a place of their own during this pause.
    @ObservationIgnored var hasSoughtWhilePaused = false
    /// When the logo was first shown for this tune.
    @ObservationIgnored var logoTunedAt: Date?

    /// Where a scheduled channel is in the file on air; nil on a live session.
    @ObservationIgnored var livePosition: (() -> Double)?
    /// The server chose, or changed, the version that plays.
    @ObservationIgnored var onPlan: (PlaybackPlan) -> Void = { _ in }
    @ObservationIgnored var onWatch: (String) -> Void = { _ in }
    @ObservationIgnored var onToggleFavorite: () -> Void = {}
    @ObservationIgnored var onRetry: () -> Void = {}
    @ObservationIgnored var onGoLive: () -> Void = {}
    @ObservationIgnored var onSelectCaption: (Int?) -> Void = { _ in }

    struct ScreenLogo: Equatable {
        let style: TVOnScreenLogo
        let url: URL
    }

    init(id: String) {
        self.id = id
        mark = Mark(id: id, name: "")
    }

    /// Takes on a channel, dropping what belonged to the one before.
    func adopt(id: String, item: TVOnNowPage.Item?, serverOffset: TimeInterval, baseURL: URL) {
        if self.id != id {
            now = nil
            next = nil
            window = nil
            captions = []
            selectedCaption = nil
            livePosition = nil
            allowsTimeshift = true
            message = nil
            name = ""
            number = nil
            mark = Mark(id: id, name: "")
            screenLogo = nil
            markers = []
            logoTunedAt = nil
        }
        self.id = id
        guard let item else { return }
        let channel = item.channel
        name = channel.name
        number = channel.number
        isLive = channel.mode == "live"
        isFavorite = channel.favorite
        self.baseURL = baseURL
        mark = mark(of: channel)
        screenLogo = channel.onScreenLogo.flatMap { style in
            guard style.enabled, let url = Self.resolve(channel.onScreenLogoURL, baseURL) else { return nil }
            return ScreenLogo(style: style, url: url)
        }
        now = item.now.flatMap { Self.slot($0.program, summary: $0.summary, serverOffset: serverOffset) }
        next = item.next.flatMap { Self.slot($0.program, summary: $0.summary, serverOffset: serverOffset) }
    }

    /// How far behind the channel the picture is.
    func secondsBehind(position: Double) -> Double {
        if let livePosition { return max(0, livePosition() - position) }
        return window?.behind ?? 0
    }

    func isAtLive(position: Double) -> Bool {
        if livePosition != nil { return secondsBehind(position: position) <= Self.behindThreshold }
        return window?.isAtEdge ?? true
    }

    func mark(of channel: TVChannel) -> Mark {
        Mark(id: channel.id, name: channel.name, color: channel.color,
             logoURL: baseURL.flatMap { Self.resolve(channel.logoURL, $0) }, logoTone: channel.logoTone)
    }

    var previousChannel: TVChannel? { neighbour(-1) }
    var nextChannel: TVChannel? { neighbour(1) }

    /// The channel `step` places on in the lineup, wrapping at its ends.
    private func neighbour(_ step: Int) -> TVChannel? {
        guard lineup.count > 1, let index = lineup.firstIndex(where: { $0.channel.id == id }) else { return nil }
        return lineup[(index + step + lineup.count) % lineup.count].channel
    }

    static func resolve(_ raw: String?, _ baseURL: URL) -> URL? {
        guard let raw, let url = URL(string: raw),
              case .success(let resolved) = ArtworkURLResolver.resolve(url, against: baseURL) else { return nil }
        return resolved.url
    }

    /// A programme in the player's words; nil when no guide says what is on.
    static func slot(_ program: TVProgram, summary: TVProgramSummary?, serverOffset: TimeInterval) -> Slot? {
        guard !program.isUnlisted else { return nil }
        return Slot(
            title: TVText.heading(program, summary), detail: TVText.episodeLine(program, summary),
            start: program.startAt.date.addingTimeInterval(-serverOffset),
            end: program.endAt.date.addingTimeInterval(-serverOffset))
    }
}

/// How programmes are named, for the player and the browsing screens alike.
nonisolated enum TVText {
    static func number(_ number: String) -> String {
        L10n.string("Ch {number}", arguments: ["number": number])
    }

    /// "Movies Marathon · Ch 1", as the browsing screens name it.
    static func channel(_ name: String, number: String?) -> String {
        [name, number.map(self.number)].compactMap { $0 }.joined(separator: " · ")
    }

    static func heading(_ program: TVProgram, _ summary: TVProgramSummary?) -> String {
        summary?.seriesTitle ?? summary?.title ?? program.title
    }

    /// "S2 E5 · Landfall", or nil for anything that is not an episode.
    static func episodeLine(_ program: TVProgram, _ summary: TVProgramSummary?) -> String? {
        let season = summary?.seasonNumber ?? program.seasonNumber
        let episode = summary?.episodeNumber ?? program.episodeNumber
        let number = [season.map { "S\($0)" }, episode.map { "E\($0)" }].compactMap { $0 }.joined(separator: " ")
        let title = summary?.type == "episode" ? summary?.title : program.subtitle
        let parts = [number, title ?? ""].filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
