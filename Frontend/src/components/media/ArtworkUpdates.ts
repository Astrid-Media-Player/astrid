import { createItemStore } from "./itemStore";
import { Events } from "../../bridge/types";
import type { Appearance } from "../../appearance";
import {
  cardEpisodeWatchState,
  episodeSpoilerPrefs,
  hidesEpisodeImage,
} from "../../episodeSpoilers";
import type { ArtworkChangedPayload, CatalogCardPayload } from "../../bridge/types";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";

/**
 * Per-item artwork updates, keyed by Silo's `content_id`.
 *
 * When a curator replaces an item's poster, backdrop or still through the
 * metadata editor's Images tab, native confirms the change and emits
 * `catalog.artworkChanged` for that one item with the item's fresh, fetchable
 * artwork URL(s) — already cache-busted with the item's revision token, so
 * even a URL that came back byte-for-byte identical reloads fresh bytes
 * (Silo's artwork responses are `Cache-Control: immutable`, and WKWebView
 * keeps decoded images in memory).
 *
 * This store is the single item-specific update channel for the whole
 * interface. Every mounted representation of the item (a poster grid, a
 * carousel row, the title page's poster/backdrop, a season card, an episode
 * still, a collection item, a search result) reads the item's current artwork
 * through the shared store, so all of them switch to the new image at once.
 * Items whose artwork did not change keep their payload's own URL, and the
 * store is keyed by content id so no other item or listing is touched.
 */
export interface ArtworkUpdate {
  /** Fetchable poster URL for the item (when the poster changed). */
  posterURL?: string;
  /** Fetchable backdrop URL for the item (when the backdrop changed). */
  backdropURL?: string;
  /** Fetchable still URL for an episode (when the still changed). */
  stillURL?: string;
  /** Monotonic token unique to this update, so an image re-keys and reloads
   * even when its URL did not change. */
  revision: number;
}

const updates = createItemStore<ArtworkUpdate>();
let nextRevision = 1;

/** Records a confirmed artwork change for one item (the bridge event). */
export function applyArtworkChanged(payload: ArtworkChangedPayload): ArtworkUpdate {
  const revision =
    typeof payload.revision === "number" && payload.revision > 0
      ? payload.revision
      : nextRevision++;
  nextRevision = Math.max(nextRevision, revision + 1);
  const previous = updates.get(payload.itemID);
  // Merge so a later change to another slot for the same item keeps the
  // earlier slot's fresh URL.
  const update: ArtworkUpdate = {
    posterURL: payload.posterURL ?? previous?.posterURL,
    backdropURL: payload.backdropURL ?? previous?.backdropURL,
    stillURL: payload.stillURL ?? previous?.stillURL,
    revision,
  };
  updates.set(payload.itemID, update);
  return update;
}

/** The latest confirmed artwork update for an item, if any. */
export function itemArtworkUpdate(itemID: string): ArtworkUpdate | undefined {
  return updates.get(itemID);
}

/** Clears every artwork-update record (sign-out, profile change, tests). */
export function resetArtworkUpdates(): void {
  updates.clear();
}

/**
 * Subscribes the shell to the bridge's `catalog.artworkChanged` event and
 * records each item's confirmed artwork. Mounted once at the shell level; the
 * per-image hooks below read the store.
 */
export function useArtworkChangedEvents(): void {
  useBridgeEvent<ArtworkChangedPayload | undefined>(Events.artworkChanged, (payload) => {
    if (!payload || typeof payload.itemID !== "string" || payload.itemID.length === 0) return;
    applyArtworkChanged(payload);
  });
}

function artworkImage(
  itemID: string | undefined,
  kind: "poster" | "backdrop" | "still",
  payloadURL: string | undefined,
  update: ArtworkUpdate | undefined,
) {
  const revision = update?.revision ?? 0;
  return {
    src: update?.[`${kind}URL`] ?? payloadURL,
    key: revision > 0 ? `${itemID ?? "item"}:${kind}:${revision}` : undefined,
    revision,
  };
}

/** A revision re-keys the image even when its URL stays the same. */
export function useArtworkImage(
  itemID: string | undefined,
  kind: "poster" | "backdrop" | "still",
  payloadURL: string | undefined,
) {
  return artworkImage(itemID, kind, payloadURL, updates.useItem(itemID));
}

/** Keep the artwork source and its spoiler treatment together when falling back to a poster. */
export function useCardArtwork(
  card: CatalogCardPayload,
  landscape: boolean,
  appearance: Appearance,
) {
  const update = updates.useItem(card.id);
  const backdrop = landscape && (update?.backdropURL ?? card.backdropURL) !== undefined;
  const kind = backdrop ? "backdrop" : "poster";
  const image = artworkImage(card.id, kind, backdrop ? card.backdropURL : card.posterURL, update);
  const hideStill =
    card.kind === "episode" &&
    hidesEpisodeImage(
      episodeSpoilerPrefs(appearance),
      cardEpisodeWatchState(card),
      backdrop ? card.backdropIsEpisodeStill : card.posterIsEpisodeStill,
    );
  return { ...image, kind, hideStill };
}
