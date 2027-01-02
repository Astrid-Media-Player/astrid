import { AudiobookGroupsView, type BookAxis } from "../library/AudiobookGroupsView";
import { TabPanel, Tabs, type TabItem } from "../../components/common/Tabs";
import { dialogCloseDuration } from "../../hooks/useDialogTransition";
import { isFocusLost } from "../../hooks/useFocusTrap";
import { DialogPresence } from "../../components/common/DialogPresence";
import { Button } from "../../components/common/Button";
import { PageContinuation } from "../../components/common/PageContinuation";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { useEffect, useLayoutEffect, useRef, useState } from "react";
import { Commands } from "../../bridge/types";
import type {
  CatalogCardPayload,
  CatalogGridState,
  CollectionCapabilitiesPayload,
  LibraryCollectionCardPayload,
  LibraryCollectionsState,
  LibraryKindPayload,
  LibraryFiltersState,
  PersonalSupport,
  LibraryState,
} from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { useCommandState } from "../../hooks/useCommandState";
import { useCatalogChangeRefresh } from "../../hooks/useCatalogItemEvents";
import { useTitleChangeRefresh } from "../../hooks/useTitleChangeRefresh";
import { usePlaybackChangeRefresh } from "../../hooks/usePlaybackSurfaceRefresh";
import { PosterGrid, PosterRow, type CardSelection } from "../../components/media/PosterCard";
import { StateView } from "../../components/common/StateView";
import { LibrarySkeleton, PosterGridSkeleton } from "./PageSkeletons";
import { NewCollectionFlow } from "../collections";
import { CollectionPlaceholder } from "../collections/CollectionPlaceholder";
import { formatCount, t } from "../../i18n";
import { canContinueLibrary, libraryCountLabel } from "./libraryPaging";
import { rowTitle } from "./sectionTitle";
import { useTitleSelection } from "../selection/useTitleSelection";
import { LibraryFilterBar } from "../library/LibraryFilterBar";
import { LibraryAlphabetRail } from "../library/LibraryAlphabetRail";
import {
  DEFAULT_LIBRARY_SORT,
  isTitleLibrarySort,
  libraryBrowsePayload,
  libraryFilterKey,
  librarySortKey,
  normalizeLibraryFilters,
  normalizeLibrarySort,
  type LibraryFilter,
  type LibrarySort,
} from "../library/filters";
import { LIBRARY_TABS, type LibraryTab } from "../library/defaultLibraryTab";

export type { LibraryTab } from "../library/defaultLibraryTab";

const libraryTabs = LIBRARY_TABS.map(({ id, label }) => ({
  id,
  label,
  tabID: `astrid-library-tab-${id}`,
  panelID: `astrid-library-panel-${id}`,
})) satisfies TabItem<LibraryTab>[];

export interface SectionOpenLocation {
  sectionID: string;
  scope: "home" | "library";
  libraryID?: string;
  title: string;
}

interface LibraryScreenProps {
  libraryID: string;
  /** The library's name from the already-loaded sidebar, painted while the
   * library page's own request is in flight so the title never flashes empty. */
  libraryName?: string;
  /** The library's kind from the already-loaded sidebar, used by the title
   * grid's empty state without reading the Recommended tab's rows. */
  libraryKind?: LibraryKindPayload;
  openTitle: (itemID: string) => void;
  /** Empty library: one step on to Home, where the server's shelves live. */
  onOpenHome?: () => void;
  openSection: (location: SectionOpenLocation) => void;
  playCard: (card: CatalogCardPayload) => void;
  playFromBeginning?: (card: CatalogCardPayload) => void;
  toggleFavorite?: (card: CatalogCardPayload) => void;
  toggleWatchlist?: (card: CatalogCardPayload) => void;
  /** Right-click "Edit Metadata…" when the account may curate metadata. */
  onEditMetadata?: (card: CatalogCardPayload) => void;
  /** Right-click "Match…" when the account may curate metadata. */
  onMatch?: (card: CatalogCardPayload) => void;
  /** Right-click "Refresh Metadata" (this item only) when the account may curate metadata. */
  onRefreshMetadata?: (card: CatalogCardPayload) => void;
  /** Opens a collection's detail/editor page from the Collections tab. */
  openCollection?: (target: { id: string; source: "user" | "library"; title: string }) => void;
  /** The selected tab, owned by the shell's route so it is restored when the
   * viewer comes back to this library (undefined falls back to local state). */
  tab?: LibraryTab;
  /** Reports a tab change to the route owner (undefined keeps local state). */
  onTabChange?: (tab: LibraryTab) => void;
  /** The active filters for the Library tab, owned by the shell's route so
   * they survive opening a title and returning (undefined falls back to local
   * state). */
  filters?: LibraryFilter[];
  /** Reports a filter change to the route owner (undefined keeps local state). */
  onFiltersChange?: (filters: LibraryFilter[] | undefined) => void;
  /** The Library tab's order, owned by the route (undefined falls back to
   * local state). */
  sort?: LibrarySort;
  /** Reports a sort change to the route owner (undefined keeps local state). */
  onSortChange?: (sort: LibrarySort) => void;
}

