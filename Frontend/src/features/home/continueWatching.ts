import type { CatalogCardPayload, HomeState } from "../../bridge/types";

// The same title can still belong to Watchlist, Recently Added or another
// shelf after a successful dismissal. Only the originating surface matters.
export function isInContinueWatching(page: HomeState, itemID: string): boolean {
  return page.rows.some(
    (row) =>
      row.sectionType === "continue_watching" && row.items.some((item) => item.id === itemID),
  );
}

/** The most recently watched Continue Watching card: the in-progress item with
 * the latest progress update, falling back to the row's first card when the
 * server sent no usable timestamps. */
export function mostRecentContinueWatchingItem(
  page: Pick<HomeState, "rows"> | undefined,
): CatalogCardPayload | undefined {
  const cards =
    page?.rows
      .filter((row) => row.sectionType === "continue_watching")
      .flatMap((row) => row.items) ?? [];
  if (cards.length === 0) return undefined;
  let latest: CatalogCardPayload | undefined;
  let latestTime = -Infinity;
  for (const card of cards) {
    const time = card.progressUpdatedAt ? Date.parse(card.progressUpdatedAt) : Number.NaN;
    if (Number.isFinite(time) && time > latestTime) {
      latest = card;
      latestTime = time;
    }
  }
  return latest ?? cards[0];
}
