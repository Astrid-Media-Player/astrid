import { useContext, useEffect, useRef, useState } from "react";
import type { ReactNode } from "react";
import { useBridge } from "../../app/BridgeContext";
import { Commands } from "../../bridge/types";
import type {
  BulkApplyRequest,
  BulkResult,
  BulkSupport,
  CatalogCardPayload,
} from "../../bridge/types";
import { ConfirmDialog, type ConfirmDialogProps } from "../../components/common/ConfirmDialog";
import { DialogPresence } from "../../components/common/DialogPresence";
import { Button } from "../../components/common/Button";
import { Notice } from "../../components/common/Notice";
import { showToast } from "../../components/common/toasts";
import type { CardSelection } from "../../components/media/PosterCard";
import { CardFlagsContext, UpdateCardFlagsContext } from "../../components/media/CardFlags";
import { useCommandState } from "../../hooks/useCommandState";
import { useSelection, type Selection } from "../../hooks/useSelection";
import { formatCount, t } from "../../i18n";
import { followBulkRefresh, settleBulkRefresh } from "../metadata/useItemMetadataRefresh";
import { CollectionPickerDialog } from "./CollectionPickerDialog";
import {
  SelectButton,
  SelectionBar,
  SelectionSlot,
  type SelectionAction,
} from "./SelectionToolbar";

/** One action as it was sent, so that Try again repeats exactly that. */
interface BulkChange {
  request: Omit<BulkApplyRequest, "itemIDs">;
  /** Says what happened to `count` titles. */
  done?: (count: string) => string;
}

interface Failure {
  change: BulkChange;
  message: string;
  ids: ReadonlySet<string>;
}

const cardID = (card: CatalogCardPayload) => card.id;

/**
 * Selecting titles on a page of poster cards and changing them together.
 *
 * Swift makes each change and answers which titles took it. Those are
 * deselected, and the others stay selected with the reason above the grid.
 */
export function useTitleSelection({
  items,
  scope,
  hasMore = false,
  canRefreshMetadata = false,
  refreshHistory,
  collection,
  onChanged,
}: {
  items: CatalogCardPayload[];
  /** Names the result set, so that new filters start a new selection. */
  scope: string;
  hasMore?: boolean;
  canRefreshMetadata?: boolean;
  /** The page is History, whose titles can be taken out of it. */
  refreshHistory?: () => Promise<boolean>;
  /** The page is this collection, whose titles the viewer may remove. */
  collection?: { id: string; name: string };
  /** The server took a change that can alter what this page lists. */
  onChanged?: (action: BulkApplyRequest["action"]) => void;
}): {
  cards: CardSelection;
  /** While this is true the command handles the History refresh itself. */
  isRemovingHistory: () => boolean;
  /** Turns selection mode on. Absent while there is nothing to select. */
  button: ReactNode;
  /** The page's own toolbar, with the selection bar in its place when active. */
  toolbar: (page: ReactNode) => ReactNode;
} {
  const bridge = useBridge();
  const selection = useSelection({ items, idOf: cardID, scope });
  const updateFlags = useContext(UpdateCardFlagsContext);
  const [busy, setBusy] = useState(false);
  const [failure, setFailure] = useState<Failure>();
  // An answer for a selection the viewer has since left must not touch the next.
  const run = useRef(0);
  const removingHistory = useRef(false);
  useEffect(
    () => () => {
      run.current += 1;
    },
    [],
  );
  const scopeRef = useRef(scope);
  scopeRef.current = scope;

  const apply = async (change: BulkChange, cards: CatalogCardPayload[]) => {
    const current = ++run.current;
    const ids = cards.map(cardID);
    const { action, value } = change.request;
    removingHistory.current = action === "removeFromHistory";
    setBusy(true);
    setFailure(undefined);
    let result: BulkResult;
    if (change.request.action === "refreshMetadata") {
      followBulkRefresh(cards.map((card) => [card.id, card.headline]));
    }
    try {
      result = await bridge.send<BulkResult>(Commands.bulkApply, {
        ...change.request,
        itemIDs: ids,
      } satisfies BulkApplyRequest);
    } catch (error) {
      result = {
        schema: "bulk.result.v1",
        changedIDs: [],
        failedIDs: ids,
        message:
          error && typeof error === "object" && "message" in error
            ? String((error as { message: unknown }).message)
            : t("That didn't work. Try again."),
      };
    }
    if (action === "removeFromHistory") {
      removingHistory.current = false;
      if (scopeRef.current !== scope || run.current !== current) {
        setBusy(false);
        return;
      }
      const refreshed = await refreshHistory?.();
      setBusy(false);
      if (scopeRef.current !== scope || run.current !== current) return;
      selection.end();
      if (refreshed && result.historyRemoval === "updated") {
        showToast({ message: t("History updated."), tone: "success" });
      } else {
        showToast({
          message:
            refreshed && result.historyRemoval === "notFound"
              ? t("Silo couldn't find or access one or more titles.")
              : t("Couldn't confirm the changes. Check History before trying again."),
          tone: "warning",
        });
      }
      return;
    }
    if (action === "refreshMetadata") settleBulkRefresh(ids, result.changedIDs);
    if (result.changedIDs.length > 0) {
      if (action === "favorite") updateFlags(result.changedIDs, { isFavorite: value });
      if (action === "watchlist") updateFlags(result.changedIDs, { inWatchlist: value });
      onChanged?.(action);
    }
    if (run.current !== current || scopeRef.current !== scope) {
      setBusy(false);
      return;
    }
    setBusy(false);
    const done =
      result.changedIDs.length > 0
        ? change.done?.(formatCount(result.changedIDs.length))
        : undefined;
    if (result.failedIDs.length === 0) {
      selection.end();
      if (done) showToast({ message: done, tone: "success" });
      return;
    }
    selection.deselect(result.changedIDs);
    const failed = t(
      "{count, plural, one {# title wasn't changed.} other {# titles weren't changed.}}",
      { count: formatCount(result.failedIDs.length) },
    );
    setFailure({
      change,
      ids: new Set(result.failedIDs),
      message: [done, failed, result.message].filter(Boolean).join(" "),
    });
  };

  const end = () => {
    removingHistory.current = false;
    run.current += 1;
    setFailure(undefined);
    selection.end();
  };
  const shown: Selection<CatalogCardPayload> = { ...selection, end };
  const failed = selection.active ? failure : undefined;
  const retryable = failed ? selection.selected.filter((card) => failed.ids.has(card.id)) : [];

  return {
    isRemovingHistory: () => removingHistory.current,
    cards: {
      active: selection.active,
      has: selection.has,
      hasFailed: (id) => failed?.ids.has(id) === true && selection.has(id),
      toggle: busy ? () => {} : selection.toggle,
    },
    button: items.length > 0 ? <SelectButton selection={selection} /> : null,
    toolbar: (page) => (
      <>
        <SelectionSlot
          active={selection.active}
          bar={
            <TitleSelectionBar
              selection={shown}
              busy={busy}
              hasMore={hasMore}
              canRefreshMetadata={canRefreshMetadata}
              inHistory={refreshHistory !== undefined}
              collection={collection}
              apply={(change, cards = selection.selected) => void apply(change, cards)}
            />
          }
        >
          {page}
        </SelectionSlot>
        {failed && retryable.length > 0 ? (
          <Notice
            tone="warning"
            action={
              <Button
                type="button"
                size="sm"
                disabled={busy}
                onClick={() => void apply(failed.change, retryable)}
              >
                {t("Try again")}
              </Button>
            }
          >
            {failed.message}
          </Notice>
        ) : null}
      </>
    ),
  };
}

