import { act, useState } from "react";
import { createRoot } from "react-dom/client";
import { describe, expect, it, vi } from "vitest";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import type {
  BridgeRequest,
  CatalogCardPayload,
  CatalogGridState,
  HomeState,
  LibraryFilterPayload,
  LibraryFiltersState,
  LibraryLettersState,
  LibraryState,
  TitleDetailPayload,
  TitleDetailState,
} from "../src/bridge/types";
import { PosterCard } from "../src/components/media/PosterCard";
import { YearLink, YearNavigationContext } from "../src/components/media/YearLink";
import { LibraryScreen } from "../src/features/home/LibraryScreen";
import {
  filteredLibraryRoute,
  libraryIDForTitleKind,
  routeChange,
  routeKey,
  sameRoute,
} from "../src/features/home/HomeShell";
import { TitleDetailScreen } from "../src/features/detail/TitleDetailScreen";
import {
  genreFilter,
  libraryBrowsePayload,
  libraryFilterKey,
  libraryFilterLabel,
  normalizeLibraryFilters,
  normalizeLibrarySort,
  withFilterValue,
  yearFilter,
} from "../src/features/library/filters";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function card(id: string): CatalogCardPayload {
  return {
    id,
    kind: "movie",
    title: id,
    overview: "",
    genres: ["Drama"],
    headline: id,
    isDirectlyPlayable: true,
    isSeries: false,
    isPlayable: true,
    isWatched: false,
    isInWatchlist: false,
  };
}

function libraryState(): LibraryState {
  return {
    schema: "library.state.v1",
    loading: "loaded",
    library: { id: "lib-movies", name: "Films", kind: "movies" },
    groups: [],
  };
}

function grid(items: CatalogCardPayload[] = []): CatalogGridState {
  return {
    schema: "catalog.grid.v1",
    loading: "loaded",
    items,
    total: items.length,
    totalExact: true,
    hasMore: false,
    isLoadingMore: false,
  };
}

function filterOptions(genres = ["Drama", "Science Fiction", "Comedy"]): LibraryFiltersState {
  return { schema: "library.filters.v1", loading: "loaded", genres };
}

function lettersUnavailable(): LibraryLettersState {
  return {
    schema: "library.letters.v1",
    loading: "loaded",
    available: false,
    total: 0,
    letters: [],
    runs: [],
  };
}

type LibraryProps = {
  initial?: LibraryFilterPayload[];
  onFiltersChange?: (filters: LibraryFilterPayload[] | undefined) => void;
  browse?: (payload: { libraryID: string; filters?: LibraryFilterPayload[] }) => CatalogGridState;
  filters?: LibraryFiltersState;
};

function mountLibrary(props: LibraryProps = {}) {
  const posts: BridgeRequest[] = [];
  const answered = new Set<string>();
  const { receive, bridge } = createShim((request) => posts.push(request));
  const client = new BridgeClient(bridge);
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  const noop = () => {};

  function Harness() {
    const [filters, setFilters] = useState<LibraryFilterPayload[] | undefined>(props.initial);
    return (
      <BridgeProvider bridge={client}>
        <LibraryScreen
          libraryID="lib-movies"
          libraryName="Films"
          tab="library"
          filters={filters}
          onFiltersChange={(next) => {
            props.onFiltersChange?.(next);
            setFilters(next);
          }}
          openTitle={noop}
          openSection={noop}
          playCard={noop}
        />
      </BridgeProvider>
    );
  }

  const answerAll = async () => {
    await act(async () => {
      for (let pass = 0; pass < 5; pass += 1) {
        const pending = posts.filter((post) => !answered.has(post.id));
        if (pending.length === 0) break;
        for (const post of pending) {
          answered.add(post.id);
          let result: unknown;
          if (post.command === "library.page") result = libraryState();
          else if (post.command === "library.filters") result = props.filters ?? filterOptions();
          else if (post.command === "library.letters") result = lettersUnavailable();
          else if (post.command === "library.browse") {
            result = props.browse
              ? props.browse(
                  post.payload as { libraryID: string; filters?: LibraryFilterPayload[] },
                )
              : grid([card("movie:heat")]);
          }
          if (result !== undefined) {
            receive({ id: post.id, ok: true, result });
          }
        }
      }
    });
  };

  const render = async () => {
    await act(async () => {
      root.render(<Harness />);
    });
    await answerAll();
  };

  return { posts, container, root, render, answerAll };
}

