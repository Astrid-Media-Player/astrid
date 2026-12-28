import { Tooltip } from "../../components/common/Tooltip";
import { Tabs } from "../../components/common/Tabs";
import { FilterToolbar, type FilterField } from "../../components/filters/FilterToolbar";
import { DIALOG_CLOSE_MS } from "../../hooks/useDialogTransition";
import { DialogPresence } from "../../components/common/DialogPresence";
import { Button } from "../../components/common/Button";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { Commands } from "../../bridge/types";
import type {
  CollectionDetailState,
  CollectionPayload,
  CollectionsState,
  SharedCollectionGroupPayload,
  ServerCollectionPayload,
  ServerCollectionLibraryPayload,
} from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { Icon } from "../../components/common/Icon";
import { ConfirmDialog } from "../../components/common/ConfirmDialog";
import { ContextMenu } from "../../components/menus/ContextMenu";
import { PosterGridSkeleton } from "../home/PageSkeletons";
import { Toast, ToastRegion } from "../../components/common/Toast";
import { StateView } from "../../components/common/StateView";
import { t } from "../../i18n";
import { useCollections } from "./useCollections";
import { NewCollectionFlow } from "./NewCollectionFlow";
import { CollectionPlaceholder } from "./CollectionPlaceholder";
import { useGridReorder } from "./useGridReorder";
import { useCollectionSharing } from "./useCollectionSharing";

/** Where the Collections page opens a collection's editor. */
export interface CollectionOpenTarget {
  id: string;
  source: "user" | "library";
  title: string;
  /** Open the editor sheet rather than the collection's own page. */
  edit?: boolean;
}

type Filter = "all" | "mine" | "shared" | "server" | `library:${string}`;

export interface CollectionsScreenProps {
  /** Opens one collection's detail/editor page. */
  openCollection: (target: CollectionOpenTarget) => void;
  /** The native list used the card's "Sync now" action. */
  onChanged?: () => void;
}

/**
 * The Collections page: the acting profile's own collections, the ones other
 * profiles share with it, and the server's (library) collections, as one
 * poster wall filtered by All / Mine / Shared with me / Server (or one
 * library). The header button opens the New collection picker.
 */
