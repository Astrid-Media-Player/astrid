//
//  LiveSessionController+Running.swift
//  Astrid
//
//  What follows an answer: a refused start, and a session until it ends.
//

import Foundation

extension LiveSessionController {
    // MARK: - Refusals

    /// A start that was answered and then came to nothing.
    func openingOver(_ mine: Held) {
        mine.heartbeat?.cancel()
        opening = nil
        if wasOvertaken(mine.session.endReason), restarts < Self.maximumRestarts {
            restarts += 1
            return begin(mine.channelID)
        }
        let wait = unavailableWait
        refuse(mine.channelID, .from(session: mine.session, wait: wait, now: service.now()), tookHEVC: mine.tookHEVC)
    }

    /// Whether a session was replaced by an earlier pick that arrived late.
    func wasOvertaken(_ reason: String?) -> Bool {
        reason == "replaced" && service.now().timeIntervalSince(pickedAt) < Self.overtakenWithin
    }

    func refuse(_ channelID: String, _ refused: LiveRefusal, tookHEVC: Bool) {
        var refusal = refused
        switch refused {
        case .unavailable, .failed:
            // A channel's HEVC and its H.264 rest apart from each other after a
            // failure, so the other form is asked for at once.
            if tookHEVC, restingHEVC.insert(channelID).inserted { return begin(channelID) }
        case .streamLimit(.conversionOff):
            // The HEVC is the only way: it is asked for again after its rest.
            if restingHEVC.remove(channelID) != nil {
                refusal = .unavailable(retryAt: service.now().addingTimeInterval(max(30, unavailableWait)))
            }
        default: break
        }
        if let held, held.channelID != channelID {
            // The server may have ended it to make room, so it is read first.
            held.isSuspect = true
            later(.away, after: Self.leftBehind) { controller in
                controller.discard(controller.held)
                controller.held = nil
            }
            return set(.refused(channelID: channelID, refusal: refusal, backTo: held.channelID))
        }
        if let held, held.session.isDirect, avoidsDirect {
            discard(held)
            self.held = nil
        }
        if let held, !held.session.isEnded {
            // A refused change of output or a turned-back pick: go on with what there is.
            set(.recovering(channelID: channelID))
            return recover(held, after: 0)
        }
        guard case .unavailable(let retryAt?) = refusal else {
            return set(.refused(channelID: channelID, refusal: refusal, backTo: nil))
        }
        let now = service.now()
        let since = unavailableSince ?? now
        unavailableSince = since
        guard now.timeIntervalSince(since) < Self.givesUp else {
            return set(.refused(channelID: channelID, refusal: .unavailable(retryAt: nil), backTo: nil))
        }
        unavailableFailures += 1
        set(.refused(channelID: channelID, refusal: refusal, backTo: nil))
        later(.retry, after: retryAt.timeIntervalSince(now)) { $0.begin(channelID) }
    }

    // MARK: - A running session

    func directFailed(_ reason: DirectLiveReader.End) {
        guard let held, held.session.isDirect, held.channelID == target, case .playing = state,
              flight == nil, opening == nil else { return }
        switch reason {
        case .denied:
            stop(held.session)
            return ended(held, reason: "access_changed")
        case .expired:
            return checkExpiredGrant(held)
        case .jump:
            setPaused(false)
            return follow(held)
        case _ where isPaused:
            // The paused buffer is gone. Release the slot and let Play
            // start a fresh session, even if connectivity returns first.
            discard(held)
            self.held = nil
            return set(.resting(channelID: held.channelID))
        case .decoder:
            // Aether may reject a hardware route after opening it. Give the
            // same source one clean libavcodec load before requesting HLS.
            if !held.softwareOnly {
                held.softwareOnly = true
                return follow(held)
            }
        case .retry(let delay):
            held.retryAfter = service.now().addingTimeInterval(delay)
            set(.recovering(channelID: held.channelID))
            return failedOnce(held, retryAfter: delay)
        case .eof:
            return directBodyEnded(held)
        case .unsupported:
            refreshCapabilities = true
        }
        replaceDirect(held)
    }

    private func checkExpiredGrant(_ mine: Held) {
        if !isPaused { set(.recovering(channelID: mine.channelID)) }
        timers[.recover] = Task { [weak self] in await self?.checkEnded(mine) }
    }

    private func directBodyEnded(_ mine: Held) {
        let now = service.now()
        mine.directEnds.removeAll { now.timeIntervalSince($0) >= 60 }
        mine.directEnds.append(now)
        if mine.directEnds.count >= 3 { return replaceDirect(mine) }
        set(.recovering(channelID: mine.channelID))
        failedOnce(mine)
    }

    private func replaceDirect(_ mine: Held) {
        guard !avoidsDirect else { return unreachable(mine.channelID) }
        avoidsDirect = true
        begin(mine.channelID)
    }

