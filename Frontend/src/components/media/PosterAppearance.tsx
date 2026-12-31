import { showToast } from "../common/toasts";
import { cardActionName, reasonFrom, sentence } from "../common/toastMessages";
import { Tooltip } from "../common/Tooltip";
import { useState } from "react";
import { useAppearance, type Appearance, type BadgeConfig } from "../../appearance";
import { useBridge } from "../../app/BridgeContext";
import { Commands, type CatalogCardPayload, type CardToggleResult } from "../../bridge/types";
import { t } from "../../i18n";
import { Icon } from "../common/Icon";
import { ContentRatingBadge, contentRatingAccessibleLabel } from "./ContentRatingBadge";

const positions = ["top-left", "left-edge", "right-edge", "bottom-left", "bottom-right"];
const color = (value?: string) =>
  value && /^#[\da-f]{6}([\da-f]{2})?$/i.test(value) ? value : undefined;

export function posterBadgeColours(config?: BadgeConfig, accent?: string) {
  return {
    color: color(config?.style?.textColor) ?? "#ffffff",
    backgroundColor:
      color(accent) ??
      color(config?.style?.background) ??
      (config?.preset === "minimal" ? "#000000c2" : "#000000d1"),
  };
}

export function posterBadges(
  card: Pick<CatalogCardPayload, "overlaySummary" | "year">,
  prefs: Appearance,
) {
  if (!(prefs["ui.card_overlays_enabled"] ?? prefs.enabled)) return [];
  const config = prefs["ui.card_overlays"] ?? prefs.defaults;
  const items = config?.items ?? {};
  const fields: Record<string, unknown> = { ...card.overlaySummary, year: card.year };
  fields.rating_rt = fields.rating_rt_critic;
  const labels: Record<string, string> = {
    rating_imdb: "IMDb",
    rating_tmdb: "TMDB",
    rating_rt: "RT",
    rating_rt_audience: "RT",
  };
  const text = (id: string) => {
    const value = fields[id];
    if (value === true) return id.replace(/_/g, " ");
    if (typeof value !== "string" && typeof value !== "number") return "";
    return [labels[id], String(value).slice(0, 60)].filter(Boolean).join(" ");
  };
  const combined = items.resolution_hdr_audio?.enabled
    ? "resolution_hdr_audio"
    : items.resolution_hdr?.enabled
      ? "resolution_hdr"
      : undefined;
  if (combined) fields[combined] = combined.split("_").map(text).filter(Boolean).join(" · ");
  const order = Array.isArray(config?.order)
    ? config.order.filter((id) => typeof id === "string")
    : [];
  const ids = config ? [...new Set([...order, ...Object.keys(items)])] : ["resolution", "hdr"];
  return positions.flatMap((position) => {
    const badges = ids
      .filter((id) => {
        if (
          combined &&
          id !== combined &&
          (id === "resolution" ||
            id === "hdr" ||
            (combined === "resolution_hdr_audio" && ["resolution_hdr", "audio"].includes(id)))
        )
          return false;
        const entry = items[id];
        const location = entry?.position === "top-right" ? "right-edge" : entry?.position;
        return (
          text(id) && (config ? entry?.enabled && location === position : position === "top-left")
        );
      })
      .slice(0, position.endsWith("edge") ? 4 : 3);
    return badges.length
      ? [
          {
            position,
            badges: badges.map((id) => ({
              id,
              label: text(id),
              accent: color(items[id]?.accentColor),
            })),
          },
        ]
      : [];
  });
}

/** Describe exactly the badges being rendered. The card already includes the year. */
export function posterBadgeDescription(
  groups: ReturnType<typeof posterBadges>,
  guidance?: CatalogCardPayload["contentRatingGuidance"],
  landscape = false,
): string | undefined {
  return (
    groups
      .flatMap((group) => group.badges)
      .filter((badge) => (landscape ? badge.id === "content_rating" : badge.id !== "year"))
      .map((badge) =>
        badge.id === "content_rating"
          ? contentRatingAccessibleLabel(badge.label, guidance)
          : badge.label,
      )
      .join(", ") || undefined
  );
}

/** How many episodes of a show or season are left, when its card says so. */
export function posterUnplayedCount(
  card: CatalogCardPayload,
  prefs: Appearance,
): number | undefined {
  return !card.isWatched &&
    (card.isSeries || card.kind === "season") &&
    (card.unplayedCount ?? 0) > 0 &&
    ((card.watchedCount ?? 0) > 0 || prefs["ui.card_unstarted_episode_counts"])
    ? card.unplayedCount
    : undefined;
}

