//
//  WebSessionController+PlaybackStart.swift
//  Astrid
//
//  Playback start for the session controller: turning a play request into a
//  prepared playback request and starting the live stage. Split out of
//  WebSessionController+Browsing.swift so each file stays within the lint
//  file-length limit.
//

import AppKit
import Foundation
import Observation
import SwiftData

/// A Play press that found a saved position: what the prompt offers and what
/// the start request is built from once the viewer chooses.
struct ResumePrompt {
    let id = UUID()
    let itemID: String
    let scope: ProfileScope
    let watch: WatchState
    /// The saved position the prompt offers, or nil when the start needs no
    /// choice (no meaningful saved point).
    let position: Double?
    /// The automatic-continuation queue for the start, with `itemID` first.
    var queue: [String]
    var tracks: TitleTrackChoice?
    /// Set when this prompt came from a completed local download: answering it
    /// starts that file again, never a Silo stream.
    var offlineDownloadID: String?
    /// The file `position` is inside, when it is not a position in the whole
    /// title.
    var positionFileID: Int?
}

/// Which Play request may reach the player.
///
/// Resolving a title waits on the server, so several requests can be on their
/// way at once and answer in any order. The newest one wins, and the rest are
/// dropped wherever they had got to.
struct PlaybackClaim {
    private(set) var current: UInt64 = 0
    /// The viewer's own request while it is still being resolved.
    private var resolving: UInt64?

    /// Supersedes every earlier request.
    @discardableResult
    mutating func claim() -> UInt64 {
        current &+= 1
        resolving = nil
        return current
    }

    /// Claims for a request that has to be resolved first. The next episode
    /// starting by itself never takes over from a title the viewer just chose.
    mutating func claimResolution(isAutomatic: Bool) -> UInt64? {
        if isAutomatic, resolving != nil { return nil }
        let id = claim()
        if !isAutomatic { resolving = id }
        return id
    }

    mutating func resolved(_ id: UInt64) {
        if resolving == id { resolving = nil }
    }
}

extension WebSessionController {

    func scope() async -> ProfileScope? {
        await homeModel?.scope()
    }

    func handleStartItem(_ payload: [String: WebJSON]?) async throws {
        let fields = try Self.requireObject(
            payload, allowed: ["itemID", "fromBeginning", "source", "chapterIndex", "resumeChapter"])
        let itemID = try Self.stringField(fields, "itemID")
        let preference = try playbackSourcePreference(fields["source"]?.stringValue)
        if fields["chapterIndex"] != nil || fields["resumeChapter"] != nil {
            guard let index = fields["chapterIndex"]?.intValue, index >= 0 else {
                throw WebBridgeError.invalidPayload("invalid chapter index")
            }
            let resume = fields["resumeChapter"] == nil ? false : try Self.boolField(fields, "resumeChapter")
            await startResolvedPlayback(itemID: itemID, preference: .server, chapterIndex: index, resumeChapter: resume)
            return
        }
        play(
            itemID, fromBeginning: fields["fromBeginning"]?.boolValue() ?? false,
            preference: preference)
    }

    func handleStartSeries(_ payload: [String: WebJSON]?) async throws {
        let fields = try Self.requireObject(payload, allowed: ["seriesID"])
        let seriesID = try Self.stringField(fields, "seriesID")
        playSeries(seriesID)
    }

    func handleAnswerResume(_ payload: [String: WebJSON]?) async throws {
        let fields = try Self.requireObject(payload, allowed: ["itemID", "resume"])
        let itemID = try Self.stringField(fields, "itemID")
        let resume = try Self.boolField(fields, "resume")
        guard var prompt = resumePrompt, prompt.itemID == itemID else { return }
        resumePrompt = nil
        if !resume { prompt.positionFileID = nil }
        let startPosition: Double? = resume ? prompt.position : 0
        if let downloadID = prompt.offlineDownloadID {
            await startOfflinePlayback(
                downloadID: downloadID, startPosition: startPosition, queue: prompt.queue)
            return
        }
        await startPlayback(prompt, startPosition: startPosition, requestedAt: nowSeconds())
    }

