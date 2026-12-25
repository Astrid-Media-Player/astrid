import { useEffect, useRef, useState } from "react";
import {
  Commands,
  type CalendarEvent,
  type CalendarMonth,
  type LibraryPayload,
} from "../../bridge/types";
import { Icon } from "../../components/common/Icon";
import { SegmentedControl } from "../../components/common/SegmentedControl";
import { Toast, ToastRegion } from "../../components/common/Toast";
import { Tooltip } from "../../components/common/Tooltip";
import { useBridge } from "../../app/BridgeContext";
import { useCommandState } from "../../hooks/useCommandState";
import { usePlaybackChangeRefresh } from "../../hooks/usePlaybackSurfaceRefresh";
import { useTitleChangeRefresh } from "../../hooks/useTitleChangeRefresh";
import { getLocale, t } from "../../i18n";
import type { ToastTone } from "../../components/common/Toast";
import {
  filterEvents,
  localDay,
  monthCells,
  monthOffset,
  monthStart,
  type CalendarTarget,
} from "./calendar";
import { useLocalDay } from "./useLocalDay";
import { artworkSource } from "../../utils/artworkSource";
import "./calendar.css";

const calendarLabels: Record<string, string> = {
  following: "Following",
  trending: "Trending",
  everything: "Everything",
  posters: "Posters",
  text: "Text",
  series_premiere: "Series premiere",
  season_premiere: "Season premiere",
  finale: "Finale",
  digital: "Digital",
  physical: "Physical",
};
const filters: [string, ...string[]] = ["following", "trending", "everything"];
const modes: [string, ...string[]] = ["posters", "text"];
/** How long a calendar entry stays highlighted after arriving from a title. */
export const CALENDAR_HIGHLIGHT_MS = 1600;

function usePreference(key: string, choices: [string, ...string[]], initial?: string) {
  const [value, setValue] = useState(() => {
    if (initial && choices.includes(initial)) return initial;
    try {
      const saved = localStorage.getItem(key);
      if (saved && choices.includes(saved)) return saved;
    } catch {
      /* Storage may be disabled. */
    }
    return choices[0];
  });
  return [
    value,
    (next: string) => {
      setValue(next);
      try {
        localStorage.setItem(key, next);
      } catch {
        /* Keep the in-memory choice. */
      }
    },
  ] as const;
}

type OpenTitle = (id: string) => void;

function scrollToCalendarElement(element: HTMLElement | undefined) {
  if (!element) return;
  const reducedMotion =
    typeof window.matchMedia === "function" &&
    window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  element.scrollIntoView?.({
    block: "nearest",
    inline: "nearest",
    behavior: reducedMotion ? "auto" : "smooth",
  });
}

