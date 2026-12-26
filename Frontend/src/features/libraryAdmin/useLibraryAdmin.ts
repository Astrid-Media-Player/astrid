import { useCallback, useEffect, useRef, useState } from "react";
import { Commands, Events } from "../../bridge/types";
import type {
  LibraryAdminLibraryPayload,
  LibraryAdminResult,
  LibraryAdminSnapshot,
} from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { t } from "../../i18n";

/**
 * Library management for the sidebar's library context menu: Scan Library
 * Files, Refresh Missing Metadata and Refresh All Metadata. All are acting-administrator actions on
 * Silo (the admin role on the household's primary profile), so the hook does
 * nothing at all for anyone else: no state read, no event handling, no menu.
 *
 * The hook owns:
 *  - the per-library operation state (`libraryAdmin.state` and the
 *    `library.adminChanged` event) the sidebar draws its active indicator from,
 *  - starting a scan or refresh for one library, with immediate feedback and
 *    duplicate prevention while an operation of the same kind is in flight,
 *  - turning a refresh's eventual outcome (succeeded, failed, canceled) into
 *    one concise result line.
 */
export interface LibraryAdminNotice {
  message: string;
  tone: "success" | "error" | "neutral";
}

export interface LibraryAdminHook {
  /** The state for one library, or undefined when idle. */
  libraryState: (libraryID: string) => LibraryAdminLibraryPayload | undefined;
  /** Whether the Scan Library Files action is running for this library. */
  isScanning: (libraryID: string) => boolean;
  /** Whether a metadata refresh is running for this library. */
  isRefreshing: (libraryID: string) => boolean;
  /** Starts a filesystem scan of one library. */
  scan: (libraryID: string, libraryName: string) => void;
  /** Starts a metadata refresh of one library: `quick` for the titles missing
   * something, `full` for every matched title. */
  refresh: (libraryID: string, libraryName: string, mode: "quick" | "full") => void;
  /** Requests cancellation of a running metadata refresh. */
  cancelRefresh: (libraryID: string, libraryName: string) => void;
}

/** Phases during which a scan has been submitted or accepted and not failed. */
function scanRunning(state: LibraryAdminLibraryPayload | undefined): boolean {
  if (!state) return false;
  return state.scan.phase === "starting" || state.scan.phase === "running";
}

/** Phases during which a refresh is in flight (queued, running or cancelling). */
function refreshRunning(state: LibraryAdminLibraryPayload | undefined): boolean {
  if (!state) return false;
  return (
    state.refresh.phase === "starting" ||
    state.refresh.phase === "running" ||
    state.refresh.phase === "canceling"
  );
}

/**
 * @param enabled Whether the session is acting as administrator. False keeps
 * the hook inert: no commands are sent and the sidebar menu is not built.
 * @param onNotice A concise result line for a finished or failed operation.
 * @param onRefreshed Called when a refresh reaches a terminal successful state
 * so the home screen can re-read its rows.
 */
