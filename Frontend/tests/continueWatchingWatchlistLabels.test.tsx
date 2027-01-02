import { afterEach, describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import type { CatalogCardPayload } from "../src/bridge/types";
import { PosterCard } from "../src/components/media/PosterCard";
import { cardActionName } from "../src/components/common/toastMessages";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function episodeCard(overrides: Partial<CatalogCardPayload> = {}): CatalogCardPayload {
  return {
    id: "episode:fam-s04e02",
    kind: "episode",
    title: "Have a Nice Sol",
    seriesTitle: "For All Mankind",
    seriesID: "series:fam",
    episodeNumber: 2,
    seasonNumber: 4,
    overview: "",
    genres: [],
    headline: "For All Mankind",
    subtitle: "S4 E2 · Have a Nice Sol",
    isDirectlyPlayable: true,
    isSeries: false,
    isPlayable: true,
    isWatched: false,
    isInWatchlist: false,
    userState: { played: false, isFavorite: false, inWatchlist: false },
    ...overrides,
  };
}

function movieCard(overrides: Partial<CatalogCardPayload> = {}): CatalogCardPayload {
  return {
    id: "movie:heat",
    kind: "movie",
    title: "Heat",
    overview: "",
    genres: [],
    headline: "Heat",
    subtitle: "1995",
    isDirectlyPlayable: true,
    isSeries: false,
    isPlayable: true,
    isWatched: false,
    isInWatchlist: false,
    userState: { played: false, isFavorite: false, inWatchlist: false },
    ...overrides,
  };
}

const noop = () => {};

async function menuLabels(card: CatalogCardPayload, continueWatching: boolean): Promise<string[]> {
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  await act(async () => {
    root.render(
      <PosterCard
        card={card}
        onOpen={noop}
        onPlay={noop}
        onPlayFromBeginning={continueWatching ? noop : undefined}
        onToggleFavorite={noop}
        onToggleWatchlist={noop}
        onRemoveFromContinueWatching={continueWatching ? noop : undefined}
      />,
    );
  });
  const open = container.querySelector<HTMLElement>(".astrid-poster-card__open");
  await act(async () => {
    open?.dispatchEvent(
      new MouseEvent("contextmenu", { bubbles: true, cancelable: true, clientX: 40, clientY: 40 }),
    );
  });
  const labels = Array.from(
    document.querySelectorAll(".astrid-context-menu [role='menuitem']"),
  ).map((node) => node.textContent ?? "");
  await act(async () => root.unmount());
  document.body.innerHTML = "";
  return labels;
}

afterEach(() => {
  document.body.innerHTML = "";
});

describe("Continue Watching episode card actions name the episode", () => {
  it("offers the inverse watched action only for Continue Watching movies and episodes", async () => {
    for (const makeCard of [movieCard, episodeCard]) {
      const labels = await menuLabels(makeCard(), true);
      expect(labels).toContain("Mark as Watched");
      expect(labels).not.toContain("Mark as Unwatched");
      const watched = await menuLabels(makeCard({ isWatched: true }), true);
      expect(watched).toContain("Mark as Unwatched");
      expect(watched).not.toContain("Mark as Watched");
      expect(await menuLabels(makeCard(), false)).not.toContain("Mark as Watched");
    }
  });

  it("says Episode in the favourite and watchlist menu labels", async () => {
    const labels = await menuLabels(episodeCard(), true);
    expect(labels.some((label) => label.includes("Add Episode to Watchlist"))).toBe(true);
    expect(labels.some((label) => label.includes("Add Episode to Favourites"))).toBe(true);
    expect(labels.some((label) => label === "Add to Watchlist")).toBe(false);
    expect(labels.some((label) => label === "Add to Favourites")).toBe(false);
  });

  it("says Episode when the episode is already on the list", async () => {
    const labels = await menuLabels(
      episodeCard({
        userState: { played: false, isFavorite: true, inWatchlist: true },
        isInWatchlist: true,
      }),
      true,
    );
    expect(labels.some((label) => label.includes("Remove Episode from Watchlist"))).toBe(true);
    expect(labels.some((label) => label.includes("Remove Episode from Favourites"))).toBe(true);
  });

  it("keeps the plain wording on a Continue Watching movie card", async () => {
    const labels = await menuLabels(movieCard(), true);
    expect(labels.some((label) => label.includes("Add to Watchlist"))).toBe(true);
    expect(labels.some((label) => label.includes("Add to Favourites"))).toBe(true);
    expect(labels.some((label) => label.includes("Episode"))).toBe(false);
  });

  it("keeps the plain wording on episode cards outside Continue Watching", async () => {
    const labels = await menuLabels(episodeCard(), false);
    expect(labels.some((label) => label.includes("Add to Watchlist"))).toBe(true);
    expect(labels.some((label) => label.includes("Episode"))).toBe(false);
  });

  it("names the episode in toasts, not its show", () => {
    expect(cardActionName(episodeCard())).toBe("S4 E2 · Have a Nice Sol");
    expect(cardActionName(movieCard())).toBe("Heat");
  });

  it("names an episode by its title when its show is unknown", () => {
    const card = episodeCard({
      seriesTitle: undefined,
      seriesID: undefined,
      headline: "Have a Nice Sol",
      subtitle: "S4 E2",
    });
    expect(cardActionName(card)).toBe("Have a Nice Sol");
  });
});
