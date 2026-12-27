// Library filtering primitives.
//
// A library's title grid carries a small list of filter criteria. Each
// criterion names the server filter it maps to (`genre` today) and its value;
// adding another criterion means extending the `LibraryFilter` union and the
// native query mapping, while the route state, chips, clearing and cache keys
// keep working unchanged.
import type { LibraryFilterPayload, LibrarySortPayload } from "../../bridge/types";
import { t } from "../../i18n";

export type LibraryFilter = LibraryFilterPayload;
export type LibrarySort = LibrarySortPayload;

/** The default library order matches Silo's default for a query-source
 * library browse: title order, A to Z. */
export const DEFAULT_LIBRARY_SORT: LibrarySort = { field: "title", order: "asc" };

export interface LibrarySortOption {
  id: string;
  label: string;
  sort: LibrarySort;
}

export const LIBRARY_SORT_OPTIONS: readonly LibrarySortOption[] = [
  { id: "title:asc", label: "Title A–Z", sort: { field: "title", order: "asc" } },
  { id: "title:desc", label: "Title Z–A", sort: { field: "title", order: "desc" } },
  { id: "added_at:desc", label: "Recently Added", sort: { field: "added_at", order: "desc" } },
  { id: "progress:desc", label: "Progress", sort: { field: "progress", order: "desc" } },
  { id: "plays:desc", label: "Plays", sort: { field: "plays", order: "desc" } },
];

/** Canonical library sort: only the supported sorts and orders survive. */
export function normalizeLibrarySort(sort?: LibrarySortPayload | null): LibrarySort {
  if (sort?.field === "title") {
    return { field: "title", order: sort.order === "desc" ? "desc" : "asc" };
  }
  if (sort?.field === "added_at" || sort?.field === "progress" || sort?.field === "plays") {
    return { field: sort.field, order: sort.order === "asc" ? "asc" : "desc" };
  }
  return DEFAULT_LIBRARY_SORT;
}

export function librarySortID(sort?: LibrarySortPayload | null): string {
  const normalized = normalizeLibrarySort(sort);
  return `${normalized.field}:${normalized.order}`;
}

export function librarySortFromID(id: string): LibrarySort {
  const option = LIBRARY_SORT_OPTIONS.find((candidate) => candidate.id === id);
  return option?.sort ?? DEFAULT_LIBRARY_SORT;
}

export function librarySortKey(sort?: LibrarySortPayload | null): string {
  return librarySortID(sort);
}

/** Whether the library order is alphabetical title order (ascending or
 * descending), the only order whose list positions support a letter index. */
export function isTitleLibrarySort(sort?: LibrarySortPayload | null): boolean {
  return normalizeLibrarySort(sort).field === "title";
}

/** Stable identity for one applied criterion. */
export function libraryFilterID(filter: LibraryFilter): string {
  return `${filter.kind}:${filter.value}`;
}

export function sameLibraryFilter(a: LibraryFilter, b: LibraryFilter): boolean {
  return a.kind === b.kind && a.value === b.value;
}

/**
 * Canonical list of criteria: empty values are dropped, one criterion per
 * kind (the latest wins), and an empty selection becomes `undefined` so an
 * unfiltered route and a cleared route are the same state.
 */
export function normalizeLibraryFilters(
  filters?: readonly LibraryFilter[] | null,
): LibraryFilter[] | undefined {
  if (!filters?.length) return undefined;
  const byKind = new Map<LibraryFilter["kind"], LibraryFilter>();
  for (const filter of filters) {
    if (!filter.value.trim()) continue;
    byKind.set(filter.kind, { kind: filter.kind, value: filter.value });
  }
  const normalized = [...byKind.values()];
  return normalized.length > 0 ? normalized : undefined;
}

export function genreFilter(genre: string): LibraryFilter {
  return { kind: "genre", value: genre };
}

/** Sets or replaces the genre criterion; an empty genre clears it. */
export function withGenreSelection(
  filters: readonly LibraryFilter[] | undefined,
  genre: string,
): LibraryFilter[] | undefined {
  const rest = (filters ?? []).filter((filter) => filter.kind !== "genre");
  if (!genre.trim()) return normalizeLibraryFilters(rest);
  return normalizeLibraryFilters([...rest, genreFilter(genre)]);
}

export function removeLibraryFilter(
  filters: readonly LibraryFilter[] | undefined,
  target: LibraryFilter,
): LibraryFilter[] | undefined {
  return normalizeLibraryFilters(
    (filters ?? []).filter((filter) => !sameLibraryFilter(filter, target)),
  );
}

/** Stable key for native model caches and command state. */
export function libraryFilterKey(filters?: readonly LibraryFilter[] | null): string {
  const normalized = normalizeLibraryFilters(filters);
  if (!normalized) return "";
  return normalized.map(libraryFilterID).sort().join("|");
}

/** The `library.browse` bridge payload for a library, its filters and order. */
export function libraryBrowsePayload(
  libraryID: string,
  filters?: readonly LibraryFilter[] | null,
  sort?: LibrarySortPayload | null,
): { libraryID: string; filters?: LibraryFilter[]; sort: LibrarySort } {
  const normalized = normalizeLibraryFilters(filters);
  const ordered = normalizeLibrarySort(sort);
  return normalized
    ? { libraryID, filters: normalized, sort: ordered }
    : { libraryID, sort: ordered };
}

/** The visible label of an applied filter criterion. */
export function libraryFilterLabel(filter: LibraryFilter): string {
  switch (filter.kind) {
    case "genre":
      return t("Genre: {genre}", { genre: filter.value });
  }
}
