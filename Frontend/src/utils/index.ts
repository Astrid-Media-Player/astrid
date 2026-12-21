import { getLocale } from "../i18n";

/** Joins truthy class names. A tiny, dependency-free substitute for classnames. */
export function cn(...parts: Array<string | false | null | undefined>): string {
  return parts.filter(Boolean).join(" ");
}

/** Formats seconds as `h:mm:ss` (or `m:ss`), for the player scrubber. */
export function formatTime(totalSeconds: number): string {
  if (!Number.isFinite(totalSeconds) || totalSeconds < 0) {
    return "0:00";
  }
  const rounded = Math.floor(totalSeconds);
  const hours = Math.floor(rounded / 3600);
  const minutes = Math.floor((rounded % 3600) / 60);
  const seconds = rounded % 60;
  const mm = String(minutes).padStart(hours > 0 ? 2 : 1, "0");
  const ss = String(seconds).padStart(2, "0");
  return hours > 0 ? `${hours}:${mm}:${ss}` : `${mm}:${ss}`;
}

/** Formats a wall-clock finish time as a short time in the active locale,
 * matching the player header. */
export function formatClockTime(date: Date): string {
  const format = typeof document === "undefined" ? undefined : document.documentElement.dataset.timeFormat;
  const hourCycle = format === "24h" ? "h23" : format === "12h" ? "h12" : undefined;
  return date.toLocaleTimeString(getLocale(), { hour: "numeric", minute: "2-digit", hourCycle });
}
