import { afterEach, describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { Commands } from "../src/bridge/types";
import type { BridgeRequest, BrowseGridState, CatalogCardPayload } from "../src/bridge/types";
import { BrowseScreen } from "../src/features/home/BrowseScreen";
import { sidebarSelectionFor } from "../src/features/home/HomeShell";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function card(overrides: Partial<CatalogCardPayload> = {}): CatalogCardPayload {
  return {
    id: "movie:heat-1995",
    kind: "movie",
    title: "Heat",
    overview: "",
    genres: [],
    headline: "Heat",
    isDirectlyPlayable: true,
    isSeries: false,
    isPlayable: true,
    isWatched: false,
    isInWatchlist: false,
    userState: { played: false, isFavorite: true, inWatchlist: false },
    ...overrides,
  };
}

function favouritesState(items: CatalogCardPayload[]): BrowseGridState {
  return {
    schema: "browse.state.v1",
    kind: "favorites",
    loading: "loaded",
    items,
    watchRecords: {},
    hasMore: false,
    isLoadingMore: false,
  };
}

afterEach(() => {
  document.body.innerHTML = "";
});

function mountFavourites(
  answer: (request: BridgeRequest) => BrowseGridState | { error: string } | null,
  props: {
    openTitle?: (itemID: string) => void;
    toggleFavorite?: (card: CatalogCardPayload) => Promise<boolean>;
  } = {},
) {
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => {
    posts.push(request);
    const result = answer(request);
    if (result === null) return;
    queueMicrotask(() => {
      if ("error" in result) {
        receive({
          id: request.id,
          ok: false,
          error: { code: "internal_error", message: result.error },
        });
      } else {
        receive({ id: request.id, ok: true, result });
      }
    });
  });
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  const render = async () => {
    await act(async () => {
      root.render(
        <BridgeProvider bridge={new BridgeClient(bridge)}>
          <BrowseScreen
            kind="favorites"
            openTitle={props.openTitle ?? (() => {})}
            playCard={() => {}}
            toggleFavorite={props.toggleFavorite}
          />
        </BridgeProvider>,
      );
    });
  };
  return { posts, container, root, render };
}

async function chooseMenuAction(container: HTMLElement, label: string) {
  const open = container.querySelector<HTMLElement>(".astrid-poster-card__open");
  await act(async () => {
    open?.dispatchEvent(
      new MouseEvent("contextmenu", { bubbles: true, cancelable: true, clientX: 40, clientY: 40 }),
    );
  });
  const item = Array.from(document.querySelectorAll(".astrid-context-menu [role='menuitem']")).find(
    (node) => node.textContent?.includes(label),
  ) as HTMLElement | undefined;
  if (!item) throw new Error(`no menu item labelled ${label}`);
  await act(async () => {
    item.click();
  });
}

