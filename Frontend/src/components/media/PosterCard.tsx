import { Tooltip } from "../common/Tooltip";
import { CardSkeleton } from "./CardSkeleton";
import { useCallback, useId, useRef } from "react";
import type { ReactNode } from "react";
import type { CatalogCardPayload } from "../../bridge/types";
import { Icon } from "../common/Icon";
import { HorizontalScroller } from "./HorizontalScroller";
import { LiveItems } from "./LiveItems";
import { ContextMenu, type ContextMenuItem, type ContextMenuProps } from "../menus/ContextMenu";
import {
  PosterIndicators,
  QuickActions,
  posterContentRatingDescription,
  useWatchedAction,
} from "./PosterAppearance";
import { useCardFlags } from "./CardFlags";
import { ArtworkImage } from "./ArtworkImage";
import { useArtworkImage } from "./ArtworkUpdates";
import { useItemMetadataLoading } from "./ItemProcessing";
import { useItemRefreshBusy } from "../../features/metadata/useItemMetadataRefresh";
import { useAppearance } from "../../appearance";
import {
  SPOILER_IMAGE_CLASS,
  cardEpisodeWatchState,
  episodeSpoilerPrefs,
  hidesEpisodeImage,
} from "../../episodeSpoilers";
import {
  useSeriesCounts,
  useSeriesSeasonCount,
  useSeriesSubtitle,
  formatSeasonCount,
} from "./SeriesCounts";
import { t } from "../../i18n";

export { rowScrollEdges } from "./HorizontalScroller";