describe("library filter primitives", () => {
  it("normalises, keys and serialises the same filter state the route owns", () => {
    expect(normalizeLibraryFilters(undefined)).toBeUndefined();
    expect(normalizeLibraryFilters([genreFilter("  ")])).toBeUndefined();
    expect(normalizeLibraryFilters([genreFilter("Drama"), genreFilter("Comedy")])).toEqual([
      genreFilter("Comedy"),
    ]);
    expect(withFilterValue([genreFilter("Drama")], "genre", "Comedy")).toEqual([
      genreFilter("Comedy"),
    ]);
    expect(withFilterValue([genreFilter("Drama")], "genre", "")).toBeUndefined();
    expect(libraryFilterLabel(genreFilter("Science Fiction"))).toBe("Genre: Science Fiction");
    expect(libraryFilterKey([genreFilter("Drama")])).toBe(libraryFilterKey([genreFilter("Drama")]));
    expect(libraryFilterKey([genreFilter("Drama")])).not.toBe(
      libraryFilterKey([genreFilter("Comedy")]),
    );
    expect(libraryBrowsePayload("lib-movies", [genreFilter("Drama")])).toEqual({
      libraryID: "lib-movies",
      filters: [genreFilter("Drama")],
      sort: { field: "title", order: "asc" },
    });
    expect(libraryBrowsePayload("lib-movies", undefined)).toEqual({
      libraryID: "lib-movies",
      sort: { field: "title", order: "asc" },
    });
  });

  it("keeps the page identity while replacing the route for a filter change", () => {
    const unfiltered = { kind: "section" as const, sidebar: "library:lib-movies" as const };
    const filtered = {
      ...unfiltered,
      tab: "library" as const,
      filters: [genreFilter("Drama")],
    };
    expect(sameRoute(unfiltered, filtered)).toBe(false);
    expect(routeChange(unfiltered, filtered)).toBe("replace");
    expect(routeKey(filtered)).toBe(routeKey(unfiltered));
  });
});

describe("title genre navigation target", () => {
  const libraries: HomeState["libraries"] = [
    { id: "lib-movies", name: "Films", kind: "movies" },
    { id: "lib-tv", name: "Shows", kind: "tvShows" },
    { id: "lib-movies-4k", name: "Films 4K", kind: "movies" },
  ];
  const home = { libraries };

  it("uses the originating library when it matches the title's media type", () => {
    const fromTV: Parameters<typeof libraryIDForTitleKind>[0] = {
      kind: "title",
      itemID: "series:1",
      from: { kind: "section", sidebar: "library:lib-tv" },
    };
    expect(libraryIDForTitleKind(fromTV, home, "series")).toBe("lib-tv");
    const from4K: Parameters<typeof libraryIDForTitleKind>[0] = {
      kind: "title",
      itemID: "movie:1",
      from: { kind: "section", sidebar: "library:lib-movies-4k" },
    };
    expect(libraryIDForTitleKind(from4K, home, "movie")).toBe("lib-movies-4k");
  });

  it("falls back to the first library of the title's media type", () => {
    const fromHome: Parameters<typeof libraryIDForTitleKind>[0] = {
      kind: "title",
      itemID: "movie:1",
      from: { kind: "section", sidebar: "home" },
    };
    expect(libraryIDForTitleKind(fromHome, home, "movie")).toBe("lib-movies");
    const wrongOrigin: Parameters<typeof libraryIDForTitleKind>[0] = {
      kind: "title",
      itemID: "movie:1",
      from: { kind: "section", sidebar: "library:lib-tv" },
    };
    expect(libraryIDForTitleKind(wrongOrigin, home, "movie")).toBe("lib-movies");
  });

  it("follows inherited and collection origins back to the source library", () => {
    const inherited: Parameters<typeof libraryIDForTitleKind>[0] = {
      kind: "title",
      itemID: "series:2",
      inheritedSidebar: "library:lib-tv",
      from: { kind: "search", query: "show" },
    };
    expect(libraryIDForTitleKind(inherited, home, "series")).toBe("lib-tv");
    const collection: Parameters<typeof libraryIDForTitleKind>[0] = {
      kind: "title",
      itemID: "movie:2",
      from: {
        kind: "collection",
        collectionID: "c1",
        source: "library",
        title: "Oscars",
        from: { kind: "section", sidebar: "library:lib-movies-4k" },
      },
    };
    expect(libraryIDForTitleKind(collection, home, "movie")).toBe("lib-movies-4k");
  });

  it("gives no destination for an unknown media type or missing library", () => {
    const route: Parameters<typeof libraryIDForTitleKind>[0] = {
      kind: "title",
      itemID: "x",
      from: { kind: "section", sidebar: "library:lib-movies" },
    };
    expect(libraryIDForTitleKind(route, home, "episode")).toBe("lib-tv");
    expect(libraryIDForTitleKind(route, home, "unknown")).toBeUndefined();
    expect(libraryIDForTitleKind(route, { libraries: [] }, "movie")).toBeUndefined();
  });
});

