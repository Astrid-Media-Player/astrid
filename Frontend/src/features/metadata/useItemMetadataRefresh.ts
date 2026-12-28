import { useCallback, useEffect, useRef, useState } from "react";
import { createItemStore } from "../../components/media/itemStore";
import { Commands, Events } from "../../bridge/types";
import type {
  ItemMetadataRefreshPayload,
  ItemMetadataRefreshStatePayload,
} from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { t } from "../../i18n";

// ---------------------------------------------------------------------------
// Per-item refresh state store
//
// Shared by every mounted poster card and detail row for the same item (a
// grid, a carousel, a title page) so the menu item says "Refreshing
// metadata…" and stays disabled on every representation of the item while
// one refresh is being submitted or running — keyed by the item's content id,
// so no other item is affected. Native's state is authoritative; this store
// mirrors it from the `metadata.itemRefresh` answer and the
// `metadata.itemRefreshChanged` event.
// ---------------------------------------------------------------------------

const refreshStates = createItemStore<ItemMetadataRefreshStatePayload>();

/** Records one item's refresh state (from a bridge answer or event). */
export function recordItemRefreshState(
  itemID: string,
  state: ItemMetadataRefreshStatePayload,
): void {
  const previous = refreshStates.get(itemID);
  if (
    previous &&
    previous.phase === state.phase &&
    previous.isBusy === state.isBusy &&
    previous.detail === state.detail &&
    previous.message === state.message &&
    previous.mode === state.mode &&
    previous.progress === state.progress
  ) {
    return;
  }
  refreshStates.set(itemID, state);
}

/** The item's current refresh state, if any. */
export function itemRefreshState(itemID: string): ItemMetadataRefreshStatePayload | undefined {
  return refreshStates.get(itemID);
}

/** Whether a refresh of this item is starting or running. */
export function isItemRefreshing(itemID: string): boolean {
  return refreshBusy(itemRefreshState(itemID));
}

function refreshBusy(state: ItemMetadataRefreshStatePayload | undefined): boolean {
  if (!state) return false;
  return state.phase === "starting" || state.phase === "running" || state.isBusy;
}

/** Clears every per-item refresh record (sign-out, profile change, tests). */
export function resetItemRefreshStates(): void {
  refreshStates.clear();
  bulkRefreshes.clear();
}

// Titles whose refresh was asked for with a whole selection, by item id. The
// selection reports which ones started, so only a later failure needs a toast.
const bulkRefreshes = new Map<string, { title: string; started: boolean }>();

/** Names the titles of a refresh about to be asked for together. */
export function followBulkRefresh(titles: [itemID: string, title: string][]): void {
  for (const [itemID, title] of titles) bulkRefreshes.set(itemID, { title, started: false });
}

/** Says which of them the server accepted. The rest are forgotten. */
export function settleBulkRefresh(asked: string[], startedIDs: string[]): void {
  const started = new Set(startedIDs);
  for (const itemID of asked) {
    const entry = bulkRefreshes.get(itemID);
    if (entry && started.has(itemID)) entry.started = true;
    else bulkRefreshes.delete(itemID);
  }
}

/**
 * Subscribes one component (a poster card's menu, a detail `⋯` menu) to its
 * item's refresh state. Only a state change for this exact item re-renders
 * the caller.
 */
export function useItemRefreshState(
  itemID: string | undefined,
): ItemMetadataRefreshStatePayload | undefined {
  return refreshStates.useItem(itemID);
}

/** Whether the item's refresh menu item is busy (submitted or running). */
export function useItemRefreshBusy(itemID: string | undefined): boolean {
  return refreshBusy(useItemRefreshState(itemID));
}

/**
 * The per-item "Refresh Metadata" action offered on a poster card's right-click
 * menu and on a title's, season's and episode's `⋯` menu. It refreshes exactly
 * the one item named — Silo's documented per-item operation
 * (`refreshAdminItemMetadata`, `POST /api/v2/admin/items/{id}/refresh-metadata`)
 * — never the whole library, and monitors the accepted job to completion.
 *
 * Ownership mirrors `useLibraryAdmin`:
 *  - the per-item state (`metadata.itemRefresh` answer and the
 *    `metadata.itemRefreshChanged` event) drives the menu's busy/disabled state,
 *  - a submission is toasted straight away (accepted / already running / failed),
 *  - the terminal outcome (succeeded / failed / canceled) is toasted once,
 *    however many times the job's state is read,
 *  - acceptance is never reported as completion.
 */
