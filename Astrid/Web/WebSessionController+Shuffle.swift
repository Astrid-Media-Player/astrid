//
//  WebSessionController+Shuffle.swift
//  Astrid
//

import Foundation

extension WebSessionController {
    /// `personal.shuffle`: starts playing a library, series, season or
    /// collection in random order.
    func handleShuffle(_ payload: [String: WebJSON]?) async throws {
        let fields = try Self.requireObject(payload, allowed: ["kind", "id"])
        guard let kind = ShuffleScopeKind(rawValue: try Self.stringField(fields, "kind")) else {
            throw WebBridgeError.invalidPayload("unknown shuffle kind")
        }
        let id = try Self.stringField(fields, "id")
        guard let scope = await homeModel?.scope() else { throw WebBridgeError(.internalError, "not on the home screen") }
        do {
            play(try await HomeClient().createShuffle(kind: kind, id: id, scope), automaticStarts: 0)
        } catch let error as SiloAPIError {
            throw WebBridgeError(.internalError, LoadFailure.describe(error).message)
        }
    }

    /// Whether `next` is the active shuffle's pick. If so, Silo is told the
    /// current item finished, and its answer decides what plays.
    func continueShuffle(to next: String) -> Bool {
        guard let shuffle = catalogSync.shuffle else { return false }
        guard shuffle.nextID == next, playback.currentRequest?.itemID == shuffle.currentID else {
            catalogSync.shuffle = nil
            return false
        }
        let starts = (playback.model?.stillWatching.automaticStarts ?? 0) + 1
        Task {
            guard let scope = await homeModel?.scope() else { return }
            // Without an answer the known pick still plays; the shuffle ends there.
            let advanced = try? await HomeClient().advanceShuffle(shuffle, scope)
            guard catalogSync.shuffle == shuffle else { return }
            play(advanced ?? Shuffle(id: shuffle.id, currentID: next, nextID: next), automaticStarts: starts)
        }
        return true
    }

    private func play(_ shuffle: Shuffle, automaticStarts: Int) {
        catalogSync.shuffle = shuffle
        playback.interceptPlayNext = { [weak self] in self?.continueShuffle(to: $0) == true }
        play(PlaybackSelection(
            targetEpisodeID: shuffle.currentID, start: .fromBeginning, queue: shuffle.queue,
            label: .playEpisode, resumesSession: false, action: .continueNext), automaticStarts: automaticStarts)
    }
}