describe("year navigation", () => {
  const home = {
    libraries: [
      { id: "lib-movies", name: "Films", kind: "movies" },
      { id: "lib-tv", name: "Shows", kind: "tvShows" },
    ] satisfies HomeState["libraries"],
  };
  const fromHome = { kind: "section" as const, sidebar: "home" as const };

  async function mount(node: React.ReactNode, kinds: string[] = ["movie", "series"]) {
    const open = vi.fn();
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    const { bridge } = createShim(() => {});
    await act(async () => {
      root.render(
        <BridgeProvider bridge={new BridgeClient(bridge)}>
          <YearNavigationContext.Provider value={{ canOpen: (kind) => kinds.includes(kind), open }}>
            {node}
          </YearNavigationContext.Provider>
        </BridgeProvider>,
      );
    });
    const unmount = async () => {
      await act(async () => root.unmount());
      container.remove();
    };
    return { container, open, unmount };
  }

  it("opens the library of the title's own media type", () => {
    const open = (kind: string) => filteredLibraryRoute(fromHome, home, kind, yearFilter(2019));
    const filters = [{ kind: "year", value: "2019" }];
    expect(open("movie")).toEqual({
      kind: "section",
      sidebar: "library:lib-movies",
      tab: "library",
      filters,
    });
    expect(open("series")).toMatchObject({
      sidebar: "library:lib-tv",
      filters,
    });
    expect(open("audiobook")).toBeUndefined();
    expect(
      filteredLibraryRoute(fromHome, { libraries: [] }, "movie", yearFilter(2019)),
    ).toBeUndefined();
  });

  it("narrows the title grid it is already on, and replaces its year", () => {
    const route = {
      kind: "section" as const,
      sidebar: "library:lib-movies" as const,
      tab: "library" as const,
      filters: [genreFilter("Drama"), yearFilter(1995)],
      sort: { field: "added_at" as const, order: "desc" as const },
    };
    const next = filteredLibraryRoute(route, home, "movie", yearFilter(2019));
    expect(next).toEqual({
      ...route,
      filters: [genreFilter("Drama"), yearFilter(2019)],
    });
    expect(filteredLibraryRoute(route, home, "series", yearFilter(2019))).toEqual({
      kind: "section",
      sidebar: "library:lib-tv",
      tab: "library",
      filters: [yearFilter(2019)],
    });
  });

  it("links films and series, and leaves other years as text", async () => {
    const cases: [number, string, boolean][] = [
      [2019, "movie", true],
      [2019, "series", true],
      [2019, "episode", false],
      [2019, "season", false],
      [0, "movie", false],
      [20190, "movie", false],
      [2019.5, "movie", false],
    ];
    for (const [year, kind, links] of cases) {
      const view = await mount(<YearLink year={year} kind={kind} />);
      expect(view.container.textContent).toBe(String(year));
      const button = view.container.querySelector("button");
      expect(button !== null, `${year} ${kind}`).toBe(links);
      if (button) {
        await act(async () => button.click());
        expect(view.open).toHaveBeenCalledWith(year, kind);
      }
      await view.unmount();
    }
    const noLibrary = await mount(<YearLink year={2019} kind="movie" />, ["series"]);
    expect(noLibrary.container.querySelector("button")).toBeNull();
    await noLibrary.unmount();
  });

  it("links only the year on a poster, without opening the title", async () => {
    const onOpen = vi.fn();
    const film = { ...card("movie:heat"), year: 1995, subtitle: "1995" };
    const view = await mount(<PosterCard card={film} onOpen={onOpen} />);
    const link = view.container.querySelector<HTMLButtonElement>(".astrid-metadata-link");
    expect(link?.textContent).toBe("1995");
    await act(async () => link!.click());
    expect(view.open).toHaveBeenCalledWith(1995, "movie");
    expect(onOpen).not.toHaveBeenCalled();
    await view.unmount();

    const onSelect = vi.fn();
    const selecting = await mount(
      <PosterCard
        card={film}
        onOpen={onOpen}
        selection={{ active: true, selected: false, onSelect }}
      />,
    );
    expect(selecting.container.querySelector(".astrid-metadata-link")).toBeNull();
    const year = selecting.container.querySelector<HTMLElement>(".astrid-poster-card__subtitle");
    expect(year?.textContent).toBe("1995");
    await act(async () => year!.click());
    expect(onSelect).toHaveBeenCalledWith(false);
    expect(selecting.open).not.toHaveBeenCalled();
    expect(onOpen).not.toHaveBeenCalled();
    await selecting.unmount();

    const played = await mount(<PosterCard card={{ ...film, sortPlayCount: 3 }} onOpen={onOpen} />);
    expect(played.container.querySelector(".astrid-metadata-link")).toBeNull();
    await played.unmount();
  });

  it("shows the year in the filter bar, where it can be removed", async () => {
    const changes: Array<LibraryFilterPayload[] | undefined> = [];
    const harness = mountLibrary({
      initial: [genreFilter("Drama"), yearFilter(2019)],
      onFiltersChange: (next) => changes.push(next),
      browse: () => grid([]),
    });
    await harness.render();
    expect(harness.posts.find((post) => post.command === "library.browse")?.payload).toMatchObject({
      filters: [genreFilter("Drama"), yearFilter(2019)],
    });
    const filtersButton = () =>
      harness.container.querySelector('button[aria-label="Filters, 1 active"]');
    expect(filtersButton()).not.toBeNull();
    expect(harness.container.textContent).toContain("No titles match these filters");
    await act(async () =>
      harness.container
        .querySelector<HTMLButtonElement>('button[aria-label="Remove Year: 2019"]')!
        .click(),
    );
    await harness.answerAll();
    expect(changes).toEqual([[genreFilter("Drama")]]);
    expect(filtersButton()).toBeNull();
    expect(harness.container.textContent).not.toContain("Year: 2019");
    await act(async () => harness.root.unmount());
    harness.container.remove();
  });
});

