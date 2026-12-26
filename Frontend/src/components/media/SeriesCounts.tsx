// Series card subtitles: a show's poster says how many seasons it has ("1
// season", "2 seasons") under its title, where a film shows its year. The
// season count comes from the library season list (the card itself carries no
// counts), fetched natively through `catalog.seriesCounts` and cached here for
// the session.
import { useEffect, useSyncExternalStore } from "react";
import { createItemStore } from "./itemStore";
import type { CatalogCardPayload } from "../../bridge/types";
import { useBridge } from "../../app/BridgeContext";
import { Commands } from "../../bridge/types";
import { t } from "../../i18n";

export interface SeriesCounts {
  seasonCount: number;
  episodeCount: number;
}

type CountsMap = Record<string, SeriesCounts>;

/** Module-level cache with subscribers, so every card showing a series updates
 * once its counts land, without reloading the page. */
const counts = createItemStore<SeriesCounts>();
const listeners = new Set<() => void>();
const requested = new Set<string>();
let generation = 0;
const currentGeneration = () => generation;

function subscribe(listener: () => void) {
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
  };
}

/** Keep the last label while visible cards reload. Offscreen rows reload on mount. */
export function invalidateSeriesCounts(): void {
  generation++;
  requested.clear();
  notify();
}

function notify() {
  for (const listener of listeners) listener();
}

/** The cached counts for a series, if known. */
export function cachedSeriesCounts(seriesID: string): SeriesCounts | undefined {
  return counts.get(seriesID);
}

/** Stores counts answered by the bridge (exported for tests). */
export function mergeSeriesCounts(next: CountsMap): void {
  for (const [id, value] of Object.entries(next)) {
    const existing = counts.get(id);
    if (
      !existing ||
      existing.seasonCount !== value.seasonCount ||
      existing.episodeCount !== value.episodeCount
    ) {
      counts.set(id, value);
    }
  }
}

/** Clears the cache (for tests and a profile change). */
export function resetSeriesCounts(): void {
  counts.clear();
  invalidateSeriesCounts();
}

/** Fetch each series once per catalog revision, shared across all mounted rows. */
export async function loadSeriesCounts(
  cards: CatalogCardPayload[],
  read: (ids: string[]) => Promise<{ counts: CountsMap }>,
): Promise<void> {
  const revision = generation;
  const ids = new Set(cards.filter((card) => card.kind === "series").map((card) => card.id));
  const missing = [...ids].filter((id) => !requested.has(id));
  if (!missing.length) return;
  for (const id of missing) requested.add(id);
  try {
    const result = await read(missing);
    if (revision !== generation) return;
    for (const id of missing) if (!result.counts[id]) requested.delete(id);
    mergeSeriesCounts(result.counts);
  } catch {
    if (revision === generation) {
      for (const id of missing) requested.delete(id);
    }
  }
}

export function useSeriesCounts(cards: CatalogCardPayload[]): void {
  const bridge = useBridge();
  const revision = useSyncExternalStore(subscribe, currentGeneration, currentGeneration);
  useEffect(() => {
    void loadSeriesCounts(cards, (seriesIDs) => bridge.send(Commands.seriesCounts, { seriesIDs }));
  }, [bridge, cards, revision]);
}

/** The known season count of a series card, when the counts have landed. */
function useSeriesSeasonCount(card: CatalogCardPayload): number | undefined {
  const value = counts.useItem(card.kind === "series" ? card.id : undefined);
  if (!value || value.seasonCount <= 0) return undefined;
  return value.seasonCount;
}

/** "1 season" / "N seasons". */
function formatSeasonCount(seasonCount: number): string {
  return t(seasonCount === 1 ? "1 season" : "{count} seasons", { count: seasonCount });
}

/** The subtitle a poster card shows for a series: "1 season" / "2 seasons",
 * or undefined so the poster can fall back to the year. */
export function useSeriesSubtitle(card: CatalogCardPayload): string | undefined {
  const seasonCount = useSeriesSeasonCount(card);
  return seasonCount === undefined ? undefined : formatSeasonCount(seasonCount);
}
