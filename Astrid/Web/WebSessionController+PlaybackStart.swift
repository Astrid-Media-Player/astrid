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
}

extension WebSessionController {

    func scope() async -> ProfileScope? {
        await homeModel?.scope()
    }

    func handleStartItem(_ payload: [String: WebJSON]?) async throws {
        let fields = try Self.requireObject(payload, allowed: ["itemID", "fromBeginning"])
        let itemID = try Self.stringField(fields, "itemID")
        play(itemID, fromBeginning: fields["fromBeginning"]?.boolValue() ?? false)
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
        guard let prompt = resumePrompt, prompt.itemID == itemID else { return }
        resumePrompt = nil
        let startPosition: Double? = resume ? prompt.position : 0
        if let downloadID = prompt.offlineDownloadID {
            await startOfflinePlayback(downloadID: downloadID, startPosition: startPosition)
            return
        }
        await startPlayback(prompt, startPosition: startPosition)
    }

    /// Presents the one shared Resume Watching prompt for a saved position.
    func presentResumePrompt(
        itemID: String, scope: ProfileScope, watch: WatchState, position: Double,
        queue: [String], tracks: TitleTrackChoice? = nil, offlineDownloadID: String? = nil
    ) {
        resumePrompt = ResumePrompt(
            itemID: itemID, scope: scope, watch: watch, position: position,
            queue: queue, tracks: tracks, offlineDownloadID: offlineDownloadID)
        emitEvent(
            WebBridgeEvents.resume,
            WebResumePrompt(itemID: itemID, title: watch.title, positionSeconds: position))
    }

    /// Starts an item. With `fromBeginning` the item starts at 0, skipping the
    /// resume prompt ("Play from beginning").
    func play(_ itemID: String, fromBeginning: Bool = false, tracks: TitleTrackChoice? = nil) {
        Task {
            guard let scope = await scope() else { return }
            do {
                let watch = try await playback.playbackStartClient.watchState(
                    itemID: itemID, scope: scope)
                if let position = watch.savedResumePosition, !fromBeginning {
                    presentResumePrompt(
                        itemID: itemID, scope: scope, watch: watch, position: position,
                        queue: [itemID], tracks: tracks)
                } else {
                    let prompt = ResumePrompt(
                        itemID: itemID, scope: scope, watch: watch, position: nil, queue: [itemID], tracks: tracks)
                    await startPlayback(prompt, startPosition: fromBeginning ? 0 : nil)
                }
            } catch {
                noteUnreachableFailure(error)
                emitPlaybackFailure(Self.startFailureMessage(for: error))
            }
        }
    }

    func playSeries(_ seriesID: String) {
        Task {
            guard let scope = await scope() else { return }
            guard let resolution = await SeriesCardPlayback.load(
                seriesID: seriesID, client: HomeClient(), scope: scope
            ) else {
                emitPlaybackFailure(PlaybackStartError.seriesIsNotPlayable.message)
                return
            }
            switch resolution {
            case .play(let plan): play(plan)
            case .unavailable(let reason): emitPlaybackFailure(reason.help)
            }
        }
    }

    func play(_ plan: PlaybackSelection) {
        play(plan, automaticStarts: 0)
    }

    func play(_ plan: PlaybackSelection, automaticStarts: Int, tracks: TitleTrackChoice? = nil) {
        guard plan.action != .playMovie else {
            play(plan.targetEpisodeID, tracks: tracks)
            return
        }
        let source = automaticStarts > 0 ? playback.model : nil
        Task {
            guard let scope = await scope() else {
                if playback.model === source { source?.restorePlayingNext() }
                return
            }
            do {
                let watch = try await playback.playbackStartClient.watchState(
                    itemID: plan.targetEpisodeID, scope: scope)
                guard source == nil || playback.model === source else { return }
                let prompt = ResumePrompt(
                    itemID: plan.targetEpisodeID, scope: scope, watch: watch,
                    position: nil, queue: plan.queue, tracks: tracks)
                await startPlayback(prompt, startPosition: plan.start.startPositionSeconds, queue: plan.queue,
                    automaticStarts: automaticStarts)
            } catch {
                guard source == nil || playback.model === source else { return }
                source?.restorePlayingNext()
                noteUnreachableFailure(error)
                emitPlaybackFailure(Self.startFailureMessage(for: error))
            }
        }
    }

    func resumeAfterTimeout(_ prompt: ResumePrompt) async {
        // Consume the presented prompt before any suspension: a repeated press
        // or a failure must not present it again or start twice.
        guard playback.consumePausedTimeoutPrompt(prompt) else { return }
        guard let currentScope = await scope() else {
            emitPlaybackFailure(L10n.string("Playback could not start."))
            return
        }
        // The access token can refresh while the title is paused. The prompt
        // belongs to the profile, not to the credentials it was captured with,
        // so resume with the current scope instead of comparing tokens and
        // silently dropping the resume.
        guard currentScope.addressesSameProfile(as: prompt.scope) else { return }
        guard playback.mode == .hidden else { return }
        let resumed = ResumePrompt(
            itemID: prompt.itemID, scope: currentScope, watch: prompt.watch,
            position: prompt.position, queue: prompt.queue, tracks: prompt.tracks)
        await startPlayback(resumed, startPosition: prompt.position)
    }

    func startPlayback(_ prompt: ResumePrompt, startPosition: Double?, queue: [String]? = nil,
                       automaticStarts: Int = 0) async {
        resumePrompt = nil
        let loading = playback.prepare(
            watch: prompt.watch, itemID: prompt.itemID, scope: prompt.scope)
        let spoilerRevision = playback.episodeSpoilersRevision
        do {
            var request = try await makePlaybackRequest(
                prompt, startPosition: startPosition, queue: queue)
            playback.reconcileEpisodeSpoilers(of: &request, preparedAt: spoilerRevision)
            guard playback.model === loading else { return }
            await playback.start(request, relativeTo: NSApp.keyWindow, automaticStarts: automaticStarts)
        } catch {
            guard playback.model === loading else { return }
            playback.stop()
            noteUnreachableFailure(error)
            emitPlaybackFailure(Self.startFailureMessage(for: error))
        }
    }

    func makePlaybackRequest(
        _ prompt: ResumePrompt, startPosition: Double?, queue: [String]?
    ) async throws -> PlaybackRequest {
        try await PlaybackStarter(client: playback.playbackStartClient)
            .prepare(
                itemID: prompt.itemID, scope: prompt.scope,
                attemptID: UUID().uuidString,
                capabilitiesProbe: playbackCapabilityProbe,
                watch: prompt.watch,
                startPosition: startPosition, queue: queue ?? prompt.queue, tracks: prompt.tracks,
                container: modelContext.container)
    }

    func handleEndOfMedia(_ action: EndOfMediaAction) {
        switch action {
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

    func emitPlaybackFailure(_ message: String) {
        emitEvent(WebBridgeEvents.playbackFailure, WebPlaybackFailure(message: message))
    }

    static func startFailureMessage(for error: Error) -> String {
        (error as? PlaybackStartError)?.message ?? "Playback could not start."
    }
}
