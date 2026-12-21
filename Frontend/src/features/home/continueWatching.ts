import type { HomeState } from "../../bridge/types";

// The same title can still belong to Watchlist, Recently Added or another
// shelf after a successful dismissal. Only the originating surface matters.
export function isInContinueWatching(page: HomeState, itemID: string): boolean {
  return page.rows.some(
    (row) =>
      row.sectionType === "continue_watching" && row.items.some((item) => item.id === itemID),
  );
}