describe("library filter interface", () => {
  it("sends the route's genre filter, shows the active chip and lets the viewer remove it", async () => {
    const changes: Array<LibraryFilterPayload[] | undefined> = [];
    const harness = mountLibrary({
      initial: [genreFilter("Science Fiction")],
      onFiltersChange: (next) => changes.push(next),
      browse: (payload) =>
        payload.filters?.some((filter) => filter.value === "Science Fiction")
          ? grid([card("movie:sci-fi")])
          : grid([card("movie:heat")]),
    });
    await harness.render();

    const firstBrowse = harness.posts.find((post) => post.command === "library.browse");
    expect(firstBrowse?.payload).toEqual({
      libraryID: "lib-movies",
      filters: [{ kind: "genre", value: "Science Fiction" }],
      sort: { field: "title", order: "asc" },
    });
    expect(harness.container.querySelector(".astrid-filter-chip")?.textContent).toContain(
      "Genre: Science Fiction",
    );
    expect(harness.container.textContent).toContain("movie:sci-fi");

    const remove = harness.container.querySelector<HTMLButtonElement>(
      'button[aria-label="Remove Genre: Science Fiction"]',
    );
    expect(remove).not.toBeNull();
    await act(async () => remove!.click());
    await harness.answerAll();

    expect(changes[changes.length - 1]).toBeUndefined();
    expect(harness.container.querySelector(".astrid-filter-chip")).toBeNull();
    const browsePosts = harness.posts.filter((post) => post.command === "library.browse");
    const lastBrowse = browsePosts[browsePosts.length - 1];
    expect(lastBrowse?.payload).toEqual({
      libraryID: "lib-movies",
      sort: { field: "title", order: "asc" },
    });

    await act(async () => harness.root.unmount());
    harness.container.remove();
  });

  it("applies a genre chosen from the library filter picker", async () => {
    const changes: Array<LibraryFilterPayload[] | undefined> = [];
    const harness = mountLibrary({
      onFiltersChange: (next) => changes.push(next),
    });
    await harness.render();

    const trigger = harness.container.querySelector<HTMLButtonElement>(
      'button[aria-label="Genre"]',
    );
    expect(trigger).not.toBeNull();
    await act(async () => trigger!.click());
    const option = Array.from(document.body.querySelectorAll<HTMLElement>('[role="option"]')).find(
      (candidate) => candidate.textContent === "Drama",
    );
    expect(option).toBeDefined();
    await act(async () => option!.click());
    await harness.answerAll();

    expect(changes[changes.length - 1]).toEqual([genreFilter("Drama")]);
    const browsePosts = harness.posts.filter((post) => post.command === "library.browse");
    const lastBrowse = browsePosts[browsePosts.length - 1];
    expect(lastBrowse?.payload).toEqual({
      libraryID: "lib-movies",
      filters: [{ kind: "genre", value: "Drama" }],
      sort: { field: "title", order: "asc" },
    });

    await act(async () => harness.root.unmount());
    harness.container.remove();
  });

  it("clears all active filters back to the unfiltered library", async () => {
    const changes: Array<LibraryFilterPayload[] | undefined> = [];
    const harness = mountLibrary({
      initial: [genreFilter("Drama")],
      onFiltersChange: (next) => changes.push(next),
    });
    await harness.render();

    const clearAll = Array.from(harness.container.querySelectorAll("button")).find(
      (button) => button.textContent === "Clear all",
    );
    expect(clearAll).toBeDefined();
    await act(async () => clearAll!.click());
    await harness.answerAll();

    expect(changes[changes.length - 1]).toBeUndefined();
    const browsePosts = harness.posts.filter((post) => post.command === "library.browse");
    expect(browsePosts[browsePosts.length - 1]?.payload).toEqual({
      libraryID: "lib-movies",
      sort: { field: "title", order: "asc" },
    });
    expect(harness.container.querySelector(".astrid-filter-chip")).toBeNull();

    await act(async () => harness.root.unmount());
    harness.container.remove();
  });

  it("keeps the old titles out of reach until the new filter's arrive", async () => {
    const harness = mountLibrary({
      initial: [genreFilter("Drama")],
      browse: ({ filters }) => grid([card(filters ? "Heat" : "Alien")]),
    });
    await harness.render();
    const results = () => harness.container.querySelector(".astrid-results");
    await act(async () =>
      harness.container.querySelector<HTMLButtonElement>(".astrid-filter-clear")!.click(),
    );
    expect(results()?.textContent).toContain("Heat");
    expect(results()?.hasAttribute("inert")).toBe(true);
    await harness.answerAll();
    expect(results()?.textContent).toContain("Alien");
    expect(results()?.textContent).not.toContain("Heat");
    expect(results()?.hasAttribute("inert")).toBe(false);
    await act(async () => harness.root.unmount());
  });

  it("shows a filtered empty state with a clear-filters action", async () => {
    const changes: Array<LibraryFilterPayload[] | undefined> = [];
    const harness = mountLibrary({
      initial: [genreFilter("Horror")],
      onFiltersChange: (next) => changes.push(next),
      browse: () => grid([]),
    });
    await harness.render();

    expect(harness.container.textContent).toContain("No titles match these filters");
    const clear = Array.from(harness.container.querySelectorAll("button")).find(
      (button) => button.textContent === "Clear filters",
    );
    expect(clear).toBeDefined();
    await act(async () => clear!.click());
    await harness.answerAll();
    expect(changes[changes.length - 1]).toBeUndefined();

    await act(async () => harness.root.unmount());
    harness.container.remove();
  });

  it("shows filter-option and grid failures with retry affordances", async () => {
    const harness = mountLibrary({
      initial: [genreFilter("Drama")],
      filters: {
        schema: "library.filters.v1",
        loading: "failed",
        failure: {
          kind: "unreachable",
          title: "Unable to connect to the server",
          message: "Check the server.",
          canRetry: true,
        },
        genres: [],
      },
      browse: () => ({
        ...grid([]),
        loading: "failed",
        failure: {
          kind: "unreachable",
          title: "Unable to connect to the server",
          message: "Check the server.",
          canRetry: true,
        },
      }),
    });
    await harness.render();

    expect(harness.container.textContent).toContain("Unable to connect to the server");
    const retryButtons = Array.from(harness.container.querySelectorAll("button")).filter(
      (button) => button.textContent === "Try again",
    );
    expect(retryButtons.length).toBeGreaterThanOrEqual(2);
    const before = harness.posts.length;
    await act(async () => retryButtons[0]!.click());
    await harness.answerAll();
    expect(harness.posts.slice(before).some((post) => post.command === "library.filters")).toBe(
      true,
    );

    await act(async () => harness.root.unmount());
    harness.container.remove();
  });
});