/** The library page: the server's rows as "Recommended", the whole library
 * as a browsable grid ("Library"), and the library's curated collections
 * ("Collections"), all sourced from Silo. */
export function LibraryScreen(props: LibraryScreenProps) {
  const { libraryID } = props;
  const [localTab, setLocalTab] = useState<LibraryTab>("recommended");
  const books = props.libraryKind === "audiobooks";
  const [axis, setAxis] = useState<BookAxis | "books">("books");
  const tab = books ? "library" : (props.tab ?? localTab);
  const [transition, setTransition] = useState({ tab, enter: false });
  if (transition.tab !== tab) setTransition({ tab, enter: true });
  const enter = !books && transition.enter;
  const selected = libraryTabs.find((item) => item.id === tab);
  const [count, setCount] = useState<string>();
  const setTab = (next: LibraryTab) => {
    if (props.onTabChange) props.onTabChange(next);
    else setLocalTab(next);
  };
  const [localFilters, setLocalFilters] = useState<LibraryFilter[] | undefined>(undefined);
  const activeFilters = normalizeLibraryFilters(props.filters ?? localFilters);
  const setFilters = (next: LibraryFilter[] | undefined) => {
    const normalized = normalizeLibraryFilters(next);
    if (props.onFiltersChange) props.onFiltersChange(normalized);
    else setLocalFilters(normalized);
  };
  const [localSort, setLocalSort] = useState<LibrarySort>(DEFAULT_LIBRARY_SORT);
  const activeSort = normalizeLibrarySort(props.sort ?? localSort);
  const setSort = (next: LibrarySort) => {
    const normalized = normalizeLibrarySort(next);
    if (props.onSortChange) props.onSortChange(normalized);
    else setLocalSort(normalized);
  };

  const title = props.libraryName ?? "";

  // Safari can leave focus on the page after a pointer click on a tab.
  const picked = useRef<LibraryTab>();
  const selectTab = (next: LibraryTab) => {
    picked.current = next;
    setTab(next);
  };
  useEffect(() => {
    if (picked.current === tab && isFocusLost())
      document.getElementById(`astrid-library-tab-${tab}`)?.focus({ preventScroll: true });
    picked.current = undefined;
  }, [tab]);

  return (
    <div className="astrid-page--scroll astrid-library">
      <header className="astrid-library__header">
        <div className="astrid-library__heading">
          <h1 className="astrid-page__title">{title}</h1>
          {tab === "library" && axis === "books" && count && (
            <span className="astrid-library__count">{count}</span>
          )}
        </div>
        {books ? (
          <Tabs<BookAxis | "books">
            ariaLabel={title}
            items={[
              { id: "books", label: t("Books") },
              { id: "author", label: t("Authors") },
              { id: "narrator", label: t("Narrators") },
              { id: "series", label: t("Series") },
            ]}
            value={axis}
            onChange={setAxis}
          />
        ) : (
          <Tabs
            ariaLabel={title || t("Library sections")}
            items={libraryTabs.map((item) => ({ ...item, label: t(item.label) }))}
            value={tab}
            onChange={selectTab}
          />
        )}
      </header>

      {books && axis !== "books" ? (
        <AudiobookGroupsView
          key={libraryID + axis}
          libraryID={libraryID}
          axis={axis}
          select={(value) => {
            setFilters([{ kind: axis, value }]);
            setAxis("books");
          }}
        />
      ) : tab === "library" ? (
        <LibraryTitlesTab
          key={libraryID}
          {...props}
          onCountChange={setCount}
          enter={enter}
          filters={activeFilters}
          onFiltersChange={setFilters}
          sort={activeSort}
          onSortChange={setSort}
          kind={props.libraryKind}
        />
      ) : selected ? (
        <TabPanel key={tab} id={selected.panelID} labelledBy={selected.tabID} enter={enter}>
          {tab === "recommended" ? (
            <RecommendedTab {...props} />
          ) : (
            <CollectionsTab
              libraryID={libraryID}
              libraryName={title}
              onOpen={(collection) =>
                props.openCollection?.({
                  id: collection.id,
                  source: collection.source,
                  title: collection.title,
                })
              }
            />
          )}
        </TabPanel>
      ) : null}
    </div>
  );
}

