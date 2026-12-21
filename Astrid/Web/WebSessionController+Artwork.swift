//
//  WebSessionController+Artwork.swift
//  Astrid
//
//  The bridge's response to a confirmed artwork change from the metadata
//  editor's Images tab (`metadata.imagesApply` / `metadata.imagesUpload`).
//
//  An artwork change keeps the item's identity and facts, so unlike a metadata
//  edit or a match nothing is dropped and no listing is re-read:
//
//  - The item's artwork revision is bumped so every artwork URL sent to the
//    web view for this item carries a fresh token. That token makes the web
//    view reload even when the server answered the very same URL
//    (re-applying the image the item already serves), and it is keyed by the
//    item so no other item's URL changes.
//  - The item's freshly signed artwork URLs are read with the documented item
//    read (`getCatalogItem`, sized like the cards) so the web view gets the
//    new content-revisioned URL rather than the replaced one.
//  - `catalog.artworkChanged` tells the frontend to swap every mounted
//    representation of this item (poster grids, rows, the title page, season
//    cards, episode stills) to the new image in place.
//

import AppKit
import Foundation

extension WebSessionController {

    /// The item's freshly signed artwork URLs after an artwork change: only
    /// the slot that changed is populated.
    struct FreshArtwork {
        var poster: String?
        var backdrop: String?
        var still: String?
    }

    /// The server confirmed an artwork change for `itemID` (see the file
    /// header). Bumps the item's revision, reads its fresh signed artwork URL
    /// and emits `catalog.artworkChanged` with the item's cache-busted URL(s).
    func artworkDidChange(itemID: String, model: MetadataEditModel) async {
        guard let artwork = model.appliedArtwork else { return }
        // Bump first: even if the follow-up item read fails, the revision
        // token is what forces the web view to refetch the item's artwork.
        let revision = artworkRevisions.bump(for: itemID)
        let urls = await freshArtworkURLs(for: itemID, slot: artwork.type, fallback: artwork)
        emitEvent(
            WebBridgeEvents.artworkChanged,
            WebArtworkChangedPayload(
                itemID: itemID,
                posterURL: stampedArtworkURL(urls.poster, for: itemID),
                backdropURL: stampedArtworkURL(urls.backdrop, for: itemID),
                stillURL: stampedArtworkURL(urls.still, for: itemID),
                revision: revision,
                slot: artwork.type
            )
        )
    }

    /// The item's freshly signed artwork URLs after an artwork change, read
    /// with the documented item read (`getCatalogItem`) at the same sizes the
    /// cards use. Falls back to the apply answer's own URL when the read
    /// cannot be made, so the frontend still has something new to show.
    private func freshArtworkURLs(
        for itemID: String, slot: String, fallback: MetadataEditModel.AppliedArtwork
    ) async -> FreshArtwork {
        var result = FreshArtwork()
        if let scope = await homeModel?.scope(), let item = await readItemForArtwork(itemID, scope: scope) {
            result = artworkSlotURLs(from: item, slot: slot)
        }
        applyFallbackArtworkURL(fallback, slot: slot, to: &result)
        return result
    }

    /// Reads the item at the card artwork sizes so the server answers artwork
    /// URLs sized like the listings'. A failed read is non-fatal: the apply
    /// answer's own URL is used instead.
    private func readItemForArtwork(_ itemID: String, scope: ProfileScope) async -> TitleDetail? {
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let posterWidth = Int((150 * scale).rounded())
        let backdropWidth = Int((1800 * scale).rounded())
        let reader = artworkReader ?? HomeClient()
        return try? await reader.item(
            itemID: itemID, scope, posterWidth: posterWidth, backdropWidth: backdropWidth
        )
    }