export function CalendarScreen({
  libraries,
  openTitle,
  selected,
  library,
  target,
  onChange,
  onTargetHandled,
}: {
  libraries: LibraryPayload[];
  openTitle: OpenTitle;
  selected?: string;
  library?: string;
  target?: CalendarTarget;
  onChange: (month?: string, libraryID?: string) => void;
  onTargetHandled?: () => void;
}) {
  const today = useLocalDay();
  const current = today.day.slice(0, 7);
  const month = selected ?? current;
  const [filter, setFilter] = usePreference(
    "astrid.calendar.filter",
    filters,
    target ? "everything" : undefined,
  );
  const [mode, setMode] = usePreference("astrid.calendar.mode", modes);
  const [search, setSearch] = useState("");
  // Title navigation mounts a fresh calendar. Keep the day selected after
  // the shell consumes the one-off request, without changing saved filters.
  const [selectedDate] = useState(target?.date);
  const selectedDay = useRef<HTMLElement>(null);
  const [highlight, setHighlight] = useState(target);
  const handled = useRef(false);
  const libraryID = libraries.find((item) => item.id === library)?.id;
  const query = { month, filter, libraryID };
  const result = useCommandState<CalendarMonth>(
    Commands.calendarMonth,
    query,
    JSON.stringify([query, today]),
  );
  usePlaybackChangeRefresh(result.refresh);
  useTitleChangeRefresh(result.refresh);
  const bridge = useBridge();
  const events = result.data?.events ?? [];
  const days = new Map(events.map((day) => [day.date, filterEvents(day.items, search)]));
  const totalMatches = Array.from(days.values()).reduce((sum, items) => sum + items.length, 0);
  const hasAny = events.some((day) => day.items.length);
  const currentMonthMatches = search ? (days.get(month)?.length ?? 0) > 0 : false;
  const locale = getLocale();
  const weekday = new Intl.DateTimeFormat(locale, { weekday: "short" });

  useEffect(() => {
    if (!target || handled.current || !result.settled) return;
    handled.current = true;
    if (!result.error && selectedDay.current) {
      const entry = selectedDay.current.querySelector<HTMLElement>("[data-highlighted]");
      scrollToCalendarElement(entry ?? selectedDay.current);
      if (!entry) setHighlight(undefined);
    } else {
      setHighlight(undefined);
    }
    onTargetHandled?.();
  }, [target, result.settled, result.error, onTargetHandled]);

  useEffect(() => {
    if (!highlight || !result.settled) return;
    const timer = window.setTimeout(() => setHighlight(undefined), CALENDAR_HIGHLIGHT_MS);
    return () => window.clearTimeout(timer);
  }, [highlight, result.settled]);

  /** A transient notice shown when the viewer refreshes the calendar. */
  const [refreshNotice, setRefreshNotice] = useState<{
    message: string;
    tone: ToastTone;
  } | null>(null);
  const dismissRefresh = () => setRefreshNotice(null);

  const handleRefresh = async () => {
    setRefreshNotice({ message: t("Refreshing calendar…"), tone: "neutral" });
    try {
      await result.reload();
      setRefreshNotice({ message: t("Calendar refreshed"), tone: "success" });
    } catch {
      setRefreshNotice({ message: t("Couldn’t refresh the calendar"), tone: "error" });
    }
  };

  // month -> whether it has matches for the current search/filter/library.
  // Matches are query-specific, so the cache is reset whenever they change.
  const monthMatchCache = useRef<Map<string, boolean>>(new Map());
  useEffect(() => {
    monthMatchCache.current.clear();
  }, [search, filter, libraryID]);

  const scanning = useRef(false);

  /** Loads months outward from `month` until one has matches, then goes there. */
  const scanToMatch = async (): Promise<void> => {
    if (scanning.current) return;
    scanning.current = true;
    try {
      const limit = 12;
      for (let step = 1; step <= limit; step++) {
        for (const candidate of [monthOffset(month, step), monthOffset(month, -step)]) {
          if (monthMatchCache.current.has(candidate)) continue;
          try {
            const data = await bridge.send<CalendarMonth>(Commands.calendarMonth, {
              month: candidate,
              filter,
              libraryID,
            });
            const has = data.events.some((day) => filterEvents(day.items, search).length > 0);
            monthMatchCache.current.set(candidate, has);
            if (has) {
              onChange(candidate, libraryID);
              return;
            }
          } catch {
            monthMatchCache.current.set(candidate, false);
          }
        }
      }
    } finally {
      scanning.current = false;
    }
  };

  // When searching and the current month has loaded without matches, find the
  // nearest month that does and go there.
  useEffect(() => {
    if (!search || result.data === undefined || currentMonthMatches) return;
    void scanToMatch();
  }, [search, month, filter, libraryID, result.data, currentMonthMatches]);

  const move = (offset: number) => {
    const next = localDay(monthStart(month, offset)).slice(0, 7);
    onChange(next === current ? undefined : next, libraryID);
  };

  /** When searching, jumps between months that contain matches; scanning
   *  further in the chosen direction when no known match remains. */
  const goToMatchingMonth = async (direction: -1 | 1) => {
    const known = new Set<string>();
    for (const [m, has] of monthMatchCache.current) if (has) known.add(m);
    if (currentMonthMatches) known.add(month);
    const sorted = [...known].sort();
    const idx = sorted.indexOf(month);
    let candidate: string | undefined;
    if (direction === 1) {
      candidate = idx === -1 ? sorted.find((m) => m > month) : sorted[idx + 1];
    } else {
      const before = idx === -1 ? sorted.filter((m) => m < month) : sorted.slice(0, idx);
      candidate = before.length ? before[before.length - 1] : undefined;
    }
    if (candidate) {
      onChange(candidate, libraryID);
      return;
    }
    // No known match in that direction: scan further out.
    for (let step = 1; step <= 12; step++) {
      const probe = monthOffset(month, direction * step);
      if (monthMatchCache.current.has(probe)) continue;
      try {
        const data = await bridge.send<CalendarMonth>(Commands.calendarMonth, {
          month: probe,
          filter,
          libraryID,
        });
        const has = data.events.some((day) => filterEvents(day.items, search).length > 0);
        monthMatchCache.current.set(probe, has);
        if (has) {
          onChange(probe, libraryID);
          return;
        }
      } catch {
        monthMatchCache.current.set(probe, false);
      }
    }
  };

  const options = (values: string[]) =>
    values.map((value) => ({ value, label: t(calendarLabels[value] ?? value) }));

  return (
    <div className="astrid-page--scroll release-calendar">
      {refreshNotice ? (
        <ToastRegion>
          <Toast
            message={refreshNotice.message}
            tone={refreshNotice.tone}
            onDismiss={dismissRefresh}
            dismissAfter={3000}
          />
        </ToastRegion>
      ) : null}
      <header>
        <h2 className="astrid-page__title">{t("Calendar")}</h2>
        <SegmentedControl
          ariaLabel={t("Calendar filter")}
          options={options(filters)}
          value={filter}
          onChange={setFilter}
        />
        {libraries.length > 1 && (
          <select
            aria-label={t("All libraries")}
            value={libraryID ?? ""}
            onChange={(e) => onChange(selected, e.target.value || undefined)}
          >
            <option value="">{t("All libraries")}</option>
            {libraries.map((item) => (
              <option key={item.id} value={item.id}>
                {item.name}
              </option>
            ))}
          </select>
        )}
        <div className="astrid-search-field" role="search">
          <Icon name="search" size={16} className="astrid-search-field__icon" />
          <input
            className="astrid-search-field__input"
            type="search"
            placeholder={t("Search releases…")}
            aria-label={t("Search releases")}
            value={search}
            spellCheck={false}
            autoComplete="off"
            autoCorrect="off"
            onChange={(event) => setSearch(event.target.value)}
            onKeyDown={(event) => {
              if (event.key === "Escape") {
                event.preventDefault();
                setSearch("");
              }
            }}
          />
          {search ? (
            <Tooltip label={t("Clear search")}>
              <button
                type="button"
                className="astrid-search-field__clear"
                aria-label={t("Clear search")}
                onClick={() => setSearch("")}
              >
                <Icon name="close" size={12} />
              </button>
            </Tooltip>
          ) : null}
        </div>
        <Tooltip label={t("Refresh")}>
          <button type="button" aria-label={t("Refresh")} onClick={() => void handleRefresh()}>
            <Icon name="refresh" size={16} />
          </button>
        </Tooltip>
      </header>
      <header>
        <h3 aria-live="polite">
          {monthStart(month).toLocaleDateString(locale, { month: "long", year: "numeric" })}
        </h3>
        <button
          type="button"
          aria-label={t("Previous month")}
          onClick={() => {
            if (search) void goToMatchingMonth(-1);
            else move(-1);
          }}
        >
          <Icon name="chevronLeft" size={15} />
        </button>
        <button type="button" onClick={() => onChange(undefined, libraryID)}>
          {t("Today")}
        </button>
        <button
          type="button"
          aria-label={t("Next month")}
          onClick={() => {
            if (search) void goToMatchingMonth(1);
            else move(1);
          }}
        >
          <Icon name="chevronRight" size={15} />
        </button>
        <SegmentedControl
          ariaLabel={t("Calendar display")}
          options={options(modes)}
          value={mode}
          onChange={setMode}
        />
      </header>
      {result.error ? (
        <div role="alert">{t("Couldn’t load the calendar")}</div>
      ) : result.loading ? (
        <div role="status">{t("Loading…")}</div>
      ) : !hasAny ? (
        <div role="status">{t("Nothing scheduled this month")}</div>
      ) : search && totalMatches === 0 ? (
        <div role="status">{t("Nothing matches “{query}”.", { query: search })}</div>
      ) : null}
      <div className="release-grid">
        {Array.from({ length: 7 }, (_, i) => (
          <strong key={i}>{weekday.format(new Date(2024, 0, 1 + i))}</strong>
        ))}
        {monthCells(month).map((date, index) =>
          date ? (
            <section
              key={date}
              ref={date === selectedDate ? selectedDay : undefined}
              data-selected={date === selectedDate || undefined}
              aria-current={date === today.day ? "date" : undefined}
            >
              <time dateTime={date}>{Number(date.slice(-2))}</time>
              <div className={mode}>
                {days.get(date)?.map((event) => (
                  <Entry
                    key={event.content_id}
                    event={event}
                    posters={mode === "posters"}
                    highlighted={
                      date === selectedDate &&
                      Boolean(highlight?.contentIDs.includes(event.content_id))
                    }
                    openTitle={openTitle}
                  />
                ))}
              </div>
            </section>
          ) : (
            <div key={index + 7} />
          ),
        )}
      </div>
    </div>
  );
}

