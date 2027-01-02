//
//  EpisodeSwitcherModel.swift
//  Astrid
//

import Foundation
import Observation

/// The series' episodes as the player's panel shows them. It lives as long as
/// one playback, so a season browsed twice is shown at once and refreshed
/// behind it when the panel is next opened.
@MainActor
@Observable
final class EpisodeSwitcherModel {
    nonisolated struct Season: Identifiable, Equatable, Sendable {
        let number: Int
        let title: String
        var id: Int { number }

        init(number: Int, title: String? = nil) {
            self.number = number
            self.title = title ?? EpisodeGroupNaming.label(number: number) ?? L10n.string("Episodes")
        }
    }

    struct Source {
        let seasons: @MainActor () async -> [Season]
        let episodes: @MainActor (Int) async throws -> EpisodeListing
        let isServerUnavailable: @MainActor () -> Bool
    }

    /// The episode the viewer chose, with its season's playable episodes in
    /// order for automatic continuation.
    struct Choice: Equatable {
        let episodeID: String
        let season: Int
        let seasonEpisodeIDs: [String]
    }

    enum Phase: Equatable {
        case loading
        case loaded
        /// Silo is out of reach and nothing here is downloaded.
        case offline
        case failed
    }

    enum Availability: Equatable {
        case available
        /// Silo has no file this profile can play.
        case unavailable
        /// Playable from Silo, which is out of reach.
        case notDownloaded
    }

    private(set) var seasons: [Season]
    private(set) var selectedSeason: Int
    private(set) var isChoosingSeason = false
    /// The row the arrow keys are on.
    private(set) var highlightedEpisodeID: String?
    private(set) var highlightedSeason: Int?
    /// The episode being started, while the player prepares it.
    private(set) var requestedEpisodeID: String?

    @ObservationIgnored var onChoose: (Choice) -> Void = { _ in }

    private var listings: [Int: EpisodeListing] = [:]
    private var failures: [Int: Phase] = [:]
    /// Seasons read since the panel opened.
    @ObservationIgnored private var refreshed: Set<Int> = []
    @ObservationIgnored private(set) var seasonsTask: Task<Void, Never>?
    @ObservationIgnored private(set) var listingTask: Task<Void, Never>?

    @ObservationIgnored private let episodeID: String
    @ObservationIgnored private let season: Int
    @ObservationIgnored private let episodeNumber: Int?
    @ObservationIgnored private let source: Source

    init(episodeID: String, season: Int, episodeNumber: Int?, source: Source) {
        self.episodeID = episodeID
        self.season = season
        self.episodeNumber = episodeNumber
        self.source = source
        selectedSeason = season
        seasons = [Season(number: season)]
    }

    // MARK: - What is shown

    var episodes: [EpisodeSummary] { listings[selectedSeason]?.episodes ?? [] }

    var phase: Phase {
        if listings[selectedSeason] != nil { return .loaded }
        return failures[selectedSeason] ?? .loading
    }

    var selectedSeasonTitle: String {
        groupLabel(for: selectedSeason)
    }

    var playingEpisodeLabel: String? {
        guard let episodeNumber else { return nil }
        return EpisodeGroupNaming.episodeLabel(group: groupLabel(for: season), number: episodeNumber)
    }

    func groupLabel(for number: Int) -> String {
        seasons.first { $0.number == number }?.title ?? Season(number: number).title
    }

    var isServerUnavailable: Bool { source.isServerUnavailable() }

    /// The row that is playing, when the season on screen holds it.
    var currentRowID: String? {
        guard selectedSeason == season else { return nil }
        return EpisodeNavigationPlanner.rowIndex(
            currentEpisodeID: episodeID, episodeNumber: episodeNumber, in: episodes).map { episodes[$0].id }
    }

    func availability(of episode: EpisodeSummary) -> Availability {
        if listings[selectedSeason]?.downloadedIDs.contains(episode.id) == true { return .available }
        if !episode.hasReadableFile { return .unavailable }
        return isServerUnavailable ? .notDownloaded : .available
    }

    // MARK: - Browsing

    /// Starts from the season that is playing each time.
    func open() {
        isChoosingSeason = false
        highlightedSeason = nil
        requestedEpisodeID = nil
        selectedSeason = season
        highlightedEpisodeID = nil
        reload()
    }

    /// Stops reads nobody is waiting for.
    func close() {
        seasonsTask?.cancel()
        listingTask?.cancel()
    }

