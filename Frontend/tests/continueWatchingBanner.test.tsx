import { act } from "react";
import { createRoot } from "react-dom/client";
import { describe, expect, it } from "vitest";
import { BridgeProvider } from "../src/app/BridgeContext";
import { BridgeClient } from "../src/bridge/client";
import type { CatalogCardPayload, HomeState } from "../src/bridge/types";
import { HomeScreen, type HomeScreenState } from "../src/features/home/HomeScreen";
import { mostRecentContinueWatchingItem } from "../src/features/home/continueWatching";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const unusedBridge = new BridgeClient({
  send: () => Promise.reject({ code: "internal_error", message: "not used" }),
  on: () => () => {},
});

function card(
  id: string,
  headline: string,
  progressUpdatedAt?: string,
  extra: Partial<CatalogCardPayload> = {},
): CatalogCardPayload {
  return {
    id,
    kind: "movie",
    title: headline,
    genres: [],
    overview: "",
    headline,
    isDirectlyPlayable: true,
    isSeries: false,
    isPlayable: true,
    isWatched: false,
    isInWatchlist: false,
    positionSeconds: 100,
    durationSeconds: 1000,
    progress: 0.25,
    progressUpdatedAt,
    itemSource: "in_progress",
    ...extra,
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

function homeWith(data: HomeState): HomeScreenState {
  return {
    data,
    error: undefined,
    loading: false,
    reload: () => Promise.resolve(undefined),
  };
}

describe("most recent Continue Watching banner", () => {
  it("chooses the item with the latest progress update, not the first card", () => {
    const older = card("movie:heat-1995", "Heat", "2026-01-02T03:04:05.000Z");
    const newer = card("episode:severance-s01e02", "Severance", "2026-01-03T04:05:06.000Z", {
      kind: "episode",
      seriesTitle: "Severance",
      seriesID: "series:severance",
    });
    expect(mostRecentContinueWatchingItem(state([older, newer]))).toBe(newer);
  });

  it("falls back to the first card when timestamps are missing or invalid", () => {
    const first = card("movie:heat-1995", "Heat", "not-a-date");
    const second = card("movie:dune-2021", "Dune");
    expect(mostRecentContinueWatchingItem(state([first, second]))).toBe(first);
    expect(mostRecentContinueWatchingItem(state([]))).toBeUndefined();
    expect(mostRecentContinueWatchingItem(undefined)).toBeUndefined();
  });

  it("renders the banner only when enabled and plays its card", async () => {
    document.body.innerHTML = '<div id="app"></div>';
    const container = document.getElementById("app")!;
    const root = createRoot(container);
    const older = card("movie:heat-1995", "Heat", "2026-01-02T03:04:05.000Z");
    const newer = card("episode:severance-s01e02", "Severance", "2026-01-03T04:05:06.000Z", {
      kind: "episode",
      seriesTitle: "Severance",
      seriesID: "series:severance",
      subtitle: "S1 E2 · Half Loop",
      overview: "Mark attends a wellness session.",
    });
    const opened: string[] = [];
    const played: CatalogCardPayload[] = [];
    let hidden = 0;
    const render = (continueWatchingBanner?: boolean) =>
      act(async () => {
        root.render(
          <BridgeProvider bridge={unusedBridge}>
            <HomeScreen
              home={homeWith(state([older, newer]))}
              openTitle={(itemID) => opened.push(itemID)}
              openSection={() => {}}
              playCard={(card) => played.push(card)}
              continueWatchingBanner={continueWatchingBanner}
              onHideContinueWatchingBanner={() => {
                hidden += 1;
              }}
            />
          </BridgeProvider>,
        );
      });

    await render();
    expect(container.querySelector(".astrid-continue-banner")).toBeNull();

    await render(true);
    const banner = container.querySelector<HTMLElement>(".astrid-continue-banner");
    expect(banner?.dataset.cardId).toBe(newer.id);
    expect(banner?.textContent).toContain("Severance");
    expect(banner?.textContent).toContain("S1 E2 · Half Loop");
    const progress = banner?.querySelector('.astrid-continue-banner__play [role="progressbar"]');
    expect(progress?.getAttribute("aria-valuenow")).toBe("25");

    const play = banner?.querySelector<HTMLButtonElement>('[data-variant="primary"]');
    await act(async () => {
      play?.dispatchEvent(
        new MouseEvent("contextmenu", { bubbles: true, clientX: 20, clientY: 20 }),
      );
    });
    expect(document.querySelector(".astrid-context-menu")).toBeNull();

    await act(async () => {
      play?.click();
    });
    expect(played).toEqual([newer]);

    await act(async () => {
      banner?.querySelector<HTMLButtonElement>(".astrid-continue-banner__title")?.click();
    });
    expect(opened).toEqual(["series:severance"]);

    await act(async () => {
      banner?.dispatchEvent(
        new MouseEvent("contextmenu", { bubbles: true, clientX: 20, clientY: 20 }),
      );
    });
    const hide = document.querySelector<HTMLButtonElement>(".astrid-context-menu__item");
    expect(hide?.textContent).toContain("Hide Continue Watching banner");
    await act(async () => {
      banner?.dispatchEvent(
        new MouseEvent("mousedown", { bubbles: true, clientX: 20, clientY: 20 }),
      );
    });
    expect(document.querySelector(".astrid-context-menu")).toBeNull();

    await act(async () => {
      banner?.dispatchEvent(
        new MouseEvent("contextmenu", { bubbles: true, clientX: 20, clientY: 20 }),
      );
    });
    const hideAgain = document.querySelector<HTMLButtonElement>(".astrid-context-menu__item");
    expect(hideAgain?.textContent).toContain("Hide Continue Watching banner");
    await act(async () => {
      hideAgain?.click();
    });
    expect(hidden).toBe(1);

    await act(async () => {
      root.unmount();
    });
    document.body.innerHTML = "";
  });

  it("fades the banner to the new latest item when Continue Watching changes", async () => {
    document.body.innerHTML = '<div id="app"></div>';
    const container = document.getElementById("app")!;
    const root = createRoot(container);
    const older = card("movie:heat-1995", "Heat", "2026-01-02T03:04:05.000Z");
    const newer = card("movie:dune-2021", "Dune", "2026-01-03T04:05:06.000Z");
    const render = (items: CatalogCardPayload[]) =>
      act(async () => {
        root.render(
          <BridgeProvider bridge={unusedBridge}>
            <HomeScreen
              home={homeWith(state(items))}
              openTitle={() => {}}
              openSection={() => {}}
              playCard={() => {}}
              continueWatchingBanner
            />
          </BridgeProvider>,
        );
      });

    await render([older, newer]);
    expect(container.querySelector(".astrid-continue-banner")?.getAttribute("data-card-id")).toBe(
      newer.id,
    );

    await render([older]);
    expect(
      container
        .querySelector(".astrid-continue-banner-layer--leaving .astrid-continue-banner")
        ?.getAttribute("data-card-id"),
    ).toBe(newer.id);
    expect(
      container
        .querySelector(".astrid-continue-banner-layer--entering .astrid-continue-banner")
        ?.getAttribute("data-card-id"),
    ).toBe(older.id);
    expect(
      container
        .querySelector(".astrid-continue-banner-layer--leaving button")
        ?.getAttribute("tabindex"),
    ).toBe("-1");

    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 450));
    });
    expect(container.querySelectorAll(".astrid-continue-banner-layer")).toHaveLength(1);
    expect(container.querySelector(".astrid-continue-banner")?.getAttribute("data-card-id")).toBe(
      older.id,
    );

    await act(async () => {
      root.unmount();
    });
    document.body.innerHTML = "";
  });

  it("does not offer expansion for a banner overview that fits", async () => {
    document.body.innerHTML = '<div id="app"></div>';
    const container = document.getElementById("app")!;
    const root = createRoot(container);
    const recent = card("movie:heat-1995", "Heat", "2026-01-03T04:05:06.000Z", {
      overview: "A crew of thieves.",
    });
    await act(async () => {
      root.render(
        <BridgeProvider bridge={unusedBridge}>
          <HomeScreen
            home={homeWith(state([recent]))}
            openTitle={() => {}}
            openSection={() => {}}
            playCard={() => {}}
            continueWatchingBanner
          />
        </BridgeProvider>,
      );
    });

    const overview = container.querySelector(".astrid-continue-banner__overview");
    expect(overview?.classList.contains("is-collapsed")).toBe(false);
    expect(container.querySelector(".astrid-continue-banner__overview-toggle")).toBeNull();

    await act(async () => {
      root.unmount();
    });
    document.body.innerHTML = "";
  });

  it("expands a long banner overview, collapses it and resets for a new item", async () => {
    document.body.innerHTML = '<div id="app"></div>';
    const container = document.getElementById("app")!;
    const root = createRoot(container);
    const longOverview =
      "Mark attends a wellness session while the team at Lumon investigates the circumstances surrounding his arrival and the true purpose of the severed floor.";
    const newer = card("episode:severance-s01e02", "Severance", "2026-01-03T04:05:06.000Z", {
      kind: "episode",
      seriesTitle: "Severance",
      seriesID: "series:severance",
      subtitle: "S1 E2 · Half Loop",
      overview: longOverview,
    });
    const older = card("movie:heat-1995", "Heat", "2026-01-02T03:04:05.000Z", {
      overview: longOverview,
    });
    const render = (items: CatalogCardPayload[]) =>
      act(async () => {
        root.render(
          <BridgeProvider bridge={unusedBridge}>
            <HomeScreen
              home={homeWith(state(items))}
              openTitle={() => {}}
              openSection={() => {}}
              playCard={() => {}}
              continueWatchingBanner
            />
          </BridgeProvider>,
        );
      });
    const currentLayer = () => container.querySelector(".astrid-continue-banner-layer--entering");
    const overview = () =>
      currentLayer()?.querySelector<HTMLElement>(".astrid-continue-banner__overview");
    const toggle = () =>
      currentLayer()?.querySelector<HTMLButtonElement>(".astrid-continue-banner__overview-toggle");

    await render([older, newer]);
    expect(overview()?.classList.contains("is-collapsed")).toBe(true);
    expect(
      overview()
        ?.closest<HTMLElement>(".astrid-continue-banner__overview-wrap")
        ?.style.getPropertyValue("--expandable-lines"),
    ).toBe("2");
    expect(toggle()?.textContent).toBe("Show more");
    expect(toggle()?.getAttribute("aria-expanded")).toBe("false");
    expect(toggle()?.getAttribute("aria-controls")).toBe(overview()?.id);

    await act(async () => toggle()!.click());
    expect(overview()?.classList.contains("is-collapsed")).toBe(false);
    expect(toggle()?.textContent).toBe("Show less");
    expect(toggle()?.getAttribute("aria-expanded")).toBe("true");

    await act(async () => toggle()!.click());
    expect(overview()?.classList.contains("is-collapsed")).toBe(true);
    expect(toggle()?.textContent).toBe("Show more");

    await act(async () => toggle()!.click());
    await render([older]);
    expect(overview()?.classList.contains("is-collapsed")).toBe(true);
    expect(toggle()?.textContent).toBe("Show more");
    expect(
      container
        .querySelector(
          ".astrid-continue-banner-layer--leaving .astrid-continue-banner__overview-toggle",
        )
        ?.getAttribute("tabindex"),
    ).toBe("-1");

    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 450));
    });
    expect(container.querySelectorAll(".astrid-continue-banner-layer")).toHaveLength(1);
    expect(overview()?.classList.contains("is-collapsed")).toBe(true);
    expect(toggle()?.textContent).toBe("Show more");

    await act(async () => {
      root.unmount();
    });
    document.body.innerHTML = "";
  });
});
