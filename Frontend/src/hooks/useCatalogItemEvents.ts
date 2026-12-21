import { useEffect, useRef } from "react";
import { Events } from "../bridge/types";
import type { CatalogItemChangedPayload, CatalogSyncedPayload } from "../bridge/types";
import { useBridgeEvent } from "./useBridgeEvent";
import { markItemMetadataUpdated } from "../components/media/ItemProcessing";

/**
 * How long catalog events are coalesced into one refresh sweep. A scan emits
 * one `catalog.item.changed` per touched item, so refreshing once per event
 * would re-read the same listings hundreds of times a minute; the first event
 * after an idle period applies at once and events inside the window fold into
 * one trailing refresh (the web client's own invalidation window is 2 s).
 */
export const CATALOG_REFRESH_WINDOW_MS = 2_000;

/** The event screens dispatch on `window` when a coalesced catalog refresh
 * runs; a screen showing catalog listings listens and re-reads quietly. */
export const CATALOG_CHANGED_EVENT = "astrid:catalog-changed";

/**
 * Subscribes the shell to Silo's per-item `catalog.item.changed` events and the
 * events-socket connection signal (both forwarded by native from the session's
 * persistent realtime connection):
 *
 *  - `metadata_updated` clears that item's per-item loading treatment at once
 *    (its metadata has been written, so it is no longer `pending`),
 *  - any catalog event schedules a coalesced quiet refresh of the listings
 *    (`refresh` for Home, plus the window event for screens like a library
 *    page), so newly discovered items appear and finished items carry their
 *    fresh status — regardless of where the scan originated, and
 *  - `catalog.synced` (the socket connected or reconnected) runs the same
 *    coalesced refresh: the catalog channel has no snapshot, so the listing's
 *    own per-item `status` reconciles items discovered or finished while the
 *    socket was down.
 */
export function useCatalogItemEvents(refresh: () => unknown): void {
  const refreshRef = useRef(refresh);
  refreshRef.current = refresh;
  const timerRef = useRef<number | undefined>(undefined);
  const pendingRef = useRef(false);

  const runRefresh = () => {
    pendingRef.current = false;
    void refreshRef.current();
    window.dispatchEvent(new CustomEvent(CATALOG_CHANGED_EVENT));
  };

  // Coalesce: the first event when the window is idle refreshes at once;
  // events inside the window coalesce into one trailing refresh.
  const scheduleRefresh = () => {
    if (timerRef.current === undefined) {
      if (!pendingRef.current) {
        runRefresh();
      }
      timerRef.current = window.setTimeout(() => {
        timerRef.current = undefined;
        if (pendingRef.current) runRefresh();
      }, CATALOG_REFRESH_WINDOW_MS);
    } else {
      pendingRef.current = true;
    }
  };

  useBridgeEvent<CatalogItemChangedPayload | undefined>(Events.catalogItemChanged, (payload) => {
    if (!payload || typeof payload.contentID !== "string") return;
    if (payload.change === "metadata_updated") {
      markItemMetadataUpdated(payload.contentID);
    }
    scheduleRefresh();
  });

  useBridgeEvent<CatalogSyncedPayload | undefined>(Events.catalogSynced, () => {
    scheduleRefresh();
  });

  // The Silo server came back after a connection interruption: listings may
  // hold pre-outage facts (and scans or metadata changes could have landed
  // while the app was disconnected), so run the same coalesced quiet refresh.
  // Nothing is remounted: the shell keeps its route, history and scroll.
  useBridgeEvent<unknown>(Events.connectionRestored, () => {
    scheduleRefresh();
  });

  useEffect(
    () => () => {
      if (timerRef.current !== undefined) window.clearTimeout(timerRef.current);
    },
    [],
  );
}

/**
 * Re-reads a screen's own catalog query quietly whenever the shell's coalesced
 * catalog refresh runs (a scan added items or an item's metadata changed).
 * `refresh` must be the command state's quiet re-read so the screen keeps its
 * current content until the fresh answer lands.
 */
export function useCatalogChangeRefresh(refresh: () => unknown): void {
  const refreshRef = useRef(refresh);
  refreshRef.current = refresh;
  useEffect(() => {
    const listener = () => {
      void refreshRef.current();
    };
    window.addEventListener(CATALOG_CHANGED_EVENT, listener);
    return () => window.removeEventListener(CATALOG_CHANGED_EVENT, listener);
  }, []);
}
