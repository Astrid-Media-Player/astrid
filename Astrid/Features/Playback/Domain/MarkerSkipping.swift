//
//  MarkerSkipping.swift
//  Astrid
//
//  Skipping intros, recaps and credits, by the rules Silo Web uses.
//

import Foundation

/// `playback.intro_skip_mode` and `playback.auto_skip_recap`.
nonisolated struct MarkerSkipSettings: Equatable, Sendable {
    enum IntroMode: String, Sendable { case never, ask, always }

    var intro = IntroMode.ask
    var skipsRecaps = false
}

nonisolated extension EffectiveSettings {
    var markerSkips: MarkerSkipSettings {
        func value(_ key: String) -> WebJSON? { items.first { $0.key == key }?.value }
        return MarkerSkipSettings(
            intro: value("playback.intro_skip_mode")?.stringValue.flatMap(MarkerSkipSettings.IntroMode.init) ?? .ask,
            skipsRecaps: value("playback.auto_skip_recap")?.boolValue() ?? false)
    }
}

/// A chapter of the file being played.
nonisolated struct PlaybackChapter: Equatable, Sendable, Identifiable {
    let id: Int
    let title: String
    let start: Double

    static func all(in version: [String: Any]) -> [PlaybackChapter] {
        (version["chapters"] as? [[String: Any]] ?? []).compactMap { chapter -> (String, Double)? in
            guard let start = (chapter["start_seconds"] as? NSNumber)?.doubleValue,
                  start.isFinite, start >= 0 else { return nil }
            return (chapter["title"] as? String ?? "", start)
        }
        .sorted { $0.1 < $1.1 }
        .enumerated().map { PlaybackChapter(id: $0.offset, title: $0.element.0, start: $0.element.1) }
    }
}

/// What the player offers while the playhead is in a marked stretch.
nonisolated struct MarkerSkipper: Equatable, Sendable {
    struct Offer: Equatable, Sendable {
        let kind: MarkerSpan.Kind
        /// Where the button goes: the end of the stretch, or its start to
        /// undo a skip the viewer did not press.
        let target: Double
        let undoes: Bool
        /// Where playback was when the button came up.
        let openedAt: Double

        /// The button leaves the picture after a few seconds and comes back
        /// with the controls.
        func isProminent(at position: Double) -> Bool { abs(position - openedAt) < MarkerSkipper.promptSeconds }
    }

    /// How long the undo stays up.
    static let undoSeconds: Double = 5
    static let promptSeconds: Double = 8
    /// A stretch this close to its end is not worth a button.
    private static let tail: Double = 1

    var markers: [MarkerSpan] = [] {
        didSet {
            // A corrected stretch is still the one already skipped or undone.
            settled.formUnion(markers.filter { marker in
                settled.contains { $0.kind == marker.kind && $0.start < marker.end && marker.start < $0.end }
            })
        }
    }

    var settings = MarkerSkipSettings()
    private(set) var offer: Offer?
    /// Stretches already skipped or undone. Each is acted on once, so seeking
    /// back into one plays it.
    private var settled: Set<MarkerSpan> = []

    /// Moves to `position` and answers where to seek when a stretch is to be
    /// skipped without asking.
    mutating func move(to position: Double, duration: Double?) -> Double? {
        if let offer, offer.undoes, let marker = markers.first(where: { $0.kind == offer.kind && $0.start == offer.target }),
           position >= marker.start, position < marker.end + Self.undoSeconds { return nil }
        guard let marker = markers.first(where: { $0.contains(position) && position < $0.end - Self.tail }),
              let kind = marker.kind, isOffered(marker, kind, duration: duration) else {
            offer = nil
            return nil
        }
        let skipsAlone = kind == .intro ? settings.intro == .always : kind == .recap && settings.skipsRecaps
        if skipsAlone, settled.insert(marker).inserted {
            offer = Offer(kind: kind, target: marker.start, undoes: true, openedAt: marker.end)
            return marker.end
        }
        if offer?.kind != kind || offer?.target != marker.end {
            offer = Offer(kind: kind, target: marker.end, undoes: false, openedAt: position)
        }
        return nil
    }

    /// The viewer pressed the button.
    mutating func take() -> Double? {
        defer { offer = nil }
        return offer?.target
    }

    private func isOffered(_ marker: MarkerSpan, _ kind: MarkerSpan.Kind, duration: Double?) -> Bool {
        switch kind {
        case .intro: settings.intro != .never
        case .recap: true
        // Credits that run to the end belong to the Playing Next card.
        case .credits: duration.map { marker.end < $0 - 5 } ?? false
        case .preview: false
        }
    }
}