    /// Presents the one shared Resume Watching prompt for a saved position.
    func presentResumePrompt(
        itemID: String, scope: ProfileScope, watch: WatchState, position: Double,
        queue: [String], tracks: TitleTrackChoice? = nil, offlineDownloadID: String? = nil,
        positionFileID: Int? = nil
    ) {
        resumePrompt = ResumePrompt(
            itemID: itemID, scope: scope, watch: watch, position: position,
            queue: queue, tracks: tracks, offlineDownloadID: offlineDownloadID,
            positionFileID: positionFileID)
        emitEvent(
            WebBridgeEvents.resume,
            WebResumePrompt(itemID: itemID, title: watch.title, positionSeconds: position))
    }

    /// Starts an item from its media identity. Automatic resolution plays a
    /// valid downloaded copy first; `preference` lets an explicit server
    /// action override that default. `fromBeginning` starts at 0 and skips the
    /// resume prompt ("Play from beginning").
    func play(
        _ itemID: String, fromBeginning: Bool = false, tracks: TitleTrackChoice? = nil,
        preference: PlaybackSourcePreference = .automatic
    ) {
        Task {
            await startResolvedPlayback(
                itemID: itemID, preference: preference,
                fromBeginning: fromBeginning, tracks: tracks, offerResumePrompt: true)
        }
    }

    func playSeries(_ seriesID: String) {
        Task {
            guard let request = playbackClaim.claimResolution(isAutomatic: false) else { return }
            defer { playbackClaim.resolved(request) }
            if isServerUnavailable,
               let localEpisodeID = playbackSourceResolver.localSeriesEpisodeID(seriesID: seriesID) {
                await startResolvedPlayback(
                    itemID: localEpisodeID, preference: .automatic, offerResumePrompt: true)
                return
            }
            guard let scope = await scope() else { return }
            let resolution = await SeriesCardPlayback.load(
                seriesID: seriesID, client: HomeClient(), scope: scope)
            guard playbackClaim.current == request else { return }
            guard let resolution else {
                emitPlaybackFailure(PlaybackStartError.seriesIsNotPlayable.message, itemID: seriesID)
                return
            }
            switch resolution {
            case .play(let plan): play(plan)
            case .unavailable(let reason): emitPlaybackFailure(reason.help, itemID: seriesID)
            }
        }
    }

    func play(_ plan: PlaybackSelection, preference: PlaybackSourcePreference = .automatic) {
        play(plan, automaticStarts: 0, preference: preference)
    }

    func play(
        _ plan: PlaybackSelection, automaticStarts: Int,
        tracks: TitleTrackChoice? = nil,
        preference: PlaybackSourcePreference = .automatic
    ) {
        if plan.action == .playMovie {
            Task {
                await startResolvedPlayback(
                    itemID: plan.targetEpisodeID, preference: preference,
                    tracks: tracks, automaticStarts: automaticStarts, offerResumePrompt: true)
            }
            return
        }
        let source = automaticStarts > 0 ? playback.model : nil
        Task {
            await startResolvedPlayback(
                itemID: plan.targetEpisodeID, preference: preference,
                fromBeginning: plan.start == .fromBeginning,
                queue: plan.queue, tracks: tracks,
                fallbackStartPosition: plan.start.isResume ? plan.start.startPositionSeconds : nil,
                automaticStarts: automaticStarts, offerResumePrompt: true,
                isEpisodePlay: plan.action == .playEpisode,
                restorePlayingNextFor: source)
        }
    }

    func resumeAfterTimeout(_ prompt: ResumePrompt) async {
        // Consume the presented prompt before any suspension: a repeated press
        // or a failure must not present it again or start twice.
        guard playback.consumePausedTimeoutPrompt(prompt) else { return }
        guard playback.mode == .hidden else { return }
        if let downloadID = prompt.offlineDownloadID {
            await startOfflinePlayback(
                downloadID: downloadID, startPosition: prompt.position, queue: prompt.queue)
            return
        }
        let request = playbackClaim.claim()
        let currentScope = await scope()
        guard playbackClaim.current == request else { return }
        guard let currentScope else {
            emitPlaybackFailure(L10n.string("Playback could not start."), itemID: prompt.itemID)
            return
        }
        // The access token can refresh while the title is paused. The prompt
        // belongs to the profile, not to the credentials it was captured with,
        // so resume with the current scope instead of comparing tokens and
        // silently dropping the resume.
        guard currentScope.addressesSameProfile(as: prompt.scope) else { return }
        let resumed = ResumePrompt(
            itemID: prompt.itemID, scope: currentScope, watch: prompt.watch,
            position: prompt.position, queue: prompt.queue, tracks: prompt.tracks,
            positionFileID: prompt.positionFileID)
        await startPlayback(resumed, startPosition: prompt.position, requestedAt: nowSeconds())
    }

