import { act, createRef } from "react";
import { createRoot } from "react-dom/client";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import type {
  BridgeRequest,
  CatalogCardPayload,
  SearchScope,
  SearchState,
} from "../src/bridge/types";
import { SearchField } from "../src/features/search/SearchField";
import { SearchScreen } from "../src/features/search/SearchScreen";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const noop = () => {};
const actions = { scope: "video" as const, openTitle: noop, openPerson: noop, playCard: noop };
let cleanup: (() => Promise<void>) | undefined;

beforeEach(() => vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout", "performance"] }));
afterEach(async () => {
  await cleanup?.();
  cleanup = undefined;
  vi.useRealTimers();
});

function mount(preview: boolean) {
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => {
    posts.push(request);
    const empty: Record<string, unknown> = {
      "search.suggestions": {
        scopes: [
          { id: "video", title: "Video" },
          { id: "movie", title: "Movies" },
        ],
        scopesAvailable: true,
        topResults: [],
        people: [],
      },
      "search.facets": {
        values: [
          { value: "Drama", count: 1 },
          { value: "Comedy", count: 1 },
        ],
      },
    };
    if (request.command in empty) {
      queueMicrotask(() => receive({ id: request.id, ok: true, result: empty[request.command] }));
    }
  });
  const client = new BridgeClient(bridge);
  const container = document.createElement("div");
  document.body.append(container);
  const root = createRoot(container);
  const input = createRef<HTMLInputElement>();
  cleanup = async () => {
    await act(async () => root.unmount());
    container.remove();
  };

  const render = (query: string, scope: SearchScope = "video", genre?: string) =>
    act(async () => {
      root.render(
        <BridgeProvider bridge={client}>
          {preview ? (
            <SearchField
              {...actions}
              input={input}
              value={query}
              onChange={noop}
              onClear={noop}
              onSubmit={noop}
            />
          ) : (
            <SearchScreen
              {...actions}
              query={query}
              scope={scope}
              genre={genre}
              onScopeChange={noop}
            />
          )}
        </BridgeProvider>,
      );
    });

  const lastRequest = (query: string) => {
    const request = [...posts]
      .reverse()
      .find(
        (post) =>
          post.command === "search.query" && (post.payload as { query: string }).query === query,
      );
    expect(request).toBeDefined();
    return request!;
  };

  const respond = (
    query: string,
    title?: string,
    failure?: string,
    request = lastRequest(query),
  ) => {
    const { scope, genre } = request.payload as { scope?: SearchScope; genre?: string };
    const items: CatalogCardPayload[] = title
      ? [
          {
            id: `movie:${title}`,
            kind: "movie",
            title,
            headline: title,
            overview: "",
            posterURL: "/poster.jpg",
            genres: [],
            isDirectlyPlayable: true,
            isSeries: false,
            isPlayable: true,
            isWatched: false,
            isInWatchlist: false,
          },
        ]
      : [];
    const result: SearchState = {
      schema: "search.state.v1",
      query,
      scope: scope ?? "video",
      loading: failure ? "failed" : "loaded",
      failure: failure
        ? { kind: "unreachable", title: failure, message: failure, canRetry: true }
        : undefined,
      items,
      people: [],
      total: items.length,
      totalExact: true,
      hasMore: false,
      isLoadingMore: false,
      semanticUsed: false,
      offersFacets: false,
      genreFilter: genre || undefined,
    };
    return act(async () => receive({ id: request.id, ok: true, result }));
  };

  return {
    render,
    respond,
    lastRequest,
    posts,
    input,
    focus: () => act(async () => input.current?.focus()),
    row: () => container.querySelector(".quick-row"),
    artwork: () => container.querySelector<HTMLImageElement>(".astrid-poster-card__media img"),
    scopes: () => container.querySelector('[aria-label="Search scope"]'),
    genre: () => container.querySelector('button[aria-label^="Genre"]'),
    chipRow: () => container.querySelector(".astrid-filters__active"),
    resultState: () => container.querySelector(".astrid-state"),
    spinner: () => container.querySelector('[role="status"] .astrid-spin'),
    skeleton: () => container.querySelector('[role="status"][aria-busy="true"]'),
    text: () => container.textContent,
  };
}

const tick = (ms: number) => act(async () => void (await vi.advanceTimersByTimeAsync(ms)));

