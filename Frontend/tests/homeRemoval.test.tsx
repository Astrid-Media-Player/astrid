import { describe, expect, it } from "vitest";
import { renderToStaticMarkup } from "react-dom/server";
import { createRoot } from "react-dom/client";
import { act } from "react";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import type { CatalogCardPayload, HomeState } from "../src/bridge/types";
import { isInContinueWatching } from "../src/features/home/continueWatching";
import { HomeScreen, HomeSkeleton, type HomeScreenState } from "../src/features/home/HomeScreen";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const noop = () => {};
const unusedBridge = new BridgeClient({
  send: () => Promise.reject({ code: "internal_error", message: "not used" }),
  on: () => () => {},
});

function card(id: string, title: string) {
  return {
    id,
    kind: "movie",
    title,
    genres: [],
    overview: "",
    headline: title,
    isDirectlyPlayable: true,
    isSeries: false,
    isPlayable: true,
    isWatched: false,
    isInWatchlist: false,
    positionSeconds: 100,
    durationSeconds: 1000,
    progressUpdatedAt: "2026-01-02T03:04:05.000Z",
    itemSource: "in_progress",
  };
}

function state(items: CatalogCardPayload[]): HomeState {
  return {
    schema: "home.state.v1",
    loading: "loaded",
    profile: undefined,
    accountName: "laura",
    libraries: [],
    rows: [
      {
        id: "default-continue-watching",
        sectionType: "continue_watching",
        title: "Continue Watching",
        isFeatured: false,
        isCustom: false,
        hasMore: false,
        items,
        collections: [],
      },
    ],
  };
}

describe("Continue Watching dismissal confirmation", () => {
  const movie = card("movie:heat-1995", "Heat");

  it.each(["watchlist", "recently_added", "next_up"])(
    "accepts removal when the movie remains in %s, even after the last card disappears",
    (sectionType) => {
      const page = state([card("movie:dune-2021", "Dune")]);
      page.rows.push({ ...page.rows[0]!, id: "other", sectionType, items: [movie] });
      expect(isInContinueWatching(page, movie.id)).toBe(false);
      page.rows.shift();
      expect(isInContinueWatching(page, movie.id)).toBe(false);
      expect(page.rows[0]?.items).toEqual([movie]);
    },
  );

  it("detects a remaining card by section type even with a custom row ID", () => {
    const page = state([movie]);
    page.rows[0]!.id = "custom-row";
    expect(isInContinueWatching(page, movie.id)).toBe(true);
  });
});

function homeWith(data: HomeState | undefined): HomeScreenState {
  return {
    data,
    error: undefined,
    loading: false,
    liveRevision: 0,
    reload: () => Promise.resolve(undefined),
  };
}

function renderHome(
  home: HomeScreenState,
  onEditHome?: () => void,
  removingIDs?: ReadonlySet<string>,
) {
  const page = document.createElement("div");
  page.innerHTML = renderToStaticMarkup(
    <HomeScreen
      home={home}
      onEditHome={onEditHome}
      removingIDs={removingIDs}
      openTitle={noop}
      openSection={noop}
      playCard={noop}
    />,
  );
  return page;
}

it("uses a square book slot only for a listening card and its dismissal placeholder", () => {
  const book: CatalogCardPayload = {
    ...card("audiobook:quiet-pines", "The Quiet Pines"),
    kind: "audiobook",
    progress: 0.1,
    listeningLabel: "15 min",
  };
  const page = state([book, card("movie:heat-1995", "Heat")]);
  page.rows[0]!.title = "Continue Listening";
  page.rows.push({ ...page.rows[0]!, id: "recent", sectionType: "recently_added", items: [book] });

  const home = homeWith(page);
  const loaded = renderHome(home);
  expect(loaded.querySelectorAll(".astrid-row__item[data-square-book]")).toHaveLength(1);
  const bookSlot = loaded.querySelector(".astrid-row__item[data-square-book]");
  expect(bookSlot?.querySelector('[data-layout="square"]')).not.toBeNull();
  expect(bookSlot?.querySelector(".astrid-poster-card__progress span")?.getAttribute("style")).toBe(
    "width:10%",
  );
  expect(bookSlot?.querySelector('button[aria-label="Play The Quiet Pines"]')).not.toBeNull();
  expect(bookSlot?.textContent).toContain("15 min left");
  expect(loaded.querySelector('.astrid-poster-card[data-layout="landscape"]')).not.toBeNull();

  const pending = renderHome(home, undefined, new Set([book.id]));
  expect(
    pending.querySelector(
      ".astrid-row__item[data-square-book][aria-busy] .astrid-grid-skeleton__poster:not([data-landscape])",
    ),
  ).not.toBeNull();
});

