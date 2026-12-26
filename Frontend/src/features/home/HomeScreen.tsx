import { useRef } from "react";
import { RowSkeleton } from "./PageSkeletons";
import type {
  CatalogCardPayload,
  CollectionCardPayload,
  HomeSectionPayload,
  HomeState,
} from "../../bridge/types";
import type { CommandState } from "../../hooks/useCommandState";
import { PosterRow } from "../../components/media/PosterCard";
import { LiveItems } from "../../components/media/LiveItems";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { useArtworkImage } from "../../components/media/ArtworkUpdates";
import { useAppearance } from "../../appearance";
import {
  SPOILER_IMAGE_CLASS,
  cardEpisodeWatchState,
  episodeSpoilerPrefs,
  hidesEpisodeImage,
  hidesEpisodeOverview,
} from "../../episodeSpoilers";
import { Icon, type IconName } from "../../components/common/Icon";
import { Skeleton } from "../../components/common/Skeleton";
import { t } from "../../i18n";
import { rowTitle } from "./sectionTitle";
import { CollectionPlaceholder } from "../collections/CollectionPlaceholder";

/** The subset of the shell's Home command state this screen renders from. */
export type HomeScreenState = Pick<
  CommandState<HomeState>,
  "data" | "error" | "loading" | "reload" | "liveRevision"
>;

export function HomeScreen({
  home,
  openTitle,
  openSection,
  playCard,
  removeFromContinueWatching,
  playFromBeginning,
  toggleFavorite,
  toggleWatchlist,
  onEditMetadata,
  onMatch,
  onRefreshMetadata,
  removingIDs,
  openCollection,
}: {
  /** The Home command state owned by the shell: the one `home.dismiss` and
   * `home.toggleCard` answers replace, so the rendered rows stay in lockstep
   * with a removal or a toggle instead of a second copy of the request. */
  home: HomeScreenState;
  openTitle: (itemID: string) => void;
  openSection: (location: {
    sectionID: string;
    scope: "home" | "library";
    libraryID?: string;
    title: string;
  }) => void;
  playCard: (card: CatalogCardPayload) => void;
  /** Right-click "Remove from Continue Watching"; supplied by the shell. */
  removeFromContinueWatching?: (card: CatalogCardPayload) => void;
  /** Right-click "Play from beginning" on Continue Watching cards. */
  playFromBeginning?: (card: CatalogCardPayload) => void;
  /** Right-click "Add to / Remove from Favourites" on every card. */
  toggleFavorite?: (card: CatalogCardPayload) => void;
  /** Right-click "Add to / Remove from Watchlist" on every card. */
  toggleWatchlist?: (card: CatalogCardPayload) => void;
  /** Right-click "Edit Metadata…" when the account may curate metadata. */
  onEditMetadata?: (card: CatalogCardPayload) => void;
  onMatch?: (card: CatalogCardPayload) => void;
  /** Right-click "Refresh Metadata" (this item only) when the account may curate metadata. */
  onRefreshMetadata?: (card: CatalogCardPayload) => void;
  /** Cards awaiting dismissal. */
  removingIDs?: ReadonlySet<string>;
  /** Opens a collection card from a row of collections. */
  openCollection?: (target: { id: string; source: "user" | "library"; title: string }) => void;
}) {
  const pageRef = useRef<HTMLDivElement>(null);
  if (home.error && !home.data) {
    return (
      <StateView
        icon="warningCircle"
        title={t("Unable to load Home")}
        detail={home.error.message}
        retry={home.reload}
      />
    );
  }
  if (!home.data) {
    return home.loading ? <HomeSkeleton /> : null;
  }

  const featured = home.data.rows.find((row) => row.isFeatured);
  const rows = home.data.rows.filter((row) => !row.isFeatured);
  const mixedRows = rows.filter((row) => row.collections.length > 0 && row.items.length > 0);

  return (
    <div className="astrid-page--scroll" ref={pageRef}>
      <LiveItems
        container={pageRef}
        ids={[
          "title",
          ...(featured ? ["featured"] : []),
          ...rows.map((row) => row.id),
          ...mixedRows.map((row) => `${row.id}-collections`),
        ]}
        revision={home.liveRevision}
        axis="y"
        arrivals={false}
      >
        <h2 className="astrid-page__title">{t("Home")}</h2>
        {featured ? <HeroSection section={featured} onOpen={openTitle} onPlay={playCard} /> : null}
        {rows.map((row) =>
          row.collections.length > 0 && row.items.length === 0 ? (
            <CollectionCardRow
              key={row.id}
              title={rowTitle(row)}
              collections={row.collections}
              onOpen={openCollection}
            />
          ) : (
            <PosterRow
              key={row.id}
              title={rowTitle(row)}
              items={row.items}
              liveRevision={home.liveRevision}
              onOpen={openTitle}
              onPlay={playCard}
              onRemoveCard={
                row.sectionType === "continue_watching" ? removeFromContinueWatching : undefined
              }
              onPlayFromBeginningCard={playFromBeginning}
              removingIDs={row.sectionType === "continue_watching" ? removingIDs : undefined}
              onToggleFavoriteCard={toggleFavorite}
              onToggleWatchlistCard={toggleWatchlist}
              onEditMetadataCard={onEditMetadata}
              onMatchCard={onMatch}
              onRefreshMetadataCard={onRefreshMetadata}
              onSeeAll={
                row.hasMore
                  ? () => openSection({ sectionID: row.id, scope: "home", title: rowTitle(row) })
                  : undefined
              }
              layout={
                row.sectionType === "continue_watching" || row.sectionType === "next_up"
                  ? "landscape"
                  : "poster"
              }
            />
          ),
        )}
        {mixedRows.map((row) => (
          <CollectionCardRow
            key={`${row.id}-collections`}
            title={rowTitle(row)}
            collections={row.collections}
            onOpen={openCollection}
          />
        ))}
      </LiveItems>
    </div>
  );
}

