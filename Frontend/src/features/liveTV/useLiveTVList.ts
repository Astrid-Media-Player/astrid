import { useCallback, useEffect, useRef, useState } from "react";
import { useBridge } from "../../app/BridgeContext";
import { Events, type CommandName, type LiveTVPage } from "../../bridge/types";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { useCommandState } from "../../hooks/useCommandState";

/** A page with nothing to wait for is still read this often: not every change
 * of schedule or access sends an event. */
const STEADY_REFRESH_MS = 5 * 60_000;
/** What is on decides a search or a programme kind, and it moves by itself. */
const SEARCH_REFRESH_MS = 60_000;
const PARTIAL_REFRESH_MS = 5_000;
const SHORTEST_REFRESH_MS = 5_000;
/** Read just after a programme ends, so the server's clock has passed it too. */
const END_SLACK_MS = 1_500;

/**
 * A paged Live TV list that follows the server. Pages join only while the
 * lineup they came from is the same; when it moved, everything shown is read
 * again and replaced in one go, so the viewer keeps their place.
 */
export function useLiveTVList<Row, Answer extends { page: LiveTVPage }>({
  command,
  query,
  listKey,
  pageSize,
  field,
  nextChangeMs,
  isMoving = false,
}: {
  command: CommandName;
  query: Record<string, unknown>;
  /** Names the list: a new one drops the old rows instead of keeping them up. */
  listKey: string;
  pageSize: number;
  field: "items" | "rows";
  /** When the rows on show next change by themselves, on the server's clock. */
  nextChangeMs?: (answer: Answer) => number | undefined;
  isMoving?: boolean;
}) {
  const bridge = useBridge();
  const first = { ...query, offset: 0, limit: pageSize };
  const state = useCommandState<Answer>(command, first, listKey);
  const [refreshing, setRefreshing] = useState(false);
  const rowsOf = (answer: Answer) => (answer as unknown as Record<string, Row[]>)[field] ?? [];
  const latest = useRef({ data: state.data, query, listKey });
  latest.current = { data: state.data, query, listKey };
  const running = useRef<Promise<void> | undefined>(undefined);
  const again = useRef(false);

  /** Reads as many rows again as are on show. */
  const refresh = useCallback((): Promise<void> => {
    // What this call was told about may be newer than the answer on its way, or
    // that read may be stuck on a server that has since come back.
    if (running.current) {
      again.current = true;
      return running.current;
    }
    const from = latest.current;
    if (!from.data) return Promise.resolve();
    const wanted = Math.max(pageSize, rowsOf(from.data).length);
    setRefreshing(true);
    const read = (async () => {
      let merged: Answer | undefined;
      let rows: Row[] = [];
      while (rows.length < wanted) {
        const answer = await bridge.send<Answer>(command, {
          ...from.query,
          offset: rows.length,
          limit: pageSize,
        });
        // The lineup moved under the read. The event that says so reads again.
        if (merged && merged.page.revision !== answer.page.revision) return;
        const added = rowsOf(answer);
        rows = [...rows, ...added];
        merged = { ...answer, [field]: rows, page: { ...answer.page, offset: 0 } } as Answer;
        if (!answer.page.hasMore || added.length === 0) break;
      }
      const now = latest.current;
      const isSame =
        now.listKey === from.listKey && JSON.stringify(now.query) === JSON.stringify(from.query);
      if (merged && isSame) state.replace(merged);
    })()
      // A quiet read that failed keeps what is on show.
      .catch(() => {})
      .finally(() => {
        running.current = undefined;
        setRefreshing(false);
        if (!again.current) return;
        again.current = false;
        return refreshAgain.current();
      });
    running.current = read;
    return read;
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [bridge, command, pageSize, field]);

  const refreshAgain = useRef(refresh);
  refreshAgain.current = refresh;

  useBridgeEvent(Events.liveTVChanged, () => void refresh());

  const loadMore = async () => {
    const shown = state.data ? rowsOf(state.data).length : 0;
    let moved = false;
    const next = await state.continuePage(
      command,
      { ...query, offset: shown, limit: pageSize },
      (previous, answer) => {
        if (previous.page.revision !== answer.page.revision) {
          moved = true;
          return previous;
        }
        return {
          ...answer,
          [field]: [...rowsOf(previous), ...rowsOf(answer)],
          page: { ...answer.page, offset: previous.page.offset },
        } as Answer;
      },
    );
    if (moved) await refresh();
    return next && { items: rowsOf(moved ? (latest.current.data ?? next) : next) };
  };

  const { data } = state;
  useRefreshWhenDue(() => void refresh(), {
    changeMs: data && nextChangeMs?.(data),
    clockOffsetMs: data?.page.clockOffsetMs ?? 0,
    mostMs: data?.page.isPartial
      ? PARTIAL_REFRESH_MS
      : isMoving
        ? SEARCH_REFRESH_MS
        : STEADY_REFRESH_MS,
    since: data,
  });

  return { ...state, rows: state.data ? rowsOf(state.data) : [], loadMore, refresh, refreshing };
}

/**
 * Reads again when something on show ends, and now and then regardless. Every
 * new `since` starts the wait over. A window in the background waits until it is
 * looked at.
 */
export function useRefreshWhenDue(
  refresh: () => void,
  {
    changeMs,
    clockOffsetMs,
    mostMs = STEADY_REFRESH_MS,
    since,
  }: { changeMs?: number; clockOffsetMs: number; mostMs?: number; since: unknown },
) {
  const latest = useRef(refresh);
  latest.current = refresh;
  // biome-ignore lint/correctness/useExhaustiveDependencies: `since` is the read the wait counts from
  useEffect(() => {
    if (since === undefined) return;
    const untilChange =
      changeMs === undefined
        ? Number.POSITIVE_INFINITY
        : changeMs - (Date.now() + clockOffsetMs) + END_SLACK_MS;
    const wait = Math.max(SHORTEST_REFRESH_MS, Math.min(untilChange, mostMs));
    let timer: number | undefined;
    const run = () => {
      if (document.hidden) return;
      latest.current();
      // A read that fails, or changes nothing, still leaves the next one due.
      timer = window.setTimeout(run, mostMs);
    };
    timer = window.setTimeout(run, wait);
    const dueAt = Date.now() + wait;
    const onVisible = () => {
      if (Date.now() < dueAt || document.hidden) return;
      window.clearTimeout(timer);
      run();
    };
    document.addEventListener("visibilitychange", onVisible);
    return () => {
      window.clearTimeout(timer);
      document.removeEventListener("visibilitychange", onVisible);
    };
  }, [since, changeMs, clockOffsetMs, mostMs]);
}

/** The server's time, moving on by itself while the page is open. */
export function useServerNow(clockOffsetMs = 0, everyMs = 15_000): number {
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    const timer = window.setInterval(() => setNow(Date.now()), everyMs);
    return () => window.clearInterval(timer);
  }, [everyMs]);
  return now + clockOffsetMs;
}
