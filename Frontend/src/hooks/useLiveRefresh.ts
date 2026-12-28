// Live refresh / sync for a poster list: re-reads the data (a smart
// collection's matches, a synced list's new titles, a row's latest items)
// and reports which items arrived with the answer, so the screen can mark
// them and let them pop into view instead of swapping silently.
//
// Kept apart from any one screen so the collection page, synced lists and
// later row refreshes share the same "refreshing → arrived → settle" flow:
//
//   const live = useLiveRefresh({
//     data: state,
//     idsOf: (state) => state.items.map((item) => item.itemID),
//     reload: () => fetchFreshState(), // updates the screen's data too
//   });
//   live.refresh();        // run one refresh (concurrent calls are ignored)
//   live.refreshing       // true while the request is in flight
//   live.arrivedIDs       // ids that just arrived (cleared after settleMs)
import { useCallback, useEffect, useRef, useState } from "react";

export interface LiveRefreshOptions<T> {
  /** The data the screen currently shows; its ids are the "before" set. */
  data: T | undefined;
  /** The ids of the items in a data value. */
  idsOf: (data: T) => readonly string[];
  /** Fetches fresh data, hands it to the screen and resolves with it
   * (undefined when the refresh failed and nothing changed). */
  reload: () => Promise<T | undefined>;
  /** How long an arrived id stays marked, in ms (covers the pop-in
   * animation). Defaults to 2400 ms. */
  settleMs?: number;
}

export interface LiveRefreshState {
  /** True while a refresh is in flight. */
  refreshing: boolean;
  /** Ids that arrived with the last completed refresh; empty otherwise. */
  arrivedIDs: ReadonlySet<string>;
  /** Runs one refresh. Resolves with the ids that arrived, or null when the
   * refresh failed or another one was already running. */
  refresh: () => Promise<readonly string[] | null>;
}

const EMPTY: ReadonlySet<string> = new Set();

export function useLiveRefresh<T>({
  data,
  idsOf,
  reload,
  settleMs = 2400,
}: LiveRefreshOptions<T>): LiveRefreshState {
  const [refreshing, setRefreshing] = useState(false);
  const [arrived, setArrived] = useState<ReadonlySet<string>>(EMPTY);
  // The latest render's values, so a long-lived refresh callback never reads
  // a stale data/idsOf/reload.
  const latest = useRef({ data, idsOf, reload, settleMs });
  latest.current = { data, idsOf, reload, settleMs };
  const running = useRef(false);
  const settleTimer = useRef<number | undefined>(undefined);
  const mounted = useRef(true);

  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
      if (settleTimer.current !== undefined) {
        window.clearTimeout(settleTimer.current);
        settleTimer.current = undefined;
      }
    };
  }, []);

  const refresh = useCallback(async (): Promise<readonly string[] | null> => {
    if (running.current) return null;
    running.current = true;
    const before = latest.current.data;
    const beforeIDs = new Set(before ? latest.current.idsOf(before) : []);
    setRefreshing(true);
    try {
      const next = await latest.current.reload();
      if (next === undefined) return null;
      const fresh = latest.current.idsOf(next).filter((id) => !beforeIDs.has(id));
      if (fresh.length > 0 && mounted.current) {
        setArrived(new Set(fresh));
        if (settleTimer.current !== undefined) window.clearTimeout(settleTimer.current);
        settleTimer.current = window.setTimeout(() => {
          settleTimer.current = undefined;
          if (mounted.current) setArrived(EMPTY);
        }, latest.current.settleMs);
      }
      return fresh;
    } finally {
      running.current = false;
      if (mounted.current) setRefreshing(false);
    }
  }, []);

  return { refreshing, arrivedIDs: arrived, refresh };
}