/** Recommended: the server's rows for this library, grouped as before. */
function RecommendedTab({
  libraryID,
  onOpenHome,
  openTitle,
  openSection,
  playCard,
  playFromBeginning,
  toggleFavorite,
  toggleWatchlist,
  onEditMetadata,
  onMatch,
  onRefreshMetadata,
}: LibraryScreenProps) {
  const library = useCommandState<LibraryState>(Commands.libraryPage, { libraryID }, libraryID);
  // The server's catalog changed (a scan added items, metadata finished):
  // re-read this library's page in place so new cards appear with their own
  // per-item status and settled ones drop their loading treatment.
  useCatalogChangeRefresh(() => library.sync({ libraryID, refresh: true }), libraryID);
  // A curation write (metadata saved, match applied) re-reads the library too.
  useTitleChangeRefresh(() => library.refresh());
  // A playback stop's watch-state writes landed somewhere: re-read progress.
  usePlaybackChangeRefresh(() => library.refresh());
  const state = library.data;

  if (library.error) {
    return (
      <StateView
        icon="warningCircle"
        title={t("Unable to load this library")}
        detail={library.error.message}
        retry={library.reload}
      />
    );
  }
  if (library.loading && !state) {
    return <LibrarySkeleton />;
  }
  if (!state) {
    return null;
  }

  const rows = state.groups.flatMap((group) => group.rows);
  if (rows.length === 0 || rows.every((row) => row.items.length === 0)) {
    return (
      <div className="astrid-library__panel astrid-library__panel--rows">
        <StateView
          icon={
            state.library?.kind === "tvShows"
              ? "tv"
              : state.library?.kind === "movies"
                ? "movies"
                : "library"
          }
          title={t("Nothing in this library yet")}
          detail={t(
            "This library has no titles that this profile can see. If you've added titles to your server, check that the library is scanned and that you've been granted access.",
          )}
          action={onOpenHome ? { label: t("Go to Home"), onClick: onOpenHome } : undefined}
        />
      </div>
    );
  }

  return (
    <div className="astrid-library__panel astrid-library__panel--rows">
      {state.groups.map((group) => (
        <div key={group.group} style={{ display: "flex", flexDirection: "column", gap: 16 }}>
          {group.rows.map((row) => (
            <PosterRow
              key={row.id}
              title={rowTitle(row)}
              items={row.items}
              liveRevision={library.liveRevision}
              onOpen={openTitle}
              onPlay={playCard}
              onPlayFromBeginningCard={playFromBeginning}
              onToggleFavoriteCard={toggleFavorite}
              onToggleWatchlistCard={toggleWatchlist}
              onEditMetadataCard={onEditMetadata}
              onMatchCard={onMatch}
              onRefreshMetadataCard={onRefreshMetadata}
              onSeeAll={
                row.hasMore
                  ? () =>
                      openSection({
                        sectionID: row.id,
                        scope: "library",
                        libraryID: state.library?.id,
                        title: rowTitle(row),
                      })
                  : undefined
              }
            />
          ))}
        </div>
      ))}
    </div>
  );
}