/** A Home row of collections (`section_type: collection_posters`): poster
 * cards that open each collection's page. */
function CollectionCardRow({
  title,
  collections,
  onOpen,
}: {
  title: string;
  collections: CollectionCardPayload[];
  onOpen?: (target: { id: string; source: "user" | "library"; title: string }) => void;
}) {
  return (
    <section className="astrid-home-collections" aria-label={title}>
      <h3 className="astrid-home-skeleton__row-heading astrid-home-collections__heading">
        {title}
      </h3>
      <div className="astrid-home-collections__track">
        {collections.map((collection) => (
          <button
            key={`${collection.source}-${collection.id}`}
            type="button"
            className="astrid-collection-card"
            onClick={() =>
              onOpen?.({
                id: collection.id,
                source: collection.source === "user" ? "user" : "library",
                title: collection.title,
              })
            }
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
              {collection.itemCount === 1
                ? t("1 title")
                : t("{count} titles", { count: collection.itemCount })}
            </span>
          </button>
        ))}
      </div>
    </section>
  );
}

/** The featured banner across the top of Home: a large landscape backdrop with
 * a soft scrim, the featured title, a line of context and a single Play action.
 * Content-led, so it stays quiet rather than becoming a dashboard card. */
function HeroSection({
  section,
  onOpen,
  onPlay,
}: {
  section: HomeSectionPayload;
  onOpen: (itemID: string) => void;
  onPlay?: (card: CatalogCardPayload) => void;
}) {
  const appearance = useAppearance();
  const first = section.items[0];
  if (!first) return null;
  const meta = [first.year, ...(first.genres ?? []).slice(0, 2)].filter(Boolean).join(" · ");
  const canPlay = first.isDirectlyPlayable && onPlay;
  const hideOverview =
    first.kind === "episode" &&
    hidesEpisodeOverview(episodeSpoilerPrefs(appearance), cardEpisodeWatchState(first));
  return (
    <section className="astrid-hero" aria-label={rowTitle(section)}>
      <HeroArtwork card={first} />
      <div className="astrid-hero__scrim" aria-hidden="true" />
      <div className="astrid-hero__content">
        <h2 className="astrid-hero__kicker">{rowTitle(section)}</h2>
        <button type="button" className="astrid-hero__title" onClick={() => onOpen(first.id)}>
          {first.headline}
        </button>
        {meta ? <div className="astrid-hero__meta">{meta}</div> : null}
        {first.overview && !hideOverview ? (
          <p className="astrid-hero__overview">{first.overview}</p>
        ) : null}
        {canPlay ? (
          <div className="astrid-hero__actions">
            <button
              type="button"
              className="astrid-button"
              data-variant="primary"
              onClick={() => onPlay?.(first)}
            >
              <Icon name="play" size={16} weight="fill" />
              {t("Play")}
            </button>
          </div>
        ) : null}
      </div>
    </section>
  );
}

