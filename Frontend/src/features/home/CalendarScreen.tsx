import { prefersReducedMotion } from "../../utils/reducedMotion";
import { StateView } from "../../components/common/StateView";
import { SearchInput } from "../../components/forms/SearchInput";
import { Button } from "../../components/common/Button";
import { FilterToolbar } from "../../components/filters/FilterToolbar";
import { useEffect, useRef, useState } from "react";
import {
  Commands,
  type CalendarEvent,
  type CalendarMonth,
  type LibraryPayload,
} from "../../bridge/types";
import { Icon } from "../../components/common/Icon";
import { SegmentedControl } from "../../components/common/SegmentedControl";
import { showToast } from "../../components/common/toasts";
import { Tooltip } from "../../components/common/Tooltip";
import { useBridge } from "../../app/BridgeContext";
import { useCommandState } from "../../hooks/useCommandState";
import { usePlaybackChangeRefresh } from "../../hooks/usePlaybackSurfaceRefresh";
import { useTitleChangeRefresh } from "../../hooks/useTitleChangeRefresh";
import { formatDate, getLocale, t } from "../../i18n";
import {
  filterEvents,
  localDay,
  monthCells,
  monthOffset,
  monthStart,
  type CalendarTarget,
} from "./calendar";
import { useLocalDay } from "./useLocalDay";
import { useStoredChoice } from "../../hooks/useStoredChoice";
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

type OpenTitle = (id: string) => void;

function scrollToCalendarElement(element: HTMLElement | undefined) {
  if (!element) return;
  element.scrollIntoView?.({
    block: "nearest",
    inline: "nearest",
    behavior: prefersReducedMotion() ? "auto" : "smooth",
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
  const [filter, setFilter] = useStoredChoice(
    "astrid.calendar.filter",
    filters,
    target ? "everything" : undefined,
  );
  const [mode, setMode] = useStoredChoice("astrid.calendar.mode", modes);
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
  const monthLabel = new Intl.DateTimeFormat(locale, {
    month: "long",
    year: "numeric",
  }).formatToParts(monthStart(month));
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

  const refreshing = useRef(false);
  const handleRefresh = async () => {
    if (refreshing.current) return;
    if (!result.data) {
      // Initial-load errors have their own retry in the page.
      await result.reload();
      return;
    }
    refreshing.current = true;
    const operation = "calendar";
    showToast({
      message: t("Refreshing the calendar…"),
      tone: "progress",
      operation,
    });
    const refreshed = await result.refresh();
    refreshing.current = false;
    if (refreshed) {
      showToast({ message: t("The calendar has been refreshed."), tone: "success", operation });
    } else {
      showToast({
        message: t("Could not refresh the calendar."),
        tone: "error",
        operation,
        action: { label: t("Try again"), onSelect: () => void handleRefresh() },
      });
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
    showToast({
      message:
        direction === 1
          ? t("Nothing later matches “{query}”.", { query: search })
          : t("Nothing earlier matches “{query}”.", { query: search }),
      tone: "neutral",
    });
  };

  const clearLibrary = () => onChange(selected, undefined);
  const options = (values: string[]) =>
    values.map((value) => ({ value, label: t(calendarLabels[value] ?? value) }));

  return (
    <div className="astrid-page--scroll release-calendar">
      <h1 className="astrid-visually-hidden">{t("Calendar")}</h1>
      <FilterToolbar
        label={t("Calendar filters")}
        leading={
          <div className="release-calendar__month">
            <h2 aria-live="polite">
              {monthLabel.map((part, index) =>
                part.type === "year" ? <span key={index}>{part.value}</span> : part.value,
              )}
            </h2>
            <div className="release-calendar__steps">
              <Button
                variant="subtle"
                icon="chevronLeft"
                aria-label={t("Previous month")}
                onClick={() => {
                  if (search) void goToMatchingMonth(-1);
                  else move(-1);
                }}
              />
              <Button variant="subtle" onClick={() => onChange(undefined, libraryID)}>
                {t("Today")}
              </Button>
              <Button
                variant="subtle"
                icon="chevronRight"
                aria-label={t("Next month")}
                onClick={() => {
                  if (search) void goToMatchingMonth(1);
                  else move(1);
                }}
              />
            </div>
          </div>
        }
        moreFilters={
          libraries.length > 1
            ? [
                {
                  id: "library",
                  label: t("Library"),
                  value: libraryID,
                  options: libraries.map((item) => ({ value: item.id, label: item.name })),
                  anyLabel: t("All Libraries"),
                  onChange: (id) => onChange(selected, id),
                },
              ]
            : []
        }
        viewOptions={{
          title: t("Calendar options"),
          label: t(calendarLabels[filter] ?? filter),
          icon: "player",
          beforeFields: (
            <div className="release-calendar__scope">
              <span>{t("Show")}</span>
              <SegmentedControl
                ariaLabel={t("Calendar filter")}
                options={options(filters)}
                value={filter}
                onChange={setFilter}
              />
            </div>
          ),
          afterFields: (close) => (
            <>
              <div className="release-calendar__display">
                <span>{t("Display")}</span>
                <SegmentedControl
                  ariaLabel={t("Calendar display")}
                  options={options(modes)}
                  value={mode}
                  onChange={setMode}
                />
              </div>
              <div className="release-calendar__refresh">
                <Button
                  variant="subtle"
                  size="sm"
                  icon="refresh"
                  onClick={() => {
                    close();
                    void handleRefresh();
                  }}
                >
                  {t("Refresh")}
                </Button>
              </div>
            </>
          ),
        }}
      >
        <SearchInput
          label={t("Search releases")}
          placeholder={t("Search releases…")}
          value={search}
          onChange={setSearch}
          clearsOnEscape
        />
      </FilterToolbar>
      {result.error ? (
        <StateView
          compact
          icon="warningCircle"
          title={t("Couldn’t load the calendar")}
          detail={result.error.message}
          retry={() => void result.reload()}
        />
      ) : !result.settled ? (
        <div role="status">{result.loading ? t("Loading…") : null}</div>
      ) : !hasAny ? (
        <div role="status" className="release-calendar__empty">
          {libraryID
            ? t("Nothing scheduled this month in this library")
            : t("Nothing scheduled this month")}
          {libraryID ? (
            <Button size="sm" onClick={clearLibrary}>
              {t("Show all libraries")}
            </Button>
          ) : null}
        </div>
      ) : search && totalMatches === 0 ? (
        <div role="status">{t("Nothing matches “{query}”.", { query: search })}</div>
      ) : null}
      <div className="release-grid">
        {Array.from({ length: 7 }, (_, i) => (
          <strong key={i} aria-hidden="true">
            {weekday.format(new Date(2024, 0, 1 + i))}
          </strong>
        ))}
        {monthCells(month).map((date, index) =>
          date ? (
            <section
              key={date}
              role="group"
              aria-label={formatDate(date, { weekday: "long", month: "long", day: "numeric" })}
              ref={date === selectedDate ? selectedDay : undefined}
              data-selected={date === selectedDate || undefined}
              aria-current={date === today.day ? "date" : undefined}
            >
              <time dateTime={date} aria-hidden="true">
                {Number(date.slice(-2))}
              </time>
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
          <span>
            {event.title}
            {!posters && episode && <small>{episode}</small>}
          </span>
        )}
        {event.watched && <Icon name="check" size={13} />}
      </button>
    </Tooltip>
  );
}
