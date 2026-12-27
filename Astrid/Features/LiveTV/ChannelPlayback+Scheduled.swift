//
//  ChannelPlayback+Scheduled.swift
//  Astrid
//
//  A scheduled programme on the player: an ordinary Silo playback of the version
//  that suits the viewer, joined where the channel is.
//

import AppKit
import Foundation

extension ChannelPlayback {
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
                try await self?.start(onAir, playKey: playKey)
            } catch {
                guard let self, !Task.isCancelled, self.showing == .program(playKey: playKey) else { return }
                self.programFailed()
            }
        }
    }

    /// Starts the version that suits the viewer. When it is gone, or the server
    /// put another in its place at the wrong position, the scheduled file is
    /// started instead.
    private func start(_ onAir: ChannelTuner.OnAir, playKey: Int) async throws {
        guard let scope = await scope() else { return }
        let watch = try await client.watchState(itemID: onAir.mediaItemID, scope: scope)
        var selection: Broadcast.Selection = pinsScheduledFile ? .pinned : .preferred
        while true {
            let request = try await PlaybackStarter(client: client).prepare(
                itemID: onAir.mediaItemID, scope: scope, attemptID: UUID().uuidString.lowercased(),
                watch: watch, queue: [onAir.mediaItemID],
                broadcast: Broadcast(
                    scheduledFileID: onAir.fileID, selection: selection,
                    livePosition: { onAir.livePosition(at: .now) }))
            guard !Task.isCancelled, showing == .program(playKey: playKey), let stage else { return }
            let asked = request.startRequest.fileID
            info.message = nil
            info.markers = watch.version(asked)?.markers ?? []
            programWatch = watch
            clock = ChannelClock(playKey: playKey, onAir: clock?.onAir ?? onAir)
            let model = await stage.start(request, relativeTo: NSApp.keyWindow, channel: self)
            guard !Task.isCancelled, showing == .program(playKey: playKey), let model else { return }
            if case .failed = model.stage {
                switch StartOutcome(stage.session?.startFailure, wasScheduledFile: asked == onAir.fileID) {
                case .startScheduledFile:
                    selection = .scheduled
                    continue
                case .refused(let reason): return present(message: .programRefused(reason))
                case .retry(let wait): return programFailed(notBefore: wait)
                }
            }
            if selection != .pinned, let plan = model.plan, !Broadcast.isAligned(
                plan, requested: asked, at: request.startRequest.startPositionSeconds, in: watch) {
                pinsScheduledFile = true
                selection = .pinned
                continue
            }
            programFailures = 0
            return settled()
        }
    }

    /// The server plays `plan`'s version, which can be another than the one
    /// asked for, and can change while the programme is on.
    func follow(_ plan: PlaybackPlan) {
        guard !waitingForPlay, case .program(let playKey) = showing, let clock, clock.playKey == playKey,
              let watch = programWatch, stage?.model?.plan?.planID == plan.planID else { return }
        self.clock?.follow(
            shift: watch.lengthDifference(of: watch.length(of: plan), from: clock.onAir.fileID), at: .now)
        if let version = watch.version(plan.effectiveMediaFileID) { info.markers = version.markers }
    }

    /// What follows a start that did not play.
    enum StartOutcome: Equatable {
        case startScheduledFile
        /// Final until something else is on.
        case refused(String)
        case retry(notBefore: TimeInterval)

        init(_ failure: PlaybackStartFailure?, wasScheduledFile: Bool) {
            self = switch failure {
            // The server looks for another version only after it refuses a
            // plan. A file that is gone gets none.
            case .transport(.mediaUnavailable) where !wasScheduledFile: .startScheduledFile
            case .refused(let terminal) where !terminal.isRetryable: .refused(PlaybackNotice.from(terminal: terminal).message)
            case .transport(.dependencyUnavailable(let wait)): .retry(notBefore: TimeInterval(wait))
            default: .retry(notBefore: 0)
            }
        }
    }

    /// The schedule may no longer hold a file that did not start, so the channel
    /// is tuned again rather than the file asked for again.
    func programFailed(notBefore least: TimeInterval = 0) {
        showing = .nothing
        present(message: .programFailed)
        let wait = max(least, Self.programRetries[min(programFailures, Self.programRetries.count - 1)])
        programFailures += 1
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(wait)) } catch { return }
            self?.tuner?.retry()
        }
    }
}