export function PosterIndicators({
  card,
  groups,
}: {
  card: CatalogCardPayload;
  groups: ReturnType<typeof posterBadges>;
}) {
  const prefs = useAppearance();
  const config = prefs["ui.card_overlays"] ?? prefs.defaults;
  const style = config?.style;
  const count = posterUnplayedCount(card, prefs);
  return (
    <>
      {count ? <span className="astrid-watch-status">{count}</span> : null}
      {groups.map(({ position, badges }) => (
        <span
          key={position}
          className="astrid-badges"
          data-position={position}
          data-preset={config?.preset}
          style={{
            fontSize: `calc(var(--text-badge) * ${Math.min(2, Math.max(1, style?.size ?? 1))})`,
            textTransform: style?.uppercase ? "uppercase" : undefined,
          }}
        >
          {badges.map((badge) =>
            badge.id === "content_rating" ? (
              <ContentRatingBadge
                key={badge.id}
                rating={badge.label}
                guidance={card.contentRatingGuidance}
                focusable={false}
                style={{
                  ...posterBadgeColours(config, badge.accent),
                  borderRadius:
                    style?.shape === "pill" ? 99 : style?.shape === "square" ? 2 : undefined,
                }}
              />
            ) : (
              <span
                key={badge.id}
                style={{
                  ...posterBadgeColours(config, badge.accent),
                  borderRadius:
                    style?.shape === "pill" ? 99 : style?.shape === "square" ? 2 : undefined,
                }}
              >
                {badge.label}
              </span>
            ),
          )}
        </span>
      ))}
    </>
  );
}

export function useWatchedAction(card: CatalogCardPayload) {
  const bridge = useBridge();
  const [pending, setPending] = useState(false);
  const operation = `watched:${card.id}`;
  const fail = (reason?: string) => {
    const title = cardActionName(card);
    showToast({
      operation,
      tone: "error",
      message:
        card.kind === "audiobook"
          ? t("Could not update listening status for “{title}”.", { title })
          : card.isWatched
            ? t("Could not mark “{title}” as unwatched.", { title })
            : t("Could not mark “{title}” as watched.", { title }),
      detail: sentence(reason ?? ""),
      action: { label: t("Try again"), onSelect: () => void watched() },
    });
  };
  const watched = async () => {
    setPending(true);

    try {
      const answer = await bridge.send<CardToggleResult>(Commands.homeToggleCard, {
        kind: "watched",
        itemID: card.id,
        value: !card.isWatched,
      });
      if (!answer.accepted) fail(answer.failureMessage);
      else {
        const title = cardActionName(card);
        showToast({
          operation,
          tone: "success",
          message:
            card.kind === "audiobook"
              ? card.isWatched
                ? t("Marked “{title}” as unfinished.", { title })
                : t("Marked “{title}” as finished.", { title })
              : card.isWatched
                ? t("Marked “{title}” as unwatched.", { title })
                : t("Marked “{title}” as watched.", { title }),
        });
      }
    } catch (error) {
      fail(reasonFrom(error));
    } finally {
      setPending(false);
    }
  };
  return { toggle: watched, pending };
}

/** Which buttons the viewer wants on cards, or nothing when they are turned off. */
function useQuickActionsMode(): string | undefined {
  const prefs = useAppearance();
  if (!(prefs["ui.card_quick_actions_enabled"] ?? prefs.quick_actions_enabled)) return undefined;
  return prefs["ui.card_quick_actions"] ?? prefs.quick_actions_default ?? "both";
}

function FavoriteButton({
  favorite,
  onClick,
  label,
}: {
  favorite: boolean;
  onClick: () => void;
  /** Names what the heart is for, where the tooltip alone would not. */
  label?: string;
}) {
  const text = favorite ? t("Remove from Favourites") : t("Add to Favourites");
  return (
    <Tooltip label={text}>
      <button type="button" data-on={favorite} onClick={onClick} aria-label={label ?? text}>
        <Icon name="heart" size={16} weight={favorite ? "fill" : "regular"} />
      </button>
    </Tooltip>
  );
}

/** The heart alone, for a card that is no catalogue title. */
export function FavoriteQuickAction(props: Parameters<typeof FavoriteButton>[0]) {
  const mode = useQuickActionsMode();
  if (!mode || mode === "watched") return null;
  return (
    <div className="astrid-quick-actions">
      <FavoriteButton {...props} />
    </div>
  );
}

export function QuickActions({
  card,
  favorite,
  toggle,
  watched,
}: {
  card: CatalogCardPayload;
  favorite: boolean;
  toggle?: () => void;
  watched: ReturnType<typeof useWatchedAction>;
}) {
  const mode = useQuickActionsMode();
  if (!mode) return null;
  const watchedLabel =
    card.kind === "audiobook"
      ? card.isWatched
        ? t("Mark as unfinished")
        : t("Mark as finished")
      : card.isWatched
        ? t("Mark as unwatched")
        : t("Mark as watched");
  return (
    <div className="astrid-quick-actions">
      {toggle && mode !== "watched" ? (
        <FavoriteButton
          favorite={favorite}
          onClick={toggle}
          label={`${favorite ? t("Remove from Favourites") : t("Add to Favourites")}: ${card.headline}`}
        />
      ) : null}
      {mode !== "favorites" ? (
        <Tooltip label={watchedLabel}>
          <button
            type="button"
            className="astrid-quick-actions__watched"
            data-on={card.isWatched}
            onClick={watched.toggle}
            disabled={watched.pending}
            aria-label={`${watchedLabel}: ${card.headline}`}
          >
            <Icon name={card.isWatched ? "watched" : "check"} size={16} />
          </button>
        </Tooltip>
      ) : null}
    </div>
  );
}
