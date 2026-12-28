//
//  VersionSelection.swift
//  Astrid
//
//  Which of a title's files plays when the viewer has not picked one. Silo
//  orders the editions and the files in them (`docs/catalog-api.md`, "Version
//  order"); the client only applies the viewer's quality limit.
//

import Foundation

nonisolated extension PlayableVersion {
    /// The server's order is its preference. The saved quality only caps it, and
    /// the closest version above the cap stands in when none is below it. A file
    /// of unknown resolution is a last resort.
    static func preferred(among versions: [PlayableVersion], quality: String?) -> PlayableVersion? {
        let known = versions.compactMap { version in
            VideoResolutionName.rank(of: version.resolution).map { (version: version, rank: $0) }
        }
        guard let first = known.first else { return versions.first }
        guard let cap = quality.flatMap(VideoResolutionName.rank(of:)) else { return first.version }
        if let fitting = known.first(where: { $0.rank <= cap }) { return fitting.version }
        // `min` keeps the first of equals, so the server's order stands.
        return known.min { $0.rank < $1.rank }?.version
    }

    /// Whether playback of the title can begin with this file.
    var startsPresentation: Bool { !isVideoPart || (partIndex ?? 1) <= 1 }
}

nonisolated extension WatchState {
    /// The files playback can begin with, the recommended edition first.
    var startingVersions: [PlayableVersion] {
        let starting = versions.filter { $0.fileID != nil && $0.startsPresentation }
        let listed = editionOrder.flatMap { key in starting.filter { $0.editionKey == key } }
        return listed + starting.filter { !editionOrder.contains($0.editionKey) }
    }

    /// The edition last watched, else the server's recommendation, else the
    /// first file listed.
    private var openingEdition: String? {
        let available = Set(versions.map(\.editionKey))
        let lastFile = userData?.lastFileID.flatMap { id in versions.first { $0.rawFileID == id } }
        return [userData?.lastEditionKey, lastFile?.editionKey, editionOrder.first]
            .compactMap { $0 }.first(where: available.contains) ?? versions.first?.editionKey
    }

    /// The file a normal Play opens.
    func recommendedVersion(quality: String?) -> PlayableVersion? {
        let edition = versions.filter { $0.editionKey == openingEdition }
        // Servers without a whole-title timeline save the position inside a
        // part, so resume needs the part it was saved in.
        if (userData?.positionSeconds ?? 0) > 0, let last = userData?.lastFileID,
           let part = edition.first(where: { $0.rawFileID == last && !$0.startsPresentation }) { return part }
        let starting = edition.filter(\.startsPresentation)
        return PlayableVersion.preferred(among: starting.isEmpty ? edition : starting, quality: quality)
            ?? versions.first
    }
}