    func startPlayback(_ prompt: ResumePrompt, startPosition: Double?, queue: [String]? = nil,
                       automaticStarts: Int = 0, requestedAt: Double? = nil) async {
        playbackClaim.claim()
        resumePrompt = nil
        let loading = playback.prepare(
            watch: prompt.watch, itemID: prompt.itemID, scope: prompt.scope, bookPosition: startPosition)
        let spoilerRevision = playback.episodeSpoilersRevision
        let skipIntervals = playback.skipIntervals
        do {
            var request = try await makePlaybackRequest(
                prompt, startPosition: startPosition, queue: queue)
            if request.watch.isAudiobook {
                var book = titleModels[request.itemID]?.detail?.audiobook
                if book == nil {
                    book = try? await HomeClient().item(
                        itemID: request.itemID, request.scope, posterWidth: nil, backdropWidth: nil).audiobook
                }
                request.audiobookCredits = book?.creditLines ?? []
            }
            request.requestedAt = requestedAt
            playback.reconcileEpisodeSpoilers(of: &request, preparedAt: spoilerRevision)
            playback.reconcileSkipIntervals(of: &request, preparedWith: skipIntervals)
            guard playback.model === loading else { return }
            await playback.start(request, relativeTo: NSApp.keyWindow, automaticStarts: automaticStarts)
        } catch {
            guard playback.model === loading else { return }
            playback.stop()
            noteUnreachableFailure(error)
            emitPlaybackFailure(Self.startFailureMessage(for: error), itemID: prompt.itemID)
        }
    }

    func makePlaybackRequest(
        _ prompt: ResumePrompt, startPosition: Double?, queue: [String]?
    ) async throws -> PlaybackRequest {
        try await playbackSourceResolver.makeStreamRequest(
            PlaybackSourceResolver.StreamRequestSpec(
                itemID: prompt.itemID, scope: prompt.scope, watch: prompt.watch,
                startPosition: startPosition, positionFileID: prompt.positionFileID,
                queue: queue ?? prompt.queue, tracks: prompt.tracks))
    }

    func handleEndOfMedia(_ action: EndOfMediaAction) {
        switch action {
        case .playNext(let next, _) where continueShuffle(to: next):
            break
        case .playNext(let next, let remaining):
            play(PlaybackSelection(
                targetEpisodeID: next,
                start: .fromBeginning,
                queue: remaining,
                label: .playEpisode,
                resumesSession: false,
                action: .continueNext), automaticStarts: (playback.model?.stillWatching.automaticStarts ?? 0) + 1)
        case .returnToTitle(let itemID):
            // A detached player must not take over the page being browsed.
            let detached = playback.mode == .mini || playback.model?.isPictureInPictureActive == true
            let wasOffline = playback.currentRequest?.transport is OfflinePlaybackTransport
            playback.stop()
            if !detached, !wasOffline { emitNavigation(itemID) }
        }
    }

    func emitPlaybackFailure(_ message: String, itemID: String? = nil, title: String? = nil) {
        let title = title ?? itemID.flatMap(playbackTitle)
        emitEvent(WebBridgeEvents.playbackFailure, WebPlaybackFailure(message: message, title: title))
    }

    /// The item's name from the page or Home card Play was pressed on.
    private func playbackTitle(_ itemID: String) -> String? {
        if let detail = titleModels[itemID]?.detail { return detail.toastName }
        guard let card = homeModel?.rows.lazy.flatMap(\.items).first(where: { $0.id == itemID }) else { return nil }
        return card.isEpisode ? card.subtitle ?? card.title : card.title
    }

    static func startFailureMessage(for error: Error) -> String {
        (error as? PlaybackStartError)?.message ?? L10n.string("Playback could not start.")
    }
}
