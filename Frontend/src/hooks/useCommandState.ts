import { useCallback, useEffect, useRef, useState } from "react";
import { Events, type CommandName } from "../bridge/types";
import { isBridgeError } from "../bridge/client";
import { useBridge } from "../app/BridgeContext";
import { sameValue } from "../utils/sameValue";
import { useBridgeEvent } from "./useBridgeEvent";

/** Whether a value is a plain JSON-style override object rather than an event
 * or other class instance a handler may receive as its first argument. */
function isPlainPayload(value: unknown): value is Record<string, unknown> {
  if (typeof value !== "object" || value === null) return false;
  const prototype = Object.getPrototypeOf(value);
  return prototype === Object.prototype || prototype === null;
}

/**
 * How long a request may take before the skeleton is worth showing. Below it
 * the answer is treated as immediate and the previous frame simply stays; a
 * brief flash of placeholder on a quick page switch reads as a glitch rather
 * than feedback.
 */
const LOADING_HINT_DELAY_MS = 180;

/** The raw state of the latest request. */
interface CommandResult<T> {
  data?: T;
  error?: { code: string; message: string };
  /** True while a request is pending, however briefly. */
  pending: boolean;
  /** True once a request has finished (with data or an error). */
  settled: boolean;
  /** Counts the changes `sync` has put on screen since the state was reset. */
  liveRevision: number;
}

interface DisplayState<T> extends CommandResult<T> {
  /**
   * What screens use to choose their skeleton: true only while the latest
   * request is still pending after `LOADING_HINT_DELAY_MS`.
   */
  loading: boolean;
}

export interface CommandState<T> extends DisplayState<T> {
  /** Runs the command again and resolves with its result, if it succeeded. */
  page: (override?: unknown) => Promise<T | undefined>;
  /** Runs the command again from the current payload (a retry button). */
  reload: (override?: unknown) => Promise<T | undefined>;
  /** Re-reads the command quietly after an out-of-band change on the server
   * (a matched title, a saved edit): the screen keeps showing its current data
   * until the fresh answer lands, so there is no skeleton flash. An optional
   * `override` replaces the stored payload for this one request (e.g.
   * `{ itemID, force: true }`). Use `reportError` for an explicit user action
   * whose failure should be displayed alongside the current data. */
  refresh: (override?: unknown, options?: { reportError?: boolean }) => Promise<T | undefined>;
  /** Follows a change on the server while the page is on show. Like `refresh`,
   * but calls share one read at a time (a call during a read runs once more
   * after it), it waits its turn behind other reads instead of overtaking
   * them, and an identical answer changes nothing on screen. Each change it
   * makes advances `liveRevision`, which lists animate from. */
  sync: (override?: unknown) => Promise<void>;
  /** Read another page without replacing a newer query, refresh or edit. */
  continuePage: (
    command: CommandName,
    payload: unknown,
    merge?: (previous: T, next: T) => T,
  ) => Promise<T | undefined>;
  /** Replaces the current result with fresh data from a mutation's answer,
   * without re-requesting the command. */
  replace: (data: T) => void;
}

const INITIAL = { pending: false, settled: false, liveRevision: 0 };

/**
 * Loads a command's result when enabled (and whenever `key` changes), with a
 * manual `reload`. Used by screens whose data arrives from one bridge command
 * (home, library, browse, section, title, person, profiles, search).
 */