/** The hero banner's artwork: the item's backdrop, falling back to its poster.
 * A confirmed artwork change for that item swaps it here in place. */
function HeroArtwork({ card }: { card: CatalogCardPayload }) {
  const appearance = useAppearance();
  const backdrop = useArtworkImage(card.id, "backdrop", card.backdropURL);
  const poster = useArtworkImage(card.id, "poster", card.posterURL);
  const image = backdrop.src !== undefined ? backdrop : poster;
  if (!image.src) return null;
  const hideStill =
    card.kind === "episode" &&
    hidesEpisodeImage(
      episodeSpoilerPrefs(appearance),
      cardEpisodeWatchState(card),
      backdrop.src !== undefined ? card.backdropIsEpisodeStill : card.posterIsEpisodeStill,
    );
  return (
    <ArtworkImage
      className={hideStill ? `astrid-hero__art ${SPOILER_IMAGE_CLASS}` : "astrid-hero__art"}
      src={image.src}
      imageKey={image.key}
      kind={backdrop.src !== undefined ? "backdrop" : "poster"}
      mediaID={card.id}
      alt=""
      draggable={false}
    />
  );
}

/**
 * The Home page's loading placeholder: the same stacking and geometry as the
 * loaded page — a hero with its title overlaid, then poster rows with a
 * heading and the 2:3 cards underneath — so nothing jumps when the rows arrive.
 */
export function HomeSkeleton() {
  return (
    <div
      className="astrid-page--scroll astrid-home-skeleton"
      role="status"
      aria-busy="true"
      aria-label={t("Loading Home")}
    >
      <Skeleton width={110} height={30} />
      <div className="astrid-home-skeleton__hero">
        <div className="astrid-skeleton astrid-home-skeleton__hero-fill" />
        <div className="astrid-home-skeleton__hero-overlay">
          <Skeleton width={64} height={11} radius={4} />
          <Skeleton width={220} height={24} radius={6} />
          <Skeleton width={160} height={13} radius={4} />
        </div>
      </div>
      <RowSkeleton landscape titleWidth={194} />
      <RowSkeleton titleWidth={155} />
      <RowSkeleton titleWidth={175} />
      <RowSkeleton titleWidth={140} />
    </div>
  );
}

/**
 * A full-area empty, unavailable or failure state.
 *
 * The pattern is deliberately spare: one standalone outline glyph, a short
 * title, a sentence that says what happened and what to expect, and a single
 * clear primary action (the retry when a failure is recoverable, or the one
 * step that moves the user on). A secondary text button is offered only where
 * a natural "go elsewhere" exists alongside the primary. No icon container,
 * no illustration chrome, no decorative gradients.
 */
export function StateView({
  icon,
  title,
  detail,
  retry,
  retryLabel,
  action,
  secondary,
  compact = false,
}: {
  icon: IconName;
  title: string;
  detail?: string;
  /** Recoverable failure: one primary "Try again" button. */
  retry?: () => void;
  /** Overrides the retry button's label where a more specific verb fits. */
  retryLabel?: string;
  /** The one primary action for an empty state (e.g. "Search titles"). */
  action?: { label: string; onClick: () => void };
  /** An optional quiet second path (e.g. "Browse libraries"). */
  secondary?: { label: string; onClick: () => void };
  /** Tighter layout for dialog-sized slots. */
  compact?: boolean;
}) {
  const primary =
    action ?? (retry ? { label: retryLabel ?? t("Try again"), onClick: retry } : undefined);
  return (
    <div className="astrid-state" data-compact={compact || undefined}>
      <span className="astrid-state__glyph" aria-hidden="true">
        <Icon name={icon} size={compact ? 24 : 32} />
      </span>
      <span className="astrid-state__title">{title}</span>
      {detail ? <span className="astrid-state__detail">{detail}</span> : null}
      {primary || secondary ? (
        <div className="astrid-state__actions">
          {primary ? (
            <button
              type="button"
              className="astrid-button"
              data-variant="primary"
              onClick={primary.onClick}
            >
              {primary.label}
            </button>
          ) : null}
          {secondary ? (
            <button
              type="button"
              className="astrid-button"
              data-variant="subtle"
              onClick={secondary.onClick}
            >
              {secondary.label}
            </button>
          ) : null}
        </div>
      ) : null}
    </div>
  );
}
