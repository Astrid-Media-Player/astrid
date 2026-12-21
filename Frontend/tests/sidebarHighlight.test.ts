import { describe, expect, it } from "vitest";
import type { CatalogCardPayload, HomeState, LibraryPayload } from "../src/bridge/types";
import {
  backRoute,
  clearedSearchRoute,
  detailOrigin,
  familyFromCards,
  relatedLibraryID,
  routeChange,
  routeKey,
  sameRoute,
  sidebarSelectionFor,
} from "../src/features/home/HomeShell";

// The sidebar's highlighted destination for a "See all" list: a row that
// names a library (`library_id`) uses it; a row that names one media family
// ("Recently Added Movies", or a row of only films/series) highlights that
// family's library; a mixed Home row keeps Home highlighted. The native
// `WebSessionController.relatedLibraryID` applies the same rule.

function card(kind: string, id: string): CatalogCardPayload {
  return {
    id,
    kind,
    title: id,
    overview: "",
    genres: [],
    headline: id,
    isDirectlyPlayable: kind === "movie",
    isSeries: kind === "series",
    isPlayable: kind === "movie" || kind === "series",
    isWatched: false,
    isInWatchlist: false,
  };
}

const libraries: LibraryPayload[] = [
  { id: "lib-movies", name: "Films", kind: "movies" },
  { id: "lib-tv", name: "Shows", kind: "tvShows" },
];

function row(id: string, overrides: Partial<HomeState["rows"][number]> = {}): HomeState["rows"][number] {
  return {
    id,
    sectionType: "recently_added",
    title: id,
    isFeatured: false,
    isCustom: false,
    hasMore: true,
    items: [],
    collections: [],
    ...overrides,
  };
}

describe("sidebar highlight for See all", () => {
  const home = {
    libraries,
    rows: [
      row("recently_added_movies", { mediaFamily: "movies", items: [card("movie", "movie:heat")] }),
      row("recently_added_tv", { mediaFamily: "tvShows", items: [card("series", "series:lost")] }),
      row("trending", { items: [card("movie", "movie:heat"), card("series", "series:lost")] }),
      row("in_films", { libraryID: "lib-a", items: [card("movie", "movie:heat")] }),
      row("kind_only_tv", { items: [card("series", "series:lost"), card("episode", "episode:1")] }),
      row("recommended_for_you", {
        sectionType: "recommended_for_you",
        title: "Recommended for You",
        items: [card("movie", "movie:heat"), card("series", "series:lost")],
      }),
      row("recommended_resolved", {
        relatedDestination: "forYou",
        items: [card("series", "series:lost")],
      }),
    ],
  };

  it("highlights the movies library for a movies row", () => {
    expect(relatedLibraryID({ sectionID: "recently_added_movies", scope: "home" }, home)).toBe("lib-movies");
  });

  it("highlights the TV library for a TV row", () => {
    expect(relatedLibraryID({ sectionID: "recently_added_tv", scope: "home" }, home)).toBe("lib-tv");
    expect(relatedLibraryID({ sectionID: "kind_only_tv", scope: "home" }, home)).toBe("lib-tv");
  });

  it("prefers the row's own library id when the server names one", () => {
    expect(relatedLibraryID({ sectionID: "in_films", scope: "home" }, home)).toBe("lib-a");
  });

  it("leaves a mixed Home row unowned", () => {
    expect(relatedLibraryID({ sectionID: "trending", scope: "home" }, home)).toBeUndefined();
    expect(familyFromCards([card("movie", "movie:heat"), card("series", "series:lost")])).toBeUndefined();
    expect(familyFromCards([card("movie", "movie:heat")])).toBe("movies");
  });

  it("highlights For You for a Recommended for You row", () => {
    expect(relatedLibraryID({ sectionID: "recommended_for_you", scope: "home" }, home)).toBe("forYou");
    expect(relatedLibraryID({ sectionID: "recommended_resolved", scope: "home" }, home)).toBe("forYou");
  });

  it("stops highlighting For You once a title is opened from the list", () => {
    const browse = { kind: "browse" as const, sectionID: "recommended_for_you", scope: "home" as const, title: "Recommended for You" };
    expect(sidebarSelectionFor(browse, home)).toBe("forYou");
    expect(sidebarSelectionFor({ kind: "title", itemID: "1", from: browse }, home, { id: "1", kind: "series" })).toBe("library:lib-tv");
  });

  it("keeps the library a library-page row was opened from", () => {
    expect(relatedLibraryID({ sectionID: "recently_added", scope: "library", libraryID: "lib-a" }, home)).toBe("lib-a");
  });
});

