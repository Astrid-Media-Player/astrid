import { Spinner } from "../common/Spinner";
import { kindName, useLibraryTerms } from "../../libraryTerms";
import { Button } from "../common/Button";
import { isClipped, Tooltip } from "../common/Tooltip";
import { CardSkeleton } from "./CardSkeleton";
import { memo, useCallback, useContext, useId, useMemo, useRef } from "react";
import type { MutableRefObject, ReactNode } from "react";
import type { CatalogCardPayload } from "../../bridge/types";
import { Icon } from "../common/Icon";
import { HorizontalScroller } from "./HorizontalScroller";
import { LiveItems } from "./LiveItems";
import { ContextMenu, type ContextMenuItem, type ContextMenuProps } from "../menus/ContextMenu";
import { ServerActionsDisabled } from "../../hooks/useServerUnavailable";
import {
  PosterIndicators,
  QuickActions,
  posterUnplayedCount,
  posterBadgeDescription,
  posterBadges,
  useWatchedAction,
} from "./PosterAppearance";
import { useCardFlags } from "./CardFlags";
import { ArtworkImage } from "./ArtworkImage";
import { PosterFallback } from "./PosterFallback";
import { PlayDiscIcon } from "./PlayDisc";
import { useCardArtwork } from "./ArtworkUpdates";
import { useItemMetadataLoading } from "./ItemProcessing";
import { useItemRefreshBusy } from "../../features/metadata/useItemMetadataRefresh";
import { useAppearance } from "../../appearance";
import { SPOILER_IMAGE_CLASS } from "../../episodeSpoilers";
import { useSeriesCounts, useSeriesSubtitle } from "./SeriesCounts";
import { useLocale } from "../../hooks/useLocale";
import { sameValue } from "../../utils/sameValue";
import { formatCount, formatPercent, t } from "../../i18n";
import { EpisodeLineTooltip } from "./EpisodeLineTooltip";
import { YearLink } from "./YearLink";

export { rowScrollEdges } from "./HorizontalScroller";

export function posterTooltipText(card: HTMLElement, target: Element) {
  const subtitle = target.closest<HTMLElement>(".astrid-poster-card__subtitle");
  // A short episode line has a tooltip of its own, with the full wording.
  if (subtitle) return subtitle.hasAttribute("data-compact") ? null : subtitle;
  const cover = target.closest(".astrid-poster-card__open");
  if (!cover && !target.closest(".astrid-poster-card__title")) return null;
  if (cover && (target.matches(":focus-visible") || card.closest("[data-square-book]"))) {
    const secondary = card.querySelector<HTMLElement>("span.astrid-poster-card__subtitle");
    if (secondary && isClipped(secondary)) return secondary;
  }
  return card.querySelector<HTMLElement>(".astrid-poster-card__title");
}

export function posterTooltipLabel(element: HTMLElement, target: Element) {
  // Continue Listening reveals the hovered line on its own. The cover
  // tooltip can reveal both clipped lines together.
  if (element.closest("[data-square-book]") && !target.closest(".astrid-poster-card__open")) {
    return element.textContent;
  }
  if (element.matches("span.astrid-poster-card__subtitle")) {
    const title = element.parentElement?.querySelector<HTMLElement>(".astrid-poster-card__title");
    if (title && isClipped(title)) return [title.textContent, element.textContent].join(" · ");
  }
  return element.textContent;
}

