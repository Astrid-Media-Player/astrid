import { createContext, useContext } from "react";
import { t } from "./i18n";

/** One library category's display words, derived from the profile's libraries. */
export interface LibraryTerm {
  /** The library name as the person named it (for example "Films"). */
  plural: string;
  /** A single item word (for example "Film"), for headings and actions. */
  singular: string;
}

/** What the interface calls films and shows: the names the profile's own
 * libraries have, or generic wording without one. */
export interface LibraryTerms {
  movies: LibraryTerm;
  shows: LibraryTerm;
  menu: { movies: LibraryTerm; shows: LibraryTerm };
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
  if (/\bmovies$/.test(lower)) return trimmed.slice(0, -1);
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
): LibraryTerm | undefined {
  const name = libraries?.find((library) => library.kind === kind)?.name.trim();
  if (!name) return undefined;
  return { plural: name, singular: singularName(name) || name };
}

/**
 * The profile's own library names for Movies and TV Shows when the Home
 * payload has them, otherwise the generic English wording. Singular forms
 * follow the library name so a "Films" library never says "Download movie".
 */
export function libraryTerms(
  libraries?: ReadonlyArray<{ kind: string; name: string }>,
): LibraryTerms {
  const movies = termFromLibrary(libraries, "movies");
  const shows = termFromLibrary(libraries, "tvShows");
  return {
    movies: movies ?? { plural: t("movies"), singular: t("movie") },
    shows: shows ?? { plural: t("series"), singular: t("series") },
    // Only the generic words have menu variants. Keep the profile's spelling.
    menu: {
      movies: movies ?? { plural: t("Movies"), singular: t("Movie") },
      shows: shows ?? { plural: t("Series"), singular: t("Series") },
    },
  };
}

export function capitalizeTerm(value: string): string {
  return value.length > 0 ? `${value.charAt(0).toUpperCase()}${value.slice(1)}` : value;
}

const LibraryTermsContext = createContext<LibraryTerms | undefined>(undefined);
export const LibraryTermsProvider = LibraryTermsContext.Provider;

/** The words for films and shows on any screen. Never write "Film", "Movie",
 * "TV show" or "Series" for a library title by hand. */
export function useLibraryTerms(): LibraryTerms {
  return useContext(LibraryTermsContext) ?? libraryTerms();
}

/** Names what a title is, from the kind the server gave it. */
export function kindName(kind: string, terms: LibraryTerms): string {
  switch (kind) {
    case "movie":
      return capitalizeTerm(terms.movies.singular);
    case "series":
      return capitalizeTerm(terms.shows.singular);
    case "season":
      return t("Season");
    case "episode":
      return t("Episode");
    case "audiobook":
      return t("Audiobook");
    case "ebook":
      return t("Ebook");
    default:
      return kind;
  }
}