describe("sidebar highlight for title details", () => {
  const home = { libraries, rows: [] };

  it("keeps the nearest library through cast, another title loading, and Back", () => {
    const from = { kind: "section", sidebar: "home" } as const;
    const show = { kind: "title", itemID: "1", sidebarTitle: card("series", "1"), from } as const;
    const actor = { kind: "person", personID: "a", name: "A", ...detailOrigin(show, home) } as const;
    const loading = { kind: "title", itemID: "2", ...detailOrigin(actor, home) } as const;
    const movie = { ...loading, sidebarTitle: card("movie", "2") };
    const cast = { kind: "person", personID: "b", name: "B", ...detailOrigin(movie, home) } as const;

    expect([show, actor, loading, movie, cast, movie, actor, show, from].map((entry) =>
      sidebarSelectionFor(entry, home),
    )).toEqual([
      "library:lib-tv", "library:lib-tv", "library:lib-tv",
      "library:lib-movies", "library:lib-movies", "library:lib-movies",
      "library:lib-tv", "library:lib-tv", "home",
    ]);
    expect(routeChange(loading, movie)).toBe("none");
    expect(actor.from).toBe(from);
  });

  it.each([
    ["favorites", "episode", "lib-tv"],
    ["history", "movie", "lib-movies"],
    ["watchlist", "season", "lib-tv"],
    ["home", "series", "lib-tv"],
    ["library:lib-tv", "movie", "lib-movies"],
  ] as const)("selects the library for a title from %s", (sidebar, kind, library) => {
    const from = { kind: "section", sidebar } as const;
    const route = { kind: "title", itemID: "1", from } as const;
    const title = { id: "1", kind };
    expect(sidebarSelectionFor(route, home, title)).toBe(`library:${library}`);
    expect(sidebarSelectionFor(from, home, title)).toBe(sidebar);
  });

  it("keeps the origin for missing, stale or unsupported details and absent libraries", () => {
    const route = { kind: "title", itemID: "1", from: { kind: "section", sidebar: "history" } } as const;
    expect(sidebarSelectionFor(route, home)).toBe("history");
    expect(sidebarSelectionFor(route, home, card("movie", "2"))).toBe("history");
    expect(sidebarSelectionFor(route, home, card("unknown", "1"))).toBe("history");
    expect(sidebarSelectionFor(route, { rows: [], libraries: [] }, card("episode", "1"))).toBe("history");
  });

  it("preserves a matching source library when several share a kind", () => {
    const route = { kind: "title", itemID: "1", from: { kind: "section", sidebar: "library:second" } } as const;
    const librariesWithSecond: LibraryPayload[] = [...libraries, { id: "second", name: "More TV", kind: "tvShows" }];
    expect(sidebarSelectionFor(route, { ...home, libraries: librariesWithSecond }, card("episode", "1"))).toBe("library:second");
  });
});

describe("sidebar highlight for a collection page", () => {
  const home = { libraries, rows: [] };

  it("keeps Collections active when opened from the Collections page", () => {
    const collections = { kind: "section" as const, sidebar: "collections" as const };
    expect(
      sidebarSelectionFor(
        { kind: "collection", collectionID: "c1", source: "user", title: "Rainy days", from: collections },
        home,
      ),
    ).toBe("collections");
  });

  it("keeps Collections active when opened from a library's Collections tab", () => {
    const library = { kind: "section" as const, sidebar: "library:lib-movies" as const };
    expect(
      sidebarSelectionFor(
        { kind: "collection", collectionID: "s1", source: "library", title: "Oscar Winners", from: library },
        home,
      ),
    ).toBe("collections");
  });

  it("switches from Collections to the opened movie’s library", () => {
    const library = { kind: "section" as const, sidebar: "library:lib-movies" as const };
    const collection = { kind: "collection" as const, collectionID: "s1", source: "library" as const, title: "Oscar Winners", from: library };
    expect(sidebarSelectionFor({ kind: "title", itemID: "movie:heat", from: collection }, home, card("movie", "movie:heat"))).toBe("library:lib-movies");
  });
});