function Entry({
  event,
  posters,
  highlighted,
  openTitle,
}: {
  event: CalendarEvent;
  posters: boolean;
  highlighted: boolean;
  openTitle: OpenTitle;
}) {
  const id = event.type === "movie" ? event.content_id : (event.series_id ?? event.content_id);
  const [failed, setFailed] = useState<string>();
  const instant = Date.parse(event.air_at ?? "");
  const time = Number.isFinite(instant)
    ? new Date(instant).toLocaleTimeString(getLocale(), { hour: "numeric", minute: "2-digit" })
    : event.air_time && [event.air_time, event.air_timezone].filter(Boolean).join(" ");
  const episode = [
    event.season_number != null && `S${event.season_number}`,
    event.episode_number != null && `E${event.episode_number}`,
  ]
    .filter(Boolean)
    .join("");
  const badges = event.badges.filter((b) =>
    ["series_premiere", "season_premiere", "finale", "digital", "physical"].includes(b),
  );
  const label = [
    event.title,
    episode,
    event.episode_title,
    time,
    ...badges.map((b) => t(calendarLabels[b] ?? b)),
    event.watched && t("Watched"),
  ]
    .filter(Boolean)
    .join(" · ");
  return (
    <Tooltip label={label}>
      <button
        type="button"
        aria-label={label}
        onClick={() => openTitle(id)}
        className={event.watched ? "watched" : ""}
        data-highlighted={highlighted || undefined}
      >
        {posters && event.poster_url && failed !== event.poster_url ? (
          <img
            src={artworkSource(event.poster_url, "poster", event.content_id)}
            alt=""
            loading="lazy"
            onError={() => setFailed(event.poster_url)}
          />
        ) : (
          <span>{posters ? event.title : [event.title, episode].filter(Boolean).join(" · ")}</span>
        )}
        {event.watched && <Icon name="check" size={13} weight="bold" />}
      </button>
    </Tooltip>
  );
}