/** A poster card: artwork, progress bar, title and subtitle. */
export function PosterCard({
  card,
  onOpen,
  onPlay,
  onPlayFromBeginning,
  onToggleFavorite,
  onToggleWatchlist,
  onRemoveFromContinueWatching,
  onEditMetadata,
  onMatch,
  onRefreshMetadata,
  refreshMetadataBusy = false,
  onRemoveFromCollection,
  removeFromCollectionDisabled = false,
  arrived = false,
  kindLabel = false,
  landscape = false,
  quickActions = true,
  contextMenuOnCard = false,
  extraMenuItems,
  onExtraMenuSelect,
}: {
  card: CatalogCardPayload;
  /** Landscape presentation for stills-led rows (Continue Watching): the 16:9
   * backdrop (falling back to the poster) fills a wide frame with a soft
   * bottom scrim behind the progress bar. */
  landscape?: boolean;
  /** True on grids that mix films and shows (History): the line above the
   * subtitle names the kind ("TV show" / "Film"), so a show is never mistaken
   * for a film. A show card still keeps its season count / episode line below. */
  kindLabel?: boolean;
  onOpen: (itemID: string) => void;
  onPlay?: (card: CatalogCardPayload) => void;
  /** Continue Watching: starts the item from 0, skipping the resume prompt. */
  onPlayFromBeginning?: () => void;
  /** Right-click "Add to / Remove from Favourites" on any card. */
  onToggleFavorite?: () => void;
  /** Right-click "Add to / Remove from Watchlist" on any card. */
  onToggleWatchlist?: () => void;
  /** Right-click "Edit Metadata…" when the account may curate metadata. */
  onEditMetadata?: () => void;
  /** Right-click "Match…" when the account may curate metadata. */
  onMatch?: () => void;
  /** Right-click "Refresh Metadata" (this item only) when the account may curate metadata. */
  onRefreshMetadata?: () => void;
  /** A refresh of this item is being submitted or is running: the menu item
   * says so and is disabled to prevent a duplicate submission. */
  refreshMetadataBusy?: boolean;
  /** Right-click "Remove from Continue Watching". */
  onRemoveFromContinueWatching?: () => void;
  /** Right-click "Remove from collection" (a collection's own page, owner). */
  onRemoveFromCollection?: () => void;
  /** The "Remove from collection" item shows greyed out (a smart, synced or
   * read-only collection cannot have titles removed). */
  removeFromCollectionDisabled?: boolean;
  /** The card just arrived with a live refresh: it pops into view. */
  arrived?: boolean;
  /** Set false for cards without library watch/favourite actions (Downloads). */
  quickActions?: boolean;
  /** Open the contextual menu from anywhere on the card rather than only the
   * poster and title (useful for the compact Downloads list rows). */
  contextMenuOnCard?: boolean;
  /** Extra right-click actions appended to the card's shared contextual menu
   * (for example download management). Callers provide unique ids. */
  extraMenuItems?: ContextMenuItem[];
  /** Handles an item selected from `extraMenuItems`. */
  onExtraMenuSelect?: (id: string) => void;
}) {
  const watched = useWatchedAction(card);
  const flags = useCardFlags(card.id);
  const appearance = useAppearance();
  const contentRatingDescription = posterContentRatingDescription(card, appearance);
  const contentRatingDescriptionID = useId();
  // Per-item refresh in flight (from the shared refresh store): the menu item
  // says "Refreshing metadata…" and is disabled so it cannot be sent twice.
  const refreshing = useItemRefreshBusy(card.id) || refreshMetadataBusy;
  // Per-item metadata loading: Silo reports this item's match status as
  // `pending` while its metadata is still being processed (a newly discovered
  // item), and a realtime `metadata_updated` event clears it. Only this item's
  // poster gets the faint fade + rotating indicator; every established item
  // (status `matched`/`unmatched`/`ambiguous`, or no status) is unaffected.
  const metadataLoading = useItemMetadataLoading(card.id, card.status);
  // A series card says how many seasons it has under its title ("2 seasons");
  // films and other cards keep the server's subtitle (usually the year).
  const seriesSeasonCount = useSeriesSeasonCount(card);
  const seriesSubtitle = useSeriesSubtitle(card);
  const subtitle = seriesSubtitle ?? card.subtitle;
  // The kind under the title: a show (a series, or a season/episode of one)
  // is "TV show", anything else in these grids is a film. The bridge sends
  // `isTelevision`; the kind fields are the fallback for older payloads.
  const isTelevision =
    card.isTelevision ??
    (card.isSeries || card.kind === "series" || card.kind === "season" || card.kind === "episode");
  const kindText = kindLabel ? (isTelevision ? t("TV show") : t("Film")) : undefined;
  const seasonText =
    kindLabel && isTelevision && seriesSeasonCount !== undefined
      ? formatSeasonCount(seriesSeasonCount)
      : undefined;
  // An episode card names two things: the show on the headline/poster and
  // the episode itself on the line underneath. Each name opens its own page:
  // the show's headline (and poster) opens the series, and the episode line
  // ("S4 E2 · Have a Nice Sol") opens that episode.
  const isEpisode = card.kind === "episode";
  const seriesID = isEpisode && card.seriesID ? card.seriesID : undefined;
  const primaryID = seriesID ?? card.id;
  // A confirmed artwork change for this card's item (its own `poster_url` /
  // `backdrop_url`, keyed by the card's content id) swaps the image here in
  // place; other items are untouched. A landscape card leads with the backdrop
  // (falling back to the poster); a poster card draws the poster.
  const posterImage = useArtworkImage(card.id, "poster", card.posterURL);
  const backdropImage = useArtworkImage(card.id, "backdrop", card.backdropURL);
  const landscapeImage = backdropImage.src !== undefined ? backdropImage : posterImage;
  // A specific episode's still is hidden (blurred) until the profile has
  // started that episode. Pick the provenance of the image actually drawn:
  // landscape cards prefer the backdrop and fall back to the poster.
  const displayedIsEpisodeStill = landscape
    ? backdropImage.src !== undefined
      ? card.backdropIsEpisodeStill
      : card.posterIsEpisodeStill
    : card.posterIsEpisodeStill;
  const hideStill =
    isEpisode &&
    hidesEpisodeImage(
      episodeSpoilerPrefs(appearance),
      cardEpisodeWatchState(card),
      displayedIsEpisodeStill,
    );
  const handleOpen = useCallback(() => onOpen(primaryID), [primaryID, onOpen]);
  const handleOpenEpisode = useCallback(() => onOpen(card.id), [card.id, onOpen]);
  const handlePlay = useCallback(
    (event: React.MouseEvent) => {
      event.stopPropagation();
      onPlay?.(card);
    },
    [card, onPlay],
  );

  const progress = card.progress ?? 0;
  const hasResumePoint = !card.isWatched && progress > 0 && progress < 1;
  const body = (
    <div
      className="astrid-poster-card"
      data-card-id={card.id}
      data-arrived={arrived || undefined}
      data-layout={landscape ? "landscape" : undefined}
      data-metadata-loading={metadataLoading || undefined}
    >
      <div className="astrid-poster-card__artwork">
        <button
          type="button"
          className="astrid-poster-card__open"
          onClick={handleOpen}
          aria-label={card.headline}
          aria-describedby={contentRatingDescription ? contentRatingDescriptionID : undefined}
        >
          <div className="astrid-poster-card__media">
            {landscape && landscapeImage.src ? (
              <ArtworkImage
                src={landscapeImage.src}
                imageKey={landscapeImage.key}
                kind={landscape ? "backdrop" : "poster"}
                mediaID={card.id}
                className={hideStill ? SPOILER_IMAGE_CLASS : undefined}
                alt=""
                loading="lazy"
                draggable={false}
                width={320}
                height={180}
              />
            ) : posterImage.src ? (
              <ArtworkImage
                src={posterImage.src}
                imageKey={posterImage.key}
                kind="poster"
                mediaID={card.id}
                className={hideStill ? SPOILER_IMAGE_CLASS : undefined}
                alt=""
                loading="lazy"
                draggable={false}
                width={150}
                height={225}
              />
            ) : (
              <PosterFallback title={card.headline} />
            )}
            {landscape ? <span className="astrid-poster-card__scrim" aria-hidden="true" /> : null}
            {metadataLoading ? (
              // Decorative: the item's loading state is presentational, and the
              // card button keeps its own name for assistive tech.
              <span className="astrid-poster-card__processing" aria-hidden="true">
                <Icon name="refresh" size={14} className="astrid-poster-card__processing-spinner" />
              </span>
            ) : null}
            {hasResumePoint ? (
              <div className="astrid-poster-card__progress">
                <span style={{ width: `${Math.round(progress * 100)}%` }} />
              </div>
            ) : null}
            {card.isWatched ? (
              <span className="astrid-watched-badge">
                <Icon name="watched" size={18} label={t("Watched")} />
              </span>
            ) : null}
            {!landscape ? <PosterIndicators card={card} /> : null}
          </div>
        </button>
        {onPlay && card.isPlayable ? <PlayBadge onClick={handlePlay} /> : null}
      </div>
      {contentRatingDescription ? (
        <span id={contentRatingDescriptionID} className="astrid-visually-hidden">
          {contentRatingDescription}
        </span>
      ) : null}
      {quickActions ? (
        <QuickActions
          card={card}
          favorite={flags?.isFavorite ?? card.userState?.isFavorite === true}
          toggle={onToggleFavorite}
          watched={watched}
        />
      ) : null}
      {watched.failed ? <span role="alert">{t("Could not sync from server")}</span> : null}
      {/* The title and subtitle are their own clickable targets, so the
          lettering opens the title just like the poster does. For an episode
          the title is the show and the subtitle is the episode itself. */}
      <button type="button" className="astrid-poster-card__title" onClick={handleOpen}>
        {card.headline}
      </button>
      {kindText ? <span className="astrid-poster-card__kind">{kindText}</span> : null}
      {seriesID && seasonText ? (
        <span className="astrid-poster-card__subtitle">{seasonText}</span>
      ) : subtitle ? (
        seriesID ? (
          <button
            type="button"
            className="astrid-poster-card__subtitle astrid-poster-card__subtitle--link"
            onClick={handleOpenEpisode}
            aria-label={subtitle}
          >
            {subtitle}
          </button>
        ) : (
          <span className="astrid-poster-card__subtitle">{subtitle}</span>
        )
      ) : null}
    </div>
  );

  const items: ContextMenuProps["items"] = [];
  if (onPlay && card.isPlayable) {
    items.push({ id: "play", label: t("Play"), icon: "play" });
  }
  const inContinueWatching = onRemoveFromContinueWatching !== undefined;
  const continuesEpisode = inContinueWatching && isEpisode;
  // Continue Watching can include the next episode without a progress fraction.
  const canPlayFromBeginning =
    onPlayFromBeginning !== undefined &&
    card.isDirectlyPlayable &&
    (continuesEpisode || hasResumePoint);
  if (canPlayFromBeginning) {
    items.push({ id: "beginning", label: t("Play from beginning"), icon: "play" });
  }
  // Favourite and watchlist are available on every card; the label and the
  // filled icon reflect whether it is already added.
  const isFavorite = flags?.isFavorite ?? card.userState?.isFavorite === true;
  const inWatchlist = flags?.inWatchlist ?? card.userState?.inWatchlist === true;
  // A Continue Watching card that is an episode shows the show's artwork and
  // title, but its favourite and watchlist flags are the episode's own (the
  // server keys `user_state` by the card's content id). The menu names the
  // episode so the action is not mistaken for adding the whole show.
  const hasPlaybackActions = items.length > 0;
  const canToggleWatched = inContinueWatching && (card.kind === "movie" || isEpisode);
  if (canToggleWatched) {
    items.push({
      id: "watched",
      label: card.isWatched ? t("Mark as unwatched") : t("Mark as watched"),
      icon: card.isWatched ? "watched" : "checkCircle",
      disabled: watched.pending,
      separatorBefore: hasPlaybackActions,
    });
  }
  if (onToggleFavorite) {
    items.push({
      id: "favorite",
      label: continuesEpisode
        ? isFavorite
          ? t("Remove Episode from Favourites")
          : t("Add Episode to Favourites")
        : isFavorite
          ? t("Remove from Favourites")
          : t("Add to Favourites"),
      icon: "heart",
      iconFilled: isFavorite,
      separatorBefore: hasPlaybackActions && !canToggleWatched,
    });
  }
  if (onToggleWatchlist) {
    items.push({
      id: "watchlist",
      label: continuesEpisode
        ? inWatchlist
          ? t("Remove Episode from Watchlist")
          : t("Add Episode to Watchlist")
        : inWatchlist
          ? t("Remove from Watchlist")
          : t("Add to Watchlist"),
      icon: "watchlist",
      iconFilled: inWatchlist,
      separatorBefore: hasPlaybackActions && !canToggleWatched && !onToggleFavorite,
    });
  }
  // The curation actions (Refresh Metadata, Edit Metadata…, Match…) share one
  // section: Refresh leads it and is offered only where the account may edit
  // metadata (the same permission guard the server applies to both routes).
  if (onRefreshMetadata) {
    items.push({
      id: "refreshMetadata",
      label: refreshing ? t("Refreshing metadata…") : t("Refresh Metadata"),
      icon: "refreshMetadata",
      disabled: refreshing,
      separatorBefore: items.length > 0,
    });
  }
  if (onEditMetadata) {
    items.push({
      id: "editMetadata",
      label: t("Edit Metadata…"),
      icon: "pencil",
      separatorBefore: items.length > 0 && !onRefreshMetadata,
    });
  }
  if (onMatch) {
    items.push({
      id: "matchItem",
      label: t("Match…"),
      icon: "search",
      separatorBefore: !onEditMetadata && items.length > 0,
    });
  }
  if (onRemoveFromContinueWatching) {
    items.push({
      id: "remove",
      label: t("Remove from Continue Watching"),
      icon: "eyeSlash",
      destructive: true,
      separatorBefore: items.length > 0,
    });
  }
  if (onRemoveFromCollection) {
    items.push({
      id: "removeFromCollection",
      label: t("Remove from collection"),
      icon: "trash",
      destructive: true,
      disabled: removeFromCollectionDisabled,
      separatorBefore: items.length > 0,
    });
  }
  if (extraMenuItems?.length) items.push(...extraMenuItems);
  if (items.length === 0) return body;
  // The poster, its play control and the title open the card’s menu.
  return (
    <ContextMenu
      openOnSelector={
        contextMenuOnCard
          ? undefined
          : ".astrid-poster-card__artwork, .astrid-poster-card__title, .astrid-poster-card__subtitle--link"
      }
      items={items}
      onSelect={(id) => {
        if (id === "play") onPlay?.(card);
        if (id === "beginning") onPlayFromBeginning?.();
        if (id === "watched") void watched.toggle();
        if (id === "favorite") onToggleFavorite?.();
        if (id === "watchlist") onToggleWatchlist?.();
        if (id === "editMetadata") onEditMetadata?.();
        if (id === "matchItem") onMatch?.();
        if (id === "refreshMetadata") onRefreshMetadata?.();
        if (id === "remove") onRemoveFromContinueWatching?.();
        if (id === "removeFromCollection") onRemoveFromCollection?.();
        if (extraMenuItems?.some((item) => item.id === id)) onExtraMenuSelect?.(id);
      }}
    >
      {body}
    </ContextMenu>
  );
}