/** A poster card: artwork, progress bar, title and subtitle. */
export function PosterCard({
  card,
  localPlaybackAvailable,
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
  landscape: requestedLandscape = false,
  quickActions = true,
  contextMenuOnCard = false,
  extraMenuItems,
  onExtraMenuSelect,
  selection,
  inList = false,
}: {
  card: CatalogCardPayload;
  localPlaybackAvailable?: boolean;
  /** Landscape presentation for stills-led rows (Continue Watching): the 16:9
   * backdrop (falling back to the poster) fills a wide frame with a soft
   * bottom scrim behind the progress bar. */
  landscape?: boolean;
  /** True on grids that mix films and shows (History): the line above the
   * subtitle names the kind ("TV Show" / "Film"), so a show is never mistaken
   * for a film. A show card still keeps its season count / episode line below. */
  kindLabel?: boolean;
  onOpen: (itemID: string, kind?: CatalogCardPayload["kind"]) => void;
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
  /** The card stands in a `list`, which VoiceOver counts and steps through. */
  inList?: boolean;
  /** Handles an item selected from `extraMenuItems`. */
  onExtraMenuSelect?: (id: string) => void;
  /** The card can be selected with others on its page. */
  selection?: {
    /** Selection mode is on: a click anywhere on the card selects it. */
    active: boolean;
    selected: boolean;
    /** The last action on the selection could not change this title. */
    failed?: boolean;
    onSelect: (range: boolean) => void;
  };
}) {
  const offline = useContext(ServerActionsDisabled);
  const watched = useWatchedAction(card);
  const flags = useCardFlags(card.id);
  const appearance = useAppearance();
  const landscape = requestedLandscape && card.kind !== "audiobook";
  const groups = posterBadges(card, appearance);
  const badgeDescription = posterBadgeDescription(groups, card.contentRatingGuidance, landscape);
  const badgeDescriptionID = useId();
  const statusID = useId();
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
  // films and other cards keep the server's subtitle (usually the year). A list
  // sorted by progress or plays shows the value it was sorted by instead.
  const seriesSubtitle = useSeriesSubtitle(card);
  const fullSubtitle = sortMetricLabel(card) ?? seriesSubtitle ?? card.subtitle;
  const subtitle = card.kind === "episode" ? (card.compactSubtitle ?? fullSubtitle) : fullSubtitle;
  const compact = subtitle !== fullSubtitle || undefined;
  // The kind under the title: a show (a series, or a season/episode of one)
  // is "TV show", anything else in these grids is a film. The bridge sends
  // `isTelevision`; the kind fields are the fallback for older payloads.
  const isTelevision =
    card.isTelevision ??
    (card.isSeries || card.kind === "series" || card.kind === "season" || card.kind === "episode");
  const terms = useLibraryTerms();
  const kindText = kindLabel
    ? kindName(card.kind === "audiobook" ? card.kind : isTelevision ? "series" : "movie", terms)
    : undefined;
  // An episode card names two things: the show on the headline/poster and
  // the episode itself on the line underneath. Each name opens its own page:
  // the show's headline (and poster) opens the series, and the episode line
  // ("S4 E2 · Have a Nice Sol") opens that episode.
  const isEpisode = card.kind === "episode";
  const seriesID = isEpisode && card.seriesID ? card.seriesID : undefined;
  const primaryID = seriesID ?? card.id;
  const image = useCardArtwork(card, landscape, appearance);
  const handleOpen = useCallback(
    () => onOpen(primaryID, seriesID ? "series" : card.kind),
    [primaryID, seriesID, card.kind, onOpen],
  );
  const handleOpenEpisode = useCallback(
    () => onOpen(card.id, card.kind),
    [card.id, card.kind, onOpen],
  );
  const handlePlay = useCallback(
    (event: React.MouseEvent) => {
      event.stopPropagation();
      onPlay?.(card);
    },
    [card, onPlay],
  );

  const progress = card.progress ?? 0;
  const hasResumePoint = !card.isWatched && progress > 0 && progress < 1;
  // The marks drawn on the artwork, in words.
  const unplayed = posterUnplayedCount(card, appearance);
  const status = card.isWatched
    ? card.kind === "audiobook"
      ? t("Finished")
      : t("Watched")
    : hasResumePoint
      ? card.kind === "audiobook"
        ? t("{percent} listened", { percent: formatPercent(progress) })
        : t("{percent} watched", { percent: formatPercent(progress) })
      : unplayed
        ? t("{count, plural, one {# unwatched episode} other {# unwatched episodes}}", {
            count: unplayed,
          })
        : undefined;
  const description = [
    kindName(seriesID ? "series" : card.kind, terms),
    card.year,
    (isEpisode || card.kind === "audiobook" || card.kind === "season") &&
      card.subtitle !== card.headline &&
      card.subtitle,
    status,
    localPlaybackAvailable === undefined
      ? undefined
      : localPlaybackAvailable
        ? t("Available to play offline")
        : t("No playable download"),
  ]
    .filter(Boolean)
    .join(", ");
  const selecting = selection?.active === true;
  const posterButton = useRef<HTMLButtonElement>(null);
  // Taking the click on its way down keeps selecting from ever opening or
  // playing a title, whichever part of the card is under the pointer.
  const selectOnClick = (event: React.MouseEvent) => {
    if (offline || !selection) return;
    const checkbox =
      event.target instanceof Element ? event.target.closest(".astrid-poster-card__select") : null;
    if (!(selecting || checkbox || event.metaKey || event.shiftKey)) return;
    event.preventDefault();
    event.stopPropagation();
    selection.onSelect(event.shiftKey);
    // The poster takes over as the checkbox when selection starts.
    if (!selecting && checkbox && checkbox === document.activeElement) {
      posterButton.current?.focus({ preventScroll: true });
    }
  };
  const body = (
    <div
      className="astrid-poster-card"
      data-selecting={selecting || undefined}
      data-selected={(selecting && selection?.selected) || undefined}
      onClickCapture={selection ? selectOnClick : undefined}
      role={inList ? "listitem" : undefined}
      data-card-id={card.id}
      data-arrived={arrived || undefined}
      data-layout={card.kind === "audiobook" ? "square" : landscape ? "landscape" : undefined}
      data-metadata-loading={metadataLoading || undefined}
    >
      <div className="astrid-poster-card__artwork">
        <button
          ref={posterButton}
          type="button"
          className="astrid-poster-card__open"
          disabled={offline}
          onClick={handleOpen}
          aria-label={card.headline}
          role={selecting ? "checkbox" : undefined}
          aria-checked={selecting ? selection?.selected : undefined}
          aria-describedby={
            [description && statusID, badgeDescription && badgeDescriptionID]
              .filter(Boolean)
              .join(" ") || undefined
          }
        >
          <div className="astrid-poster-card__media">
            {image.src ? (
              <ArtworkImage
                src={image.src}
                imageKey={image.key}
                kind={image.kind}
                mediaID={card.id}
                className={image.hideStill ? SPOILER_IMAGE_CLASS : undefined}
                alt=""
                loading="lazy"
                draggable={false}
                width={landscape ? 320 : 150}
                height={card.kind === "audiobook" ? 150 : landscape ? 180 : 225}
              />
            ) : card.kind === "audiobook" ? (
              <div className="astrid-poster-card__fallback">
                <Icon name="audiobook" size={44} />
              </div>
            ) : (
              <PosterFallback title={card.headline} />
            )}
            {landscape ? <span className="astrid-poster-card__scrim" aria-hidden="true" /> : null}
            {metadataLoading ? (
              // Decorative: the item's loading state is presentational, and the
              // card button keeps its own name for assistive tech.
              <span className="astrid-poster-card__processing" aria-hidden="true">
                <Spinner />
              </span>
            ) : null}
            {hasResumePoint ? (
              <div className="astrid-poster-card__progress">
                <span style={{ width: `${Math.round(progress * 100)}%` }} />
              </div>
            ) : null}
            {card.isWatched ? (
              <span className="astrid-watched-badge">
                <Icon
                  name="watched"
                  size={18}
                  label={card.kind === "audiobook" ? t("Finished") : t("Watched")}
                />
              </span>
            ) : null}
            {!landscape ? <PosterIndicators card={card} groups={groups} /> : null}
          </div>
        </button>
        {selection ? (
          <button
            type="button"
            className="astrid-poster-card__select"
            aria-label={t("Select {title}", { title: card.headline })}
            // In selection mode the poster itself is the checkbox.
            aria-hidden={selecting || undefined}
            tabIndex={selecting ? -1 : undefined}
          >
            {selecting && selection.selected ? <Icon name="check" size={14} /> : null}
          </button>
        ) : null}
        {onPlay && card.isPlayable && !selecting ? (
          <PlayBadge title={card.headline} onClick={handlePlay} />
        ) : null}
      </div>
      {description ? (
        <span id={statusID} className="astrid-visually-hidden">
          {description}
        </span>
      ) : null}
      {badgeDescription ? (
        <span id={badgeDescriptionID} className="astrid-visually-hidden">
          {badgeDescription}
        </span>
      ) : null}
      {quickActions && !selecting ? (
        <QuickActions
          card={card}
          favorite={flags?.isFavorite ?? card.userState?.isFavorite === true}
          toggle={onToggleFavorite}
          watched={watched}
        />
      ) : null}
      {/* The title and subtitle are their own clickable targets, so the
          lettering opens the title just like the poster does. For an episode
          the title is the show and the subtitle is the episode itself. The
          title repeats the artwork's button, so only the pointer needs it. */}
      <button
        type="button"
        className="astrid-poster-card__title"
        tabIndex={-1}
        aria-hidden="true"
        onClick={handleOpen}
      >
        {card.headline}
      </button>
      {kindText ? <span className="astrid-poster-card__kind">{kindText}</span> : null}
      {selecting && selection?.selected && selection.failed ? (
        <span className="astrid-poster-card__subtitle astrid-poster-card__subtitle--failed">
          <Icon name="warningCircle" size={13} />
          {t("Not changed")}
        </span>
      ) : subtitle ? (
        seriesID ? (
          <EpisodeLineTooltip shown={subtitle} full={fullSubtitle}>
            <button
              type="button"
              className="astrid-poster-card__subtitle astrid-poster-card__subtitle--link"
              data-compact={compact}
              onClick={handleOpenEpisode}
              aria-label={fullSubtitle}
              tabIndex={selecting ? -1 : undefined}
            >
              {subtitle}
            </button>
          </EpisodeLineTooltip>
        ) : (
          <EpisodeLineTooltip shown={subtitle} full={fullSubtitle}>
            <span className="astrid-poster-card__subtitle" data-compact={compact}>
              {!selecting && card.year !== undefined && subtitle === String(card.year) ? (
                <YearLink year={card.year} kind={card.kind} />
              ) : (
                subtitle
              )}
            </span>
          </EpisodeLineTooltip>
        )
      ) : null}
      {card.kind === "audiobook" && (card.isWatched || card.listeningLabel !== undefined) && (
        <span className="astrid-poster-card__subtitle">
          {card.isWatched
            ? t("Finished")
            : card.listeningLabel !== undefined
              ? card.progress !== undefined
                ? t("{time} left", { time: card.listeningLabel })
                : card.listeningLabel
              : null}
        </span>
      )}
    </div>
  );
  const cardWithTitle = (
    <Tooltip disabled={offline} clippedText={posterTooltipText} clippedLabel={posterTooltipLabel}>
      {body}
    </Tooltip>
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
    items.push({ id: "beginning", label: t("Play from Beginning"), icon: "play" });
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
  const canToggleWatched =
    card.kind === "audiobook" || (inContinueWatching && (card.kind === "movie" || isEpisode));
  if (canToggleWatched) {
    items.push({
      id: "watched",
      label:
        card.kind === "audiobook"
          ? card.isWatched
            ? t("Mark as Unfinished")
            : t("Mark as Finished")
          : card.isWatched
            ? t("Mark as Unwatched")
            : t("Mark as Watched"),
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
      label: refreshing ? t("Refreshing Metadata…") : t("Refresh Metadata"),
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
      label: t("Fix Match…"),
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
      label: t("Remove from Collection"),
      icon: "trash",
      destructive: true,
      disabled: removeFromCollectionDisabled,
      separatorBefore: items.length > 0,
    });
  }
  if (extraMenuItems?.length) items.push(...extraMenuItems);
  if (items.length === 0) return cardWithTitle;
  // The poster, its play control and the title open the card’s menu.
  return (
    <ContextMenu
      disabled={selecting}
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
      {cardWithTitle}
    </ContextMenu>
  );
}

/** The value a list was sorted by, exactly as the server reported it. Zero is a
 * value: a show with one episode part way through is at 0%. An episode card
 * keeps its subtitle, which is the link to the episode. */
function sortMetricLabel(card: CatalogCardPayload): string | undefined {
  if (card.kind === "episode" || card.kind === "audiobook") return undefined;
  if (card.sortProgressRatio !== undefined) {
    return t("{percent} watched", { percent: formatPercent(card.sortProgressRatio) });
  }
  if (card.sortPlayCount !== undefined) {
    return t("{count, plural, one {# play} other {# plays}}", {
      count: formatCount(card.sortPlayCount),
    });
  }
  return undefined;
}

function PlayBadge({ title, onClick }: { title: string; onClick: (e: React.MouseEvent) => void }) {
  return (
    <Tooltip label={t("Play")}>
      <button
        type="button"
        className="astrid-poster-card__play astrid-play-disc"
        onClick={onClick}
        aria-label={t("Play {title}", { title })}
      >
        <PlayDiscIcon />
      </button>
    </Tooltip>
  );
}

/** What a grid needs to draw a selection on its cards. */
export interface CardSelection {
  active: boolean;
  has: (id: string) => boolean;
  /** A selected title that the last action could not change. */
  hasFailed: (id: string) => boolean;
  toggle: (id: string, range?: boolean) => void;
}

/** One card's part in its grid's selection. */
export function cardSelection(selection: CardSelection, cardID: string) {
  return {
    active: selection.active,
    selected: selection.has(cardID),
    failed: selection.hasFailed(cardID),
    onSelect: (range: boolean) => selection.toggle(cardID, range),
  };
}

type CardAction = (card: CatalogCardPayload) => void;

/** What a row or grid does for any of its cards. */
interface CardHandlers {
  onOpen: (itemID: string, kind?: CatalogCardPayload["kind"]) => void;
  onPlay?: CardAction;
  onPlayFromBeginning?: CardAction;
  onToggleFavorite?: CardAction;
  onToggleWatchlist?: CardAction;
  onEditMetadata?: CardAction;
  onMatch?: CardAction;
  onRefreshMetadata?: CardAction;
  onRemoveFromContinueWatching?: CardAction;
  onRemoveFromCollection?: CardAction;
  /** Actions of the page's own, after the shared ones in each card's menu. */
  menuItems?: (card: CatalogCardPayload) => ContextMenuItem[];
  onMenuItem?: (id: string, card: CatalogCardPayload) => void;
  onSelect?: (cardID: string, range: boolean) => void;
}

interface ListCardProps {
  card: CatalogCardPayload;
  handlers: MutableRefObject<CardHandlers>;
  /** The names of the handlers the list has, which decide the card's menu. */
  offers: string;
  landscape?: boolean;
  arrived?: boolean;
  kindLabel?: boolean;
  removeFromCollectionDisabled?: boolean;
  selecting?: boolean;
  selected?: boolean;
  selectionFailed?: boolean;
}

/** Keeps the list's newest handlers without passing new props to its cards. */
function useCardHandlers(handlers: CardHandlers) {
  const latest = useRef(handlers);
  latest.current = handlers;
  const offers = Object.entries(handlers)
    .filter(([, handler]) => handler)
    .map(([name]) => name)
    .join(" ");
  return { handlers: latest, offers };
}

/**
 * One card of a row or grid.
 *
 * A list renders again whenever the shell does, which is several times a
 * second during a download, and every read answers new card objects. Its cards
 * render again only when a value they show has changed.
 */
const ListCard = memo(function ListCard({
  card,
  handlers,
  offers,
  selecting = false,
  selected = false,
  selectionFailed,
  ...rest
}: ListCardProps) {
  // A language change has to reach the cards the list would otherwise skip.
  useLocale();
  const actions = useMemo(() => {
    const names = new Set(offers.split(" "));
    const action = (
      name: Exclude<keyof CardHandlers, "onOpen" | "menuItems" | "onMenuItem" | "onSelect">,
    ) => (names.has(name) ? () => handlers.current[name]?.(card) : undefined);
    return {
      onOpen: (itemID: string, kind?: CatalogCardPayload["kind"]) =>
        handlers.current.onOpen(itemID, kind),
      onPlay: action("onPlay"),
      onPlayFromBeginning: action("onPlayFromBeginning"),
      onToggleFavorite: action("onToggleFavorite"),
      onToggleWatchlist: action("onToggleWatchlist"),
      onEditMetadata: action("onEditMetadata"),
      onMatch: action("onMatch"),
      onRefreshMetadata: action("onRefreshMetadata"),
      onRemoveFromContinueWatching: action("onRemoveFromContinueWatching"),
      onRemoveFromCollection: action("onRemoveFromCollection"),
    };
  }, [card, handlers, offers]);
  return (
    <PosterCard
      card={card}
      inList
      {...actions}
      {...rest}
      selection={
        offers.split(" ").includes("onSelect")
          ? {
              active: selecting,
              selected,
              failed: selectionFailed,
              onSelect: (range) => handlers.current.onSelect?.(card.id, range),
            }
          : undefined
      }
      extraMenuItems={handlers.current.menuItems?.(card)}
      onExtraMenuSelect={(id) => handlers.current.onMenuItem?.(id, card)}
    />
  );
}, sameValue);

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
  useSquareBookSlots = false,
}: {
  title: string;
  /** `landscape` cards show the 16:9 backdrop/still instead of the 2:3 poster:
   * a wide frame suits stills-led rows like Continue Watching and lets the
   * progress bar read like a player scrubber. Poster rows keep the poster. */
  layout?: "poster" | "landscape";
  /** Use the standard poster width for audiobooks in a landscape row. */
  useSquareBookSlots?: boolean;
  items: CatalogCardPayload[];
  onOpen: (itemID: string, kind?: CatalogCardPayload["kind"]) => void;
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
  const list = useCardHandlers({
    onOpen,
    onPlay,
    onPlayFromBeginning: onPlayFromBeginningCard,
    onToggleFavorite: onToggleFavoriteCard,
    onToggleWatchlist: onToggleWatchlistCard,
    onEditMetadata: onEditMetadataCard,
    onMatch: onMatchCard,
    onRefreshMetadata: onRefreshMetadataCard,
    onRemoveFromContinueWatching: onRemoveCard,
  });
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
          <Button variant="subtle" size="sm" onClick={onSeeAll}>
            {t("See all")}
          </Button>
        ) : null}
      </header>
      <HorizontalScroller
        className="astrid-row__strip"
        trackClassName="astrid-row__track"
        itemSelector=".astrid-row__item"
        itemCount={items.length}
        live={{ ids: items.map((card) => card.id), revision: liveRevision }}
        ariaLabel={title}
        role="list"
      >
        {items.map((card) => {
          const squareBookSlot = useSquareBookSlots && card.kind === "audiobook";
          const removing = removingIDs?.has(card.id);
          return (
            <div
              key={card.id}
              className="astrid-row__item"
              data-square-book={squareBookSlot || undefined}
              role={removing ? "listitem" : undefined}
              aria-busy={removing || undefined}
            >
              {removing ? (
                <>
                  <span role="status" className="astrid-visually-hidden">
                    {t("Loading…")}
                  </span>
                  <CardSkeleton landscape={layout === "landscape" && !squareBookSlot} />
                </>
              ) : (
                <ListCard card={card} {...list} landscape={layout === "landscape"} />
              )}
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
  menuItems,
  onMenuItem,
  arrivedIDs,
  liveRevision,
  kindLabel = false,
  empty,
  selection,
}: {
  items: CatalogCardPayload[];
  onOpen: (itemID: string, kind?: CatalogCardPayload["kind"]) => void;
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
  /** Actions of the page's own, after the shared ones in each card's menu. */
  menuItems?: (card: CatalogCardPayload) => ContextMenuItem[];
  onMenuItem?: (id: string, card: CatalogCardPayload) => void;
  /** Ids that just arrived with a live refresh; those cards pop into view. */
  arrivedIDs?: ReadonlySet<string>;
  /** `CommandState.liveRevision`, to settle live changes into the grid. */
  liveRevision?: number;
  /** Name each card's kind under its title ("TV Show" / "Film"), for mixed grids. */
  kindLabel?: boolean;
  empty?: ReactNode;
  /** From `useTitleSelection`: the cards can be selected together. */
  selection?: CardSelection;
}) {
  // Series cards show their season count under the title ("2 seasons").
  useSeriesCounts(items);
  const list = useCardHandlers({
    onOpen,
    onPlay,
    onPlayFromBeginning,
    onToggleFavorite,
    onToggleWatchlist,
    onEditMetadata,
    onMatch,
    onRefreshMetadata,
    onRemoveFromCollection,
    menuItems,
    onMenuItem,
    onSelect: selection?.toggle,
  });
  const gridRef = useRef<HTMLDivElement>(null);
  if (items.length === 0 && empty) {
    return <>{empty}</>;
  }
  return (
    <div className="astrid-grid" ref={gridRef} role="list">
      <LiveItems
        container={gridRef}
        ids={items.map((card) => card.id)}
        revision={liveRevision}
        axis="y"
      >
        {items.map((card) => (
          <ListCard
            key={card.id}
            card={card}
            {...list}
            removeFromCollectionDisabled={removeFromCollectionDisabled?.(card) ?? false}
            arrived={arrivedIDs?.has(card.id) ?? false}
            kindLabel={kindLabel}
            selecting={selection?.active}
            selected={selection?.has(card.id)}
            selectionFailed={selection?.hasFailed(card.id)}
          />
        ))}
      </LiveItems>
    </div>
  );
}