export function CollectionsScreen({ openCollection }: CollectionsScreenProps) {
  const collections = useCollections();
  const state = collections.state;
  const bridge = useBridge();
  const [filter, setFilter] = useState<Filter>("all");
  const [pickerOpen, setPickerOpen] = useState(false);
  const [confirmDelete, setConfirmDelete] = useState<CollectionPayload | null>(null);
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState<{ message: string; tone: "success" | "error" } | null>(null);
  const [orderedOwn, setOrderedOwn] = useState<CollectionPayload[] | null>(null);

  // The drag/reorder edits the list locally until the server confirms.
  const own = orderedOwn ?? state?.own ?? [];
  useEffect(() => {
    setOrderedOwn(null);
  }, [state?.own]);

  const canCreate = state?.capabilities?.canCreate === true;
  const caps = state?.capabilities;
  const sharedCount = (state?.shared ?? []).reduce(
    (total, group) => total + group.collections.length,
    0,
  );
  // The header's New collection button only appears once there is something on
  // the wall; an empty page offers the same action from its empty state.
  const hasCollections =
    own.length > 0 ||
    sharedCount > 0 ||
    (state?.serverLibraries ?? []).some((library) => library.collections.length > 0);
  const serverCount =
    state && state.serverLibraries.length === 1
      ? (state.serverLibraries[0]?.totalCount ?? 0)
      : undefined;

  const filters: { id: Filter; label: string; count?: number }[] = useMemo(() => {
    const list: { id: Filter; label: string; count?: number }[] = [
      {
        id: "all",
        label: t("All"),
        count: serverCount === undefined ? undefined : own.length + sharedCount + serverCount,
      },
      { id: "mine", label: t("Mine"), count: own.length },
    ];
    if (sharedCount > 0)
      list.push({ id: "shared", label: t("Shared with me"), count: sharedCount });
    if ((state?.serverLibraries.length ?? 0) > 0) {
      list.push({ id: "server", label: t("Server collections"), count: serverCount });
    }
    return list;
  }, [own.length, sharedCount, serverCount, state?.serverLibraries]);

  // A filter the account has nothing for falls back to All; with no filter
  // switcher (only our own collections) the view is always All.
  const showFilters = sharedCount > 0 || (state?.serverLibraries.length ?? 0) > 0;
  useEffect(() => {
    if (!showFilters) {
      if (filter !== "all") setFilter("all");
      return;
    }
    if (filter === "shared" && sharedCount > 0) return;
    if (filter === "server" && (state?.serverLibraries.length ?? 0) > 0) return;
    if (filter.startsWith("library:")) {
      const id = filter.slice("library:".length);
      if (state?.serverLibraries.some((library) => library.libraryID === id)) return;
    }
    if (filter === "all" || filter === "mine") return;
    setFilter("all");
  }, [filter, sharedCount, state?.serverLibraries, showFilters]);

  const showMine = filter === "all" || filter === "mine";
  const showShared = sharedCount > 0 && (filter === "all" || filter === "shared");
  const showServer = filter !== "mine" && filter !== "shared";
  const pickedLibrary = filter.startsWith("library:")
    ? state?.serverLibraries.find((library) => `library:${library.libraryID}` === filter)
    : undefined;
  const serverLibraries = showServer
    ? pickedLibrary
      ? [pickedLibrary]
      : (state?.serverLibraries ?? [])
    : [];

  const libraryFilters: FilterField[] =
    state && state.serverLibraries.length > 1
      ? [
          {
            id: "library",
            label: t("Library"),
            value: pickedLibrary?.libraryID,
            options: state.serverLibraries.map((library) => ({
              value: library.libraryID,
              label: library.libraryName,
              count: library.totalCount,
            })),
            anyLabel: t("All libraries"),
            onChange: (id) => setFilter(id ? `library:${id}` : "server"),
          },
        ]
      : [];

  const reload = useCallback(() => void collections.reload(), [collections]);

  const deleteCollection = (collection: CollectionPayload) => {
    setConfirmDelete(null);
    setBusy(true);
    bridge
      .send<CollectionsState>(Commands.collectionDelete, { collectionID: collection.id })
      .then((next) => {
        collections.replace(next);
        setNotice({ message: t("Deleted “{name}”", { name: collection.name }), tone: "success" });
      })
      .catch((error) => {
        setNotice({
          message: errorMessage(error, t("Unable to delete “{name}”", { name: collection.name })),
          tone: "error",
        });
      })
      .finally(() => setBusy(false));
  };

  // Showing / stopping sharing: the shared confirmation flow (used by the
  // collection page's menu too).
  const sharing = useCollectionSharing({
    onNotice: (message, tone) => setNotice({ message, tone }),
    onChanged: (next) => collections.replace(next),
  });

  const syncCollection = (collection: CollectionPayload) => {
    setBusy(true);
    bridge
      .send<CollectionDetailState | undefined>(Commands.collectionSync, {
        collectionID: collection.id,
        source: "user",
      })
      .then((result) => {
        if (result?.errorMessage) {
          // The sync ran but failed: say so rather than claiming success.
          setNotice({
            message: errorMessage(
              { message: result.errorMessage },
              t("Unable to sync “{name}”", { name: collection.name }),
            ),
            tone: "error",
          });
        } else {
          setNotice({
            message: result?.notice ?? t("Synced “{name}”", { name: collection.name }),
            tone: "success",
          });
        }
        return collections.reload();
      })
      .catch((error) => {
        setNotice({
          message: errorMessage(error, t("Unable to sync “{name}”", { name: collection.name })),
          tone: "error",
        });
      })
      .finally(() => setBusy(false));
  };

  // Saves the profile's own collection order. The list shows the new order
  // straight away; a refusal puts the server's order back and says why.
  const persistOrder = (orderedIDs: string[]) => {
    bridge
      .send<CollectionsState>(Commands.collectionsReorder, { orderedIDs })
      .then((fresh) => collections.replace(fresh))
      .catch((error) => {
        setOrderedOwn(null);
        setNotice({
          message: errorMessage(error, t("Unable to save the collection")),
          tone: "error",
        });
      });
  };

  // Keyboard reordering from the drag handle (arrow keys): the mouse/trackpad
  // path is the pointer drag below.
  const moveOwn = (collection: CollectionPayload, delta: -1 | 1) => {
    const index = own.findIndex((item) => item.id === collection.id);
    const target = index + delta;
    if (index < 0 || target < 0 || target >= own.length) return;
    const next = own.slice();
    const [moved] = next.splice(index, 1);
    if (!moved) return;
    next.splice(target, 0, moved);
    setOrderedOwn(next);
    persistOrder(next.map((item) => item.id));
  };

  // Drag-and-drop reordering of our own collections.
  const ownGridRef = useRef<HTMLDivElement>(null);
  const reorderGrid = useGridReorder<CollectionPayload>({
    items: own,
    enabled: caps?.itemReorder === true && own.length > 1,
    containerRef: ownGridRef,
    onPreview: (next) => setOrderedOwn(next),
    onCommit: (orderedIDs) => persistOrder(orderedIDs),
  });

  let content: React.ReactNode;
  if (collections.error) {
    content = (
      <StateView
        icon="warningCircle"
        title={t("Unable to load collections")}
        detail={collections.error.message}
        retry={reload}
      />
    );
  } else if (!state) {
    content = collections.loading ? (
      <PosterGridSkeleton titleWidth={200} label={t("Loading collections…")} />
    ) : null;
  } else if (state.capabilities && !state.capabilities.available) {
    content = <CollectionsUnavailable />;
  } else {
    const totalShown =
      (showMine ? own.length : 0) +
      (showShared ? sharedCount : 0) +
      serverLibraries.reduce((total, library) => total + library.collections.length, 0);
    const loaded = state.loading === "loaded";
    content = (
      <>
        {showFilters ? (
          <FilterToolbar
            label={t("Collection filters")}
            leading={
              <Tabs
                ariaLabel={t("Show collections")}
                items={filters.map((option) => ({
                  id: option.id,
                  label: (
                    <>
                      {option.label}
                      {option.count !== undefined ? (
                        <span className="astrid-segmented__count">{option.count}</span>
                      ) : null}
                    </>
                  ),
                }))}
                value={pickedLibrary ? "server" : filter}
                onChange={setFilter}
              />
            }
            filters={libraryFilters}
            onClear={() => setFilter("server")}
          />
        ) : null}
        {loaded &&
        totalShown === 0 &&
        (filter === "all" || filter === "mine" || filter === "shared" || filter === "server") ? (
          <StateView
            icon="collection"
            title={t("No collections yet")}
            detail={
              filter === "mine"
                ? t("You haven't made a collection yet. Start one today with New collection.")
                : t("Create a collection to group titles the way you want.")
            }
            action={
              canCreate
                ? { label: t("New collection"), onClick: () => setPickerOpen(true) }
                : undefined
            }
          />
        ) : null}
        {showMine && own.length > 0 ? (
          <section className="astrid-collections__section" aria-label={t("My collections")}>
            <div
              className="astrid-grid astrid-collections__own-grid"
              ref={ownGridRef}
              data-reordering={reorderGrid.draggingID ? true : undefined}
            >
              {own.map((collection, index) => {
                const dragging = reorderGrid.draggingID === collection.id;
                return (
                  <div
                    key={collection.id}
                    className="astrid-collections__cell"
                    data-collection-id={collection.id}
                    data-dragging={dragging || undefined}
                    onPointerDown={(event) => reorderGrid.onCardPointerDown(event, collection.id)}
                  >
                    <OwnCollectionCard
                      collection={collection}
                      canReorder={caps?.itemReorder === true && own.length > 1}
                      dragging={dragging}
                      canMoveLeft={index > 0}
                      canMoveRight={index < own.length - 1}
                      canShare={caps?.loginSharing === true}
                      canSync={
                        caps?.imports === true &&
                        collection.collectionType !== "manual" &&
                        collection.collectionType !== "smart"
                      }
                      onOpen={() => {
                        if (reorderGrid.shouldSuppressClick()) return;
                        openCollection({
                          id: collection.id,
                          source: "user",
                          title: collection.name,
                        });
                      }}
                      onEdit={() =>
                        openCollection({
                          id: collection.id,
                          source: "user",
                          title: collection.name,
                          edit: true,
                        })
                      }
                      onMoveLeft={() => moveOwn(collection, -1)}
                      onMoveRight={() => moveOwn(collection, 1)}
                      onSync={() => syncCollection(collection)}
                      onToggleShared={() =>
                        sharing.requestToggle({
                          id: collection.id,
                          name: collection.name,
                          isShared: collection.isShared,
                        })
                      }
                      onDelete={() => setConfirmDelete(collection)}
                    />
                  </div>
                );
              })}
            </div>
          </section>
        ) : null}
        {showShared
          ? (state.shared ?? []).map((group) => (
              <SharedGroup
                key={group.creatorProfileID}
                group={group}
                onOpen={(collection) =>
                  openCollection({ id: collection.id, source: "user", title: collection.name })
                }
              />
            ))
          : null}
        {showServer
          ? serverLibraries.map((library) => (
              <ServerLibraryGroup
                key={library.libraryID}
                library={library}
                onOpen={(collection) =>
                  openCollection({ id: collection.id, source: "library", title: collection.title })
                }
              />
            ))
          : null}
      </>
    );
  }

  return (
    <div className="astrid-page--scroll astrid-collections">
      <header className="astrid-collections__header">
        <div className="astrid-collections__title-block">
          <h2 className="astrid-page__title">{t("Collections")}</h2>
        </div>
        {state?.capabilities?.canCreate !== false && hasCollections ? (
          <Button
            type="button"
            variant="primary"
            onClick={() => setPickerOpen(true)}
            disabled={state?.capabilities?.available === false}
          >
            {t("New collection")}
          </Button>
        ) : null}
      </header>

      {content}

      <DialogPresence>
        {pickerOpen && state ? (
          <NewCollectionFlow
            capabilities={state.capabilities}
            onClose={() => setPickerOpen(false)}
            onCreated={(target) => {
              setPickerOpen(false);
              // Opening the collection replaces this page, so let the sheet leave.
              window.setTimeout(() => openCollection(target), DIALOG_CLOSE_MS);
            }}
            onRefresh={() => void collections.reload()}
            onNotice={(message, tone) => setNotice({ message, tone })}
          />
        ) : null}
      </DialogPresence>

      {confirmDelete ? (
        <ConfirmDialog
          title={t("Delete “{name}”?", { name: confirmDelete.name })}
          message={
            confirmDelete.isShared
              ? t(
                  "This deletes the collection for everyone you shared it with. Your media stays in your library.",
                )
              : t("This deletes the collection. Your media stays in your library.")
          }
          icon="trash"
          destructive
          confirmLabel={t("Delete")}
          busy={busy}
          onCancel={() => setConfirmDelete(null)}
          onConfirm={() => deleteCollection(confirmDelete)}
        />
      ) : null}

      {sharing.dialog}

      {reorderGrid.ghost ? (
        <CollectionDragGhost
          collection={own.find((item) => item.id === reorderGrid.ghost?.id)}
          ghost={reorderGrid.ghost}
          elementRef={reorderGrid.ghostElement}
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

/** The lifted copy of a collection card that follows the pointer while it is
 * dragged: the card in the grid becomes a quiet placeholder slot. */
function CollectionDragGhost({
  collection,
  ghost,
  elementRef,
}: {
  collection?: CollectionPayload;
  ghost: { id: string; left: number; top: number; width: number; height: number };
  elementRef: React.MutableRefObject<HTMLDivElement | null>;
}) {
  if (!collection) return null;
  return createPortal(
    <div
      ref={elementRef}
      className="astrid-collections__ghost"
      aria-hidden="true"
      style={{
        left: ghost.left,
        top: ghost.top,
        width: ghost.width,
        transform: "translate3d(0px, 0px, 0) rotate(-1.5deg) scale(1.05)",
      }}
    >
      <div className="astrid-collection-card">
        <CollectionPoster
          posterURL={collection.posterURL}
          title={collection.name}
          collage={collection.posterIsCollage}
        />
        <span className="astrid-collection-card__title">{collection.name}</span>
        <span className="astrid-collection-card__count">
          {collection.isShared ? `${t("Shared")} · ` : ""}
          {countLabel(collection.itemCount)}
        </span>
      </div>
    </div>,
    document.body,
  );
}

function errorMessage(error: unknown, fallback: string): string {
  if (error && typeof error === "object" && "message" in error) {
    const message = String((error as { message: unknown }).message);
    if (message.length > 0) return message;
  }
  return fallback;
}

/** A poster card for a collection. */
function CollectionPoster({
  posterURL,
  title,
  collage,
}: {
  posterURL?: string;
  title: string;
  collage?: boolean;
}) {
  return (
    <span className="astrid-collection-card__poster" data-collage={collage || undefined}>
      {posterURL ? (
        <ArtworkImage src={posterURL} alt="" loading="lazy" draggable={false} />
      ) : (
        <CollectionPlaceholder name={title} />
      )}
    </span>
  );
}

function OwnCollectionCard({
  collection,
  canReorder,
  dragging = false,
  canMoveLeft,
  canMoveRight,
  canShare,
  canSync,
  onOpen,
  onEdit,
  onMoveLeft,
  onMoveRight,
  onSync,
  onToggleShared,
  onDelete,
}: {
  collection: CollectionPayload;
  canReorder: boolean;
  dragging?: boolean;
  canMoveLeft: boolean;
  canMoveRight: boolean;
  canShare: boolean;
  canSync: boolean;
  onOpen: () => void;
  onEdit: () => void;
  onMoveLeft: () => void;
  onMoveRight: () => void;
  onSync: () => void;
  onToggleShared: () => void;
  onDelete: () => void;
}) {
  // Right-click on the card opens its actions menu, the same way poster
  // cards do; the move arrows stay plain buttons.
  const items = [
    { id: "open", label: t("Open collection"), icon: "collection" as const },
    { id: "edit", label: t("Edit collection"), icon: "pencil" as const },
    ...(canSync ? [{ id: "sync", label: t("Sync now"), icon: "refresh" as const }] : []),
    ...(canShare
      ? [
          {
            id: "share",
            label: collection.isShared ? t("Stop sharing") : t("Show to other profiles"),
            icon: "share" as const,
          },
        ]
      : []),
    {
      id: "delete",
      label: t("Delete collection"),
      icon: "trash" as const,
      destructive: true,
      separatorBefore: true,
    },
  ];
  return (
    <ContextMenu
      openOnSelector=".astrid-collection-card"
      items={items}
      onSelect={(id) => {
        if (id === "open") onOpen();
        if (id === "edit") onEdit();
        if (id === "sync") onSync();
        if (id === "share") onToggleShared();
        if (id === "delete") onDelete();
      }}
    >
      <div className="astrid-collections__card">
        <button type="button" className="astrid-collection-card" onClick={onOpen}>
          <span className="astrid-collection-card__art">
            <CollectionPoster
              posterURL={collection.posterURL}
              title={collection.name}
              collage={collection.posterIsCollage}
            />
            {collection.isShared ? (
              <span className="astrid-collection-card__shared">
                <Icon name="share" size={11} />
                {t("Shared")}
              </span>
            ) : null}
          </span>
          <span className="astrid-collection-card__title">{collection.name}</span>
          <span className="astrid-collection-card__count">{countLabel(collection.itemCount)}</span>
        </button>
        {canReorder ? (
          <div className="astrid-collections__card-actions">
            <Tooltip label={t("Drag to reorder")}>
              <button
                type="button"
                className="astrid-collections__drag"
                aria-label={t("Drag to reorder")}
                disabled={dragging}
                onClick={(event) => event.stopPropagation()}
                onKeyDown={(event) => {
                  if (event.key === "ArrowLeft") {
                    event.preventDefault();
                    if (canMoveLeft) onMoveLeft();
                  } else if (event.key === "ArrowRight") {
                    event.preventDefault();
                    if (canMoveRight) onMoveRight();
                  }
                }}
              >
                <Icon name="dragHandle" size={15} />
              </button>
            </Tooltip>
          </div>
        ) : null}
      </div>
    </ContextMenu>
  );
}

function SharedGroup({
  group,
  onOpen,
}: {
  group: SharedCollectionGroupPayload;
  onOpen: (collection: CollectionPayload) => void;
}) {
  const creator = group.creatorName || t("Another profile");
  return (
    <section
      className="astrid-collections__section"
      aria-label={`${t("Shared with me")} — ${creator}`}
    >
      <h3 className="astrid-collections__heading">
        {creator}
        <span className="astrid-collections__heading-note">
          {t("by {name}", { name: creator })}
        </span>
      </h3>
      <div className="astrid-grid">
        {group.collections.map((collection) => (
          <button
            key={collection.id}
            type="button"
            className="astrid-collection-card"
            onClick={() => onOpen(collection)}
          >
            <CollectionPoster
              posterURL={collection.posterURL}
              title={collection.name}
              collage={collection.posterIsCollage}
            />
            <span className="astrid-collection-card__title">{collection.name}</span>
            <span className="astrid-collection-card__count">
              {countLabel(collection.itemCount)}
            </span>
          </button>
        ))}
      </div>
    </section>
  );
}

function ServerLibraryGroup({
  library,
  onOpen,
}: {
  library: ServerCollectionLibraryPayload;
  onOpen: (collection: ServerCollectionPayload) => void;
}) {
  return (
    <section className="astrid-collections__section" aria-label={library.libraryName}>
      <h3 className="astrid-collections__heading">
        {library.libraryName}
        {library.totalCount > library.collections.length ? (
          <span className="astrid-collections__heading-note">{countLabel(library.totalCount)}</span>
        ) : null}
      </h3>
      <div className="astrid-grid">
        {library.collections.map((collection) => (
          <button
            key={collection.id}
            type="button"
            className="astrid-collection-card"
            onClick={() => onOpen(collection)}
          >
            <CollectionPoster
              posterURL={collection.posterURL}
              title={collection.title}
              collage={collection.posterIsCollage}
            />
            <span className="astrid-collection-card__title">{collection.title}</span>
            <span className="astrid-collection-card__count">
              {countLabel(collection.itemCount)}
            </span>
          </button>
        ))}
      </div>
    </section>
  );
}

function CollectionsUnavailable() {
  return (
    <StateView
      icon="collection"
      title={t("Collections aren't available here")}
      detail={t("Your server doesn't offer personal collections for this profile.")}
    />
  );
}

/** "3 titles" / "1 title". */
export function countLabel(count: number): string {
  return count === 1 ? t("1 title") : t("{count} titles", { count });
}
