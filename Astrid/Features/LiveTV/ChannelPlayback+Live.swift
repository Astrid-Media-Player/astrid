//
//  ChannelPlayback+Live.swift
//  Astrid
//
//  A tuner or playlist channel in the player: its session, its stream and what
//  this Mac asks the server for.
//

import AetherEngine
import AppKit
import AVFoundation
import Foundation

extension ChannelPlayback {
    func apply(_ state: LiveSessionController.State) {
        guard !isStopped else { return }
        switch state {
        case .idle: break
        case .starting: present()
        case .recovering: present(stage: .reconnecting)
        case .playing(let channelID, let session, let load):
            guard channelID == info.id, showing != .live(load: load) else { return }
            showing = .live(load: load)
            Task { [weak self] in await self?.play(session, load: load) }
        case .resting:
            showing = .nothing
            present(message: .pausedTooLong)
        case .ended(_, let reason):
            showing = .nothing
            present(message: .ended(reason))
        case .refused(_, let refusal, let backTo):
            showing = .nothing
            var message = ChannelMessage.refused(refusal)
            if let backTo, let name = info.lineup.first(where: { $0.channel.id == backTo })?.channel.name {
                message.returnsTo = .init(id: backTo, name: name)
            }
            present(message: message)
        }
    }

    func play(_ session: TVLiveSession, load: Int) async {
        guard let stage, let scope = await scope(), showing == .live(load: load), !isStopped else { return }
        // The grant is good for this server alone, at the documented route.
        guard let url = session.mediaURL(baseURL: scope.baseURL) else {
            if session.isDirect { return live.directFailed(.unsupported) }
            showing = .nothing
            return present(message: .refused(.failed))
        }
        info.message = nil
        info.captionCount = session.inventory?.captions.count ?? 0
        let player = stage.startLive(
            model: makeModel(), channel: self, windowSeconds: session.timeshiftWindowSeconds)
        player.onDirectEnd = { [weak self] reason in
            guard let self, self.showing == .live(load: load) else { return }
            self.live.directFailed(reason)
        }
        player.onPaused = { [weak self] in self?.live.setPaused($0) }
        player.onStall = { [weak self] in self?.live.noteStall(milliseconds: $0) }
        player.onSettled = { [weak self] in self?.live.playbackSettled() }
        player.onFailure = { [weak self] isDecoding in
            guard let self, self.showing == .live(load: load) else { return }
            self.live.playerFailed(isDecoding: isDecoding)
        }
        live.setPaused(false)
        let artwork = info.mark.logoURL.map {
            ArtworkImageRequest(url: $0, kind: .logo, mediaID: info.id, server: artworkServer)
        }
        await player.begin(
            url: url, direct: session.isDirect, hardwareDecode: live.held?.softwareOnly != true, artwork: artwork)
    }

    /// What this Mac takes on the display the player is on now.
    func measuredCapabilities(_ refreshed: TVCapability? = nil) -> TVClientCapabilities {
        guard let server = refreshed ?? capability(), server.liveHEVC || server.liveDirect else { return .baseline }
        let external = stage?.aetherEngine?.currentAVPlayer?.isExternalPlaybackActive == true
        let probe = PlaybackCapabilityProbe.forThisMac(screen: stage?.hostWindow?.screen ?? NSScreen.main)
        return .measured(probe, hevc: server.liveHEVC, direct: server.liveDirect && !external)
    }

    private func noting<Value: Sendable>(_ request: () async throws -> Value) async throws -> Value {
        do { return try await request() } catch {
            noteFailure(error)
            throw error
        }
    }

    func liveService() -> LiveSessionController.Service {
        LiveSessionController.Service(
            start: { [weak self] channelID, start in
                guard let self, let scope = await self.scope() else { throw CancellationError() }
                self.owner.scope = scope
                return try await self.noting { try await self.client.startTVLiveSession(channelID: channelID, start, scope) }
            },
            canWait: { [weak self] in self?.capability()?.liveQuickStart == true },
            read: { [weak self] id, wait in
                guard let self, let scope = await self.scope() else { throw CancellationError() }
                return try await self.noting { try await self.client.tvLiveSession(id, wait: wait, scope) }
            },
            heartbeat: { [weak self] id, paused, stalls in
                guard let self, let scope = await self.scope() else { throw CancellationError() }
                let reports = self.capability()?.liveStallReports == true
                let beat = TVLiveHeartbeat(
                    isPaused: paused, stallCount: reports ? stalls.count : nil,
                    stalledMilliseconds: reports ? stalls.milliseconds : nil)
                return try await self.noting { try await self.client.heartbeatTVLiveSession(id, beat, scope) }
            },
            // Runs after the player is gone too, so it holds what it needs.
            stop: { [client, owner] id, release in
                PlaybackTermination.shared.stopStarted()
                defer { PlaybackTermination.shared.stopSettled() }
                guard let scope = owner.scope else { return }
                try? await client.stopTVLiveSession(id, release: release, scope)
            },
            installationID: { [weak self] in
                guard let self, let scope = await self.scope() else { throw CancellationError() }
                return try await self.client.capabilities(scope: scope).installationID
            },
            capabilities: { [weak self] _, refresh in
                guard let self else { return .baseline }
                var refreshed: TVCapability?
                if refresh {
                    guard let scope = await self.scope(),
                          let answer = try? await self.client.tvCapability(etag: nil, scope),
                          let current = answer.capability else { return .baseline }
                    refreshed = current
                }
                let measured = self.measuredCapabilities(refreshed)
                self.sessionCapabilities = measured
                return measured
            })
    }
}

extension TVClientCapabilities {
    /// HEVC is claimed only when this Mac decodes Main and Main 10 in hardware,
    /// and HDR only when the display presents it. The server converts the rest.
    static func measured(_ probe: PlaybackCapabilityProbe, hevc: Bool = true, direct: Bool = false) -> TVClientCapabilities {
        let takesHEVC = probe.decoder.videoDecodeEntries.contains {
            $0.hardware && $0.codec == "hevc" && $0.bitDepths.contains(8) && $0.bitDepths.contains(10)
        }
        let ranges = [
            probe.output.hdrDetails?.hdr10 == true ? "hdr10" : nil,
            probe.output.hdrDetails?.hlg == true ? "hlg" : nil
        ].compactMap { $0 }
        let hdr = ranges.isEmpty || !takesHEVC ? nil : ranges
        var result = TVClientCapabilities.baseline
        if hevc, takesHEVC {
            result.videoCodecs = ["hevc"]
            result.dynamicRanges = hdr
        }
        if direct {
            let video = probe.decoder.videoDecodeEntries.filter {
                $0.hardware && $0.bitDepths.contains(8) && ($0.codec == "h264" || ($0.codec == "hevc" && takesHEVC))
            }
            let audio = probe.decoder.audioCodecs.filter { ["aac", "ac3", "eac3", "mp2"].contains($0) }
            if !video.isEmpty {
                result.direct = .init(videoCodecs: video.map(\.codec), audioCodecs: audio, dynamicRanges: hdr)
            }
        }
        if result.takesHEVC || result.direct != nil {
            result.maxWidth = 3840
            result.maxHeight = 2160
        }
        return result
    }
}
