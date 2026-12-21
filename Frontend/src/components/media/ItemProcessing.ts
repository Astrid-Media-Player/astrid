import { useSyncExternalStore } from "react";

/**
 * Per-item metadata-processing state for poster cards, keyed by Silo's
 * `content_id`.
 *
 * The authoritative per-item signal is Silo's own `CatalogItem.status` on the
 * card (`pending`, `matched`, `unmatched`, `ambiguous`): a newly discovered
 * item is delivered with `pending` while its metadata is being processed, and
 * its status changes once that work reaches its outcome. Every card already
 * carries it, so the initial state needs no extra request and never depends on
 * a library scan or refresh being active.
 *
 * This store only layers the live completion on top: when Silo's realtime
 * `catalog` channel reports `catalog.item.changed` with
 * `change: "metadata_updated"` for a `content_id`, that item's metadata has
 * been written (it is no longer pending), so its poster can drop the loading
 * treatment straight away instead of waiting for the next listing read. The
 * next read then carries the item's fresh `status` too.
 *
 * State is per item and held centrally (never in a poster component), so a
 * poster that is virtualised away and remounted, filtered, or rerendered for
 * any reason always reads the current per-item state. Cards without a
 * pending status, and every card the store has no entry for, are untouched.
 */
let metadataUpdated: ReadonlySet<string> = new Set();
const listeners = new Set<() => void>();

function notify(): void {
  for (const listener of listeners) listener();
}

/** Records that Silo reported `metadata_updated` for one item. */
export function markItemMetadataUpdated(contentID: string): void {
  if (metadataUpdated.has(contentID)) return;
  const next = new Set(metadataUpdated);
  next.add(contentID);
  metadataUpdated = next;
  notify();
}

/** Clears the per-item completion records (sign-out, profile change, tests). */
export function resetItemProcessing(): void {
  if (metadataUpdated.size === 0) return;
  metadataUpdated = new Set();
  notify();
}

/** Whether Silo's realtime channel reported this item's metadata updated. */
export function isItemMetadataUpdated(contentID: string): boolean {
  return metadataUpdated.has(contentID);
}

/**
 * Whether an item's poster should show its per-item loading treatment: Silo
 * reports the item's metadata as still being processed (`status: "pending"`)
 * and no `metadata_updated` event has cleared it since the card was read.
 * `status` comes from the item's own card payload, not from any library-wide
 * operation state.
 */
export function isItemMetadataLoading(contentID: string, status: string | undefined): boolean {
  if (status?.toLowerCase() !== "pending") return false;
  return !metadataUpdated.has(contentID);
}

function subscribe(listener: () => void): () => void {
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
  };
}

/**
 * Subscribes one poster card to its own item's live completion state. The
 * returned value only changes when `metadata_updated` arrives for this exact
 * content id (or the item's status changes in a fresh payload), so the rest of
 * the grid never rerenders.
 */
export function useItemMetadataLoading(contentID: string, status: string | undefined): boolean {
  const read = () => isItemMetadataLoading(contentID, status);
  return useSyncExternalStore(subscribe, read, read);
}
