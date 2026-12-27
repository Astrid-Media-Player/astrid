//
//  PlayerSession+Markers.swift
//  Astrid
//
//  Offers to skip the marked stretches of the file on screen.
//

import Foundation

@MainActor
extension PlayerSession {
    /// The plan can move to another version, whose marks are its own. A split
    /// title's marks belong to one part, not to the timeline shown.
    func adoptMarkers() {
        let version = coordinator.currentPlan.flatMap { originalWatch?.version($0.effectiveMediaFileID) }
        let usable = originalRequest?.isBroadcast == true || version?.isVideoPart == true ? nil : version
        guard model.skipper.markers != usable?.markers ?? [] || model.chapters != usable?.chapters ?? [] else { return }
        model.skipper.markers = usable?.markers ?? []
        model.chapters = usable?.chapters ?? []
    }

    func evaluateMarkers(at position: Double) {
        adoptMarkers()
        guard !model.skipper.markers.isEmpty else { return }
        var skipper = model.skipper
        let target = skipper.move(to: position, duration: model.scrubbableDuration)
        // Ticks arrive several times a second; only a change is worth a redraw.
        if skipper != model.skipper { model.skipper = skipper }
        if let target, model.canSkipForward { seek(toSourcePosition: target) }
    }
}
