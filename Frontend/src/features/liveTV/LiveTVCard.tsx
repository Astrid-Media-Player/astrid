import { useRef, useState } from "react";
import type { LiveTVChannel, LiveTVItem } from "../../bridge/types";
import { Icon } from "../../components/common/Icon";
import { CrossfadeArtwork, useFadeOnChange } from "../../components/media/CrossfadeArtwork";
import { FavoriteQuickAction } from "../../components/media/PosterAppearance";
import { PlayDisc } from "../../components/media/PlayDisc";
import { ContextMenu, type ContextMenuItem } from "../../components/menus/ContextMenu";
import { formatClock, t } from "../../i18n";
import { ChannelChip, ChannelLogo, ChannelName } from "./ChannelLogo";
import { programBadge, programTitle, progressThrough, timeLeft } from "./liveTVText";

export interface LiveTVActions {
  watch: (channel: LiveTVChannel) => void;
  openProgram: (item: LiveTVItem) => void;
  toggleFavorite: (channel: LiveTVChannel, favorite: boolean) => void;
}

/** The menu a channel carries wherever it is drawn. */
export function channelMenu(item: LiveTVItem): ContextMenuItem[] {
  const { channel, now } = item;
  return [
    {
      id: "watch",
      label: t("Watch"),
      icon: "play",
      iconFilled: true,
      disabled: !channel.isPlayable,
    },
    ...(now && !now.isUnlisted
      ? [{ id: "details", label: t("Programme Details"), icon: "info" as const }]
      : []),
    {
      id: "favorite",
      label: channel.isFavorite ? t("Remove from Favourites") : t("Add to Favourites"),
      icon: "heart",
      iconFilled: channel.isFavorite,
      separatorBefore: true,
    },
  ];
}

export function runChannelAction(action: string, item: LiveTVItem, actions: LiveTVActions) {
  if (action === "watch") actions.watch(item.channel);
  else if (action === "details") actions.openProgram(item);
  else if (action === "favorite") actions.toggleFavorite(item.channel, !item.channel.isFavorite);
}

/** The channel watched last, one press away from the top of the page. */
export function LastWatched({
  item,
  nowMs,
  actions,
}: {
  item: LiveTVItem;
  nowMs: number;
  actions: LiveTVActions;
}) {
  const { channel, now } = item;
  const showing = now && !now.isUnlisted ? [now.title, timeLeft(now.endMs, nowMs)] : [];
  return (
    <ContextMenu
      items={channelMenu(item)}
      onSelect={(action) => runChannelAction(action, item, actions)}
    >
      <button
        type="button"
        className="astrid-live-last"
        disabled={!channel.isPlayable}
        onClick={() => actions.watch(channel)}
      >
        <ChannelLogo channel={channel} size="sm" />
        <span className="astrid-live-last__text">
          <span className="astrid-live-last__caption">{t("Last watched")}</span>
          <ChannelName channel={channel} />
        </span>
        <span className="astrid-live-last__now">{showing.filter(Boolean).join(" · ")}</span>
        <Icon name="play" size={18} weight="fill" />
      </button>
    </ContextMenu>
  );
}

/** One channel and what is on it now. The picture names the channel and plays it;
 *  the words below are about the programme alone. */
export function LiveTVCard({
  item,
  nowMs,
  timeZone,
  actions,
}: {
  item: LiveTVItem;
  nowMs: number;
  timeZone?: string;
  actions: LiveTVActions;
}) {
  const { channel, now } = item;
  const left = now && !now.isUnlisted ? timeLeft(now.endMs, nowMs) : undefined;
  // Without its picture a card shows the channel's mark, which is underneath.
  const [failedURL, setFailedURL] = useState<string>();
  // Its corner has to name the channel when the logo in the middle cannot.
  const [logoFailed, setLogoFailed] = useState(false);
  const about = useRef<HTMLDivElement>(null);
  useFadeOnChange(about, now?.id);
  const hasPicture = Boolean(now?.imageURL && now.imageURL !== failedURL);
  const badge = now && programBadge(now);
  const title = now ? programTitle(now) : t("Nothing on right now");
  const detail = now && !now.isUnlisted ? now.detail : undefined;
  const after = upNext(item, timeZone);
  const menu = channelMenu(item);
  return (
    <div className="astrid-poster-card astrid-live-card" data-layout="landscape">
      <ContextMenu items={menu} onSelect={(action) => runChannelAction(action, item, actions)}>
        <div className="astrid-poster-card__artwork">
          <button
            type="button"
            className="astrid-poster-card__open"
            aria-label={t("Watch {channel}", { channel: channel.name })}
            aria-description={channel.isPlayable ? undefined : t("Your server can't play this")}
            disabled={!channel.isPlayable}
            onClick={() => actions.watch(channel)}
          >
            <span className="astrid-poster-card__media">
              <span className="astrid-live-card__plate" data-empty={!now || undefined}>
                <ChannelLogo channel={channel} size="lg" onFailed={setLogoFailed} />
              </span>
              <CrossfadeArtwork
                src={hasPicture ? now?.imageURL : undefined}
                kind="backdrop"
                mediaID={now?.mediaItemID ?? now?.id}
                onError={() => setFailedURL(now?.imageURL)}
              />
              <ChannelChip channel={channel} showsLogo={hasPicture || logoFailed} />
              {channel.isPlayable ? (
                <PlayDisc />
              ) : (
                <span className="astrid-live-card__note">{t("Your server can't play this")}</span>
              )}
              {now && !now.isUnlisted ? (
                <span className="astrid-poster-card__progress">
                  <span
                    style={{ width: `${progressThrough(now.startMs, now.endMs, nowMs) * 100}%` }}
                  />
                </span>
              ) : null}
            </span>
          </button>
        </div>
      </ContextMenu>
      <FavoriteQuickAction
        favorite={channel.isFavorite}
        onClick={() => actions.toggleFavorite(channel, !channel.isFavorite)}
        label={
          channel.isFavorite
            ? t("Remove {channel} from Favourites", { channel: channel.name })
            : t("Add {channel} to Favourites", { channel: channel.name })
        }
      />
      <div className="astrid-live-card__about" ref={about}>
        <div className="astrid-live-card__heading">
          <button
            type="button"
            className="astrid-poster-card__title"
            disabled={!now || now.isUnlisted}
            onClick={() => actions.openProgram(item)}
          >
            {title}
          </button>
          {left ? <span className="astrid-live-card__left">{left}</span> : null}
        </div>
        {badge || detail ? (
          <span className="astrid-poster-card__subtitle">
            {badge ? <strong>{badge}</strong> : null}
            {detail}
          </span>
        ) : null}
        {after ? <span className="astrid-poster-card__subtitle">{after}</span> : null}
      </div>
    </div>
  );
}

/** What a search found this channel by, when it was not its own name. */
export function matchText(channel: LiveTVChannel, timeZone?: string): string | undefined {
  if (!channel.matchTitle) return undefined;
  return channel.matchStartMs
    ? t("{title} at {time}", {
        title: channel.matchTitle,
        time: formatClock(channel.matchStartMs, timeZone),
      })
    : t("On now: {title}", { title: channel.matchTitle });
}

/** What the search found, else what follows this programme. */
function upNext({ channel, now, next }: LiveTVItem, timeZone?: string): string | undefined {
  // The title above already says so when it is what the search found.
  const match = channel.matchTitle === now?.title ? undefined : matchText(channel, timeZone);
  if (match) return match;
  return (
    next &&
    t("Next at {time}: {title}", {
      time: formatClock(next.startMs, timeZone),
      title: next.title,
    })
  );
}
