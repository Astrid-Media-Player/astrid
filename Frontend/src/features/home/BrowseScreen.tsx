import { useLibraryTerms } from "../../libraryTerms";
import { Button } from "../../components/common/Button";
import { PageContinuation } from "../../components/common/PageContinuation";
import { Commands } from "../../bridge/types";
import type { BrowseGridState, CatalogCardPayload } from "../../bridge/types";
import { useTitleSelection } from "../selection/useTitleSelection";
import { useCommandState } from "../../hooks/useCommandState";
import { useCatalogChangeRefresh } from "../../hooks/useCatalogItemEvents";
import { useTitleChangeRefresh } from "../../hooks/useTitleChangeRefresh";
import { usePlaybackChangeRefresh } from "../../hooks/usePlaybackSurfaceRefresh";
import { PosterGrid } from "../../components/media/PosterCard";
import { StateView } from "../../components/common/StateView";
import { Gift } from "../wrapped";
import { PosterGridSkeleton } from "./PageSkeletons";
import { usePersonalCardActions } from "./usePersonalCardActions";
import { t } from "../../i18n";

const TITLES: Record<string, string> = {
  watchlist: "Watchlist",
  favorites: "Favourites",
  history: "History",
  forYou: "For You",
};

const TITLE_WIDTHS: Record<string, number> = {
  watchlist: 120,
  favorites: 120,
  history: 100,
  forYou: 110,
};

/** The `browse.grid` kind for each page. The wire uses the server's
 * American "favorites" for the favourites list (Silo's `listFavorites`). */
export type BrowsePageKind = "watchlist" | "favorites" | "history" | "forYou";