/** Library: the whole library as a paged poster grid. */
function LibraryTitlesTab({
  libraryID,
  kind,
  filters,
  onFiltersChange,
  sort,
  onSortChange,
  onCountChange,
  enter,
  onOpenHome,
  openTitle,
  playCard,
  playFromBeginning,
  toggleFavorite,
  toggleWatchlist,
  onEditMetadata,
  onMatch,
  onRefreshMetadata,
}: {
  onCountChange: (count: string | undefined) => void;
  enter: boolean;
  kind?: LibraryKindPayload;
  filters?: LibraryFilter[];
  onFiltersChange: (filters: LibraryFilter[] | undefined) => void;
  sort: LibrarySort;
  onSortChange: (sort: LibrarySort) => void;
} & LibraryScreenProps) {
  const filterKey = libraryFilterKey(filters);
  const sortKey = librarySortKey(sort);
  const viewKey = `${filterKey}\u0000${sortKey}`;
  const hasActiveFilters = (filters?.length ?? 0) > 0;
  const browsePayload = libraryBrowsePayload(libraryID, filters, sort);
  const browse = useCommandState<CatalogGridState>(
    Commands.libraryBrowse,
    browsePayload,
    `${libraryID}\u0000${viewKey}`,
  );
  // Another filter or order keeps the titles on show until its own arrive. An
  // empty list has nothing to keep, and its message belongs to its filters.
  const held = useRef<{ libraryID: string; grid: CatalogGridState }>();
  if (browse.data) held.current = { libraryID, grid: browse.data };
  const previous = held.current?.libraryID === libraryID ? held.current.grid : undefined;
  const stale = !browse.data && !browse.error && !!previous?.items.length;
  const grid = stale ? previous : browse.data;
  const count = libraryCountLabel(browse.data);
  useLayoutEffect(() => {
    onCountChange(count);
    return () => onCountChange(undefined);
  }, [count, onCountChange]);
  const bridge = useBridge();
  const support = useCommandState<PersonalSupport>(Commands.personalSupport, {}).data;
  const filterOptions = useCommandState<LibraryFiltersState>(
    Commands.libraryFilters,
    { libraryID },
    libraryID,
  );
  const browseRef = useRef<HTMLDivElement>(null);
  useCatalogChangeRefresh(() => browse.sync({ ...browsePayload, refresh: true }), libraryID);
  useTitleChangeRefresh(() => browse.refresh());
  usePlaybackChangeRefresh(() => browse.refresh());

  // A changed filter or order starts a new list: bring the scrolled page back
  // to its top. Returning to the same route keeps the restored offset.
  const previousViewKey = useRef(viewKey);
  useEffect(() => {
    if (previousViewKey.current === viewKey) return;
    previousViewKey.current = viewKey;
    const page = document.querySelector<HTMLElement>(".astrid-page");
    if (page) page.scrollTop = 0;
  }, [viewKey]);

  const genresFailure =
    filterOptions.data?.failure ??
    (filterOptions.error
      ? {
          kind: "unreadable" as const,
          title: t("Unable to load genres"),
          message: filterOptions.error.message,
          canRetry: true,
        }
      : undefined);

  const loadEarlier = () =>
    browse.continuePage(Commands.libraryEarlier, browsePayload, (_, next) => next);

  const titles = useTitleSelection({
    items: grid?.items ?? [],
    scope: `${libraryID}\u0000${viewKey}`,
    hasMore: browse.data?.hasEarlier || (browse.data ? canContinueLibrary(browse.data) : false),
    canRefreshMetadata: onRefreshMetadata !== undefined,
  });

  const showAlphabet = isTitleLibrarySort(sort);
  const showAlphabetRail = showAlphabet && grid?.loading === "loaded" && grid.items.length > 0;

  return (
    <div
      className="astrid-library__browse"
      data-alphabet={showAlphabet ? "true" : undefined}
      ref={browseRef}
    >
      <TabPanel
        className="astrid-library__browse-main"
        id="astrid-library-panel-library"
        labelledBy="astrid-library-tab-library"
        enter={enter}
      >
        {titles.toolbar(
          <LibraryFilterBar
            audiobooks={kind === "audiobooks"}
            busy={stale}
            filters={filters}
            genres={filterOptions.data?.genres ?? []}
            facets={filterOptions.data}
            onShuffle={
              kind !== "audiobooks" && support?.shuffle?.includes("library")
                ? () =>
                    void bridge
                      .send(Commands.personalShuffle, { kind: "library", id: libraryID })
                      .catch(() => {})
                : undefined
            }
            genresLoading={filterOptions.loading}
            genresFailure={genresFailure}
            onRetryGenres={() => void filterOptions.reload()}
            sort={sort}
            onSortChange={onSortChange}
            onChange={onFiltersChange}
          />,
        )}
        <div className="astrid-library__panel">
          <CatalogGrid
            state={grid}
            stale={stale}
            error={browse.error}
            loading={browse.loading}
            reload={browse.reload}
            loadMore={browse.refresh}
            loadEarlier={loadEarlier}
            liveRevision={browse.liveRevision}
            empty={
              hasActiveFilters ? (
                <StateView
                  icon="library"
                  title={t("No titles match these filters")}
                  detail={t(
                    "Try changing or clearing the active filters to see more of this library.",
                  )}
                  action={{
                    label: t("Clear filters"),
                    onClick: () => onFiltersChange(undefined),
                  }}
                />
              ) : (
                <StateView
                  icon={
                    kind === "audiobooks"
                      ? "audiobook"
                      : kind === "tvShows"
                        ? "tv"
                        : kind === "movies"
                          ? "movies"
                          : "library"
                  }
                  title={
                    kind === "audiobooks"
                      ? t("No audiobooks yet")
                      : t("Nothing in this library yet")
                  }
                  detail={
                    kind === "audiobooks"
                      ? t("Books will appear here when they’re added to this library.")
                      : t(
                          "This library has no titles that this profile can see. If you've added titles to your server, check that the library is scanned and that you've been granted access.",
                        )
                  }
                  action={onOpenHome ? { label: t("Go to Home"), onClick: onOpenHome } : undefined}
                />
              )
            }
            openTitle={openTitle}
            playCard={playCard}
            playFromBeginning={playFromBeginning}
            toggleFavorite={toggleFavorite}
            toggleWatchlist={toggleWatchlist}
            onEditMetadata={onEditMetadata}
            onMatch={onMatch}
            onRefreshMetadata={onRefreshMetadata}
            selection={titles.cards}
          />
        </div>
      </TabPanel>
      {showAlphabetRail ? (
        <LibraryAlphabetRail
          libraryID={libraryID}
          filters={filters}
          sort={sort}
          state={grid}
          containerRef={browseRef}
          onReplaceState={browse.replace}
        />
      ) : null}
    </div>
  );
}

