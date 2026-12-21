import { useCallback, useEffect, useRef, useState } from "react";
import type { CommandName } from "../bridge/types";
import { isBridgeError } from "../bridge/client";
import { useBridge } from "../app/BridgeContext";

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
   * `{ itemID, force: true }`). */
  refresh: (override?: unknown) => Promise<T | undefined>;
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

/**
 * Loads a command's result on mount (and whenever `key` changes), with a
 * manual `reload`. Used by screens whose data arrives from one bridge command
 * (home, library, browse, section, title, person, profiles, search).
 */
export function useCommandState<T>(command: CommandName, payload?: unknown, key?: unknown) {
  const bridge = useBridge();
  const [state, setState] = useState<CommandResult<T>>({ pending: false, settled: false });
  const [showLoading, setShowLoading] = useState(false);
  const seq = useRef(0);
  const hintTimer = useRef<number | undefined>(undefined);
  const mounted = useRef(true);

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
    async (override?: unknown, quiet = false): Promise<T | undefined> => {
      const current = ++seq.current;
      if (quiet) {
        // A quiet re-read leaves the settled screen in place and only swaps
        // in the fresher result when it lands.
        clearHint();
        setShowLoading(false);
      } else {
        setState((previous) => ({ ...previous, pending: true, settled: false, error: undefined }));
        setShowLoading(false);
        armHint();
      }
      try {
        // A React event is never a bridge payload: passing a handler directly
        // (for example `onRetry={run}`) must not leak its synthetic event.
        // Only plain objects count as explicit overrides; class instances such
        // as SyntheticEvent are ignored so the stored payload still applies.
        const candidate = isPlainPayload(override) ? override : undefined;
        const forwarded = candidate ?? payload ?? {};
        const data = await bridge.send<T>(command, forwarded);
        if (seq.current === current) {
          clearHint();
          setShowLoading(false);
          setState({ data, pending: false, settled: true });
        }
        return data;
      } catch (error) {
        if (seq.current === current) {
          clearHint();
          setShowLoading(false);
          if (quiet) {
            // A failed quiet re-read keeps the screen's current data instead
            // of replacing a working page with an error state.
            setState((previous) => ({ ...previous, pending: false, settled: true }));
          } else {
            setState({
              error: isBridgeError(error)
                ? error
                : { code: "internal_error", message: String(error) },
              pending: false,
              settled: true,
            });
          }
        }
        return undefined;
      }
    },
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [bridge, command, JSON.stringify(payload), armHint, clearHint],
  );

  /** Re-reads from the settled screen after a server-side change elsewhere. */
  const refresh = useCallback((override?: unknown) => run(override, true), [run]);

  useEffect(() => {
    if (key !== undefined) {
      // The previous result belongs to another screen or profile: drop it at
      // once rather than painting another profile's rows. The loading hint is
      // reset too, so a rapid switch away (or a fast answer) never flashes a
      // skeleton.
      setState({ pending: false, settled: false });
      setShowLoading(false);
    }
    run();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [run, key]);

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
      setState({ data, pending: false, settled: true });
    },
    [clearHint],
  );

  const continuePage: CommandState<T>["continuePage"] = async (nextCommand, fields, merge) => {
    const previous = state.data;
    if (!previous) return undefined;
    const current = seq.current;
    try {
      const next = await bridge.send<T>(nextCommand, fields);
      if (!mounted.current || current !== seq.current) return undefined;
      const data = merge ? merge(previous, next) : next;
      replace(data);
      return data;
    } catch {
      // Leave the current results visible for retry.
      return undefined;
    }
  };

  return {
    data: state.data,
    settled: state.settled,
    error: state.error,
    loading: state.pending && showLoading,
    reload: run,
    page: run,
    refresh,
    replace,
    continuePage,
  };
}
