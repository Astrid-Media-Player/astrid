import { useEffect, useLayoutEffect, useRef, useState } from "react";
import type { CatalogCardPayload } from "../../bridge/types";
import { ArtworkImage } from "../../components/media/ArtworkImage";
import { useArtworkImage } from "../../components/media/ArtworkUpdates";
import { Icon } from "../../components/common/Icon";
import { ExpandableText } from "../../components/common/ExpandableText";
import { ContextMenu } from "../../components/menus/ContextMenu";
import { t } from "../../i18n";

/** Matches the banner crossfade animation in `screens.css`. */
const TRANSITION_MS = 420;

/** A cinematic banner for the viewer's most recent Continue Watching item:
 * the title's backdrop with a poster card, progress and a direct Play action.
 * When the latest item changes, the outgoing banner stays underneath while
 * the incoming one fades in over it. */
export function ContinueWatchingBanner({
  card,
  onOpen,
  onPlay,
  onHide,
}: {
  card: CatalogCardPayload;
  onOpen: (itemID: string) => void;
  onPlay?: (card: CatalogCardPayload) => void;
  onHide?: () => void;
}) {
  const shown = useRef(card);
  const timer = useRef<number | undefined>(undefined);
  const [leaving, setLeaving] = useState<CatalogCardPayload | null>(null);

  useLayoutEffect(() => {
    const previous = shown.current;
    if (previous.id === card.id) {
      shown.current = card;
      return;
    }
    shown.current = card;
    setLeaving(previous);
    if (timer.current !== undefined) window.clearTimeout(timer.current);
    timer.current = window.setTimeout(() => {
      setLeaving(null);
      timer.current = undefined;
    }, TRANSITION_MS);
  }, [card]);

  useEffect(
    () => () => {
      if (timer.current !== undefined) window.clearTimeout(timer.current);
    },
    [],
  );

  const stack = (
    <div className="astrid-continue-banner-stack">
      {leaving ? (
        <div
          key={`leaving-${leaving.id}`}
          className="astrid-continue-banner-layer astrid-continue-banner-layer--leaving"
          aria-hidden="true"
        >
          <ContinueWatchingBannerGraphic card={leaving} onOpen={onOpen} onPlay={onPlay} inert />
        </div>
      ) : null}
      <div
        key={`current-${card.id}`}
        className="astrid-continue-banner-layer astrid-continue-banner-layer--entering"
      >
        <ContinueWatchingBannerGraphic card={card} onOpen={onOpen} onPlay={onPlay} />
      </div>
    </div>
  );
  if (!onHide) return stack;
  return (
    <ContextMenu
      items={[{ id: "hideBanner", label: t("Hide Continue Watching banner"), icon: "eyeSlash" }]}
      onSelect={(id) => {
        if (id === "hideBanner") onHide();
      }}
    >
      {stack}
    </ContextMenu>
  );
}

function ContinueWatchingBannerGraphic({
  card,
  onOpen,
  onPlay,
  inert = false,
}: {
  card: CatalogCardPayload;
  onOpen: (itemID: string) => void;
  onPlay?: (card: CatalogCardPayload) => void;
  inert?: boolean;
}) {
  const backdrop = useArtworkImage(card.id, "backdrop", card.backdropURL);
  const poster = useArtworkImage(card.id, "poster", card.posterURL);
  const art = backdrop.src !== undefined ? backdrop : poster;
  const progress = card.progress;
  const showProgress = !card.isWatched && progress !== undefined && progress > 0 && progress < 1;
  const percent = showProgress && progress !== undefined ? Math.round(progress * 100) : 0;
  const primaryID = card.kind === "episode" && card.seriesID ? card.seriesID : card.id;
  const episodeID = card.kind === "episode" && card.seriesID ? card.id : undefined;
  const canPlay = card.isDirectlyPlayable && onPlay;
  return (
    <section
      className="astrid-continue-banner"
      aria-label={t("Continue Watching")}
      data-card-id={card.id}
    >
      <div className="astrid-continue-banner__art" aria-hidden="true">
        {art.src ? (
          <ArtworkImage
            className="astrid-continue-banner__art-image"
            src={art.src}
            imageKey={art.key}
            kind={backdrop.src !== undefined ? "backdrop" : "poster"}
            mediaID={card.id}
            alt=""
            draggable={false}
          />
        ) : null}
      </div>
      <div className="astrid-continue-banner__wash" aria-hidden="true" />
      <div className="astrid-continue-banner__content">
        <span className="astrid-continue-banner__kicker">{t("Continue Watching")}</span>
        <button
          type="button"
          className="astrid-continue-banner__title"
          onClick={() => onOpen(primaryID)}
          tabIndex={inert ? -1 : undefined}
        >
          {card.headline}
        </button>
        {card.subtitle ? (
          episodeID ? (
            <button
              type="button"
              className="astrid-continue-banner__subtitle astrid-continue-banner__subtitle--link"
              onClick={() => onOpen(episodeID)}
              aria-label={card.subtitle}
              tabIndex={inert ? -1 : undefined}
            >
              {card.subtitle}
            </button>
          ) : (
            <span className="astrid-continue-banner__subtitle">{card.subtitle}</span>
          )
        ) : null}
        {card.overview ? (
          <ExpandableText
            key={card.id}
            className="astrid-continue-banner__overview"
            text={card.overview}
            lines={2}
            inert={inert}
          />
        ) : null}
        {canPlay ? (
          <div className="astrid-continue-banner__actions">
            <div
              className="astrid-continue-banner__play"
              onContextMenu={(event) => {
                event.preventDefault();
                event.stopPropagation();
              }}
            >
              <button
                type="button"
                className="astrid-button astrid-continue-banner__play-button"
                data-variant="primary"
                data-size="lg"
                onClick={() => onPlay?.(card)}
                tabIndex={inert ? -1 : undefined}
              >
                <Icon name="play" size={16} weight="fill" />
                {t("Play")}
              </button>
              {showProgress ? (
                <div
                  className="astrid-continue-banner__play-progress"
                  role="progressbar"
                  aria-label={t("Watched {percent} percent", { percent })}
                  aria-valuemin={0}
                  aria-valuemax={100}
                  aria-valuenow={percent}
                >
                  <span style={{ width: `${percent}%` }} />
                </div>
              ) : null}
            </div>
          </div>
        ) : null}
      </div>
      {poster.src ? (
        <div className="astrid-continue-banner__poster" aria-hidden="true">
          <ArtworkImage
            src={poster.src}
            imageKey={poster.key}
            kind="poster"
            mediaID={card.id}
            alt=""
            draggable={false}
          />
        </div>
      ) : null}
    </section>
  );
}