/** Collections: the library's curated collections, grouped, with the
 * New collection entry and cards that open each collection's own page. */
function CollectionsTab({
  libraryID,
  libraryName,
  onOpen,
}: {
  libraryID: string;
  libraryName?: string;
  onOpen: (collection: LibraryCollectionCardPayload) => void;
}) {
  const collections = useCommandState<LibraryCollectionsState>(
    Commands.libraryCollections,
    { libraryID },
    libraryID,
  );
  useCatalogChangeRefresh(() => collections.sync({ libraryID, refresh: true }), libraryID);
  useTitleChangeRefresh(() => collections.refresh());
  usePlaybackChangeRefresh(() => collections.refresh());
  const capabilities = useCommandState<CollectionCapabilitiesPayload>(
    Commands.collectionsCapabilities,
    {},
  );
  const [flowOpen, setFlowOpen] = useState(false);
  const state = collections.data;

  if (collections.error) {
    return (
      <StateView
        icon="warningCircle"
        title={t("Unable to load this library")}
        detail={collections.error.message}
        retry={collections.reload}
      />
    );
  }
  if (collections.loading && !state) {
    return <PosterGridSkeleton label={t("Loading collections…")} />;
  }
  if (!state) {
    return null;
  }
  const canCreate = capabilities.data?.canCreate === true;
  const empty = state.groups.length === 0 && state.ungrouped.length === 0;
  return (
    <div className="astrid-library__panel astrid-library__panel--rows">
      {empty ? (
        <StateView
          icon="library"
          title={t("No collections in this library yet")}
          detail={t("Once one is added to this library, it will show up here.")}
          action={
            canCreate ? { label: t("New collection"), onClick: () => setFlowOpen(true) } : undefined
          }
        />
      ) : (
        <>
          <div className="astrid-library__collections-toolbar">
            {canCreate ? (
              <Button type="button" variant="primary" onClick={() => setFlowOpen(true)}>
                {t("New collection")}
              </Button>
            ) : null}
          </div>
          {state.groups.map((group) => (
            <section
              key={group.id}
              className="astrid-library__collections-group"
              aria-label={group.name}
            >
              <h2 className="astrid-library__collections-title">{group.name}</h2>
              <CollectionGrid collections={group.collections} onOpen={onOpen} />
            </section>
          ))}
          {state.ungrouped.length > 0 ? (
            <CollectionGrid collections={state.ungrouped} onOpen={onOpen} />
          ) : null}
        </>
      )}

      <DialogPresence>
        {flowOpen ? (
          <NewCollectionFlow
            capabilities={capabilities.data}
            libraries={libraryName ? [{ id: libraryID, name: libraryName }] : []}
            libraryID={libraryID}
            onClose={() => setFlowOpen(false)}
            onCreated={(target) => {
              setFlowOpen(false);
              // Opening the collection replaces this page, so let the sheet leave.
              window.setTimeout(
                () =>
                  onOpen({
                    id: target.id,
                    title: target.title,
                    posterURL: undefined,
                    itemCount: 0,
                    source: "user",
                  }),
                dialogCloseDuration(),
              );
              void collections.reload();
            }}
            onRefresh={() => void collections.reload()}
          />
        ) : null}
      </DialogPresence>
    </div>
  );
}