    /// Reads the seasons and the one on screen again, keeping what is shown.
    func reload() {
        refreshGroupNames()
        refreshed = []
        readSelectedSeason()
    }

    func refreshGroupNames() {
        seasonsTask?.cancel()
        seasonsTask = Task { [weak self, source] in
            let seasons = await source.seasons()
            guard let self, !Task.isCancelled else { return }
            let isKnown = seasons.contains { $0.number == self.season }
            // The playing season stays reachable whatever the list says. An
            // outage does not take away seasons already listed.
            guard isKnown, !(self.isServerUnavailable && seasons.count < self.seasons.count) else { return }
            self.seasons = seasons
        }
    }

    func select(season: Int) {
        isChoosingSeason = false
        highlightedSeason = nil
        guard season != selectedSeason else { return }
        selectedSeason = season
        highlightedEpisodeID = nil
        readSelectedSeason()
    }

    func toggleSeasonChoice() {
        guard seasons.count > 1 else { return }
        isChoosingSeason.toggle()
        highlightedSeason = nil
    }

    private func readSelectedSeason() {
        listingTask?.cancel()
        let season = selectedSeason
        guard !refreshed.contains(season) else { return }
        failures[season] = nil
        listingTask = Task { [weak self, source] in
            do {
                let listing = try await source.episodes(season)
                guard let self, !Task.isCancelled else { return }
                self.refreshed.insert(season)
                self.listings[season] = listing.replacing(self.listings[season])
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.failures[season] = error as? PlaybackSourceError == .serverUnavailable ? .offline : .failed
            }
        }
    }

    // MARK: - Keyboard

    /// Moves through the seasons or the playable episodes, whichever is on
    /// screen, stopping at either end.
    func moveHighlight(by offset: Int) {
        if isChoosingSeason {
            highlightedSeason = Self.step(
                from: highlightedSeason ?? selectedSeason, by: offset, in: seasons.map(\.number))
        } else {
            let current = currentRowID
            let rows = episodes.filter { $0.id == current || availability(of: $0) == .available }
            highlightedEpisodeID = Self.step(from: highlightedEpisodeID ?? current, by: offset, in: rows.map(\.id))
        }
    }

    func stepSeason(by offset: Int) {
        guard let next = Self.step(from: selectedSeason, by: offset, in: seasons.map(\.number)) else { return }
        select(season: next)
    }

    private static func step<ID: Equatable>(from id: ID?, by offset: Int, in ids: [ID]) -> ID? {
        guard let id, let index = ids.firstIndex(of: id) else { return offset > 0 ? ids.first : ids.last }
        return ids[min(max(index + offset, 0), ids.count - 1)]
    }

    // MARK: - Choosing

    /// Asks for an episode. False when it cannot be played.
    fileprivate func choose(_ id: String) -> Bool {
        guard let episode = episodes.first(where: { $0.id == id }), availability(of: episode) == .available
        else { return false }
        requestedEpisodeID = id
        return true
    }

    fileprivate func startRequestedEpisode() {
        guard let requestedEpisodeID else { return }
        onChoose(Choice(
            episodeID: requestedEpisodeID, season: selectedSeason,
            seasonEpisodeIDs: episodes.filter { availability(of: $0) == .available }.map(\.id)))
    }
}

@MainActor
extension PlayerModel {
    func toggleEpisodes() {
        if openMenu == .episodes { return closeEpisodes() }
        guard let episodeSwitcher else { return }
        episodeSwitcher.open()
        openMenu(.episodes)
    }

    func closeEpisodes() {
        guard openMenu == .episodes else { return }
        episodeSwitcher?.close()
        closeMenu()
        controls.setMenuOpen(false)
        controls.reveal()
    }

    /// Escape leaves the season list first, then the panel.
    func stepBackFromEpisodes() {
        if episodeSwitcher?.isChoosingSeason == true {
            episodeSwitcher?.toggleSeasonChoice()
        } else {
            closeEpisodes()
        }
    }

    /// Changes to an episode from the panel, through the same guarded
    /// transition as Previous and Next. This one plays on until it is ready.
    func playEpisode(_ id: String) {
        guard let episodeSwitcher else { return }
        if id == episodeSwitcher.currentRowID { return closeEpisodes() }
        guard !isChangingEpisode, !isStartingNext, episodeSwitcher.choose(id) else { return }
        isChangingEpisode = true
        episodeSwitcher.startRequestedEpisode()
    }
}