    /// The changed slot's URL from the item read: a poster or backdrop for a
    /// film/series, a season's poster, or an episode's still (an episode's
    /// `poster_url` is its still). A root-relative path is resolved against
    /// the acting server so the web view (loaded from `file://`) can fetch it.
    private func artworkSlotURLs(from item: TitleDetail, slot: String) -> FreshArtwork {
        var result = FreshArtwork()
        let base = artworkServerBaseURL
        switch slot {
        case "poster":
            let url = item.posterURL.map { Self.resolvedArtworkURL($0.absoluteString, baseURL: base) }
            if item.isEpisode {
                result.still = url
            } else {
                result.poster = url
            }
        case "still":
            result.still = item.posterURL.map { Self.resolvedArtworkURL($0.absoluteString, baseURL: base) }
        case "backdrop":
            result.backdrop = item.backdropURL.map { Self.resolvedArtworkURL($0.absoluteString, baseURL: base) }
        default:
            break
        }
        return result
    }

    /// Uses the apply answer's own signed URL (resolved against the acting
    /// server when relative) for a slot the item read could not supply. A logo
    /// has no URL here: the cards do not draw it.
    private func applyFallbackArtworkURL(
        _ fallback: MetadataEditModel.AppliedArtwork, slot: String, to result: inout FreshArtwork
    ) {
        guard let candidate = fallback.imageURL, !candidate.isEmpty else { return }
        let resolved = Self.resolvedArtworkURL(candidate, baseURL: artworkServerBaseURL)
        switch slot {
        case "poster": if result.poster == nil { result.poster = resolved }
        case "backdrop": if result.backdrop == nil { result.backdrop = resolved }
        case "still": if result.still == nil { result.still = resolved }
        default: break
        }
    }

    /// Resolves a server-relative artwork path against the acting profile's
    /// server (`http://host:8090/api/v2/artwork/...`); an already absolute URL
    /// is returned unchanged.
    nonisolated static func resolvedArtworkURL(_ candidate: String, baseURL: URL?) -> String {
        ArtworkURLResolver.displayString(candidate, against: baseURL) ?? candidate
    }

    /// The query token the web payloads carry for an item's artwork URLs: the
    /// item's current revision, or nil when its artwork has not changed this
    /// run (so untouched items keep their exact URLs).
    func artworkRevisionToken(for itemID: String) -> String? {
        let revision = artworkRevisions.revision(for: itemID)
        return revision > 0 ? String(revision) : nil
    }

    /// Stamps a payload's artwork URL with the item's revision token when the
    /// URL is served by the acting server itself (a root-relative path or an
    /// absolute URL on the server's origin). Off-server presigned/CDN URLs are
    /// returned unchanged — their query string is signed. Absent token or URL
    /// leaves the value as it was.
    func stampedArtworkURL(_ url: String?, for itemID: String) -> String? {
        artworkRevisions.stamped(url, for: itemID, serverBaseURL: artworkServerBaseURL)
    }

    /// The acting server's origin for deciding whether an artwork URL is the
    /// server's own route (and safe to add an unsigned query token to).
    var artworkServerBaseURL: URL? {
        if let home = homeModel { return home.baseURL }
        if let picker = profileModel { return picker.baseURL }
        if let signIn = signInModel { return signIn.baseURL }
        return savedServer?.baseURL
    }

    /// The acting server context for image delivery: the saved base URL with
    /// its reverse-proxy prefix, plus the credentials an image request on that
    /// server may use. External storage and provider URLs never receive these
    /// credentials; the pipeline checks the target origin before attaching them.
    func artworkServerContext() async -> ArtworkServerContext? {
        if let home = homeModel {
            if let scope = await home.scope() { return ArtworkServerContext(scope: scope) }
            return ArtworkServerContext(baseURL: home.baseURL)
        }
        if let picker = profileModel {
            let token = await signInModel?.currentAccessToken()
            return ArtworkServerContext(baseURL: picker.baseURL, accessToken: token)
        }
        if let signIn = signInModel {
            let token = await signIn.currentAccessToken()
            return ArtworkServerContext(baseURL: signIn.baseURL, accessToken: token)
        }
        if let saved = savedServer {
            return ArtworkServerContext(baseURL: saved.baseURL)
        }
        return nil
    }
}
