import type { CatalogGridState } from "../../bridge/types";
import { formatCount, t } from "../../i18n";

export function libraryCountLabel(state?: CatalogGridState): string | undefined {
  if (state?.loading !== "loaded") return undefined;
  const count = state.totalExact ? state.total : state.items.length;
  const lowerBound = !state.totalExact && state.hasMore;
  if (lowerBound && !count) return undefined;
  return t(count === 1 && !lowerBound ? "1 title" : "{count} titles", {
    count: formatCount(count) + (lowerBound ? "+" : ""),
  });
}

export function canContinueLibrary(state: CatalogGridState): boolean {
  return (
    state.loading === "loaded" &&
    !state.isLoadingMore &&
    state.hasMore &&
    (!state.totalExact || state.items.length < state.total)
  );
}
