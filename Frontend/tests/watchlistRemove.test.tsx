import { afterEach, describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import { createShim } from "../src/bridge/shim";
import { Commands } from "../src/bridge/types";
import type { BridgeRequest, BrowseGridState, CatalogCardPayload } from "../src/bridge/types";
import { BrowseScreen } from "../src/features/home/BrowseScreen";
import { nextCardFlag } from "../src/features/home/HomeShell";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function card(overrides: Partial<CatalogCardPayload> = {}): CatalogCardPayload {
  return {
    id: "series:other",
    kind: "series",
    title: "Other Show",
    overview: "",
    genres: [],
    headline: "Other Show",
    isDirectlyPlayable: false,
    isSeries: true,
    isPlayable: true,
    isWatched: false,
    isInWatchlist: true,
    userState: { played: false, isFavorite: false, inWatchlist: true },
    ...overrides,
  };
}

function watchlistState(items: CatalogCardPayload[]): BrowseGridState {
  return {
    schema: "browse.state.v1",
    kind: "watchlist",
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

function mountBrowse(toggleWatchlist: (card: CatalogCardPayload) => Promise<boolean>) {
  const posts: BridgeRequest[] = [];
  const { receive, bridge } = createShim((request) => {
    posts.push(request);
    if (request.command === Commands.browseGrid) {
      queueMicrotask(() =>
        receive({ id: request.id, ok: true, result: watchlistState([card()]) }),
      );
    }
  });
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  const render = async () => {
    await act(async () => {
      root.render(
        <BridgeProvider bridge={new BridgeClient(bridge)}>
          <BrowseScreen
            kind="watchlist"
            openTitle={() => {}}
            playCard={() => {}}
            toggleWatchlist={toggleWatchlist}
          />
        </BridgeProvider>,
      );
    });
  };
  return { posts, container, root, render };
}

async function chooseWatchlistAction(container: HTMLElement, label: string) {
  const open = container.querySelector<HTMLElement>(".astrid-poster-card__open");
  await act(async () => {
    open?.dispatchEvent(new MouseEvent("contextmenu", { bubbles: true, cancelable: true, clientX: 40, clientY: 40 }));
  });
  const item = Array.from(document.querySelectorAll(".astrid-context-menu [role='menuitem']")).find((node) =>
    node.textContent?.includes(label),
  ) as HTMLElement | undefined;
  if (!item) throw new Error(`no menu item labelled ${label}`);
  await act(async () => {
    item.click();
  });
}

describe("Watchlist grid removal", () => {
  it("offers Remove from Watchlist on a watchlist card and re-reads the grid after the server confirms it", async () => {
    const calls: CatalogCardPayload[] = [];
    const toggleWatchlist = (item: CatalogCardPayload) => {
      calls.push(item);
      return Promise.resolve(true);
    };
    const { container, root, posts, render } = mountBrowse(toggleWatchlist);
    await render();
    // Let the browse.grid answer land.
    await act(async () => {});
    expect(container.querySelector('[data-card-id="series:other"]')).not.toBeNull();
    const gridsBefore = posts.filter((post) => post.command === Commands.browseGrid).length;

    await chooseWatchlistAction(container, "Remove from Watchlist");

    expect(calls).toHaveLength(1);
    expect(calls[0]?.id).toBe("series:other");
    // The shell's toggle announced success: the grid re-reads the server's
    // watchlist (the native cache was dropped on the same confirmed write).
    await act(async () => {});
    expect(posts.filter((post) => post.command === Commands.browseGrid).length).toBe(gridsBefore + 1);
    act(() => root.unmount());
  });

  it("does not re-read the grid when the server refuses the removal", async () => {
    const toggleWatchlist = () => Promise.resolve(false);
    const { container, root, posts, render } = mountBrowse(toggleWatchlist);
    await render();
    await act(async () => {});
    const gridsBefore = posts.filter((post) => post.command === Commands.browseGrid).length;

    await chooseWatchlistAction(container, "Remove from Watchlist");

    await act(async () => {});
    expect(posts.filter((post) => post.command === Commands.browseGrid).length).toBe(gridsBefore);
    act(() => root.unmount());
  });
});

describe("nextCardFlag", () => {
  it("asks to remove an item the card shows as on the watchlist", () => {
    expect(nextCardFlag("watchlist", card({ userState: { played: false, isFavorite: false, inWatchlist: true } }), {})).toBe(false);
  });

  it("asks to add an item the card shows as not on the watchlist", () => {
    expect(nextCardFlag("watchlist", card({ userState: { played: false, isFavorite: false, inWatchlist: false } }), {})).toBe(true);
  });

  it("honours an in-place override over the card's own state", () => {
    const listed = card({ userState: { played: false, isFavorite: false, inWatchlist: true } });
    expect(nextCardFlag("watchlist", listed, { "series:other": { inWatchlist: false } })).toBe(true);
    const unlisted = card({ userState: { played: false, isFavorite: false, inWatchlist: false } });
    expect(nextCardFlag("watchlist", unlisted, { "series:other": { inWatchlist: true } })).toBe(false);
  });

  it("does the same for favourites", () => {
    expect(nextCardFlag("favorite", card({ userState: { played: false, isFavorite: true, inWatchlist: false } }), {})).toBe(false);
    expect(nextCardFlag("favorite", card({ userState: { played: false, isFavorite: false, inWatchlist: false } }), {})).toBe(true);
  });
});
