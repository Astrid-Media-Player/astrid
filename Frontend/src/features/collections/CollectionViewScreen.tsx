import { Button } from "../../components/common/Button";
import { PageContinuation } from "../../components/common/PageContinuation";
import { Tooltip } from "../../components/common/Tooltip";
import { GridSkeleton } from "../../components/media/CardSkeleton";
import { ArtworkImage } from "../../components/media/ArtworkImage";
// A collection's own page: its poster and details at the top and the titles
// it holds as a poster grid below. Opening a collection (left-click on its
// card) lands here. The owner edits it from the ⋯ menu ("Edit collection") or
// right-clicks a title to remove it; the titles carry the same right-click
// menu as poster cards everywhere else (favourites, watchlist, Edit Metadata…).
import { useEffect, useRef, useState } from "react";
import { Commands } from "../../bridge/types";
import type {
  CatalogCardPayload,
  CollectionDetailState,
  CollectionItemPayload,
  CollectionPayload,
} from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { Icon } from "../../components/common/Icon";
import { ConfirmDialog } from "../../components/common/ConfirmDialog";
import { Skeleton } from "../../components/common/Skeleton";
import { Toast, ToastRegion } from "../../components/common/Toast";
import { ContextMenu } from "../../components/menus/ContextMenu";
import { Input } from "../../components/forms/Input";
import { PosterGrid } from "../../components/media/PosterCard";
import { useCommandState } from "../../hooks/useCommandState";
import { useLiveRefresh } from "../../hooks/useLiveRefresh";
import { useTitleChangeRefresh } from "../../hooks/useTitleChangeRefresh";
import { usePlaybackChangeRefresh } from "../../hooks/usePlaybackSurfaceRefresh";
import { StateView } from "../../components/common/StateView";
import { t } from "../../i18n";
import { CollectionPlaceholder } from "./CollectionPlaceholder";
import { KIND_ICONS, kindOf } from "./collectionKind";
import { useCollectionSharing } from "./useCollectionSharing";
import { SPOILER_IMAGE_CLASS, episodeSpoilerPrefs, hidesEpisodeImage } from "../../episodeSpoilers";
import { useAppearance } from "../../appearance";

export interface CollectionViewScreenProps {
  collectionID: string;
  source: "user" | "library";
  /** The title shown while the record loads, when known from the list. */
  title?: string;
  onBack: () => void;
  /** Opens the editor sheet ("Edit collection"). */
  onEdit?: () => void;
  /** Leaves the page after the collection is deleted (with its toast shown). */
  onDeleted?: () => void;
  /** Shows a toast on the shell after the page changes (e.g. after delete). */
  onNotice?: (message: string, tone: "success" | "error") => void;
  /** Opens a title's page from the grid or preview. */
  openTitle?: (itemID: string) => void;
  /** The standard poster card actions the grid inherits. */
  playCard?: (card: CatalogCardPayload) => void;
  playFromBeginning?: (card: CatalogCardPayload) => void;
  toggleFavorite?: (card: CatalogCardPayload) => void;
  toggleWatchlist?: (card: CatalogCardPayload) => void;
  onEditMetadata?: (card: CatalogCardPayload) => void;
  onMatch?: (card: CatalogCardPayload) => void;
  /** Right-click "Refresh Metadata" (this item only) when the account may curate metadata. */
  onRefreshMetadata?: (card: CatalogCardPayload) => void;
}

