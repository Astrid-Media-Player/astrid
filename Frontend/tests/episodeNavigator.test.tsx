import { afterEach, describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import type { EpisodeSummaryPayload } from "../src/bridge/types";
import { EpisodeNavigator } from "../src/features/detail/EpisodeNavigator";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function episode(number: number, title: string): EpisodeSummaryPayload {
  return {
    id: `episode:show-s01e${number}`,
    seasonNumber: 1,
    episodeNumber: number,
    title,
    overview: "",
    runtimeMinutes: 45,
    airDate: "2026-01-01",
    stillURL: undefined,
    seriesTitle: "Show",
    numbering: `S1 E${number}`,
    runtimeLabel: "45 min",
    isPlayed: false,
    isFavorite: false,
    inWatchlist: false,
  };
}

const episodes = [episode(1, "Pilot"), episode(2, "Second"), episode(3, "Third")];

function mount(currentEpisodeID: string, onOpenEpisode: (episodeID: string) => void = () => {}) {
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  act(() => {
    root.render(
      <EpisodeNavigator
        episodes={episodes}
        currentEpisodeID={currentEpisodeID}
        onOpenEpisode={onOpenEpisode}
      />,
    );
  });
  return { container, root };
}

afterEach(() => {
  document.body.innerHTML = "";
});

describe("EpisodeNavigator", () => {
  it("navigates to the previous and next episodes in the season", () => {
    const opened: string[] = [];
    const { container, root } = mount("episode:show-s01e2", (id) => opened.push(id));

    const previous = container.querySelector<HTMLButtonElement>(
      'button[aria-label="Previous episode"]',
    )!;
    const next = container.querySelector<HTMLButtonElement>('button[aria-label="Next episode"]')!;
    expect(previous.disabled).toBe(false);
    expect(next.disabled).toBe(false);

    act(() => previous.click());
    act(() => next.click());
    expect(opened).toEqual(["episode:show-s01e1", "episode:show-s01e3"]);

    act(() => root.unmount());
  });

  it("greys out the outer chevrons at the start and end of the season", () => {
    const first = mount("episode:show-s01e1");
    expect(
      first.container.querySelector<HTMLButtonElement>('button[aria-label="Previous episode"]')
        ?.disabled,
    ).toBe(true);
    expect(
      first.container.querySelector<HTMLButtonElement>('button[aria-label="Next episode"]')
        ?.disabled,
    ).toBe(false);
    act(() => first.root.unmount());

    const last = mount("episode:show-s01e3");
    expect(
      last.container.querySelector<HTMLButtonElement>('button[aria-label="Previous episode"]')
        ?.disabled,
    ).toBe(false);
    expect(
      last.container.querySelector<HTMLButtonElement>('button[aria-label="Next episode"]')
        ?.disabled,
    ).toBe(true);
    act(() => last.root.unmount());
  });

  it("opens a dropdown of the season's episodes with the current one ticked and highlighted", () => {
    const opened: string[] = [];
    const { container, root } = mount("episode:show-s01e2", (id) => opened.push(id));
    const trigger = container.querySelector<HTMLButtonElement>('button[aria-label="Episodes"]')!;
    expect(trigger.querySelector(".astrid-episode-nav__chevron")).not.toBeNull();

    act(() => trigger.click());
    expect(trigger.getAttribute("aria-expanded")).toBe("true");
    const items = Array.from(
      document.querySelectorAll<HTMLButtonElement>(
        ".astrid-episode-nav__menu .astrid-episode-nav__item",
      ),
    );
    expect(items).toHaveLength(3);
    expect(
      items.map((item) => item.querySelector(".astrid-episode-nav__number")?.textContent),
    ).toEqual(["Episode 1", "Episode 2", "Episode 3"]);
    expect(
      items.map((item) => item.querySelector(".astrid-episode-nav__title")?.textContent),
    ).toEqual(["Pilot", "Second", "Third"]);
    expect(items.map((item) => item.getAttribute("aria-checked"))).toEqual([
      "false",
      "true",
      "false",
    ]);
    expect(items.map((item) => item.hasAttribute("data-selected"))).toEqual([false, true, false]);
    expect(items[1]?.lastElementChild?.classList.contains("astrid-episode-nav__check")).toBe(true);
    expect(items[0]?.querySelector(".astrid-episode-nav__check")).toBeNull();

    act(() => items[2]!.click());
    expect(opened).toEqual(["episode:show-s01e3"]);
    expect(trigger.getAttribute("aria-expanded")).toBe("false");
    expect(document.querySelector(".astrid-episode-nav__menu")).toBeNull();

    act(() => root.unmount());
  });
});