export function BrowseScreen({
  kind,
  openTitle,
  playCard,
  playFromBeginning,
  toggleFavorite,
  toggleWatchlist,
  onEditMetadata,
  onMatch,
  onRefreshMetadata,
  onBrowseLibraries,
  onOpenWrapped,
}: {
  kind: BrowsePageKind;
  openTitle: (itemID: string) => void;
  /** Empty states offer one step on: jump to the profile's first library. */
  onBrowseLibraries?: () => void;
  /** Opens Silo Wrapped, when the profile can. */
  onOpenWrapped?: (from: Element) => void;
  playCard: (card: CatalogCardPayload) => void;
  playFromBeginning?: (card: CatalogCardPayload) => void;
  /** Resolves true when the server confirmed the toggle. */
  toggleFavorite?: (card: CatalogCardPayload) => Promise<boolean> | void;
  /** Resolves true when the server confirmed the toggle. */
  toggleWatchlist?: (card: CatalogCardPayload) => Promise<boolean> | void;
  /** Right-click "Edit Metadata…" when the account may curate metadata. */
  onEditMetadata?: (card: CatalogCardPayload) => void;
  onMatch?: (card: CatalogCardPayload) => void;
  /** Right-click "Refresh Metadata" (this item only) when the account may curate metadata. */
  onRefreshMetadata?: (card: CatalogCardPayload) => void;
}) {
  const terms = useLibraryTerms();
  const browse = useCommandState<BrowseGridState>(Commands.browseGrid, { kind });
  useCatalogChangeRefresh(() => browse.sync({ kind, refresh: true }));
  // A metadata save, match or refresh from a card's menu changed a title:
  // re-read this list quietly so its cards show the fresh facts.
  useTitleChangeRefresh(() => {
    // The removal awaits its own History read before showing the result.
    if (!titles.isRemovingHistory()) void browse.refresh();
  });
  usePlaybackChangeRefresh(() => browse.refresh());
  const personal = usePersonalCardActions(kind);
  const state = browse.data;
  // Removing an item from the watchlist grid takes it off the list: re-read
  // the grid quietly after the server confirmed the change. The native side
  // drops its cached watchlist page on the same change, so the re-read is
  // the server's current list.
  const toggleWatchlistAndRefresh = (card: CatalogCardPayload) => {
    if (!toggleWatchlist) return;
    const result = toggleWatchlist(card);
    if (kind !== "watchlist") return;
    void Promise.resolve(result).then((confirmed) => {
      if (confirmed) browse.refresh();
    });
  };
  // The same for favourites: removing a favourite from this grid takes it off
  // the list once the server confirms it. The native side dropped its cached
  // favourites grid on the same change, so the re-read is the server's list.
  const toggleFavoriteAndRefresh = (card: CatalogCardPayload) => {
    if (!toggleFavorite) return;
    const result = toggleFavorite(card);
    if (kind !== "favorites") return;
    void Promise.resolve(result).then((confirmed) => {
      if (confirmed) browse.refresh();
    });
  };
  const titles = useTitleSelection({
    items: state?.items ?? [],
    scope: kind,
    hasMore: state?.hasMore,
    canRefreshMetadata: onRefreshMetadata !== undefined,
    refreshHistory:
      kind === "history" ? async () => (await browse.refresh())?.loading === "loaded" : undefined,
    // These two lists are what the action changes, so read them again.
    onChanged: (action) => {
      if (
        (action === "watchlist" && kind === "watchlist") ||
        (action === "favorite" && kind === "favorites")
      ) {
        void browse.refresh();
      }
    },
  });
  const titleWidth = TITLE_WIDTHS[kind] ?? 180;

  // Until data arrive, the placeholder is shown only if the request is slow
  // enough for the hook's delayed hint — a fast answer never flashes it, and
  // an empty grid is only ever drawn from real, loaded data.
  if (browse.error) {
    return (
      <StateView
        icon="warningCircle"
        title={t("Unable to load this page")}
        detail={browse.error.message}
        retry={browse.reload}
      />
    );
  }
  if (browse.loading && !state) {
    return <PosterGridSkeleton titleWidth={titleWidth} />;
  }
  if (!state) {
    return null;
  }

  // Each list has its own empty state: what the list is for, how things
  // arrive in it, and one action that takes the user somewhere to start.
  const empty =
    kind === "watchlist" ? (
      <StateView
        icon="watchlist"
        title={t("Your watchlist is empty")}
        detail={t(
          "Right-click any {movie} or {show} and choose Add to Watchlist to find it here later.",
          { movie: terms.movies.singular, show: terms.shows.singular },
        )}
        action={
          onBrowseLibraries
            ? { label: t("Browse libraries"), onClick: onBrowseLibraries }
            : undefined
        }
      />
    ) : kind === "favorites" ? (
      <StateView
        icon="heart"
        title={t("No favourites yet")}
        detail={t(
          "Right-click any {movie} or {show} and choose Add to Favourites to find it here later.",
          { movie: terms.movies.singular, show: terms.shows.singular },
        )}
        action={
          onBrowseLibraries
            ? { label: t("Browse libraries"), onClick: onBrowseLibraries }
            : undefined
        }
      />
    ) : kind === "history" ? (
      <StateView
        icon="history"
        title={t("Nothing watched yet")}
        detail={t("What you watch will show up here so you can pick up where you left off.")}
        action={
          onBrowseLibraries
            ? { label: t("Browse libraries"), onClick: onBrowseLibraries }
            : undefined
        }
      />
    ) : (
      <StateView
        icon="forYou"
        title={t("Nothing recommended yet")}
        detail={t(
          "Recommendations will appear as you watch your libraries. Browse your libraries and find something to enjoy!",
        )}
        action={
          onBrowseLibraries
            ? { label: t("Browse libraries"), onClick: onBrowseLibraries }
            : undefined
        }
      />
    );

  return (
    <div className="astrid-page--scroll">
      {titles.toolbar(
        <header className="astrid-page__heading">
          <h1 className="astrid-page__title">{t(TITLES[kind] ?? "Watchlist")}</h1>
          <div className="astrid-page__heading-actions">
            {onOpenWrapped ? (
              <Button type="button" onClick={(event) => onOpenWrapped(event.currentTarget)}>
                <Gift />
                {t("Silo Wrapped")}
              </Button>
            ) : null}
            {titles.button}
          </div>
        </header>,
      )}
      <PosterGrid
        items={state.items}
        liveRevision={browse.liveRevision}
        onOpen={openTitle}
        onPlay={playCard}
        onPlayFromBeginning={playFromBeginning}
        onToggleFavorite={toggleFavorite ? toggleFavoriteAndRefresh : undefined}
        onToggleWatchlist={toggleWatchlist ? toggleWatchlistAndRefresh : undefined}
        onEditMetadata={onEditMetadata}
        onMatch={onMatch}
        onRefreshMetadata={onRefreshMetadata}
        menuItems={personal.menuItems}
        onMenuItem={personal.onMenuItem}
        kindLabel={kind === "history"}
        empty={empty}
        selection={titles.cards}
      />
      {state.hasMore && !state.isLoadingMore && (
        <PageContinuation
          key={state.items.length}
          shown={state.items.length}
          loadMore={() => browse.refresh({ kind, more: true })}
        />
      )}
      {personal.dialogs}
    </div>
  );
}
