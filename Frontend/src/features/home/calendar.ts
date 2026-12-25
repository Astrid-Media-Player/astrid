import type { CalendarEvent } from "../../bridge/types";

const pad = (value: number) => String(value).padStart(2, "0");

/** A calendar day and the entries a title screen asked the calendar to show. */
export interface CalendarTarget {
  /** Local calendar day (`YYYY-MM-DD`). */
  date: string;
  /** The episode entries to identify on that day, by `content_id`. */
  contentIDs: string[];
}

/** Keeps only the items whose title or episode title contains `search`
 * (case-insensitive). An empty search keeps everything. */
export function filterEvents(items: CalendarEvent[], search: string): CalendarEvent[] {
  const term = search.trim().toLowerCase();
  if (!term) return items;
  return items.filter((event) =>
    [event.title, event.episode_title ?? ""].join(" ").toLowerCase().includes(term),
  );
}

export function localDay(date: Date): string {
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
}

export function monthStart(month: string, offset = 0): Date {
  const year = Number(month.slice(0, 4));
  const number = Number(month.slice(5));
  return new Date(year, number - 1 + offset, 1, 12);
}

/** `YYYY-MM` shifted by `offset` months, wrapping across years. */
export function monthOffset(month: string, offset: number): string {
  const d = monthStart(month, offset);
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}`;
}

/** Monday first, with blank cells outside the requested month. */
export function monthCells(month: string): (string | null)[] {
  const first = monthStart(month);
  const last = monthStart(month, 1);
  last.setDate(0);
  const offset = (first.getDay() + 6) % 7;
  const count = last.getDate();
  return Array.from({ length: Math.ceil((offset + count) / 7) * 7 }, (_, index) => {
    const day = index - offset + 1;
    return day < 1 || day > count ? null : `${month}-${pad(day)}`;
  });
}

export function untilTomorrow(now: Date): number {
  const midnight = new Date(now);
  midnight.setHours(24, 0, 0, 0);
  return midnight.getTime() - now.getTime();
}