it("offers Edit Home alongside retry after a failed initial load only when connected", () => {
  const home = homeWith(undefined);
  home.error = { code: "internal_error", message: "Unable to load rows" };
  const actions = (onEditHome?: () => void) =>
    Array.from(
      renderHome(home, onEditHome).querySelectorAll("button"),
      (button) => button.textContent,
    );

  expect(actions(noop)).toEqual(["Try again", "Edit Home"]);
  expect(actions()).toEqual(["Try again"]);
});

it("keeps Edit Home in the heading even when there are no rows", () => {
  const home = homeWith({ ...state([]), rows: [] });
  const heading = (onEditHome?: () => void) =>
    renderHome(home, onEditHome).querySelector("header button");

  const edit = heading(noop);
  expect(edit?.textContent).toBe("Edit Home");
  expect(edit?.hasAttribute("disabled")).toBe(false);
  expect(heading()?.hasAttribute("disabled")).toBe(true);
});

// Removing a card from Continue Watching answers a refreshed Home page. The
// screen must render that page from the shell's state: it previously fetched
// its own copy of `home.layout`, so the card stayed until the screen was left
// and reopened.
describe("HomeScreen after removing a Continue Watching card", () => {
  it("drops the removed card from the row when the shell replaces the page", async () => {
    document.body.innerHTML = '<div id="app"></div>';
    const container = document.getElementById("app")!;
    const root = createRoot(container);
    const props = {
      openTitle: noop,
      openSection: noop,
      playCard: noop,
      removeFromContinueWatching: noop,
    };
    const render = (home: HomeScreenState, removingIDs?: Set<string>) =>
      act(async () => {
        root.render(
          <BridgeProvider bridge={unusedBridge}>
            <HomeScreen home={home} removingIDs={removingIDs} {...props} />
          </BridgeProvider>,
        );
      });

    await render(
      homeWith(state([card("movie:heat-1995", "Heat"), card("movie:dune-2021", "Dune")])),
    );
    expect(container.querySelector('[data-card-id="movie:heat-1995"]')).not.toBeNull();
    expect(container.querySelector('[data-card-id="movie:dune-2021"]')).not.toBeNull();

    const page = homeWith(
      state([card("movie:heat-1995", "Heat"), card("movie:dune-2021", "Dune")]),
    );
    await render(page, new Set(["movie:heat-1995"]));
    expect(container.querySelectorAll(".astrid-row__item")).toHaveLength(2);
    expect(
      container.querySelectorAll(".astrid-row__item[aria-busy] [data-landscape]"),
    ).toHaveLength(1);
    expect(container.querySelector('[data-card-id="movie:dune-2021"]')).not.toBeNull();

    // A rejected dismissal restores the original card.
    await render(page);
    expect(container.querySelector('[data-card-id="movie:heat-1995"]')).not.toBeNull();
    expect(container.querySelector(".astrid-row__item[aria-busy]")).toBeNull();

    // The dismissal's answer: the refreshed page no longer lists Heat.
    await render(homeWith(state([card("movie:dune-2021", "Dune")])));
    expect(container.querySelector('[data-card-id="movie:heat-1995"]')).toBeNull();
    expect(container.querySelector('[data-card-id="movie:dune-2021"]')).not.toBeNull();

    await act(async () => {
      root.unmount();
    });
    document.body.innerHTML = "";
  });
});

it("reserves wide Continue Watching cards followed by full poster strips", () => {
  const container = document.createElement("div");
  container.innerHTML = renderToStaticMarkup(<HomeSkeleton />);
  const rows = container.querySelectorAll(".astrid-row");
  expect(rows[0]?.querySelectorAll("[data-landscape]").length).toBeGreaterThanOrEqual(10);
  expect(rows.length).toBeGreaterThanOrEqual(3);
  for (const row of Array.from(rows).slice(1)) {
    expect(
      row.querySelectorAll(".astrid-grid-skeleton__poster:not([data-landscape])").length,
    ).toBeGreaterThanOrEqual(16);
  }
});