function CollectionGrid({
  collections,
  onOpen,
}: {
  collections: LibraryCollectionCardPayload[];
  onOpen: (collection: LibraryCollectionCardPayload) => void;
}) {
  return (
    <div className="astrid-grid">
      {collections.map((collection) => (
        <button
          key={collection.id}
          type="button"
          className="astrid-collection-card"
          onClick={() => onOpen(collection)}
        >
          <span className="astrid-collection-card__poster">
            {collection.posterURL ? (
              <ArtworkImage src={collection.posterURL} alt="" loading="lazy" draggable={false} />
            ) : (
              <CollectionPlaceholder name={collection.title} />
            )}
          </span>
          <span className="astrid-collection-card__title">{collection.title}</span>
          <span className="astrid-collection-card__count">
            {t(collection.itemCount === 1 ? "1 title" : "{count} titles", {
              count: formatCount(collection.itemCount),
            })}
          </span>
        </button>
      ))}
    </div>
  );
}

type LoadPage = () => Promise<CatalogGridState | undefined>;

function CatalogGrid({
  state,
  stale,
  error,
  loading,
  reload,
  loadMore,
  loadEarlier,
  liveRevision,
  empty,
  openTitle,
  playCard,
  playFromBeginning,
  toggleFavorite,
  toggleWatchlist,
  onEditMetadata,
  onMatch,
  onRefreshMetadata,
  selection,
}: {
  state?: CatalogGridState;
  /** `state` is the last list, on show until the one asked for arrives. */
  stale: boolean;
  error?: { code: string; message: string };
  loading: boolean;
  reload: () => void;
  loadMore: LoadPage;
  loadEarlier?: LoadPage;
  liveRevision?: number;
  empty?: React.ReactNode;
  openTitle: (itemID: string) => void;
  playCard: (card: CatalogCardPayload) => void;
  playFromBeginning?: (card: CatalogCardPayload) => void;
  toggleFavorite?: (card: CatalogCardPayload) => void;
  toggleWatchlist?: (card: CatalogCardPayload) => void;
  onEditMetadata?: (card: CatalogCardPayload) => void;
  onMatch?: (card: CatalogCardPayload) => void;
  onRefreshMetadata?: (card: CatalogCardPayload) => void;
  selection: CardSelection;
}) {
  if (error) {
    return (
      <StateView
        icon="warningCircle"
        title={t("Unable to load this library")}
        detail={error.message}
        retry={reload}
      />
    );
  }
  if (state?.failure) {
    return (
      <StateView
        icon="warningCircle"
        title={state.failure.title}
        detail={state.failure.message}
        retry={state.failure.canRetry ? reload : undefined}
      />
    );
  }
  if (loading && !state) {
    return <PosterGridSkeleton titleWidth={null} />;
  }
  if (!state) {
    return null;
  }
  const shown = state.items.length;
  return (
    <div
      className="astrid-results"
      data-stale={stale || undefined}
      aria-busy={stale || undefined}
      {...(stale ? { inert: "" } : {})}
    >
      {state.hasEarlier && loadEarlier && !stale ? (
        <PageContinuation
          key={`before-${shown}`}
          shown={shown}
          loadMore={loadEarlier}
          direction="before"
        />
      ) : null}
      <PosterGrid
        items={state.items}
        liveRevision={liveRevision}
        onOpen={openTitle}
        onPlay={playCard}
        onPlayFromBeginning={playFromBeginning}
        onToggleFavorite={toggleFavorite}
        onToggleWatchlist={toggleWatchlist}
        onEditMetadata={onEditMetadata}
        onMatch={onMatch}
        onRefreshMetadata={onRefreshMetadata}
        empty={empty}
        selection={selection}
      />
      {canContinueLibrary(state) && !stale && (
        <PageContinuation key={shown} shown={shown} loadMore={loadMore} />
      )}
    </div>
  );
}