export function useCommandState<T>(
  command: CommandName,
  payload?: unknown,
  key?: unknown,
  { enabled = true, loadingHint = true }: { enabled?: boolean; loadingHint?: boolean } = {},
) {
  const bridge = useBridge();
  const [state, setState] = useState<CommandResult<T>>(INITIAL);
  const [showLoading, setShowLoading] = useState(false);
  const seq = useRef(0);
  const hintTimer = useRef<number | undefined>(undefined);
  const mounted = useRef(true);
  // Reads other than `sync` still running, and the `sync` that waits for them.
  const reads = useRef(new Set<Promise<unknown>>());
  const syncing = useRef<Promise<void> | undefined>(undefined);
  const syncAgain = useRef(false);
  // The request the state belongs to: a `sync` for an earlier one is dropped.
  const subject = useRef(0);

  const track = useCallback(<R>(read: Promise<R>): Promise<R> => {
    const done = () => reads.current.delete(entry);
    const entry: Promise<unknown> = read.then(done, done);
    reads.current.add(entry);
    return read;
  }, []);

  const clearHint = useCallback(() => {
    if (hintTimer.current !== undefined) {
      window.clearTimeout(hintTimer.current);
      hintTimer.current = undefined;
    }
  }, []);

  const armHint = useCallback(() => {
    clearHint();
    const current = seq.current;
    hintTimer.current = window.setTimeout(() => {
      hintTimer.current = undefined;
      if (mounted.current && seq.current === current) {
        setShowLoading(true);
      }
    }, LOADING_HINT_DELAY_MS);
  }, [clearHint]);

  const run = useCallback(
    async (override?: unknown, quiet = false, reportError = false): Promise<T | undefined> => {
      const current = ++seq.current;
      if (quiet) {
        // A quiet re-read leaves the settled screen in place and only swaps
        // in the fresher result when it lands.
        clearHint();
        setShowLoading(false);
      } else {
        setState((previous) => ({ ...previous, pending: true, settled: false, error: undefined }));
        setShowLoading(false);
        if (loadingHint) armHint();
      }
      try {
        // A React event is never a bridge payload: passing a handler directly
        // (for example `onRetry={run}`) must not leak its synthetic event.
        // Only plain objects count as explicit overrides; class instances such
        // as SyntheticEvent are ignored so the stored payload still applies.
        const candidate = isPlainPayload(override) ? override : undefined;
        const forwarded = candidate ?? payload ?? {};
        const data = await bridge.send<T>(command, forwarded);
        if (mounted.current && seq.current === current) {
          clearHint();
          setShowLoading(false);
          setState((previous) => ({
            data,
            pending: false,
            settled: true,
            liveRevision: previous.liveRevision,
          }));
        }
        return data;
      } catch (error) {
        if (mounted.current && seq.current === current) {
          clearHint();
          setShowLoading(false);
          const failure = isBridgeError(error)
            ? error
            : { code: "internal_error", message: String(error) };
          setState((previous) => ({
            data: quiet ? previous.data : undefined,
            error: quiet && !reportError ? previous.error : failure,
            pending: false,
            settled: true,
            liveRevision: previous.liveRevision,
          }));
        }
        return undefined;
      }
    },
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [bridge, command, JSON.stringify(payload), armHint, clearHint, loadingHint],
  );

  /** Re-reads from the settled screen after a server-side change elsewhere. */
  const refresh = useCallback(
    async (override?: unknown, { reportError = false } = {}) => {
      // Let a running `sync` land first, or its change would be discarded.
      if (syncing.current) await syncing.current;
      return track(run(override, true, reportError));
    },
    [run, track],
  );

  const reload = useCallback((override?: unknown) => track(run(override)), [run, track]);

  const sync = useCallback(
    (override?: unknown): Promise<void> => {
      if (syncing.current) {
        syncAgain.current = true;
        return syncing.current;
      }
      const from = subject.current;
      const isCurrent = () => mounted.current && subject.current === from;
      const read = async () => {
        do {
          syncAgain.current = false;
          while (reads.current.size > 0) await Promise.allSettled([...reads.current]);
          if (!isCurrent()) return;
          const current = seq.current;
          try {
            const data = await bridge.send<T>(
              command,
              isPlainPayload(override) ? override : (payload ?? {}),
            );
            if (!isCurrent()) return;
            // An edit's answer landed meanwhile and may be newer: read again.
            if (seq.current !== current) {
              syncAgain.current = true;
              continue;
            }
            setState((previous) => {
              if (sameValue(previous.data, data)) {
                return previous.error ? { ...previous, error: undefined } : previous;
              }
              return {
                data,
                pending: false,
                settled: true,
                liveRevision: previous.liveRevision + 1,
              };
            });
          } catch {
            // Keep the page on show; the next change tries again.
            if (!isCurrent()) return;
          }
        } while (syncAgain.current);
      };
      const running = read().finally(() => {
        if (syncing.current === running) syncing.current = undefined;
      });
      syncing.current = running;
      return running;
    },
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [bridge, command, JSON.stringify(payload)],
  );

  const activeRun = useRef(run);
  useEffect(() => {
    activeRun.current = run;
    subject.current += 1;
    syncing.current = undefined;
    syncAgain.current = false;
    if (!enabled) {
      seq.current += 1;
      clearHint();
      setState(INITIAL);
      setShowLoading(false);
      return;
    }
    if (key !== undefined) {
      // The previous result belongs to another screen or profile: drop it at
      // once rather than painting another profile's rows. The loading hint is
      // reset too, so a rapid switch away (or a fast answer) never flashes a
      // skeleton.
      setState(INITIAL);
      setShowLoading(false);
    }
    void track(run());
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [run, key, enabled, clearHint]);

  // A read the outage failed, or left hanging, runs again once the server is
  // back. A loaded page is left to `useCatalogChangeRefresh`.
  useBridgeEvent(Events.connectionRestored, () => {
    if (!enabled) return;
    const failed = (state.data as { loading?: unknown } | null | undefined)?.loading === "failed";
    if (!state.settled) void reload();
    else if (state.error || failed) void refresh();
  });

  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
      clearHint();
    };
  }, [clearHint]);

  const replace = useCallback(
    (data: T) => {
      // A mutation's answer supersedes any request still in flight.
      seq.current += 1;
      clearHint();
      setShowLoading(false);
      setState((previous) => ({
        data,
        pending: false,
        settled: true,
        liveRevision: previous.liveRevision,
      }));
    },
    [clearHint],
  );

  const latest = useRef(state.data);
  latest.current = state.data;

  const continuePage: CommandState<T>["continuePage"] = async (nextCommand, fields, merge) => {
    if (syncing.current) await syncing.current;
    const previous = latest.current;
    if (!previous) return undefined;
    const current = seq.current;
    try {
      const next = await track(bridge.send<T>(nextCommand, fields));
      if (!mounted.current || current !== seq.current) return undefined;
      const data = merge ? merge(previous, next) : next;
      replace(data);
      return data;
    } catch {
      // Leave the current results visible for retry.
      return undefined;
    }
  };

  const isCurrent = activeRun.current === run;
  return {
    data: enabled ? state.data : undefined,
    settled: enabled && isCurrent && state.settled,
    error: enabled && isCurrent ? state.error : undefined,
    loading: enabled && state.pending && showLoading,
    liveRevision: state.liveRevision,
    reload,
    page: reload,
    refresh,
    sync,
    replace,
    continuePage,
  };
}