export function useLibraryAdmin(
  enabled: boolean,
  onNotice: (notice: LibraryAdminNotice) => void,
  onRefreshed?: () => void,
): LibraryAdminHook {
  const bridge = useBridge();
  const [snapshot, setSnapshot] = useState<LibraryAdminSnapshot | null>(null);
  // Library names by id, so an event-driven outcome (the refresh finishing
  // later) can name the library after the menu that started it has closed.
  const names = useRef(new Map<string, string>());
  // The last announced outcome per library/operation, so a terminal outcome is
  // toasted exactly once (an event can repeat the same state).
  const announced = useRef(new Map<string, string>());
  // Whether a request this session started is in flight for a library/action,
  // so a repeated press does not send a duplicate command while the bridge
  // round-trip is still pending (the authoritative busy state is native's).
  const pending = useRef(new Set<string>());
  const [, setPendingVersion] = useState(0);
  const noticeRef = useRef(onNotice);
  noticeRef.current = onNotice;
  const refreshedRef = useRef(onRefreshed);
  refreshedRef.current = onRefreshed;

  const announceOutcome = useCallback((library: LibraryAdminLibraryPayload) => {
    const libraryID = library.libraryID;
    const scanKey = `scan:${libraryID}`;
    const refreshKey = `refresh:${libraryID}`;
    const name = names.current.get(libraryID);
    const libraryLabel = name
      ? `“${name}”`
      : t("Sorry, this library is no longer available or an error has occurred.");

    if (library.scan.phase === "failed" && library.scan.message) {
      const token = `failed:${library.scan.message}`;
      if (announced.current.get(scanKey) !== token) {
        announced.current.set(scanKey, token);
        noticeRef.current({
          message: t("Couldn't scan “{library}”: {message}", {
            library: libraryLabel,
            message: library.scan.message,
          }),
          tone: "error",
        });
      }
    }

    const refresh = library.refresh;
    if (refresh.phase === "succeeded") {
      const token = `succeeded:${refresh.detail ?? ""}`;
      if (announced.current.get(refreshKey) !== token) {
        announced.current.set(refreshKey, token);
        const detail = refresh.detail ?? "";
        noticeRef.current({
          message:
            detail.length > 0
              ? t("Finished refreshing metadata for the library “{library}”: {detail}.", {
                  library: libraryLabel,
                  detail,
                })
              : t("Finished refreshing metadata for the library “{library}”.", {
                  library: libraryLabel,
                }),
          tone: "success",
        });
        refreshedRef.current?.();
      }
    } else if (refresh.phase === "failed" && refresh.message) {
      const token = `failed:${refresh.message}`;
      if (announced.current.get(refreshKey) !== token) {
        announced.current.set(refreshKey, token);
        noticeRef.current({
          message: t("Couldn't refresh metadata for “{library}”: {message}", {
            library: libraryLabel,
            message: refresh.message,
          }),
          tone: "error",
        });
      }
    } else if (refresh.phase === "canceled") {
      const token = "canceled";
      if (announced.current.get(refreshKey) !== token) {
        announced.current.set(refreshKey, token);
        noticeRef.current({
          message: t("The metadata refresh of “{library}” was canceled.", {
            library: libraryLabel,
          }),
          tone: "neutral",
        });
      }
    }
  }, []);

  const applySnapshot = useCallback(
    (next: LibraryAdminSnapshot | null) => {
      setSnapshot(next);
      if (!next) return;
      for (const library of next.libraries) {
        announceOutcome(library);
      }
    },
    [announceOutcome],
  );

  // Load the per-library state when the administrator shell appears, and
  // listen for every change the native model reports afterwards. Native's
  // state read also re-syncs active library refresh jobs from Silo's own job
  // list, so returning to the app (after a restart or a server restart)
  // restores the real state instead of what this window last saw.
  useEffect(() => {
    if (!enabled) {
      setSnapshot(null);
      announced.current.clear();
      return;
    }
    let cancelled = false;
    const requestState = () => {
      bridge
        .send<LibraryAdminSnapshot>(Commands.libraryAdminState, {})
        .then((result) => {
          if (cancelled) return;
          applySnapshot(result && result.available ? result : null);
        })
        .catch(() => {});
    };
    requestState();
    const onVisible = () => {
      if (document.visibilityState === "visible") requestState();
    };
    document.addEventListener("visibilitychange", onVisible);
    window.addEventListener("focus", requestState);
    return () => {
      cancelled = true;
      document.removeEventListener("visibilitychange", onVisible);
      window.removeEventListener("focus", requestState);
    };
  }, [enabled, bridge, applySnapshot]);

  useBridgeEvent<LibraryAdminSnapshot>(Events.libraryAdminChanged, (payload) => {
    if (!enabled) return;
    applySnapshot(payload && payload.available !== false ? payload : null);
  });

  const libraryState = useCallback(
    (libraryID: string): LibraryAdminLibraryPayload | undefined =>
      snapshot?.libraries.find((library) => library.libraryID === libraryID),
    [snapshot],
  );

  const isScanning = useCallback(
    (libraryID: string): boolean => {
      if (pending.current.has(`scan:${libraryID}`)) return true;
      return scanRunning(libraryState(libraryID));
    },
    [libraryState],
  );

  const isRefreshing = useCallback(
    (libraryID: string): boolean => {
      if (pending.current.has(`refresh:${libraryID}`)) return true;
      return refreshRunning(libraryState(libraryID));
    },
    [libraryState],
  );

  const setPending = (key: string, value: boolean) => {
    if (value) pending.current.add(key);
    else pending.current.delete(key);
    setPendingVersion((version) => version + 1);
  };

  /** Shows the immediate feedback for a bridge answer to scan/refresh/cancel. */
  const handleResult = (
    action: "scan" | "refresh" | "cancel",
    libraryID: string,
    libraryName: string,
    result: LibraryAdminResult | undefined,
  ) => {
    names.current.set(libraryID, libraryName);
    const library = `“${libraryName}”`;
    if (!result) {
      noticeRef.current({
        message: t("Only the server admin can manage a library."),
        tone: "error",
      });
      return;
    }
    if (result.outcome === "failed") {
      const message = result.message ?? "";
      // The failed-phase event repeats the same message; record it as already
      // announced so it is not toasted twice.
      if (action === "scan") {
        announced.current.set(`scan:${libraryID}`, `failed:${message}`);
        noticeRef.current({
          message: t("Couldn't scan “{library}”: {message}", { library, message }),
          tone: "error",
        });
      } else if (action === "refresh") {
        announced.current.set(`refresh:${libraryID}`, `failed:${message}`);
        noticeRef.current({
          message: t("Couldn't refresh metadata for “{library}”: {message}", { library, message }),
          tone: "error",
        });
      } else {
        noticeRef.current({
          message: t("Couldn't stop the metadata refresh of “{library}”: {message}", {
            library,
            message,
          }),
          tone: "error",
        });
      }
      return;
    }
    if (result.outcome === "alreadyInProgress") {
      noticeRef.current({
        message:
          action === "scan"
            ? t("A scan of “{library}” is already running.", { library })
            : t("A metadata refresh of “{library}” is already running.", { library }),
        tone: "neutral",
      });
      return;
    }
    // Accepted: immediate feedback that the operation was accepted and is
    // running. Completion (for a refresh) is announced later from the job.
    if (action === "scan") {
      announced.current.delete(`scan:${libraryID}`);
      noticeRef.current({
        message: t("Scanning files for the library “{library}”…", { library }),
        tone: "neutral",
      });
    } else if (action === "refresh") {
      announced.current.delete(`refresh:${libraryID}`);
      noticeRef.current({
        message: t("Refreshing metadata for the library “{library}”…", { library }),
        tone: "neutral",
      });
    } else {
      noticeRef.current({
        message: t("Stopping the metadata refresh of “{library}”…", { library }),
        tone: "neutral",
      });
    }
  };

  const sendAction = (
    command:
      | typeof Commands.libraryAdminScan
      | typeof Commands.libraryAdminRefresh
      | typeof Commands.libraryAdminCancel,
    action: "scan" | "refresh" | "cancel",
    libraryID: string,
    libraryName: string,
    fields: { mode?: "quick" | "full" } = {},
  ) => {
    if (!enabled) return;
    const key = `${action === "cancel" ? "refresh" : action}:${libraryID}`;
    if (pending.current.has(key)) return;
    names.current.set(libraryID, libraryName);
    setPending(key, true);
    const libraryLabel = `“${libraryName}”`;
    bridge
      .send<LibraryAdminResult>(command, { libraryID, ...fields })
      .then((result) => {
        handleResult(action, libraryID, libraryName, result);
      })
      .catch((error) => {
        const message =
          error && typeof error === "object" && "message" in error
            ? String((error as { message: unknown }).message)
            : "";
        const fallback =
          action === "scan"
            ? t("Couldn't scan “{library}”: {message}", { library: libraryLabel, message })
            : action === "refresh"
              ? t("Couldn't refresh metadata for “{library}”: {message}", {
                  library: libraryLabel,
                  message,
                })
              : t("Couldn't stop the metadata refresh of “{library}”: {message}", {
                  library: libraryLabel,
                  message,
                });
        noticeRef.current({ message: fallback, tone: "error" });
      })
      .finally(() => {
        // The native state (accepted/running/failed) now governs the busy
        // indicator; the optimistic pending flag is no longer needed.
        setPending(key, false);
      });
  };

  const scan = useCallback(
    (libraryID: string, libraryName: string) => {
      sendAction(Commands.libraryAdminScan, "scan", libraryID, libraryName);
    },
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [enabled, bridge],
  );

  const refresh = useCallback(
    (libraryID: string, libraryName: string, mode: "quick" | "full") => {
      sendAction(Commands.libraryAdminRefresh, "refresh", libraryID, libraryName, { mode });
    },
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [enabled, bridge],
  );

  const cancelRefresh = useCallback(
    (libraryID: string, libraryName: string) => {
      sendAction(Commands.libraryAdminCancel, "cancel", libraryID, libraryName);
    },
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [enabled, bridge],
  );

  return { libraryState, isScanning, isRefreshing, scan, refresh, cancelRefresh };
}
