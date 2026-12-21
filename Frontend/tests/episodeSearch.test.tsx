import { describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import type { SeasonSummaryPayload, TitleDetailState } from "../src/bridge/types";
import { EpisodesPanel, episodeMatchesQuery } from "../src/features/detail/TitleDetailScreen";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

type Episode = TitleDetailState["episodesBySeason"][string][number];

function episode(number: number, title: string, overview = ""): Episode {
  return {
    id: `episode:s01e0${number}`,
    seasonNumber: 1,
    episodeNumber: number,
    title,
    overview,
    runtimeMinutes: 45,
    airDate: "2022-02-18",
    stillURL: undefined,
    seriesTitle: "Severance",
    numbering: `S1 E${number}`,
    runtimeLabel: "45 min",
    isPlayed: false,
    isFavorite: false,
    inWatchlist: false,
  };
}

const season: SeasonSummaryPayload = {
  id: "series:x-S01",
  seasonNumber: 1,
  title: "Season 1",
  episodeCount: 3,
  airDate: "2026-01-01",
  overview: "",
  isSpecials: false,
  isPlayed: false,
  label: "Season 1",
  playLabel: "Play Season 1",
};

const episodes = [
  episode(1, "Good News About Hell", "A woman wakes up on a table."),
  episode(2, "Half Loop", "The team gets new hires."),
  episode(3, "In Perpetuity", "The team rescues a baby goat."),
];

const noop = () => {};

function renderPanel() {
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  act(() => {
    root.render(
      <EpisodesPanel
        season={season}
        episodes={episodes}
        isLoading={false}
        onOpenEpisode={noop}
        onPlayEpisode={noop}
        onToggleWatched={noop}
        onToggleFavorite={noop}
        onToggleWatchlist={noop}
        onClose={noop}
      />,
    );
  });
  return { container, root };
}

function typeInto(input: HTMLInputElement, value: string) {
  const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!;
  act(() => {
    setter.call(input, value);
    input.dispatchEvent(new Event("input", { bubbles: true }));
  });
}

describe("Episode search", () => {
  it("matches numbering, title and overview terms", () => {
    expect(episodeMatchesQuery(episodes[1]!, "half")).toBe(true);
    expect(episodeMatchesQuery(episodes[1]!, "s1 e2")).toBe(true);
    expect(episodeMatchesQuery(episodes[1]!, "s1e2")).toBe(true);
    expect(episodeMatchesQuery(episodes[2]!, "baby goat")).toBe(true);
    expect(episodeMatchesQuery(episodes[2]!, "baby hell")).toBe(false);
    expect(episodeMatchesQuery(episodes[0]!, "   ")).toBe(true);
  });

  it("filters the rows as the query is typed and clears back to the full season", () => {
    const { container, root } = renderPanel();
    const input = container.querySelector<HTMLInputElement>(".astrid-episodes-panel__search input")!;
    expect(input).not.toBeNull();
    expect(container.querySelectorAll(".astrid-episode").length).toBe(3);

    typeInto(input, "goat");
    expect(Array.from(container.querySelectorAll(".astrid-episode__title")).map((el) => el.textContent)).toEqual([
      "In Perpetuity",
    ]);
    expect(container.querySelector(".astrid-episodes-panel__status")?.textContent).toContain("1 of 3 episodes");

    typeInto(input, "zzz");
    expect(container.querySelectorAll(".astrid-episode").length).toBe(0);
    expect(container.querySelector(".astrid-episode__empty")?.textContent).toContain("No episodes match");

    act(() => container.querySelector<HTMLButtonElement>(".astrid-search-field__clear")?.click());
    expect(container.querySelectorAll(".astrid-episode").length).toBe(3);
    expect(container.querySelector(".astrid-episodes-panel__status")).toBeNull();

    act(() => root.unmount());
    document.body.innerHTML = "";
  });
});