describe("Favourites page", () => {
  it("asks the bridge for the favourites grid and titles the page Favourites", async () => {
    const { container, root, posts, render } = mountFavourites((request) =>
      request.command === Commands.browseGrid ? favouritesState([card()]) : null,
    );
    await render();
    await act(async () => {});

    const gridRequest = posts.find((post) => post.command === Commands.browseGrid);
    expect(gridRequest?.payload).toEqual({ kind: "favorites" });
    expect(container.querySelector(".astrid-page__title")?.textContent).toBe("Favourites");
    expect(container.querySelector('[data-card-id="movie:heat-1995"]')).not.toBeNull();
    act(() => root.unmount());
  });

  it("shows every favourited media type in the grid", async () => {
    const items = [
      card({ id: "movie:heat-1995", kind: "movie", title: "Heat", headline: "Heat" }),
      card({
        id: "series:lost",
        kind: "series",
        title: "Lost",
        headline: "Lost",
        isSeries: true,
        isPlayable: true,
        isDirectlyPlayable: false,
      }),
      card({
        id: "episode:lost-s01e01",
        kind: "episode",
        title: "Pilot",
        seriesTitle: "Lost",
        seriesID: "series:lost",
        headline: "Lost",
        subtitle: "S1 E1 · Pilot",
        isDirectlyPlayable: true,
        isPlayable: true,
      }),
      card({ id: "audiobook:dune", kind: "audiobook", title: "Dune", headline: "Dune" }),
      card({ id: "ebook:dune", kind: "ebook", title: "Dune", headline: "Dune" }),
      card({
        id: "podcast:show",
        kind: "podcast",
        title: "A Podcast",
        headline: "A Podcast",
        isDirectlyPlayable: false,
        isPlayable: false,
      }),
      card({
        id: "podcast_episode:show-1",
        kind: "podcast_episode",
        title: "Episode 1",
        headline: "Episode 1",
        isDirectlyPlayable: false,
        isPlayable: false,
      }),
    ];
    const { container, root, render } = mountFavourites((request) =>
      request.command === Commands.browseGrid ? favouritesState(items) : null,
    );
    await render();
    await act(async () => {});

    for (const item of items) {
      expect(container.querySelector(`[data-card-id="${item.id}"]`)).not.toBeNull();
    }
    act(() => root.unmount());
  });

  it("shows a polished empty state with no favourites", async () => {
    const { container, root, render } = mountFavourites((request) =>
      request.command === Commands.browseGrid ? favouritesState([]) : null,
    );
    await render();
    await act(async () => {});

    expect(container.querySelector(".astrid-grid")).toBeNull();
    expect(container.querySelector(".astrid-state__title")?.textContent).toBe("No favourites yet");
    expect(container.querySelector(".astrid-state__detail")?.textContent).toBe(
      "Right-click any movie or series and choose Add to Favourites to find it here later.",
    );
    act(() => root.unmount());
  });

  it("shows an error state with a retry when retrieval fails", async () => {
    let attempts = 0;
    const { container, root, render } = mountFavourites((request) => {
      if (request.command !== Commands.browseGrid) return null;
      attempts += 1;
      return attempts === 1 ? { error: "The server is unreachable." } : favouritesState([card()]);
    });
    await render();
    await act(async () => {});

    expect(container.querySelector(".astrid-state__title")?.textContent).toBe(
      "Unable to load this page",
    );
    expect(container.querySelector(".astrid-state__detail")?.textContent).toBe(
      "The server is unreachable.",
    );
    const retry = Array.from(container.querySelectorAll("button")).find((button) =>
      button.textContent?.includes("Try again"),
    ) as HTMLButtonElement | undefined;
    expect(retry).toBeDefined();
    await act(async () => {
      retry?.click();
    });
    await act(async () => {});
    expect(container.querySelector('[data-card-id="movie:heat-1995"]')).not.toBeNull();
    act(() => root.unmount());
  });

  it("opens the correct detail view when a card is selected", async () => {
    const opened: string[] = [];
    const { container, root, render } = mountFavourites(
      (request) => (request.command === Commands.browseGrid ? favouritesState([card()]) : null),
      { openTitle: (itemID) => opened.push(itemID) },
    );
    await render();
    await act(async () => {});

    const open = container.querySelector<HTMLButtonElement>(".astrid-poster-card__open");
    await act(async () => {
      open?.click();
    });
    expect(opened).toEqual(["movie:heat-1995"]);
    act(() => root.unmount());
  });

  it("offers Remove from Favourites and re-reads the grid after the server confirms it", async () => {
    const calls: CatalogCardPayload[] = [];
    const toggleFavorite = (item: CatalogCardPayload) => {
      calls.push(item);
      return Promise.resolve(true);
    };
    const { container, root, posts, render } = mountFavourites(
      (request) => (request.command === Commands.browseGrid ? favouritesState([card()]) : null),
      { toggleFavorite },
    );
    await render();
    await act(async () => {});
    const gridsBefore = posts.filter((post) => post.command === Commands.browseGrid).length;

    await chooseMenuAction(container, "Remove from Favourites");

    expect(calls).toHaveLength(1);
    expect(calls[0]?.id).toBe("movie:heat-1995");
    await act(async () => {});
    expect(posts.filter((post) => post.command === Commands.browseGrid).length).toBe(
      gridsBefore + 1,
    );
    act(() => root.unmount());
  });

  it("does not re-read the grid when the server refuses the removal", async () => {
    const toggleFavorite = () => Promise.resolve(false);
    const { container, root, posts, render } = mountFavourites(
      (request) => (request.command === Commands.browseGrid ? favouritesState([card()]) : null),
      { toggleFavorite },
    );
    await render();
    await act(async () => {});
    const gridsBefore = posts.filter((post) => post.command === Commands.browseGrid).length;

    await chooseMenuAction(container, "Remove from Favourites");

    await act(async () => {});
    expect(posts.filter((post) => post.command === Commands.browseGrid).length).toBe(gridsBefore);
    act(() => root.unmount());
  });

  it("keeps the Watchlist page independent: its kind still asks for watchlist", async () => {
    const posts: BridgeRequest[] = [];
    const { receive, bridge } = createShim((request) => {
      posts.push(request);
      if (request.command === Commands.browseGrid) {
        queueMicrotask(() =>
          receive({
            id: request.id,
            ok: true,
            result: { ...favouritesState([card()]), kind: "watchlist" },
          }),
        );
      }
    });
    const container = document.createElement("div");
    document.body.appendChild(container);
    const root = createRoot(container);
    await act(async () => {
      root.render(
        <BridgeProvider bridge={new BridgeClient(bridge)}>
          <BrowseScreen kind="watchlist" openTitle={() => {}} playCard={() => {}} />
        </BridgeProvider>,
      );
    });
    await act(async () => {});
    expect(posts.find((post) => post.command === Commands.browseGrid)?.payload).toEqual({
      kind: "watchlist",
    });
    expect(container.querySelector(".astrid-page__title")?.textContent).toBe("Watchlist");
    act(() => root.unmount());
  });
});

describe("Favourites navigation", () => {
  it("highlights Favourites while its section is open", () => {
    const home = { libraries: [], rows: [] };
    expect(sidebarSelectionFor({ kind: "section", sidebar: "favorites" }, home)).toBe("favorites");
    expect(sidebarSelectionFor({ kind: "section", sidebar: "watchlist" }, home)).toBe("watchlist");
  });
});
