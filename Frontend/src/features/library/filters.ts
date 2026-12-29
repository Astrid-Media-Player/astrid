// Library filtering primitives.
//
// A library's title grid carries a small list of filter criteria. Each
// criterion names the server filter it maps to and its value;
// adding another criterion means extending the `LibraryFilter` union and the
// native query mapping, while the route state, chips, clearing and cache keys
// keep working unchanged.
import type { LibraryFilterPayload, LibrarySortPayload } from "../../bridge/types";
import { languageName, t } from "../../i18n";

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
  { id: "author:asc", label: "Author", sort: { field: "author", order: "asc" } },
  { id: "narrator:asc", label: "Narrator", sort: { field: "narrator", order: "asc" } },
  { id: "series:asc", label: "Series", sort: { field: "series", order: "asc" } },
  { id: "added_at:desc", label: "Recently Added", sort: { field: "added_at", order: "desc" } },
  { id: "progress:desc", label: "Progress", sort: { field: "progress", order: "desc" } },
  { id: "plays:desc", label: "Plays", sort: { field: "plays", order: "desc" } },
  {
    id: "release_date:desc",
    label: "Newest Release",
    sort: { field: "release_date", order: "desc" },
  },
  {
    id: "release_date:asc",
    label: "Oldest Release",
    sort: { field: "release_date", order: "asc" },
  },
  { id: "rating_imdb:desc", label: "IMDb Rating", sort: { field: "rating_imdb", order: "desc" } },
  { id: "runtime:asc", label: "Shortest", sort: { field: "runtime", order: "asc" } },
  { id: "runtime:desc", label: "Longest", sort: { field: "runtime", order: "desc" } },
  { id: "resolution:desc", label: "Resolution", sort: { field: "resolution", order: "desc" } },
  { id: "bitrate:desc", label: "Bitrate", sort: { field: "bitrate", order: "desc" } },
];

/** Canonical library sort: only the supported sorts and orders survive. */
export function normalizeLibrarySort(sort?: LibrarySortPayload | null): LibrarySort {
  if (sort?.field === "title") {
    return { field: "title", order: sort.order === "desc" ? "desc" : "asc" };
  }
  if (sort && LIBRARY_SORT_OPTIONS.some((option) => option.sort.field === sort.field)) {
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

export function yearFilter(year: number): LibraryFilter {
  return { kind: "year", value: String(year) };
}

/** Sets or replaces one criterion; an empty value clears it. */
export function withFilterValue(
  filters: readonly LibraryFilter[] | undefined,
  kind: LibraryFilter["kind"],
  value: string,
): LibraryFilter[] | undefined {
  const rest = (filters ?? []).filter((filter) => filter.kind !== kind);
  return normalizeLibraryFilters([...rest, { kind, value }]);
}

/** A filter value as people read it: a language's name, "4K" for 2160p. */
export function filterValueLabel({ kind, value }: LibraryFilter): string {
  if (kind === "resolution") return value.toLowerCase() === "2160p" ? "4K" : value;
  if (kind !== "audio_language" && kind !== "subtitle_language") return value;
  return languageName(value);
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
    case "author":
      return t("Author: {name}", { name: filter.value });
    case "narrator":
      return t("Narrator: {name}", { name: filter.value });
    case "series":
      return t("Series: {name}", { name: filter.value });
    case "genre":
      return t("Genre: {genre}", { genre: filter.value });
    case "year":
      return t("Year: {year}", { year: filter.value });
    case "content_rating":
      return t("Rated: {rating}", { rating: filter.value });
    case "resolution":
      return t("Resolution: {resolution}", { resolution: filterValueLabel(filter) });
    case "audio_language":
      return t("Audio: {language}", { language: filterValueLabel(filter) });
    case "subtitle_language":
      return t("Subtitles: {language}", { language: filterValueLabel(filter) });
  }
}
