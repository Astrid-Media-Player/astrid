//
//  WebBridgeEvents.swift
//  Astrid
//
//  The event names the native bridge emits, in lockstep with `Events` in
//  Frontend/src/bridge/types.ts. Split out of WebBridgeMessages.swift so each
//  file stays within the lint file-length limit.
//

import Foundation

/// Event names the bridge emits. Mirrors `Events` in Frontend/src/bridge/types.ts.
nonisolated enum WebBridgeEvents {
    static let snapshot = "app.snapshot"
    static let fullScreenChanged = "window.fullScreenChanged"
    static let stateChanged = "app.stateChanged"
    static let phoneRemoteChanged = "playback.phoneRemoteChanged"
    static let playbackState = "playback.state"
    static let connectionChanged = "connection.changed"
    static let signInChanged = "signin.changed"
    static let resume = "playback.resume"
    static let titleSubtitleAdded = "title.subtitleAdded"
    static let playbackFailure = "playback.failure"
    /// A playback session's stop has settled: the final progress sample was
    /// written (the `DELETE /playback/{session_id}` request answered, or the
    /// session had no plan to stop). Continue Watching is re-read from this
    /// point — the page the viewer returned to read its watch state before
    /// the stop's writes landed. Emitted once per stopped playback, after the
    /// last stop attempt; the payload names the item that was playing.
    static let playbackStopped = "playback.stopped"
    /// Another client's playback stop landed on the server: Silo published
    /// `user_state.changed` with `playback_stopped: true` on the session's
    /// events socket (`docs/realtime-api.md`, "Playback stop events"), the
    /// documented signal to re-read Continue Watching and Next Up promptly.
    static let playbackProgressChanged = "playback.progressChanged"
    static let appearanceChanged = "preferences.appearanceChanged"
    static let homePreferencesChanged = "home.preferencesChanged"
    /// Settings changed on another client; carries the whole settings state.
    static let preferencesChanged = "preferences.changed"
    static let navigation = "navigation.openTitle"
    /// A native menu command for the hosted interface (Settings, Switch
    /// Profile, Sign Out), forwarded after the menu bar posts it.
    static let command = "app.command"
    /// A title's catalog facts changed on the server (a match applied moved
    /// an item's identity, or an edit saved): screens showing it re-read it.
    static let titleChanged = "catalog.titleChanged"
    /// Localized media changed (the profile's `catalog.metadata_language` was
    /// written or reset): screens showing catalog text re-read it.
    static let localizationChanged = "catalog.localizationChanged"
    /// One item's artwork changed through the metadata editor's Images tab:
    /// the item's freshly signed artwork URLs (poster/backdrop/still), already
    /// cache-busted for that item only, so every mounted representation of the
    /// item swaps to the new image without any listing being re-read.
    static let artworkChanged = "catalog.artworkChanged"
    /// The server's streams or running jobs changed: the activity button reads
    /// `admin.activity` again.
    static let adminActivityChanged = "admin.activityChanged"
    /// A library's management operations (filesystem scan, metadata refresh)
    /// changed state: the sidebar updates its active-operation indicator.
    static let libraryAdminChanged = "library.adminChanged"
    /// `catalog.item.changed` from Silo's realtime catalog channel: one item's
    /// metadata/catalog state changed. `change: "metadata_updated"` clears that
    /// item's per-item loading treatment. Listings follow `catalogChanged`.
    static let catalogItemChanged = "catalog.itemChanged"
    /// The server's catalog moved, or may have while events were missed:
    /// screens showing the affected libraries re-read their page quietly.
    static let catalogChanged = "catalog.changed"
    /// The libraries whose changes are still arriving: the sidebar shows an
    /// activity spinner beside each.
    static let catalogActivity = "catalog.activity"
    static let seriesInvalidated = "catalog.seriesInvalidated"
    /// One item's per-item metadata refresh (`metadata.itemRefresh`) changed
    /// state: the card menu's busy state and the completion/failure toast.
    static let itemMetadataRefreshChanged = "metadata.itemRefreshChanged"
    /// The Silo server became unavailable while the app was in use: the
    /// frontend shows the connection banner over the
    /// preserved interface.
    static let connectionInterrupted = "connection.interrupted"
    /// The connection was re-established: the frontend dismisses the
    /// banner and reconciles stale content.
    static let connectionRestored = "connection.restored"
    /// The resolved interface language changed (the acting profile's
    /// `ui.app_language` changed, or the profile/session changed): the hosted
    /// frontend switches its catalog and re-renders at once.
    static let languageChanged = "app.languageChanged"
    /// The acting profile's download capability changed, or stopped being
    /// known: anything drawn from the previous answer is out of date.
    static let downloadsCapabilityChanged = "downloads.capabilityChanged"
    /// The local download library, a transfer's progress, a monitor or the
    /// queued offline progress changed.
    static let downloadsLibraryChanged = "downloads.libraryChanged"
    /// An explicit download quality replacement completed, failed or was cancelled.
    static let downloadsQualityOutcome = "downloads.qualityOutcome"
    /// Whether the acting profile has Live TV changed, or stopped being known.
    static let liveTVStateChanged = "tv.stateChanged"
    /// The schedule, the lineup or a TV setting changed: open pages read again.
    static let liveTVChanged = "tv.changed"
    /// A debounced toolbar query is ready for the parallel Live TV search.
    static let searchPreviewStarted = "search.previewStarted"
    /// The Silo servers found on the local network changed.
    static let macServersFound = "mac.serversFound"
}
