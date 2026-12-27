import { formatCount, formatDate, getLocale, t } from "../../i18n";
import { localDay } from "../home/calendar";

export function duration(seconds: number): string {
  const minutes = Math.round(seconds / 60);
  if (minutes < 1) return seconds > 0 ? t("Under a minute") : t("{minutes} min", { minutes: 0 });
  if (minutes < 60) return t("{minutes} min", { minutes });
  const hours = formatCount(Math.floor(minutes / 60));
  const remaining = minutes % 60;
  return remaining === 0
    ? t("{hours}h", { hours })
    : t("{hours}h {minutes}m", { hours, minutes: remaining });
}

export const episodeCount = (count: number) =>
  t("{count, plural, one {# episode} other {# episodes}}", { count: formatCount(count) });
export const dayCount = (count: number) =>
  t("{count, plural, one {# day} other {# days}}", { count: formatCount(count) });

export function monthName(month: number, style: "long" | "short"): string {
  return new Date(2024, month - 1, 1).toLocaleDateString(getLocale(), { month: style });
}

export function weekdayName(weekday: number): string {
  // 1 January 2024 was a Monday, ISO weekday 1.
  return new Date(2024, 0, weekday).toLocaleDateString(getLocale(), { weekday: "long" });
}

/** The local date of an instant, or empty when it is not one. */
export function instantDay(instant: string | undefined): string {
  const date = new Date(instant ?? "");
  return Number.isNaN(date.getTime()) ? "" : formatDate(localDay(date));
}

export const prefersReducedMotion = () =>
  window.matchMedia?.("(prefers-reduced-motion: reduce)").matches ?? false;