describe("clickable title genres", () => {
  function detail(overrides: Partial<TitleDetailPayload> = {}): TitleDetailPayload {
    return {
      id: "movie:heat-1995",
      kind: "movie",
      title: "Heat",
      overview: "A crew of thieves.",
      tagline: "",
      genres: ["Science Fiction", "Drama", "Action"],
      runtimeMinutes: 170,
      year: 1995,
      contentRating: "R",
      airDate: "",
      showStatus: "",
      seriesTitle: "",
      cast: [],
      viewerState: { played: false, isFavorite: false, inWatchlist: false },
      isSeries: false,
      isEpisode: false,
      hasParentSeries: false,
      isFullyWatched: false,
      isSeriesWatched: false,
      ...overrides,
    };
  }

  async function mountTitle(
    onSelectGenre: (genre: string, kind: string) => void,
    openYear: (year: number, kind: string) => void = () => {},
    overrides: Partial<TitleDetailPayload> = {},
  ) {
    const posts: BridgeRequest[] = [];
    const { receive, bridge } = createShim((request) => posts.push(request));
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={new BridgeClient(bridge)}>
          <YearNavigationContext.Provider value={{ canOpen: () => true, open: openYear }}>
            <TitleDetailScreen
              itemID="movie:heat-1995"
              openPerson={() => {}}
              openTitle={() => {}}
              onSelectGenre={onSelectGenre}
            />
          </YearNavigationContext.Provider>
        </BridgeProvider>,
      );
    });
    const request = posts.find((post) => post.command === "title.detail");
    const state: TitleDetailState = {
      schema: "title.state.v1",
      loading: "loaded",
      itemID: "movie:heat-1995",
      detail: detail(overrides),
      seasons: [],
      episodesBySeason: {},
      isLoadingSeasons: false,
      isLoadingEpisodes: false,
      isLoadingCast: false,
      similar: [],
      isApplyingAction: false,
    };
    await act(async () => {
      receive({ id: request!.id, ok: true, result: state });
    });
    return { container, root };
  }

  it("renders genre buttons, expands long lists and reports the genre and kind", async () => {
    const onSelectGenre = vi.fn();
    const { container, root } = await mountTitle(onSelectGenre);
    const buttons = () =>
      Array.from(
        container.querySelectorAll<HTMLButtonElement>(
          ".astrid-detail__genres .astrid-metadata-link",
        ),
      );
    expect(buttons().map((button) => button.textContent)).toEqual(["Science Fiction", "Drama"]);
    await act(async () => buttons()[0]!.click());
    expect(onSelectGenre).toHaveBeenLastCalledWith("Science Fiction", "movie");

    const more = container.querySelector<HTMLButtonElement>(".astrid-detail__genre-toggle");
    expect(more).not.toBeNull();
    await act(async () => more!.click());
    expect(buttons().map((button) => button.textContent)).toEqual([
      "Science Fiction",
      "Drama",
      "Action",
    ]);
    await act(async () => buttons()[2]!.click());
    expect(onSelectGenre).toHaveBeenLastCalledWith("Action", "movie");

    await act(async () => root.unmount());
    container.remove();
  });

  it("opens a title's year beside its genres", async () => {
    const openYear = vi.fn();
    const { container, root } = await mountTitle(() => {}, openYear);
    const link = container.querySelector<HTMLButtonElement>(
      ".astrid-detail__facts > span > .astrid-metadata-link",
    );
    expect(link?.textContent).toBe("1995");
    await act(async () => link!.click());
    expect(openYear).toHaveBeenCalledWith(1995, "movie");
    await act(async () => root.unmount());
    container.remove();
  });

  it("shows no year for a title without one", async () => {
    const { container, root } = await mountTitle(
      () => {},
      () => {},
      { year: undefined, genres: [] },
    );
    expect(container.querySelector(".astrid-detail__facts .astrid-metadata-link")).toBeNull();
    await act(async () => root.unmount());
    container.remove();
  });

  it("passes the series kind for a series title", async () => {
    const posts: BridgeRequest[] = [];
    const onSelectGenre = vi.fn();
    const { receive, bridge } = createShim((request) => posts.push(request));
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={new BridgeClient(bridge)}>
          <TitleDetailScreen
            itemID="series:1"
            openPerson={() => {}}
            openTitle={() => {}}
            onSelectGenre={onSelectGenre}
          />
        </BridgeProvider>,
      );
    });
    const request = posts.find((post) => post.command === "title.detail");
    const state: TitleDetailState = {
      schema: "title.state.v1",
      loading: "loaded",
      itemID: "series:1",
      detail: detail({ id: "series:1", kind: "series", title: "Show", isSeries: true }),
      seasons: [],
      episodesBySeason: {},
      isLoadingSeasons: false,
      isLoadingEpisodes: false,
      isLoadingCast: false,
      similar: [],
      isApplyingAction: false,
    };
    await act(async () => {
      receive({ id: request!.id, ok: true, result: state });
    });
    const genreButton = container.querySelector<HTMLButtonElement>(
      ".astrid-detail__genres .astrid-metadata-link",
    );
    await act(async () => genreButton!.click());
    expect(onSelectGenre).toHaveBeenLastCalledWith("Science Fiction", "series");

    await act(async () => root.unmount());
    container.remove();
  });

  it("narrows by more than genre and names what is applied", () => {
    const filters = withFilterValue(
      withFilterValue(undefined, "genre", "Drama"),
      "resolution",
      "2160p",
    );
    expect(libraryFilterKey(filters)).toBe("genre:Drama|resolution:2160p");
    expect(filters?.map(libraryFilterLabel)).toEqual(["Genre: Drama", "Resolution: 4K"]);
    expect(libraryFilterLabel({ kind: "audio_language", value: "fr" })).toBe("Audio: French");
    expect(withFilterValue(filters, "resolution", "")).toEqual([{ kind: "genre", value: "Drama" }]);
    expect(normalizeLibrarySort({ field: "bitrate", order: "desc" }).field).toBe("bitrate");
  });
});