/** One collection's contents, with its ⋯ menu for editing and deleting. */
export function CollectionViewScreen({
  collectionID,
  source,
  title,
  onBack,
  onEdit,
  onDeleted,
  onNotice,
  openTitle,
  playCard,
  playFromBeginning,
  toggleFavorite,
  toggleWatchlist,
  onEditMetadata,
  onMatch,
  onRefreshMetadata,
}: CollectionViewScreenProps) {
  const bridge = useBridge();
  const appearance = useAppearance();
  const detail = useCommandState<CollectionDetailState>(
    Commands.collectionDetail,
    { collectionID, source, force: true },
    `${source}/${collectionID}`,
  );
  useTitleChangeRefresh(() => detail.refresh());
  usePlaybackChangeRefresh(() => detail.refresh());
  const state = detail.data;
  const collection = state?.collection;
  const [busy, setBusy] = useState(false);
  const [confirmDelete, setConfirmDelete] = useState(false);
  const [confirmRemove, setConfirmRemove] = useState<CollectionItemPayload | null>(null);
  const [notice, setNotice] = useState<{ message: string; tone: "success" | "error" } | null>(null);
  const [searchText, setSearchText] = useState("");
  const searchTimer = useRef<number | undefined>(undefined);
  // The filter for the titles this collection already holds (distinct from
  // the add-titles search above, which asks the catalog for new ones).
  const [filterText, setFilterText] = useState("");
  const filterInputRef = useRef<HTMLInputElement>(null);

  // The native editor's confirmations (added / removed titles) are delivered
  // once in `state.notice`; show them as a toast here.
  useEffect(() => {
    if (state?.notice) {
      setNotice({ message: state.notice, tone: "success" });
      return;
    }
    if (state?.errorMessage) {
      setNotice({ message: state.errorMessage, tone: "error" });
    }
  }, [state?.notice, state?.errorMessage]);

  useEffect(() => {
    if (!notice) return;
    const timer = window.setTimeout(() => setNotice(null), 3500);
    return () => window.clearTimeout(timer);
  }, [notice]);

  const send = (
    command: (typeof Commands)[keyof typeof Commands],
    payload: Record<string, unknown>,
  ) =>
    bridge
      .send<CollectionDetailState>(command, { collectionID, source, ...payload })
      .then((next) => {
        detail.replace(next);
        if (next?.notice) setNotice({ message: next.notice, tone: "success" });
        return next;
      })
      .catch((error) => {
        setNotice({
          message: errorMessage(error, t("Unable to save the collection")),
          tone: "error",
        });
        return undefined;
      });

  const displayTitle = collection?.name ?? title ?? "";
  const caps = state?.capabilities;
  const canEdit = state?.canEdit === true;
  const isManual = collection?.collectionType === "manual";
  const isSynced = collection !== undefined && !isManual && collection.collectionType !== "smart";
  // Removing a title is possible only in the owner's own manual collection
  // (the server refuses smart and synced ones); the menu item still shows,
  // disabled, elsewhere.
  const canRemoveItem = (item: CollectionItemPayload | undefined) =>
    canEdit && isManual && item !== undefined && item.canRemove;

  // Show to other profiles / Stop sharing — the shared confirmation flow.
  const sharing = useCollectionSharing({
    onNotice: (message, tone) => setNotice({ message, tone }),
    // `collections.setShared` answers the Collections page; the detail page
    // re-reads so the shared note and the meta reflect the new state.
    onChanged: () => void detail.reload(),
  });
  const canShare = canEdit && collection !== undefined && caps?.loginSharing === true;

  const removeItem = (item: CollectionItemPayload) => {
    setConfirmRemove(null);
    setBusy(true);
    send(Commands.collectionRemoveItem, { itemID: item.itemID }).finally(() => setBusy(false));
  };

  const addItem = (itemID: string) => {
    setBusy(true);
    send(Commands.collectionAddItem, { itemID })
      .then(() => setSearchText(""))
      .finally(() => setBusy(false));
  };

  const onSearchChange = (text: string) => {
    setSearchText(text);
    if (searchTimer.current !== undefined) window.clearTimeout(searchTimer.current);
    searchTimer.current = window.setTimeout(() => {
      void send(Commands.collectionSearchTitles, { query: text }).then((next) => {
        if (next?.notice) setNotice({ message: next.notice, tone: "success" });
      });
    }, 250);
  };

  // Syncing a synced list: the server fetches the source list's current
  // titles and answers the refreshed collection; the titles that are new
  // since the last read pop into the grid (useLiveRefresh).
  const syncList = async (): Promise<CollectionDetailState | undefined> => {
    try {
      const next = await bridge.send<CollectionDetailState>(Commands.collectionSync, {
        collectionID,
        source,
      });
      detail.replace(next);
      if (next?.notice) setNotice({ message: next.notice, tone: "success" });
      if (next?.errorMessage) {
        setNotice({ message: next.errorMessage, tone: "error" });
        return undefined;
      }
      return next;
    } catch (error) {
      setNotice({
        message: errorMessage(error, t("Unable to sync “{name}”", { name: displayTitle })),
        tone: "error",
      });
      return undefined;
    }
  };
  const live = useLiveRefresh<CollectionDetailState>({
    data: state,
    idsOf: (value) => value.items.map((item) => item.itemID),
    reload: syncList,
  });
  const sync = () => {
    setBusy(true);
    void live.refresh().finally(() => setBusy(false));
  };

  const deleteCollection = async () => {
    setConfirmDelete(false);
    setBusy(true);
    try {
      await bridge.send(Commands.collectionDeleteRecord, { collectionID, source });
      onNotice?.(t("Deleted “{name}”", { name: displayTitle }), "success");
      (onDeleted ?? onBack)();
    } catch (error) {
      setNotice({
        message: errorMessage(error, t("Unable to delete “{name}”", { name: displayTitle })),
        tone: "error",
      });
    } finally {
      setBusy(false);
    }
  };

  const loadMore = () => detail.continuePage(Commands.collectionMore, { collectionID, source });

  if (detail.error) {
    return (
      <div className="astrid-page--scroll astrid-collection-view">
        <ViewHeader title={title ?? ""} />
        <StateView
          icon="warningCircle"
          title={t("Unable to load this collection")}
          detail={detail.error.message}
          retry={() => void detail.reload()}
        />
      </div>
    );
  }
  if (!state) {
    return (
      <div className="astrid-page--scroll astrid-collection-view">
        {detail.loading ? (
          <CollectionViewSkeleton title={title} />
        ) : (
          <ViewHeader title={title ?? ""} />
        )}
      </div>
    );
  }
  if (state.loading === "failed" && state.failure) {
    return (
      <div className="astrid-page--scroll astrid-collection-view">
        <ViewHeader title={title ?? ""} />
        <StateView
          icon="warningCircle"
          title={t("Unable to load this collection")}
          detail={state.failure.message}
          retry={() => void detail.reload()}
        />
      </div>
    );
  }

  // The in-collection filter narrows the visible titles by name.
  const filterQuery = filterText.trim().toLowerCase();
  const filtering = filterQuery.length > 0;
  const visibleItems = filtering
    ? state.items.filter((item) => item.title.toLowerCase().includes(filterQuery))
    : state.items;
  const cards = visibleItems.map(itemToCard);
  // Titles the collection already holds are not offered for adding again.
  const presentIDs = new Set(state.items.map((item) => item.itemID));
  const addResults = state.searchResults.filter((result) => !presentIDs.has(result.itemID));
  const menuItems = [
    ...(canEdit ? [{ id: "edit", label: t("Edit collection"), icon: "pencil" as const }] : []),
    ...(canEdit && isSynced && caps?.imports === true
      ? [
          {
            id: "sync",
            label: live.refreshing ? t("Syncing…") : t("Sync now"),
            icon: live.refreshing ? ("spinner" as const) : ("refresh" as const),
            disabled: live.refreshing,
          },
        ]
      : []),
    ...(canShare
      ? [
          {
            id: "share",
            label: collection?.isShared ? t("Stop sharing") : t("Show to other profiles"),
            icon: "share" as const,
          },
        ]
      : []),
    ...(canEdit
      ? [
          {
            id: "delete",
            label: t("Delete collection"),
            icon: "trash" as const,
            destructive: true,
            separatorBefore: true,
          },
        ]
      : []),
  ];

  return (
    <div className="astrid-page--scroll astrid-collection-view">
      <header className="astrid-collection-view__header">
        <div className="astrid-collection-view__poster">
          {collection?.posterURL ? (
            <ArtworkImage src={collection.posterURL} alt="" draggable={false} />
          ) : (
            <CollectionPlaceholder name={displayTitle} />
          )}
        </div>
        <div className="astrid-collection-view__heading">
          <div className="astrid-collection-view__title-row">
            <h2 className="astrid-page__title">{displayTitle}</h2>
            {collection ? (
              <span
                className="astrid-collection-view__kind astrid-tooltip astrid-tooltip--wrap"
                data-tooltip={kindHint(collection)}
                role="img"
                aria-label={kindHint(collection)}
              >
                <Icon name={KIND_ICONS[kindOf(collection.collectionType)]} size={15} />
              </span>
            ) : null}
          </div>
          <div className="astrid-collection-view__meta">
            <span className="astrid-collection-view__count">{inCollectionLabel(state.total)}</span>
            {canEdit && collection?.isShared ? (
              <span
                className="astrid-collection-view__shared astrid-tooltip astrid-tooltip--wrap"
                data-tooltip={t(
                  "Other profiles on this account can see this collection but will be unable to make any changes.",
                )}
                role="status"
              >
                <Icon name="share" size={11} />
                {t("Shared with other profiles")}
              </span>
            ) : null}
            {live.refreshing ? (
              <span className="astrid-collection-view__syncing" role="status">
                <Icon name="spinner" size={12} className="astrid-spin" />
                {t("Syncing…")}
              </span>
            ) : null}
          </div>
          {collection?.description ? (
            <p className="astrid-collection-view__description">{collection.description}</p>
          ) : null}
        </div>
        {menuItems.length > 0 ? (
          <ContextMenu
            trigger="trigger"
            items={menuItems}
            onSelect={(id) => {
              if (id === "edit") onEdit?.();
              if (id === "sync") sync();
              if (id === "share" && collection) {
                sharing.requestToggle({
                  id: collection.id,
                  name: collection.name,
                  isShared: collection.isShared,
                });
              }
              if (id === "delete") setConfirmDelete(true);
            }}
          >
            <Tooltip label={t("Collection actions")}>
              <button
                type="button"
                className="astrid-icon-button astrid-collection-view__menu"
                aria-haspopup="menu"
                aria-label={t("Collection actions")}
                disabled={busy}
              >
                <Icon name="more" size={18} />
              </button>
            </Tooltip>
          </ContextMenu>
        ) : null}
      </header>

      {!canEdit && source === "user" ? (
        <div className="astrid-collection-note astrid-collection-note--readonly" role="status">
          <span className="astrid-collection-note__icon">
            <Icon name="lock" size={16} />
          </span>
          <div className="astrid-collection-note__copy">
            <strong>
              {collection?.creatorName
                ? t("Shared by {name}", { name: collection.creatorName })
                : t("Read only")}
            </strong>
            <span>
              {collection?.creatorName
                ? t("Only {name} can change this collection.", { name: collection.creatorName })
                : t("You can browse the collection, but you cannot change anything about it.")}
            </span>
          </div>
        </div>
      ) : null}

      {canEdit && isManual ? (
        <div className="astrid-collection-view__add">
          <Input
            label={t("Search titles")}
            placeholder={t("Search for a title to add")}
            value={searchText}
            spellCheck={false}
            onChange={(event) => onSearchChange(event.target.value)}
          />
          {state.searchLoading ? (
            <p className="astrid-collection-detail__hint">{t("Searching…")}</p>
          ) : null}
          {searchText.trim() && addResults.length > 0 ? (
            <ul
              className="astrid-collection-detail__search-results"
              aria-label={t("Search titles")}
            >
              {addResults.map((result) => {
                const hideStill =
                  result.kind === "episode" &&
                  hidesEpisodeImage(
                    episodeSpoilerPrefs(appearance),
                    {
                      played: result.userState?.played,
                      isInProgress: result.isInProgress,
                      positionSeconds: result.positionSeconds,
                    },
                    result.posterIsEpisodeStill,
                  );
                return (
                  <li key={result.itemID} className="astrid-collection-detail__search-row">
                    <span className="astrid-collection-detail__search-poster">
                      {result.posterURL ? (
                        <ArtworkImage
                          src={result.posterURL}
                          className={hideStill ? SPOILER_IMAGE_CLASS : undefined}
                          alt=""
                          loading="lazy"
                          draggable={false}
                        />
                      ) : null}
                    </span>
                    <span className="astrid-collection-detail__search-copy">
                      <strong>{result.title}</strong>
                      {result.subtitle ? <small>{result.subtitle}</small> : null}
                    </span>
                    <Button
                      type="button"
                      size="sm"
                      onClick={() => addItem(result.itemID)}
                      disabled={busy}
                    >
                      {t("Add")}
                    </Button>
                  </li>
                );
              })}
            </ul>
          ) : null}
          {searchText.trim() && !state.searchLoading && addResults.length === 0 ? (
            <p className="astrid-collection-detail__hint">
              {state.searchResults.length > 0
                ? t("All matching titles are already in this collection.")
                : t("No titles match your search.")}
            </p>
          ) : null}
        </div>
      ) : null}

      {state.items.length > 0 ? (
        <div className="astrid-collection-view__filter">
          <div className="astrid-search-field astrid-collection-view__filter-field" role="search">
            <Icon name="search" size={15} className="astrid-search-field__icon" />
            <input
              ref={filterInputRef}
              className="astrid-search-field__input"
              type="search"
              placeholder={t("Search in this collection")}
              aria-label={t("Search this collection's titles")}
              value={filterText}
              spellCheck={false}
              autoComplete="off"
              autoCorrect="off"
              onChange={(event) => setFilterText(event.target.value)}
              onKeyDown={(event) => {
                if (event.key === "Escape" && filterText) {
                  event.preventDefault();
                  setFilterText("");
                }
              }}
            />
            {filterText ? (
              <button
                type="button"
                className="astrid-search-field__clear astrid-tooltip"
                aria-label={t("Clear search")}
                data-tooltip={t("Clear search")}
                onClick={() => {
                  setFilterText("");
                  filterInputRef.current?.focus();
                }}
              >
                <Icon name="close" size={12} />
              </button>
            ) : null}
          </div>
        </div>
      ) : null}

      {state.itemsError ? (
        <StateView
          icon="warningCircle"
          title={t("Unable to load this collection's titles")}
          detail={state.itemsError}
          retry={() => void detail.reload()}
        />
      ) : state.itemsLoading && state.items.length === 0 ? (
        <p className="astrid-collection-detail__hint">{t("Loading titles…")}</p>
      ) : filtering && cards.length === 0 && !state.hasMoreItems ? (
        <StateView
          icon="search"
          title={t("No titles match “{query}”.", { query: filterText.trim() })}
          detail={t("Try a different title, or clear the search to see everything again.")}
          action={{
            label: t("Clear search"),
            onClick: () => {
              setFilterText("");
              filterInputRef.current?.focus();
            },
          }}
        />
      ) : (
        <PosterGrid
          items={cards}
          onOpen={(itemID) => openTitle?.(itemID)}
          onPlay={playCard}
          onPlayFromBeginning={playFromBeginning}
          onToggleFavorite={toggleFavorite}
          onToggleWatchlist={toggleWatchlist}
          onEditMetadata={onEditMetadata}
          onMatch={onMatch}
          onRefreshMetadata={onRefreshMetadata}
          onRemoveFromCollection={(card) => {
            const item = state.items.find((candidate) => candidate.itemID === card.id);
            if (item && !busy) setConfirmRemove(item);
          }}
          removeFromCollectionDisabled={(card) => {
            const item = state.items.find((candidate) => candidate.itemID === card.id);
            return !canRemoveItem(item);
          }}
          arrivedIDs={live.arrivedIDs}
          kindLabel
          empty={
            state.hasMoreItems ? null : (
              <StateView
                icon="collection"
                title={t("This collection is empty")}
                detail={
                  canEdit && isManual
                    ? t("Pick a title from the results to add to the collection.")
                    : t("No titles have been added to this collection yet.")
                }
              />
            )
          }
        />
      )}

      {state.hasMoreItems &&
        !state.isLoadingMoreItems &&
        !state.itemsError &&
        !state.itemsLoading && (
          <PageContinuation
            key={state.items.length}
            shown={state.items.length}
            loadMore={loadMore}
          />
        )}

      {sharing.dialog}

      {confirmRemove ? (
        <ConfirmDialog
          title={t("Remove “{title}” from “{collection}”?", {
            title: confirmRemove.title,
            collection: displayTitle,
          })}
          message={t("The title stays in your library.")}
          icon="trash"
          destructive
          confirmLabel={t("Remove")}
          busy={busy}
          onCancel={() => setConfirmRemove(null)}
          onConfirm={() => removeItem(confirmRemove)}
        />
      ) : null}

      {confirmDelete ? (
        <ConfirmDialog
          title={t("Delete “{name}”?", { name: displayTitle })}
          message={
            collection?.isShared
              ? t(
                  "This deletes the collection for everyone you shared it with. Your media will not be deleted and will remain in your library.",
                )
              : t(
                  "This deletes the collection. Your media will remain in your library and won't be affected at all.",
                )
          }
          icon="trash"
          destructive
          confirmLabel={t("Delete")}
          busy={busy}
          onCancel={() => setConfirmDelete(false)}
          onConfirm={() => void deleteCollection()}
        />
      ) : null}

      {notice ? (
        <ToastRegion>
          <Toast
            message={notice.message}
            tone={notice.tone}
            icon={notice.tone === "success" ? "checkCircle" : "warningCircle"}
            dismissAfter={3500}
            onDismiss={() => setNotice(null)}
          />
        </ToastRegion>
      ) : null}
    </div>
  );
}

