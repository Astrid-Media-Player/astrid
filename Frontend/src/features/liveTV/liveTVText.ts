import type {
  LiveTVFilter,
  LiveTVGuideCell,
  LiveTVItem,
  LiveTVProgram,
  LiveTVState,
} from "../../bridge/types";
import { formatClock, getLocale, t } from "../../i18n";

export const HALF_HOUR_MS = 30 * 60_000;
export const DAY_MS = 24 * 60 * 60_000;
/** The server keeps each channel's timeline this far back and ahead. */
export const GUIDE_PAST_MS = 2 * DAY_MS;
export const GUIDE_FUTURE_MS = 14 * DAY_MS;

export function timeRange(startMs: number, endMs: number, timeZone?: string): string {
  return `${formatClock(startMs, timeZone)} – ${formatClock(endMs, timeZone)}`;
}

/** "12 min left", or nothing once the programme has run out. */
export function timeLeft(endMs: number, nowMs: number): string | undefined {
  const minutes = Math.ceil((endMs - nowMs) / 60_000);
  if (minutes <= 0) return undefined;
  if (minutes < 60) return t("{minutes} min left", { minutes });
  const hours = Math.floor(minutes / 60);
  const rest = minutes % 60;
  return rest === 0
    ? t("{hours} h left", { hours })
    : t("{hours} h {minutes} min left", { hours, minutes: rest });
}

export function progressThrough(startMs: number, endMs: number, nowMs: number): number {
  if (endMs <= startMs) return 0;
  return Math.min(1, Math.max(0, (nowMs - startMs) / (endMs - startMs)));
}

/** When the first of these channels next changes by itself. */
export function nextProgramChange(items: LiveTVItem[]): number | undefined {
  const changes = items.flatMap(({ now, next }) => now?.endMs ?? next?.startMs ?? []);
  return changes.length > 0 ? Math.min(...changes) : undefined;
}

/** The calendar day an instant falls on in a zone, as YYYY-MM-DD. */
export function dayOf(ms: number, timeZone?: string): string {
  return new Date(ms).toLocaleDateString("en-CA", { timeZone });
}

export function dayLabel(ms: number, nowMs: number, timeZone?: string): string {
  const day = dayOf(ms, timeZone);
  if (day === dayOf(nowMs, timeZone)) return t("Today");
  if (day === dayOf(nowMs + DAY_MS, timeZone)) return t("Tomorrow");
  if (day === dayOf(nowMs - DAY_MS, timeZone)) return t("Yesterday");
  return new Date(ms).toLocaleDateString(getLocale(), {
    weekday: "long",
    day: "numeric",
    month: "short",
    timeZone,
  });
}

/** Where the guide opens: the half hour that holds this instant. */
export function guideStart(ms: number): number {
  return Math.floor(ms / HALF_HOUR_MS) * HALF_HOUR_MS;
}

/** What a programme is called; one no guide lists has no name of its own. */
export function programTitle(program: LiveTVProgram): string {
  return program.isUnlisted ? t("No programme information") : program.title;
}

/** The word a guide sets beside a programme shown live or for the first time. */
export function programBadge(program: LiveTVProgram): string | undefined {
  if (program.isLiveBroadcast) return t("Live");
  return program.isNew ? t("New") : undefined;
}

export function cellTitle(cell: LiveTVGuideCell): string {
  if (cell.kind === "block") {
    return cell.count === 1
      ? t("1 short programme")
      : t("{count} short programmes", { count: cell.count ?? 0 });
  }
  return cell.program ? programTitle(cell.program) : t("Nothing scheduled");
}

/** The kinds the server names, in the order the filter lists them. */
export function programKinds(): { value: string; label: string }[] {
  return [
    { value: "movie", label: t("Films") },
    { value: "series", label: t("Series") },
    { value: "sports", label: t("Sport") },
    { value: "news", label: t("News") },
    { value: "documentary", label: t("Documentaries") },
    { value: "kids", label: t("Children") },
    { value: "music", label: t("Music") },
    { value: "shopping", label: t("Shopping") },
  ];
}

/** The one value the channel picker works with for a list of channels. */
export function sourceValue(filter: LiveTVFilter): string {
  if (filter.favoritesOnly) return "favorites";
  if (filter.collectionID) return `collection:${filter.collectionID}`;
  if (filter.group) return `group:${filter.group}`;
  return "all";
}

export function sourceFilter(
  value: string,
): Pick<LiveTVFilter, "favoritesOnly" | "collectionID" | "group"> {
  if (value === "favorites") return { favoritesOnly: true };
  if (value.startsWith("collection:")) return { collectionID: value.slice("collection:".length) };
  if (value.startsWith("group:")) return { group: value.slice("group:".length) };
  return {};
}

export function unavailableDetail(availability: LiveTVState["availability"] | undefined): string {
  switch (availability) {
    case "disabled":
      return t(
        "Live TV is turned off on this server. If you'd expect to watch it, ask your server admin to enable it for you.",
      );
    case "notConfigured":
      return t("Live TV isn't set up on this server. Ask your server admin to add channels.");
    case "notAllowed":
      return t("Live TV is turned on for this server, but this profile has no channels to watch.");
    case "unsupported":
      return t("This server doesn't offer Live TV. Update your server to watch channels here.");
    default:
      return t(
        "Astrid couldn't check whether Live TV is available on this server. Check that the server is reachable, then try again.",
      );
  }
}