type Confirmation = Pick<ConfirmDialogProps, "title" | "message" | "icon" | "confirmLabel"> & {
  change: BulkChange;
  cards?: CatalogCardPayload[];
};

/** The bar for catalogue titles. Mounted only while selecting, which is when it
 * asks the server what it can change in bulk. */
function TitleSelectionBar({
  selection,
  busy,
  hasMore,
  canRefreshMetadata,
  inHistory,
  collection,
  apply,
}: {
  selection: Selection<CatalogCardPayload>;
  busy: boolean;
  hasMore: boolean;
  canRefreshMetadata: boolean;
  inHistory: boolean;
  collection?: { id: string; name: string };
  apply: (change: BulkChange, cards?: CatalogCardPayload[]) => void;
}) {
  const flags = useContext(CardFlagsContext);
  const support = useCommandState<BulkSupport>(Commands.bulkSupport, {}).data;
  const [confirming, setConfirming] = useState<Confirmation>();
  const [picking, setPicking] = useState(false);
  const { selected } = selection;
  const every = (test: (card: CatalogCardPayload) => boolean) =>
    selected.length > 0 && selected.every(test);
  const count = formatCount(selected.length);

  const actions: SelectionAction[] = [];
  const moreActions: SelectionAction[] = [];

  if (support?.watched) {
    const unsuitable = selected.filter((card) => !support.watchedKinds.includes(card.kind));
    const isWatched = every((card) => card.isWatched);
    const change: BulkChange = {
      request: { action: "watched", value: !isWatched },
      done: (changed) =>
        isWatched
          ? t(
              "{count, plural, one {# title marked as unwatched.} other {# titles marked as unwatched.}}",
              { count: changed },
            )
          : t(
              "{count, plural, one {# title marked as watched.} other {# titles marked as watched.}}",
              { count: changed },
            ),
    };
    actions.push({
      id: "watched",
      label: isWatched ? t("Mark as unwatched") : t("Mark as watched"),
      icon: "checkCircle",
      unavailable:
        unsuitable.length > 0
          ? t(
              "{count, plural, one {# selected title can't be marked as watched} other {# selected titles can't be marked as watched}}",
              { count: formatCount(unsuitable.length) },
            )
          : undefined,
      onSelect: () =>
        isWatched
          ? setConfirming({
              title: t(
                "{count, plural, one {Mark # title as unwatched?} other {Mark # titles as unwatched?}}",
                { count },
              ),
              message: t(
                "This clears the saved position too. A TV show is cleared for every episode.",
              ),
              icon: "checkCircle",
              confirmLabel: t("Mark as unwatched"),
              change,
            })
          : apply(change),
    });
  }
  if (support?.favorites) {
    const isFavorite = every(
      (card) => flags[card.id]?.isFavorite ?? card.userState?.isFavorite === true,
    );
    actions.push({
      id: "favorite",
      label: isFavorite ? t("Remove from Favourites") : t("Add to Favourites"),
      icon: "heart",
      onSelect: () =>
        apply({
          request: { action: "favorite", value: !isFavorite },
          done: (changed) =>
            isFavorite
              ? t(
                  "{count, plural, one {# title removed from Favourites.} other {# titles removed from Favourites.}}",
                  { count: changed },
                )
              : t(
                  "{count, plural, one {# title added to Favourites.} other {# titles added to Favourites.}}",
                  { count: changed },
                ),
        }),
    });
  }
  if (support?.watchlist) {
    const inWatchlist = every(
      (card) => flags[card.id]?.inWatchlist ?? card.userState?.inWatchlist === true,
    );
    actions.push({
      id: "watchlist",
      label: inWatchlist ? t("Remove from Watchlist") : t("Add to Watchlist"),
      icon: "watchlist",
      onSelect: () =>
        apply({
          request: { action: "watchlist", value: !inWatchlist },
          done: (changed) =>
            inWatchlist
              ? t(
                  "{count, plural, one {# title removed from Watchlist.} other {# titles removed from Watchlist.}}",
                  { count: changed },
                )
              : t(
                  "{count, plural, one {# title added to Watchlist.} other {# titles added to Watchlist.}}",
                  { count: changed },
                ),
        }),
    });
  }
  if (support?.collections) {
    moreActions.push({
      id: "collection",
      label: t("Add to Collection…"),
      icon: "collection",
      onSelect: () => setPicking(true),
    });
  }
  if (support && canRefreshMetadata) {
    moreActions.push({
      id: "refreshMetadata",
      label: t("Refresh Metadata"),
      icon: "refreshMetadata",
      unavailable:
        selected.length > support.refreshLimit
          ? t("Select up to {count} titles", { count: formatCount(support.refreshLimit) })
          : undefined,
      onSelect: () =>
        apply({
          request: { action: "refreshMetadata" },
          done: (changed) =>
            t(
              "{count, plural, one {Refreshing metadata for # title.} other {Refreshing metadata for # titles.}}",
              { count: changed },
            ),
        }),
    });
  }
  const removed = (changed: string) =>
    t("{count, plural, one {# title removed.} other {# titles removed.}}", { count: changed });
  if (inHistory) {
    moreActions.push({
      id: "removeFromHistory",
      label: t("Remove from History"),
      icon: "trash",
      destructive: true,
      onSelect: () =>
        setConfirming({
          title: t(
            "{count, plural, one {Remove # title from History?} other {Remove # titles from History?}}",
            { count },
          ),
          message: t("This can't be undone."),
          icon: "trash",
          confirmLabel: t("Remove"),
          cards: selected,
          change: { request: { action: "removeFromHistory" } },
        }),
    });
  }
  if (support?.collections && collection) {
    moreActions.push({
      id: "removeFromCollection",
      label: t("Remove from Collection"),
      icon: "trash",
      destructive: true,
      onSelect: () =>
        setConfirming({
          title: t(
            "{count, plural, one {Remove # title from “{collection}”?} other {Remove # titles from “{collection}”?}}",
            { count, collection: collection.name },
          ),
          message: t("They stay in your library."),
          icon: "trash",
          confirmLabel: t("Remove"),
          change: {
            request: { action: "collection", collectionID: collection.id, value: false },
            done: removed,
          },
        }),
    });
  }

  return (
    <>
      <SelectionBar
        selection={selection}
        actions={actions}
        moreActions={moreActions}
        busy={busy}
        hasMore={hasMore}
      />
      <DialogPresence>
        {confirming ? (
          <ConfirmDialog
            title={confirming.title}
            message={confirming.message}
            icon={confirming.icon}
            confirmLabel={confirming.confirmLabel}
            destructive
            onCancel={() => setConfirming(undefined)}
            onConfirm={() => {
              setConfirming(undefined);
              apply(confirming.change, confirming.cards);
            }}
          />
        ) : null}
      </DialogPresence>
      <DialogPresence>
        {picking ? (
          <CollectionPickerDialog
            onCancel={() => setPicking(false)}
            onPick={(picked) => {
              setPicking(false);
              apply({
                request: { action: "collection", collectionID: picked.id, value: true },
                done: (changed) =>
                  t(
                    "{count, plural, one {# title added to “{collection}”.} other {# titles added to “{collection}”.}}",
                    { count: changed, collection: picked.name },
                  ),
              });
            }}
          />
        ) : null}
      </DialogPresence>
    </>
  );
}