/** The page's simple header for the loading and error states. */
function ViewHeader({ title }: { title: string }) {
  return (
    <header className="astrid-collection-view__header">
      <div className="astrid-collection-view__heading">
        <h2 className="astrid-page__title">{title}</h2>
      </div>
    </header>
  );
}

function CollectionViewSkeleton({ title }: { title?: string }) {
  return (
    <div
      className="astrid-page--scroll"
      role="status"
      aria-busy="true"
      aria-label={t("Loading collection…")}
    >
      <div className="astrid-collection-view__header">
        <Skeleton width={72} height={108} />
        <div className="astrid-collection-view__heading">
          {title ? (
            <h2 className="astrid-page__title">{title}</h2>
          ) : (
            <Skeleton width={220} height={28} />
          )}
          <Skeleton width={96} height={14} />
          <Skeleton width="60%" height={14} />
        </div>
      </div>
      <GridSkeleton />
    </div>
  );
}

/** The friendly count sentence under a collection's name. */
export function inCollectionLabel(count: number): string {
  if (count === 0) return t("There are no titles in this collection yet.");
  if (count === 1) return t("There is 1 title in this collection.");
  return t("There are {count} titles in this collection.", { count });
}

/** The kind of collection in words: what it is and how its titles get there,
 * shown with the kind icon next to the collection's name. */
