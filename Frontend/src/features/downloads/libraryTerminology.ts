import { t } from "../../i18n";

/** One library category's display words, derived from the profile's libraries. */
export interface LibraryTerm {
  /** The library name as the person named it (for example "Films"). */
  plural: string;
  /** A single item word (for example "Film"), for headings and actions. */
  singular: string;
}

/** Terminology for the Downloads system, falling back to generic wording. */
export interface DownloadTerminology {
  movies: LibraryTerm;
  shows: LibraryTerm;
}

const SINGULAR_EXCEPTIONS = new Set([
  "series",
  "kids",
  "news",
  "anime",
  "cinema",
  "television",
  "tv",
]);

function singularName(name: string): string {
  const trimmed = name.trim();
  const lower = trimmed.toLowerCase();
  if (!trimmed || SINGULAR_EXCEPTIONS.has(lower)) return trimmed;
  if (lower.endsWith(" series")) return trimmed;
  if (lower.endsWith("ies") && trimmed.length > 3) {
    return `${trimmed.slice(0, -3)}${trimmed.endsWith("IES") ? "Y" : "y"}`;
  }
  if (lower.endsWith("s") && !lower.endsWith("ss") && trimmed.length > 1) {
    return trimmed.slice(0, -1);
  }
  return trimmed;
}

function termFromLibrary(
  libraries: ReadonlyArray<{ kind: string; name: string }> | undefined,
  kind: string,
  fallbackPlural: string,
  fallbackSingular: string,
): LibraryTerm {
  const name = libraries?.find((library) => library.kind === kind)?.name.trim();
  if (!name) return { plural: fallbackPlural, singular: fallbackSingular };
  return { plural: name, singular: singularName(name) || fallbackSingular };
}

/**
 * The profile's own library names for Movies and TV Shows when the Home
 * payload has them, otherwise the generic English wording. Singular forms
 * follow the library name so a "Films" library never says "Download movie".
 */
export function downloadTerminology(
  libraries?: ReadonlyArray<{ kind: string; name: string }>,
): DownloadTerminology {
  return {
    movies: termFromLibrary(libraries, "movies", t("movies"), t("movie")),
    shows: termFromLibrary(libraries, "tvShows", t("series"), t("series")),
  };
}

export function capitalizeTerm(value: string): string {
  return value.length > 0 ? `${value.charAt(0).toUpperCase()}${value.slice(1)}` : value;
}