export function PosterFallback({ title }: { title: string }) {
  return <div className="astrid-poster-card__fallback">{title.charAt(0).toUpperCase()}</div>;
}

function PlayBadge({ onClick }: { onClick: (e: React.MouseEvent) => void }) {
  return (
    <Tooltip label={t("Play")}>
      <button
        type="button"
        className="astrid-poster-card__play"
        onClick={onClick}
        aria-label={t("Play")}
      >
        <Icon name="play" size={18} weight="fill" />
      </button>
    </Tooltip>
  );
}

/** A horizontal row of poster cards (the native `HorizontalStrip`).
 *
 * The track hides its scrollbar; arrows sit over its edges and are shown only
 * while they would move it. A row that fits shows neither arrow, and a row at
 * either end shows only the one that leads back into it. */
export function PosterRow({
  title,
  items,
  onOpen,
  onPlay,
  onSeeAll,
  onRemoveCard,
  onPlayFromBeginningCard,
  onToggleFavoriteCard,
  onToggleWatchlistCard,
  onEditMetadataCard,
  onMatchCard,
  onRefreshMetadataCard,
  removingIDs,
  count,
  liveRevision,
  layout = "poster",
}: {
  title: string;
  /** `landscape` cards show the 16:9 backdrop/still instead of the 2:3 poster:
   * a wide frame suits stills-led rows like Continue Watching and lets the
   * progress bar read like a player scrubber. Poster rows keep the poster. */
  layout?: "poster" | "landscape";
  items: CatalogCardPayload[];
  onOpen: (itemID: string) => void;
  onPlay?: (card: CatalogCardPayload) => void;
  onSeeAll?: () => void;
  /** When set, every card offers "Remove from Continue Watching" on right-click. */
  onRemoveCard?: (card: CatalogCardPayload) => void;
  /** Continue Watching: every card offers "Play from beginning" on right-click. */
  onPlayFromBeginningCard?: (card: CatalogCardPayload) => void;
  /** Every card offers right-click "Add to / Remove from Favourites". */
  onToggleFavoriteCard?: (card: CatalogCardPayload) => void;
  /** Every card offers right-click "Add to / Remove from Watchlist". */
  onToggleWatchlistCard?: (card: CatalogCardPayload) => void;
  /** Every card offers right-click "Edit Metadata…" when the account may curate. */
  onEditMetadataCard?: (card: CatalogCardPayload) => void;
  /** Every card offers right-click "Match…" when the account may curate. */
  onMatchCard?: (card: CatalogCardPayload) => void;
  /** Every card offers right-click "Refresh Metadata" (this item only) when
   * the account may curate metadata. */
  onRefreshMetadataCard?: (card: CatalogCardPayload) => void;
  /** Reserve the slot while a dismissal is pending. */
  removingIDs?: ReadonlySet<string>;
  count?: number;
  /** `CommandState.liveRevision`, to settle live changes into the row. */
  liveRevision?: number;
}) {
  // Series cards show their season count under the title ("2 seasons").
  useSeriesCounts(items);
  return (
    <section
      className="astrid-row"
      data-layout={layout === "landscape" ? "landscape" : undefined}
      aria-label={title}
    >
      <header className="astrid-row__header">
        <h2 className="astrid-row__title">{title}</h2>
        {count !== undefined ? <span className="astrid-carousel__count">{count}</span> : null}
        {onSeeAll ? (
          <button className="astrid-button" data-variant="subtle" data-size="sm" onClick={onSeeAll}>
            {t("See all")}
          </button>
        ) : null}
      </header>
      <HorizontalScroller
        className="astrid-row__strip"
        trackClassName="astrid-row__track"
        itemSelector=".astrid-row__item"
        itemCount={items.length}
        live={{ ids: items.map((card) => card.id), revision: liveRevision }}
        ariaLabel={title}
      >
        {items.map((card) => {
          if (removingIDs?.has(card.id)) {
            return (
              <div
                key={card.id}
                className="astrid-row__item"
                role="status"
                aria-busy="true"
                aria-label={t("Loading…")}
              >
                <CardSkeleton landscape={layout === "landscape"} />
              </div>
            );
          }
          return (
            <div key={card.id} className="astrid-row__item">
              <PosterCard
                card={card}
                onOpen={onOpen}
                onPlay={onPlay}
                onPlayFromBeginning={
                  onPlayFromBeginningCard ? () => onPlayFromBeginningCard(card) : undefined
                }
                onToggleFavorite={
                  onToggleFavoriteCard ? () => onToggleFavoriteCard(card) : undefined
                }
                onToggleWatchlist={
                  onToggleWatchlistCard ? () => onToggleWatchlistCard(card) : undefined
                }
                onEditMetadata={onEditMetadataCard ? () => onEditMetadataCard(card) : undefined}
                onMatch={onMatchCard ? () => onMatchCard(card) : undefined}
                onRefreshMetadata={
                  onRefreshMetadataCard ? () => onRefreshMetadataCard(card) : undefined
                }
                onRemoveFromContinueWatching={onRemoveCard ? () => onRemoveCard(card) : undefined}
                landscape={layout === "landscape"}
              />
            </div>
          );
        })}
      </HorizontalScroller>
    </section>
  );
}

