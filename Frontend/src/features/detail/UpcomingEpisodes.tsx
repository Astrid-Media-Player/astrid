import { useEffect, useState } from "react";
import { useBridge } from "../../app/BridgeContext";
import { Commands, type CalendarMonth } from "../../bridge/types";
import { Icon } from "../../components/common/Icon";
import { formatCount, formatDate, t } from "../../i18n";
import { monthOffset } from "../home/calendar";
import { useLocalDay } from "../home/useLocalDay";

export function nextAiring(calendar: CalendarMonth, seriesID: string, today: string) {
  let next: CalendarMonth["events"][number] | undefined;
  for (const { date, items } of calendar.events) {
    if (date < today || (next && date >= next.date) || !formatDate(date)) continue;
    const episodes = items.filter(
      (item) => item.type === "episode" && item.series_id === seriesID && !item.watched,
    );
    if (episodes.length) next = { date, items: episodes };
  }
  return next;
}

export function UpcomingEpisodes({ seriesID }: { seriesID: string }) {
  const bridge = useBridge();
  const { day, zone } = useLocalDay();
  const [airing, setAiring] = useState<ReturnType<typeof nextAiring>>();

  useEffect(() => {
    let cancelled = false;
    setAiring(undefined);
    async function load() {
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
          setAiring(next);
          return;
        }
      }
    }
    // Calendar availability should never block playback or replace title details.
    void load().catch(() => {
      if (!cancelled) setAiring(undefined);
    });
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
  return (
    <p className="astrid-detail__upcoming">
      <Icon name="calendar" size={16} />
      <span>{[label, number, date].filter(Boolean).join(" · ")}</span>
    </p>
  );
}
