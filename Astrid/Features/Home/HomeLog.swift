//
//  HomeLog.swift
//  Astrid
//

import Foundation
import OSLog

/// What the Home page tells the log.
///
/// A row that fails is worth a line: the page keeps its other rows, so the
/// failure would otherwise be invisible. Nothing else about a page is logged —
/// no titles, no profile data.
enum HomeLog {
    private static let logger = Logger(subsystem: "lewislarsen.Astrid", category: "home")

    /// A row that could not be loaded, and why, without naming its contents.
    static func sectionFailed(_ sectionID: String, reason: String) {
        logger.debug("Row \(sectionID, privacy: .public) skipped: \(reason, privacy: .public)")
    }

    static func layoutLoaded(rows: Int) {
        logger.debug("Home layout: \(rows) rows in display order")
    }

    /// A library page that loaded, naming the library and how many rows it has.
    static func libraryLoaded(library: String, rows: Int) {
        logger.debug("Library \(library, privacy: .public): \(rows) rows")
    }

    /// A person's credited titles that could not be read; the person still
    /// shows.
    static func creditsFailed(personID: String, reason: String) {
        logger.debug("Credits for \(personID, privacy: .public) skipped: \(reason, privacy: .public)")
    }

    /// A season's episodes after they loaded.
    static func episodesLoaded(series: String, season: Int, count: Int) {
        logger.debug("Episodes for \(series, privacy: .public) season \(season): \(count) items")
    }

    /// A series' seasons that could not be read; the title page still draws.
    static func seasonsFailed(itemID: String, reason: String) {
        logger.debug("Seasons for \(itemID, privacy: .public) skipped: \(reason, privacy: .public)")
    }

    /// A row's full list after a page arrived.
    static func sectionBrowsed(section: String, items: Int, total: Int, more: Bool) {
        logger.debug(
            "Browsed \(section, privacy: .public): \(items) of \(total) items, more=\(more, privacy: .public)"
        )
    }
}