/** A simple grid of poster cards (watchlist / history / person credits). */
export function PosterGrid({
  items,
  onOpen,
  onPlay,
  onPlayFromBeginning,
  onToggleFavorite,
  onToggleWatchlist,
  onEditMetadata,
  onMatch,
  onRefreshMetadata,
  onRemoveFromCollection,
  removeFromCollectionDisabled,
  arrivedIDs,
  liveRevision,
  kindLabel = false,
  empty,
}: {
  items: CatalogCardPayload[];
  onOpen: (itemID: string) => void;
  onPlay?: (card: CatalogCardPayload) => void;
  /** Eligible cards (started, not finished) offer right-click "Play from beginning". */
  onPlayFromBeginning?: (card: CatalogCardPayload) => void;
  /** Every card offers right-click "Add to / Remove from Favourites". */
  onToggleFavorite?: (card: CatalogCardPayload) => void;
  /** Every card offers right-click "Add to / Remove from Watchlist". */
  onToggleWatchlist?: (card: CatalogCardPayload) => void;
  /** Every card offers right-click "Edit Metadata…" when the account may curate. */
  onEditMetadata?: (card: CatalogCardPayload) => void;
  /** Every card offers right-click "Match…" when the account may curate. */
  onMatch?: (card: CatalogCardPayload) => void;
  /** Every card offers right-click "Refresh Metadata" (this item only) when
   * the account may curate metadata. */
  onRefreshMetadata?: (card: CatalogCardPayload) => void;
  /** Every card offers right-click "Remove from collection" (a collection page). */
  onRemoveFromCollection?: (card: CatalogCardPayload) => void;
  /** Per-card: the item shows greyed out (the collection cannot have titles removed). */
  removeFromCollectionDisabled?: (card: CatalogCardPayload) => boolean;
  /** Ids that just arrived with a live refresh; those cards pop into view. */
  arrivedIDs?: ReadonlySet<string>;
  /** `CommandState.liveRevision`, to settle live changes into the grid. */
  liveRevision?: number;
  /** Name each card's kind under its title ("TV show" / "Film"), for mixed grids. */
  kindLabel?: boolean;
  empty?: ReactNode;
}) {
  // Series cards show their season count under the title ("2 seasons").
  useSeriesCounts(items);
  const gridRef = useRef<HTMLDivElement>(null);
  if (items.length === 0 && empty) {
    return <>{empty}</>;
  }
  return (
    <div className="astrid-grid" ref={gridRef}>
      <LiveItems
        container={gridRef}
        ids={items.map((card) => card.id)}
        revision={liveRevision}
        axis="y"
      >
        {items.map((card) => (
          <PosterCard
            key={card.id}
            card={card}
            onOpen={onOpen}
            onPlay={onPlay}
            onPlayFromBeginning={onPlayFromBeginning ? () => onPlayFromBeginning(card) : undefined}
            onToggleFavorite={onToggleFavorite ? () => onToggleFavorite(card) : undefined}
            onToggleWatchlist={onToggleWatchlist ? () => onToggleWatchlist(card) : undefined}
            onEditMetadata={onEditMetadata ? () => onEditMetadata(card) : undefined}
            onMatch={onMatch ? () => onMatch(card) : undefined}
            onRefreshMetadata={onRefreshMetadata ? () => onRefreshMetadata(card) : undefined}
            onRemoveFromCollection={
              onRemoveFromCollection ? () => onRemoveFromCollection(card) : undefined
            }
            removeFromCollectionDisabled={removeFromCollectionDisabled?.(card) ?? false}
            arrived={arrivedIDs?.has(card.id) ?? false}
            kindLabel={kindLabel}
          />
        ))}
      </LiveItems>
    </div>
  );
}
