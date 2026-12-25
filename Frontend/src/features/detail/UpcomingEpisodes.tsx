import { useEffect, useState } from "react";
import { useBridge } from "../../app/BridgeContext";
import { Commands, type CalendarMonth } from "../../bridge/types";
import { Icon } from "../../components/common/Icon";
import { formatCount, formatDate, t } from "../../i18n";
import { monthOffset, type CalendarTarget } from "../home/calendar";
import { useLocalDay } from "../home/useLocalDay";

type Airing = CalendarMonth["events"][number];

export function nextAiring(calendar: CalendarMonth, seriesID: string, today: string) {
  let next: Airing | undefined;
  for (const { date, items } of calendar.events) {
    if (date < today || (next && date >= next.date) || !formatDate(date)) continue;
    const episodes = items.filter(
      (item) => item.type === "episode" && item.series_id === seriesID && !item.watched,
    );
    if (episodes.length) next = { date, items: episodes };
  }
  return next;
}

/** The calendar day and entries the title screen's upcoming line points at. */
export function calendarTargetForAiring(airing: Airing): CalendarTarget {
  return {
    date: airing.date,
    contentIDs: [...new Set(airing.items.map((item) => item.content_id))],
  };
}

function sameAiring(left: Airing | undefined, right: Airing): boolean {
  if (!left || left.date !== right.date || left.items.length !== right.items.length) return false;
  if (left.items.length === 1) {
    const [episode] = left.items;
    const [other] = right.items;
    if (
      episode?.season_number !== other?.season_number ||
      episode?.episode_number !== other?.episode_number
    ) {
      return false;
    }
  }
  return left.items.every((item, index) => item.content_id === right.items[index]?.content_id);
}

export function UpcomingEpisodes({
  seriesID,
  onOpenCalendar,
}: {
  seriesID: string;
  onOpenCalendar?: (target: CalendarTarget) => void;
}) {
  const bridge = useBridge();
  const { day, zone } = useLocalDay();
  const [stored, setStored] = useState<{ seriesID: string; airing?: Airing }>({ seriesID });
  const airing =
    stored.seriesID === seriesID && stored.airing && stored.airing.date >= day
      ? stored.airing
      : undefined;

  useEffect(() => {
    let cancelled = false;
    async function load() {
      if (cancelled) return;
      const current = day.slice(0, 7);
      // Cross month boundaries without scanning the entire release calendar.
      for (const month of [current, monthOffset(current, 1)]) {
        const calendar = await bridge.send<CalendarMonth>(Commands.calendarMonth, {
          month,
          filter: "everything",
        });
        if (cancelled) return;
        const next = nextAiring(calendar, seriesID, day);
        if (next) {
          setStored((previous) =>
            previous.seriesID === seriesID && sameAiring(previous.airing, next)
              ? previous
              : { seriesID, airing: next },
          );
          return;
        }
      }
      // Both months answered without an upcoming episode: clear any older
      // airing (for example, the episode that has just passed).
      if (!cancelled) {
        setStored((previous) =>
          previous.seriesID === seriesID && previous.airing === undefined ? previous : { seriesID },
        );
      }
    }
    // Let a discarded effect clean up before sending its first request.
    // Calendar availability should never block playback or replace title details.
    void Promise.resolve()
      .then(load)
      .catch(() => {});
    return () => {
      cancelled = true;
    };
  }, [bridge, seriesID, day, zone]);

  const episode = airing?.items[0];
  if (!airing || !episode) return null;
  const date =
    airing.date === day
      ? t("Today")
      : formatDate(airing.date, { weekday: "short", month: "short", day: "numeric" });
  const label =
    airing.items.length > 1
      ? t("{count} new episodes", { count: formatCount(airing.items.length) })
      : t("New episode");
  const number =
    airing.items.length === 1 && episode.season_number != null && episode.episode_number != null
      ? t("S{season} E{episode}", {
          season: episode.season_number,
          episode: episode.episode_number,
        })
      : "";
  const contents = (
    <>
      <Icon name="calendar" size={16} />
      <span>{[label, number, date].filter(Boolean).join(" · ")}</span>
    </>
  );
  return onOpenCalendar ? (
    <button
      type="button"
      className="astrid-detail__upcoming"
      onClick={() => onOpenCalendar(calendarTargetForAiring(airing))}
    >
      {contents}
    </button>
  ) : (
    <p className="astrid-detail__upcoming">{contents}</p>
  );
}