export type ItemRefreshMode = NonNullable<ItemMetadataRefreshStatePayload["mode"]>;

export interface ItemMetadataRefreshNotice {
  message: string;
  tone: "success" | "error" | "neutral";
  icon?: "spinner" | "checkCircle" | "warningCircle" | "info";
}

export interface ItemMetadataRefreshHook {
  /** The item's refresh state, or undefined when idle. */
  refreshState: (itemID: string) => ItemMetadataRefreshStatePayload | undefined;
  /** Whether a refresh of this item is starting or running. */
  isRefreshing: (itemID: string) => boolean;
  /** Starts a metadata refresh of exactly this item, `quick` unless told. */
  refresh: (itemID: string, title: string, mode?: ItemRefreshMode) => void;
}

/**
 * @param enabled Whether the account may curate metadata (the same guard as
 * "Edit Metadata…"): false keeps the hook inert — no commands are sent, no
 * events are watched, and nothing is toasted.
 * @param onNotice Shows the submission or terminal outcome as a toast.
 * @param onRefreshed Called when an item's refresh reaches a terminal
 * successful state so the screen can re-read the item (the native side also
 * announces `catalog.titleChanged`, which screens already listen to).
 */
export function useItemMetadataRefresh(
  enabled: boolean,
  onNotice: (notice: ItemMetadataRefreshNotice) => void,
  onRefreshed?: (itemID: string) => void,
): ItemMetadataRefreshHook {
  const bridge = useBridge();
  // Titles by item id, so an event-driven outcome (the refresh finishing
  // later) can name the item after the menu that started it has closed.
  const titles = useRef(new Map<string, string>());
  // The last announced terminal outcome per item, so a terminal state is
  // toasted exactly once (a state event can repeat the same state).
  const announced = useRef(new Map<string, string>());
  // Items whose submission this session sent and is still awaiting an answer
  // for, so a repeated press does not send a duplicate command while the
  // bridge round-trip is still pending (the authoritative busy state is
  // native's).
  const pending = useRef(new Set<string>());
  const [, setPendingVersion] = useState(0);
  const noticeRef = useRef(onNotice);
  noticeRef.current = onNotice;
  const refreshedRef = useRef(onRefreshed);
  refreshedRef.current = onRefreshed;

  const announceOutcome = useCallback((itemID: string, state: ItemMetadataRefreshStatePayload) => {
    const title = titles.current.get(itemID) ?? "";
    const label = title || t("This library is no longer available, or an error occurred.");
    if (state.phase === "succeeded") {
      const token = `succeeded:${state.detail ?? ""}`;
      if (announced.current.get(itemID) !== token) {
        announced.current.set(itemID, token);
        const detail = state.detail ?? "";
        noticeRef.current({
          message:
            detail.length > 0
              ? t("Finished refreshing metadata for “{title}”: {detail}.", { title: label, detail })
              : state.mode === "reset"
                ? t("“{title}” now has its provider's details.", { title: label })
                : t("Finished refreshing metadata for “{title}”.", { title: label }),
          tone: "success",
          icon: "checkCircle",
        });
        refreshedRef.current?.(itemID);
      }
    } else if (state.phase === "failed" && state.message) {
      const token = `failed:${state.message}`;
      if (announced.current.get(itemID) !== token) {
        announced.current.set(itemID, token);
        noticeRef.current({
          message: t("Couldn't refresh metadata for “{title}”: {message}", {
            title: label,
            message: state.message,
          }),
          tone: "error",
          icon: "warningCircle",
        });
      }
    } else if (state.phase === "canceled") {
      const token = "canceled";
      if (announced.current.get(itemID) !== token) {
        announced.current.set(itemID, token);
        noticeRef.current({
          message: t("The metadata refresh of “{title}” was canceled.", { title: label }),
          tone: "neutral",
          icon: "info",
        });
      }
    }
  }, []);

  const applyState = useCallback(
    (itemID: string, state: ItemMetadataRefreshStatePayload) => {
      recordItemRefreshState(itemID, state);
      const bulk = bulkRefreshes.get(itemID);
      if (bulk && !refreshBusy(state)) {
        bulkRefreshes.delete(itemID);
        if (state.phase === "succeeded") refreshedRef.current?.(itemID);
        if (state.phase === "succeeded" || !bulk.started) return;
        titles.current.set(itemID, bulk.title);
        announced.current.delete(itemID);
      }
      announceOutcome(itemID, state);
    },
    [announceOutcome],
  );

  // Profile switch / sign-out forgets the per-item records this window held.
  useEffect(
    () => () => {
      announced.current.clear();
      pending.current.clear();
    },
    [],
  );

  // A state event from native (the monitored job progressing or finishing).
  useBridgeEvent<ItemMetadataRefreshPayload | undefined>(
    Events.itemMetadataRefreshChanged,
    (payload) => {
      if (!enabled) return;
      if (!payload || typeof payload.itemID !== "string" || !payload.state) return;
      applyState(payload.itemID, payload.state);
    },
  );

  const isRefreshing = useCallback((itemID: string): boolean => {
    if (pending.current.has(itemID)) return true;
    return isItemRefreshing(itemID);
  }, []);

  const refreshState = useCallback(
    (itemID: string): ItemMetadataRefreshStatePayload | undefined => itemRefreshState(itemID),
    [],
  );

  const setPending = (itemID: string, value: boolean) => {
    if (value) pending.current.add(itemID);
    else pending.current.delete(itemID);
    setPendingVersion((version) => version + 1);
  };

  const refresh = useCallback(
    (itemID: string, title: string, mode: ItemRefreshMode = "quick") => {
      if (!enabled) return;
      if (pending.current.has(itemID)) return;
      if (isItemRefreshing(itemID)) return;
      titles.current.set(itemID, title);
      const label = title || t("This library is no longer available, or an error occurred.");
      announced.current.delete(itemID);
      setPending(itemID, true);
      // The item is being submitted: every representation of it reads as
      // busy at once (and stays busy once native answers `running`).
      recordItemRefreshState(itemID, { phase: "starting", isBusy: true, mode });
      bridge
        .send<ItemMetadataRefreshPayload>(Commands.metadataItemRefresh, { itemID, mode })
        .then((result) => {
          if (!result || !result.state) {
            recordItemRefreshState(itemID, { phase: "idle", isBusy: false });
            noticeRef.current({
              message: t("This account can't refresh metadata."),
              tone: "error",
              icon: "warningCircle",
            });
            return;
          }
          recordItemRefreshState(itemID, result.state);
          if (result.outcome === "failed") {
            // The failed state repeats the failure; record it as already
            // announced so it is not toasted a second time.
            if (result.state.message) {
              announced.current.set(itemID, `failed:${result.state.message}`);
            }
            noticeRef.current({
              message:
                result.state.message &&
                result.state.message !== t("This account can't refresh metadata.")
                  ? t("Couldn't refresh metadata for “{title}”: {message}", {
                      title: label,
                      message: result.state.message,
                    })
                  : t("This account can't refresh metadata."),
              tone: "error",
              icon: "warningCircle",
            });
            return;
          }
          if (result.outcome === "alreadyInProgress") {
            noticeRef.current({
              message: t("A metadata refresh of “{title}” is already running.", { title: label }),
              tone: "neutral",
              icon: "info",
            });
            return;
          }
          // Accepted: immediate feedback that the request was accepted and the
          // refresh is running. Completion (or failure) is announced later
          // from the monitored job.
          noticeRef.current({
            message:
              mode === "reset"
                ? t("Resetting “{title}” to its provider…", { title: label })
                : t("Refreshing metadata for “{title}”…", { title: label }),
            tone: "neutral",
            icon: "spinner",
          });
        })
        .catch((error) => {
          // The submission never reached native's state: stop showing busy.
          recordItemRefreshState(itemID, { phase: "failed", message: "", isBusy: false });
          const message =
            error && typeof error === "object" && "message" in error
              ? String((error as { message: unknown }).message).trim()
              : "";
          noticeRef.current({
            message: message
              ? t("Couldn't refresh metadata for “{title}”: {message}", { title: label, message })
              : t("This account can't refresh metadata."),
            tone: "error",
            icon: "warningCircle",
          });
        })
        .finally(() => {
          // Native's state (accepted / running / failed) now governs the busy
          // state; the optimistic pending flag is no longer needed.
          setPending(itemID, false);
        });
    },
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [enabled, bridge],
  );

  return { refreshState, isRefreshing, refresh };
}