function kindHint(collection: CollectionPayload): string {
  const kind = kindOf(collection.collectionType);
  if (kind === "manual") return t("Manual collection. You search and add the titles yourself.");
  if (kind === "smart")
    return t(
      "Smart collection. Titles are added automatically by configured rules such as matching words.",
    );
  return t("Synced list. Follows an MDBList or TMDB list, or a TMDB chart.");
}

/** The card payload a collection title's poster card draws from. */
function itemToCard(item: CollectionItemPayload): CatalogCardPayload {
  const isTelevision = item.isSeries || item.kind === "season" || item.kind === "episode";
  return {
    id: item.itemID,
    kind: item.kind,
    title: item.title,
    year: item.year,
    overview: item.overview,
    genres: [],
    posterURL: item.posterURL,
    posterIsEpisodeStill: item.posterIsEpisodeStill,
    positionSeconds: item.positionSeconds,
    isInProgress: item.isInProgress,
    userState: item.userState,
    headline: item.title,
    subtitle: item.isSeries ? undefined : item.year !== undefined ? String(item.year) : undefined,
    isDirectlyPlayable: item.isDirectlyPlayable,
    isSeries: item.isSeries,
    isTelevision,
    isPlayable: item.isDirectlyPlayable || item.isSeries,
    isWatched: item.userState?.played === true,
    isInWatchlist: item.userState?.inWatchlist === true,
  };
}

function errorMessage(error: unknown, fallback: string): string {
  if (error && typeof error === "object" && "message" in error) {
    const message = String((error as { message: unknown }).message);
    if (message.length > 0) return message;
  }
  return fallback;
}
