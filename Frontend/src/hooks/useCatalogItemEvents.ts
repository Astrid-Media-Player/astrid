import { useRef, useState } from "react";
import { Events } from "../bridge/types";
import type {
  CatalogActivityPayload,
  CatalogChangedPayload,
  CatalogItemChangedPayload,
} from "../bridge/types";
import { useBridgeEvent } from "./useBridgeEvent";
import { markItemMetadataUpdated } from "../components/media/ItemProcessing";

/**
 * Subscribes the shell to Silo's per-item `catalog.item.changed` events:
 * `metadata_updated` clears that item's loading treatment at once (its
 * metadata has been written, so it is no longer `pending`), ahead of the
 * listing re-read that `catalog.changed` asks for.
 */
export function useCatalogItemEvents(): void {
  useBridgeEvent<CatalogItemChangedPayload | undefined>(Events.catalogItemChanged, (payload) => {
    if (!payload || typeof payload.contentID !== "string") return;
    if (payload.change === "metadata_updated") {
      markItemMetadataUpdated(payload.contentID);
    }
  });
}

/**
 * Re-reads a screen's page when the server's catalog changed. Native decides
 * when (it folds event bursts, reconnects and wakes into `catalog.changed`)
 * and which cached pages are stale; the screen only asks for its page again.
 * `refresh` must be the command state's `sync`, so the page on show stays
 * until the fresh one lands. `libraryID` limits a library's screen to changes
 * in that library.
 */
export function useCatalogChangeRefresh(refresh: () => unknown, libraryID?: string): void {
  const refreshRef = useRef(refresh);
  refreshRef.current = refresh;
  useBridgeEvent<CatalogChangedPayload | undefined>(Events.catalogChanged, (payload) => {
    const changed = payload?.libraryIDs;
    if (changed && libraryID !== undefined && !changed.includes(libraryID)) return;
    void refreshRef.current();
  });
}

/** The ids of the libraries whose changes are still arriving from Silo. */
export function useUpdatingLibraries(): readonly string[] {
  const [libraryIDs, setLibraryIDs] = useState<readonly string[]>([]);
  useBridgeEvent<CatalogActivityPayload | undefined>(Events.catalogActivity, (payload) =>
    setLibraryIDs(payload?.libraryIDs ?? []),
  );
  return libraryIDs;
}
