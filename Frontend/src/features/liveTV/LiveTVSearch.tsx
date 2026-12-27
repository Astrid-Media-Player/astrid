// What Astrid's own search finds on Live TV: channels by name or number, and by
// what is on them now or comes on within the day.
import { type ReactNode, useEffect, useState } from "react";
import { Commands, type LiveTVItem, type LiveTVOnNow, type SearchScope } from "../../bridge/types";
import { Button } from "../../components/common/Button";
import { t } from "../../i18n";
import { ChannelLogo, ChannelName } from "./ChannelLogo";
import { LiveTVCard, matchText } from "./LiveTVCard";
import { nextProgramChange, programTitle } from "./liveTVText";
import { type LiveTVNotice, useChannelActions } from "./useChannelActions";
import { useLiveTVList, useServerNow } from "./useLiveTVList";
import "./liveTV.css";

/** Channels are neither films, series nor episodes: a search kept to one of those leaves them out. */
export function searchesLiveTV(scope?: SearchScope, genre?: string): boolean {
  return !genre && (!scope || ["all", "video", "video_with_episodes"].includes(scope));
}

export interface LiveTVMatches {
  items: LiveTVItem[];
  total: number;
  /** The server has said all it can: nothing found means nothing there. */
  settled: boolean;
  /** The first answer is due any moment. Results wait for it, so none jump. */
  isDue?: boolean;
  clockOffsetMs?: number;
  timeZone?: string;
  /** Brings in more of what was found; absent once all of it is on show. */
  showMore?: () => void;
  isLoadingMore?: boolean;
}

/** How many more channels each "Show more" brings in. */
const MORE_CHANNELS = 48;

/** Longer than this and the catalogue's results are shown without it. */
const FIRST_ANSWER_MS = 600;

const NOTHING: LiveTVMatches = { items: [], total: 0, settled: true };

interface SearchProps {
  query: string;
  limit: number;
  children: (matches: LiveTVMatches) => ReactNode;
}

/** Searches Live TV beside the catalogue. A search it cannot answer finds nothing. */
export function LiveTVSearch({ enabled, ...props }: SearchProps & { enabled: boolean }) {
  return enabled ? <EnabledSearch key={props.query} {...props} /> : props.children(NOTHING);
}

function EnabledSearch({ query, limit, children }: SearchProps) {
  // A few beside the titles at first. Asking for more turns to whole pages.
  const [isLong, setIsLong] = useState(false);
  const [isLoadingMore, setIsLoadingMore] = useState(false);
  const list = useLiveTVList<LiveTVItem, LiveTVOnNow>({
    command: Commands.liveTVOnNow,
    query: { search: query },
    listKey: query,
    pageSize: isLong ? MORE_CHANNELS : limit,
    field: "items",
    isMoving: true,
    nextChangeMs: ({ items }) => nextProgramChange(items),
  });
  const [isLate, setIsLate] = useState(false);
  useEffect(() => {
    const timer = window.setTimeout(() => setIsLate(true), FIRST_ANSWER_MS);
    return () => window.clearTimeout(timer);
  }, []);
  const page = list.data?.page;
  if (!page) {
    const settled = list.error !== undefined;
    return children({ ...NOTHING, settled, isDue: !settled && !isLate });
  }
  const showMore = () => {
    if (!isLong) return setIsLong(true);
    setIsLoadingMore(true);
    void list.loadMore().finally(() => setIsLoadingMore(false));
  };
  return children({
    items: list.rows,
    total: page.total,
    settled: list.rows.length > 0 || !page.isPartial,
    clockOffsetMs: page.clockOffsetMs,
    timeZone: page.timeZone,
    showMore: page.hasMore ? showMore : undefined,
    isLoadingMore: isLoadingMore || !list.settled,
  });
}

/** The channels found, as the Live TV page draws them. */
export function LiveTVSearchGroup({
  matches,
  openTitle,
  onNotice,
}: {
  matches: LiveTVMatches;
  openTitle: (itemID: string) => void;
  onNotice?: LiveTVNotice;
}) {
  const { items, clockOffsetMs, timeZone, showMore, isLoadingMore } = matches;
  const nowMs = useServerNow(clockOffsetMs);
  const { actionsFor, withFavorite, dialog } = useChannelActions({
    nowMs,
    timeZone,
    openTitle,
    onNotice,
  });
  if (items.length === 0) return null;
  // Up and down go through every channel, not only the ones this search found.
  const actions = actionsFor({});
  return (
    <section className="astrid-search__group" aria-label={t("Live TV")}>
      <div className="astrid-row__header">
        <h3 className="astrid-search__group-title">{t("Live TV")}</h3>
        {showMore ? (
          <Button
            type="button"
            variant="subtle"
            size="sm"
            disabled={isLoadingMore}
            onClick={showMore}
          >
            {t("Show more")}
          </Button>
        ) : null}
      </div>
      <div className="astrid-live-grid">
        {items.map((item) => (
          <LiveTVCard
            key={item.channel.id}
            item={withFavorite(item)}
            nowMs={nowMs}
            timeZone={timeZone}
            actions={actions}
          />
        ))}
      </div>
      {dialog}
    </section>
  );
}

/** The channels found, as rows of the quick results. */
export function LiveTVQuickRows({
  matches,
  onPick,
  onNotice,
}: {
  matches: LiveTVMatches;
  /** The panel closes before the channel opens. */
  onPick: () => void;
  onNotice?: LiveTVNotice;
}) {
  const { actionsFor } = useChannelActions({ nowMs: 0, openTitle: () => {}, onNotice });
  if (matches.items.length === 0) return null;
  const { watch } = actionsFor({});
  return (
    <>
      <h3>{t("Live TV")}</h3>
      {matches.items.map(({ channel, now }) => (
        <div className="quick-row" key={channel.id}>
          <button
            type="button"
            className="astrid-menu-item"
            disabled={!channel.isPlayable}
            onClick={() => {
              onPick();
              watch(channel.id);
            }}
          >
            <ChannelLogo channel={channel} size="sm" />
            <span className="quick-copy">
              <strong>
                <ChannelName channel={channel} />
              </strong>
              <small>
                {!channel.isPlayable
                  ? t("Your server can't play this")
                  : (matchText(channel, matches.timeZone) ??
                    (now ? programTitle(now) : t("Nothing on right now")))}
              </small>
            </span>
          </button>
        </div>
      ))}
    </>
  );
}