    func keepAlive(_ mine: Held) {
        mine.heartbeat?.cancel()
        mine.heartbeat = Task { [weak self, service] in
            while !Task.isCancelled {
                do { try await service.sleep(.seconds(max(1, mine.session.heartbeatIntervalSeconds))) } catch { return }
                guard let self, !Task.isCancelled else { return }
                await self.beat(mine)
            }
        }
    }

    func beat(_ mine: Held) async {
        guard mine === held || mine === opening, !mine.session.isEnded else { return }
        do {
            let session = try await service.heartbeat(mine.session.id, isPaused, mine.stalls)
            guard mine === held else { return }
            if session.isEnded { return ended(mine, reason: session.endReason ?? "expired") }
            // The stream is being set up anew: its time to become ready counts from now.
            if session.state == "starting", mine.session.state != "starting" { mine.since = service.now() }
            mine.session = session
            if case .playing = state { onSession?(session) }
        } catch let refusal as TVRequestRefusal where [401, 403].contains(refusal.problem.status) {
            if mine === held { ended(mine, reason: "access_changed") }
        } catch let refusal as TVRequestRefusal where [404, 410].contains(refusal.problem.status) {
            await checkEnded(mine)
        } catch {
            // One that failed in passing: the next, an interval on, says more.
        }
    }

    private func checkEnded(_ mine: Held) async {
        if mine === opening { return readAgain(mine) }
        let reason = (try? await service.read(mine.session.id, false))?.endReason ?? "expired"
        if mine === held, !mine.session.isEnded { ended(mine, reason: reason) }
    }

    func failedOnce(_ mine: Held, retryAfter: TimeInterval = 0) {
        let now = service.now()
        let since = playerFailingSince ?? now
        playerFailingSince = since
        guard now.timeIntervalSince(since) < Self.givesUp else { return unreachable(mine.channelID) }
        let wait = Self.reconnects[min(playerFailures, Self.reconnects.count - 1)]
        playerFailures += 1
        recover(mine, after: max(wait, retryAfter))
    }

    /// Reads the held session after a wait, and loads its address again when it lives.
    func recover(_ mine: Held, after wait: TimeInterval) {
        later(.recover, after: wait) { controller in
            controller.timers[.recover] = Task { [weak controller, service = controller.service] in
                do {
                    let session = try await service.read(mine.session.id, false)
                    guard let controller, !Task.isCancelled, controller.held === mine else { return }
                    mine.session = session
                    mine.isSuspect = false
                    if session.state == "starting" { mine.since = service.now() }
                    controller.follow(mine)
                } catch {
                    guard let controller, !Task.isCancelled, controller.held === mine else { return }
                    let refusal = error as? TVRequestRefusal
                    if let refusal, [401, 403].contains(refusal.problem.status) {
                        controller.ended(mine, reason: "access_changed")
                    } else if refusal.map({ [404, 410].contains($0.problem.status) }) == true {
                        controller.ended(mine, reason: "expired")
                    } else {
                        controller.failedOnce(mine, retryAfter: refusal?.retryAfterSeconds ?? 0)
                    }
                }
            }
        }
    }

    func ended(_ mine: Held, reason: String) {
        mine.heartbeat?.cancel()
        mine.session.state = "ended"
        mine.session.endReason = reason
        // Not what is on screen: it stays the channel a refused change goes back to.
        if target != mine.channelID || flight != nil || opening != nil { return }
        held = nil
        clear(.retry, .poll, .recover)
        if isPaused, reason != "access_changed", case .playing = state { return set(.resting(channelID: mine.channelID)) }
        if reason == "source_changed", mine.session.isDirect, restarts < Self.maximumRestarts {
            restarts += 1
            return begin(mine.channelID)
        }
        if reason == "unsupported_source" {
            return refuse(mine.channelID, .unsupported, tookHEVC: mine.tookHEVC)
        }
        if Self.restartReasons.contains(reason) || wasOvertaken(reason), restarts < Self.maximumRestarts {
            restarts += 1
            return begin(mine.channelID)
        }
        set(.ended(channelID: mine.channelID, reason: reason))
    }

    // MARK: - Bookkeeping

    func discard(_ mine: Held?) {
        guard let mine else { return }
        mine.heartbeat?.cancel()
        if !mine.session.isEnded { stop(mine.session) }
    }

    func stop(_ session: TVLiveSession) {
        let deletion = Task { [service] in await service.stop(session.id, session.isDirect) }
        if session.isDirect { release = deletion }
    }

    func later(
        _ timer: Timer, after wait: TimeInterval, _ run: @escaping @MainActor (LiveSessionController) -> Void
    ) {
        clear(timer)
        timers[timer] = Task { [weak self, service] in
            if wait > 0 {
                do { try await service.sleep(.seconds(wait)) } catch { return }
            }
            guard let self, !Task.isCancelled else { return }
            run(self)
        }
    }

    func clear(_ names: Timer...) {
        for name in names {
            timers[name]?.cancel()
            timers[name] = nil
        }
    }

    func set(_ next: State) {
        guard next != state else { return }
        state = next
        onState?(next)
    }
}
