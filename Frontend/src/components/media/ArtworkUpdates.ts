import { useSyncExternalStore } from "react";
import { Events } from "../../bridge/types";
import type { ArtworkChangedPayload } from "../../bridge/types";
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
 * through `useItemArtwork`, so all of them switch to the new image at once.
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

type Listener = () => void;

const updates = new Map<string, ArtworkUpdate>();
const listeners = new Set<Listener>();
let nextRevision = 1;

function notify(): void {
  for (const listener of listeners) listener();
}

/** Records a confirmed artwork change for one item (the bridge event). */
export function applyArtworkChanged(payload: ArtworkChangedPayload): ArtworkUpdate {
  const revision = typeof payload.revision === "number" && payload.revision > 0 ? payload.revision : nextRevision++;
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
  notify();
  return update;
}

/** The latest confirmed artwork update for an item, if any. */
export function itemArtworkUpdate(itemID: string): ArtworkUpdate | undefined {
  return updates.get(itemID);
}

/** Clears every artwork-update record (sign-out, profile change, tests). */
export function resetArtworkUpdates(): void {
  if (updates.size === 0) return;
  updates.clear();
  notify();
}

function subscribe(listener: Listener): () => void {
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
  };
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

/**
 * The artwork an item should show right now: the confirmed update's URL when
 * one exists for this slot, otherwise the URL the payload carried. `revision`
 * is the item's update revision (0 before any change) so an image element can
 * be re-keyed and reloaded even when the URL itself did not change.
 */
export function useItemArtwork(
  itemID: string | undefined,
  kind: "poster" | "backdrop" | "still",
  payloadURL: string | undefined,
): { url: string | undefined; revision: number } {
  const read = () => (itemID ? updates.get(itemID) : undefined);
  const update = useSyncExternalStore(subscribe, read, read);
  if (!itemID || !update) {
    return { url: payloadURL, revision: 0 };
  }
  const field = kind === "poster" ? update.posterURL : kind === "backdrop" ? update.backdropURL : update.stillURL;
  return { url: field ?? payloadURL, revision: update.revision };
}

/**
 * The `src` to put on an artwork `<img>` and a stable `key` for the artwork
 * revision, so a changed artwork remounts its image element (and WKWebView
 * fetches the fresh image rather than reusing the decoded one) even when the
 * URL string itself did not change. Pass both to `<ArtworkImage />`, which
 * keeps the previous frame painted underneath while the new one loads.
 */
export function useArtworkImage(
  itemID: string | undefined,
  kind: "poster" | "backdrop" | "still",
  payloadURL: string | undefined,
): { src: string | undefined; key: string | undefined; revision: number } {
  const { url, revision } = useItemArtwork(itemID, kind, payloadURL);
  return {
    src: url,
    key: revision > 0 ? `${itemID ?? "item"}:${kind}:${revision}` : undefined,
    revision,
  };
}

/**
 * Keeps the shell subscribed for the lifetime of the mounted tree; mounted in
 * `HomeShell` (the one place the browsing interface lives in the web view).
 */
export function useArtworkUpdatesBridge(): void {
  useArtworkChangedEvents();
}