describe("search loading", () => {
  it("keeps focus and skips the quick-search spinner on rapid edits and a fast reply", async () => {
    const view = mount(true);
    await view.render("h");
    await view.focus();
    const input = view.input.current;
    for (const query of ["he", "hea", "heat"]) {
      await tick(120);
      await view.render(query);
      expect(view.spinner()).toBeNull();
      expect(document.activeElement).toBe(input);
    }
    await tick(300);
    await view.respond("heat", "Heat");
    expect(view.row()?.textContent).toContain("Heat");
    await view.respond("he", "Obsolete");
    expect(view.text()).not.toContain("Obsolete");
    expect(view.spinner()).toBeNull();
  });

  it("keeps the same rows and indicator during a slow search superseded by more typing", async () => {
    const view = mount(true);
    await view.render("he");
    await view.focus();
    await view.respond("he", "The Heat");
    const row = view.row();
    await view.render("hea");
    await tick(449);
    expect(view.row()).toBe(row);
    expect(view.spinner()).toBeNull();
    await tick(1);
    const spinner = view.spinner();
    expect(spinner).not.toBeNull();
    await view.render("heat");
    await view.respond("hea", "Obsolete");
    expect(view.spinner()).toBe(spinner);
    expect(view.row()).toBe(row);

    await view.respond("heat", "Heat");
    await tick(199);
    expect(view.spinner()).toBe(spinner);
    await tick(1);
    expect(view.spinner()).toBeNull();
    expect(view.row()?.textContent).toContain("Heat");
    expect(view.row()).not.toBe(row);
    expect(view.text()).not.toContain("Obsolete");
  });

  it("clears the quick-search session and handles an empty result and a genuine failure", async () => {
    const view = mount(true);
    await view.render("heat");
    await view.focus();
    await tick(450);
    expect(view.spinner()).not.toBeNull();
    await view.render("");
    expect(view.spinner()).toBeNull();
    expect(view.text()).toContain("Recent searches");
    expect(view.lastRequest("").payload).toEqual({ query: "", preview: true });
    await view.respond("heat", "Obsolete");
    expect(view.text()).not.toContain("Obsolete");
    expect(document.activeElement).toBe(view.input.current);
    await view.render("heatt");
    await view.respond("heatt");
    expect(view.text()).toContain("No results found");
    await view.render("new");
    await view.respond("new", undefined, "Search failed");
    expect(view.text()).toContain("Search failed");
    expect(view.text()).not.toContain("No results found");
  });

  it("delays the full-page skeleton and retains loaded rows during subsequent searches", async () => {
    const view = mount(false);
    await view.render("heat");
    await tick(199);
    expect(view.skeleton()).toBeNull();
    await tick(1);
    expect(view.skeleton()).not.toBeNull();
    await view.respond("heat", "Heat");
    await tick(200);
    expect(view.skeleton()).toBeNull();
    expect(view.text()).toContain("Heat");

    await view.render("collateral");
    await tick(199);
    expect(view.text()).toContain("Heat");
    expect(view.spinner()).toBeNull();
    await tick(1);
    expect(view.text()).toContain("Heat");
    expect(view.spinner()).not.toBeNull();
    expect(view.skeleton()).toBeNull();
    await view.respond("collateral", "Collateral");
    await tick(200);
    expect(view.text()).toContain("Collateral");
    expect(view.text()).not.toContain("Heat");
  });

  it("applies scope and genre immediately without remounting controls or shared artwork", async () => {
    const view = mount(false);
    await view.render("heat");
    await view.respond("heat", "Heat");
    const scopes = view.scopes();
    const movies = [...scopes!.querySelectorAll("button")].find(
      (el) => el.textContent === "Movies",
    );
    const genre = view.genre();
    const chipRow = view.chipRow();
    const artwork = view.artwork();
    expect(artwork).not.toBeNull();
    await act(async () => artwork?.dispatchEvent(new Event("load")));
    expect(artwork?.hasAttribute("data-artwork-loading")).toBe(false);

    await act(async () => movies?.focus());
    await view.render("heat", "movie");
    expect(movies?.getAttribute("aria-pressed")).toBe("true");
    expect(document.activeElement).toBe(movies);
    expect(view.scopes()).toBe(scopes);
    expect(view.genre()).toBe(genre);
    const movieRequest = view.lastRequest("heat");

    await view.render("heat", "movie", "Drama");
    expect(genre?.getAttribute("aria-label")).toBe("Genre: Drama");
    expect(view.chipRow()).toBe(chipRow);
    await tick(500);
    expect(view.artwork()).toBe(artwork);
    expect(view.spinner()).toBeNull();
    expect(view.skeleton()).toBeNull();

    await view.respond("heat", "Heat");
    await view.respond("heat", "Obsolete", undefined, movieRequest);
    expect(view.artwork()).toBe(artwork);
    expect(artwork?.hasAttribute("data-artwork-loading")).toBe(false);
    expect(view.text()).not.toContain("Obsolete");
    expect(view.posts.filter(({ command }) => command === "search.suggestions")).toHaveLength(1);
    expect(view.posts.filter(({ command }) => command === "search.facets")).toHaveLength(2);
  });

  it("holds an empty result through rapid filter reversals and shows only the latest failure", async () => {
    const view = mount(false);
    await view.render("heat", "video", "Comedy");
    await view.respond("heat");
    expect(view.text()).toContain("No results");
    const empty = view.resultState();
    expect(empty).not.toBeNull();

    await view.render("heat", "video", "Drama");
    const obsolete = view.lastRequest("heat");
    await view.render("heat", "video", "Comedy");
    await view.respond("heat", "Obsolete", undefined, obsolete);
    await tick(500);
    expect(view.resultState()).toBe(empty);
    expect(view.text()).toContain("No results");
    expect(view.text()).not.toContain("Obsolete");
    expect(view.spinner()).toBeNull();
    expect(view.skeleton()).toBeNull();

    await view.respond("heat", undefined, "Search failed");
    expect(view.text()).toContain("Search failed");
    expect(view.text()).not.toContain("No results");
  });
});
