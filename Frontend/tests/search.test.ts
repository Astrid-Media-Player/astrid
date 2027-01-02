import { libraryTerms } from "../src/libraryTerms";
import { recentSearches, resultDetails } from "../src/features/search/SearchField";
import { describe, expect, it } from "vitest";
import { Commands, Events } from "../src/bridge/types";
import type { CatalogCardPayload, SearchState } from "../src/bridge/types";
import { appendState } from "../src/features/search/SearchScreen";

function card(id: string): CatalogCardPayload {
  return {
    id,
    kind: "movie",
    title: id,
    overview: "",
    genres: [],
    headline: id,
    isDirectlyPlayable: true,
    isSeries: false,
    isPlayable: true,
    isWatched: false,
    isInWatchlist: false,
  };
}

function state(ids: string[], extra: Partial<SearchState> = {}): SearchState {
  return {
    schema: "search.state.v1",
    query: "heat",
    scope: "video_with_episodes",
    loading: "loaded",
    items: ids.map(card),
    people: [],
    totalExact: true,
    hasMore: false,
    isLoadingMore: false,
    semanticUsed: false,
    offersFacets: false,
    ...extra,
  };
}

describe("search bridge commands", () => {
  it("uses the native episode label with no extra grouping prefix", () => {
    expect(
      resultDetails(
        {
          ...card("episode"),
          kind: "episode",
          seriesTitle: "Coastlines",
          seasonNumber: 1,
          episodeNumber: 2,
          episodeLabel: "Series 1 Episode 2",
        },
        libraryTerms(),
      ),
    ).toBe("Coastlines · Series 1 Episode 2");
  });

  it("labels audiobook results with their author and media type", () => {
    expect(
      resultDetails(
        { ...card("book"), kind: "audiobook", subtitle: "Frank Herbert" },
        libraryTerms(),
      ),
    ).toBe("Audiobook · Frank Herbert");
    expect(Commands.audiobookGroups).toBe("library.audiobookGroups");
  });
  it("names the search commands", () => {
    expect(Commands.searchQuery).toBe("search.query");
    expect(Commands.searchMore).toBe("search.more");
    expect(Commands.searchSuggestions).toBe("search.suggestions");
    expect(Events.searchPreviewStarted).toBe("search.previewStarted");
  });
});

describe("appendState", () => {
  it("ignores a late page from a previous search scope", () => {
    const current = state(["series"], { scope: "video" });
    expect(appendState(current, state(["movie"], { scope: "all" }))).toBe(current);
  });

  it("ignores a late page for the same query with different filters", () => {
    const current = state(["series"], { genreFilter: "Drama", letterFilter: "S" });
    expect(appendState(current, state(["film"], { genreFilter: "Drama" }))).toBe(current);
    expect(appendState(current, state(["film"], { letterFilter: "S" }))).toBe(current);
  });

  it("returns the next page when nothing was shown", () => {
    const next = state(["a", "b"]);
    expect(appendState(undefined, next)).toBe(next);
  });

  it("appends only unseen cards and keeps their order", () => {
    const merged = appendState(state(["a", "b"], { hasMore: true }), state(["b", "c", "d"]));
    expect(merged.items.map((item) => item.id)).toEqual(["a", "b", "c", "d"]);
    expect(merged.hasMore).toBe(false);
  });

  it("keeps earlier people and adds new ones once", () => {
    const previous = state(["a"], { people: [{ id: "p1", name: "One" }] });
    const merged = appendState(
      previous,
      state(["a"], {
        people: [
          { id: "p1", name: "One" },
          { id: "p2", name: "Two" },
        ],
      }),
    );
    expect(merged.people.map((person) => person.id)).toEqual(["p1", "p2"]);
  });
});

describe("toolbar search", () => {
  it("keeps the five latest unique submitted terms", () => {
    const recent = ["a", "b", "c", "d", "e", "f", " C ", " "].reduce(
      recentSearches,
      [] as string[],
    );
    expect(recent).toEqual(["C", "f", "e", "d", "b"]);
  });
  it("uses the library name and includes episode identifiers", () => {
    expect(resultDetails(card("1"), libraryTerms([{ kind: "movies", name: "Films" }]))).toBe(
      "Film",
    );
    expect(resultDetails(card("1"), libraryTerms())).toBe("Movie");
    expect(
      resultDetails(
        {
          ...card("2"),
          kind: "episode",
          seriesTitle: "Severance",
          seasonNumber: 0,
          episodeNumber: 2,
          episodeLabel: "Specials Episode 2",
        },
        libraryTerms(),
      ),
    ).toBe("Severance · Specials Episode 2");
  });
});