// Opening the collection editor over the collection's page is an in-place
// state change of the same route: it must replace the route (not be dropped
// as a duplicate, and not push history), so "Edit collection" in the page's
// ⋯ menu opens the sheet and closing it returns to the page.
describe("collection editor route change", () => {
  const collections = { kind: "section" as const, sidebar: "collections" as const };
  const view = {
    kind: "collection" as const,
    collectionID: "c1",
    source: "user" as const,
    title: "Rainy days",
    from: collections,
  };
  const editing = { ...view, edit: true };

  it("keeps the page identity when the editor flag toggles", () => {
    expect(routeKey(editing)).toBe(routeKey(view));
    expect(sameRoute(view, editing)).toBe(false);
  });

  it("replaces the route instead of dropping it or pushing history", () => {
    expect(routeChange(view, editing)).toBe("replace");
    expect(routeChange(editing, view)).toBe("replace");
    expect(routeChange(view, view)).toBe("none");
  });

  it("treats a route copied with a fresh `from` chain as the same route", () => {
    // Closing the editor rebuilds the route from the current one, which
    // carries a new `from` object: it is still the edit toggle, not a no-op.
    const closed = { ...editing, edit: false, from: { ...collections } };
    expect(routeChange(editing, closed)).toBe("replace");
    expect(sameRoute(editing, closed)).toBe(false);
  });

  it("closes the editor onto the collection's own page, not the page it was opened from", () => {
    expect(backRoute(editing)).toEqual(view);
    // On the collection's page itself the ordinary history Back applies.
    expect(backRoute(view)).toBeNull();
    // A title's back keeps its own origin chain.
    expect(backRoute({ kind: "title", itemID: "movie:heat", from: view })).toBeNull();
  });

  it("still pushes when opening a collection from another page", () => {
    expect(routeChange(collections, view)).toBe("push");
    expect(routeChange(view, { kind: "title", itemID: "movie:heat", from: view })).toBe("push");
  });
});

// The search page is one page: opening it from wherever the viewer was pushes
// once, and typing / filtering refines the route in place so Back leaves
// search in a single step instead of walking every keystroke.
describe("search route changes", () => {
  const home = { kind: "section" as const, sidebar: "home" as const };
  const opening = { kind: "search" as const, query: "", from: home };
  const typed = { kind: "search" as const, query: "severance", from: home };
  const refined = { kind: "search" as const, query: "severance", genre: "Drama", from: home };

  it("pushes once when search opens from a page", () => {
    expect(routeChange(home, opening)).toBe("push");
  });

  it("replaces the route while the query is refined", () => {
    expect(routeChange(opening, typed)).toBe("replace");
    expect(routeChange(typed, refined)).toBe("replace");
    expect(routeChange(typed, typed)).toBe("none");
  });

  it("keeps the query page identity when only the genre filter changes", () => {
    expect(routeKey(refined)).toBe(routeKey(typed));
    expect(sameRoute(typed, refined)).toBe(false);
  });

  it("keeps the viewer on the search page when the query is cleared", () => {
    const cleared = clearedSearchRoute(typed);
    expect(cleared).toEqual({ kind: "search", query: "", scope: undefined, from: home });
    // The reset replaces the refined page (suggestions view, no extra entry)
    // instead of leaving to the origin page.
    expect(routeChange(typed, cleared)).toBe("replace");
    expect(routeKey(cleared)).toBe(routeKey(opening));
  });

  it("clears the scope and keeps the genre facet with the cleared query", () => {
    const scoped = { kind: "search" as const, query: "severance", scope: "movie" as const, from: home };
    expect(clearedSearchRoute(scoped)).toEqual({ kind: "search", query: "", from: home });
    expect(clearedSearchRoute(refined)).toEqual({ kind: "search", query: "", genre: "Drama", from: home });
  });

  it("keeps the origin so a later close returns to the page underneath", () => {
    const cleared = clearedSearchRoute(typed);
    // With nothing left to clear, the next close leaves search once.
    expect(clearedSearchRoute(cleared)).toEqual(home);
  });

  it("closes to the origin page from an already-empty query, or Home without one", () => {
    expect(clearedSearchRoute(opening)).toEqual(home);
    expect(clearedSearchRoute({ kind: "search", query: "  " } as const)).toEqual({ kind: "section", sidebar: "home" });
  });
});

