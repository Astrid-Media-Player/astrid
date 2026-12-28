import { PageContinuation } from "../../components/common/PageContinuation";
import { useBridgeEvent } from "../../hooks/useBridgeEvent";
import { Commands, Events } from "../../bridge/types";
import type { CatalogCardPayload, SectionBrowserState } from "../../bridge/types";
import { useCommandState } from "../../hooks/useCommandState";
import { useCatalogChangeRefresh } from "../../hooks/useCatalogItemEvents";
import { useTitleChangeRefresh } from "../../hooks/useTitleChangeRefresh";
import { usePlaybackChangeRefresh } from "../../hooks/usePlaybackSurfaceRefresh";
import { PosterGrid } from "../../components/media/PosterCard";
import { StateView } from "../../components/common/StateView";
import { useTitleSelection } from "../selection/useTitleSelection";
import { PosterGridSkeleton } from "./PageSkeletons";
import { formatCount, t } from "../../i18n";

export function SectionBrowserScreen({
  location,
  openTitle,
  playCard,
  playFromBeginning,
  toggleFavorite,
  toggleWatchlist,
  onEditMetadata,
  onMatch,
  onRefreshMetadata,
}: {
  location: { sectionID: string; scope: "home" | "library"; libraryID?: string; title: string };
  openTitle: (itemID: string) => void;
  playCard: (card: CatalogCardPayload) => void;
  playFromBeginning?: (card: CatalogCardPayload) => void;
  toggleFavorite?: (card: CatalogCardPayload) => void;
  toggleWatchlist?: (card: CatalogCardPayload) => void;
  /** Right-click "Edit Metadata…" when the account may curate metadata. */
  onEditMetadata?: (card: CatalogCardPayload) => void;
  onMatch?: (card: CatalogCardPayload) => void;
  /** Right-click "Refresh Metadata" (this item only) when the account may curate metadata. */
  onRefreshMetadata?: (card: CatalogCardPayload) => void;
}) {
  const payload = {
    sectionID: location.sectionID,
    scope: location.scope,
    libraryID: location.libraryID,
    title: location.title,
  };
  const section = useCommandState<SectionBrowserState>(
    Commands.sectionItems,
    payload,
    `${location.scope}/${location.libraryID ?? "-"}/${location.sectionID}`,
  );
  const state = section.data;

  // The server's catalog changed: re-read this list in place.
  useCatalogChangeRefresh(() => section.sync({ ...payload, refresh: true }), location.libraryID);
  useBridgeEvent(Events.homePreferencesChanged, () => {
    if (location.scope === "home") void section.refresh();
  });
  // A curation write (metadata saved, match applied) re-reads the list too.
  useTitleChangeRefresh(() => section.refresh());
  usePlaybackChangeRefresh(() => section.refresh());

  const loadMore = () =>
    section.continuePage(
      Commands.sectionMore,
      {
        sectionID: location.sectionID,
        scope: location.scope,
        libraryID: location.libraryID,
      },
      (previous, next) => (next.items.length < previous.items.length ? previous : next),
    );

  const titles = useTitleSelection({
    items: state?.items ?? [],
    scope: `${location.scope}/${location.libraryID ?? "-"}/${location.sectionID}`,
    hasMore: state?.hasMore,
    canRefreshMetadata: onRefreshMetadata !== undefined,
  });

  const titleWidth = Math.min(Math.max(location.title.length * 13, 120), 320);

  if (section.error) {
    return (
      <StateView
        icon="warningCircle"
        title={t("Unable to load this row")}
        detail={section.error.message}
        retry={section.reload}
      />
    );
  }
  if (section.loading && !state) {
    return <PosterGridSkeleton titleWidth={titleWidth} />;
  }
  if (!state) {
    return null;
  }

  const total = state.totalExact ? state.total : undefined;
  const shown = state.items.length;
  const remaining = total !== undefined ? Math.max(total - shown, 0) : undefined;
  const hasMore = state.hasMore && (remaining === undefined || remaining > 0);

  return (
    <div className="astrid-page--scroll">
      {titles.toolbar(
        <div className="astrid-section-browser__header">
          <h1 className="astrid-page__title">{state.title}</h1>
          {total !== undefined ? (
            <span className="astrid-section-browser__count">
              {t(total === 1 ? "1 title" : "{count} titles", { count: formatCount(total) })}
            </span>
          ) : null}
          <span className="astrid-selection-start">{titles.button}</span>
        </div>,
      )}
      <PosterGrid
        items={state.items}
        liveRevision={section.liveRevision}
        onOpen={openTitle}
        onPlay={playCard}
        onPlayFromBeginning={playFromBeginning}
        onToggleFavorite={toggleFavorite}
        onToggleWatchlist={toggleWatchlist}
        onEditMetadata={onEditMetadata}
        onMatch={onMatch}
        onRefreshMetadata={onRefreshMetadata}
        selection={titles.cards}
      />
      {hasMore && !state.isLoadingMore && (
        <PageContinuation key={shown} shown={shown} loadMore={loadMore} />
      )}
    </div>
  );
}
