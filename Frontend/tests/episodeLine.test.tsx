import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { act } from "react";
import { createRoot } from "react-dom/client";
import { PosterCard } from "../src/components/media/PosterCard";
import type { CatalogCardPayload } from "../src/bridge/types";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function episode(overrides: Partial<CatalogCardPayload> = {}): CatalogCardPayload {
  return {
    id: "episode:fam-s04e02",
    kind: "episode",
    title: "Have a Nice Sol",
    seriesTitle: "For All Mankind",
    seriesID: "series:fam",
    overview: "",
    genres: [],
    headline: "For All Mankind",
    subtitle: "Season 4 Episode 2 · Have a Nice Sol",
    compactSubtitle: "S4 E2 · Have a Nice Sol",
    isDirectlyPlayable: true,
    isSeries: false,
    isPlayable: true,
    isWatched: false,
    isInWatchlist: false,
    ...overrides,
  };
}

async function hoverLine(card: CatalogCardPayload) {
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  await act(async () => root.render(<PosterCard card={card} onOpen={() => {}} />));
  const line = container.querySelector<HTMLElement>(".astrid-poster-card__subtitle")!;
  await act(async () => {
    line.dispatchEvent(new MouseEvent("mouseover", { bubbles: true }));
    vi.advanceTimersByTime(500);
  });
  const tooltips = Array.from(document.querySelectorAll('[role="tooltip"]')).map(
    (node) => node.textContent,
  );
  const result = { line: line.textContent, label: line.getAttribute("aria-label"), tooltips };
  await act(async () => root.unmount());
  return result;
}

describe("a card's episode line", () => {
  beforeEach(() => {
    vi.useFakeTimers();
  });
  afterEach(() => {
    vi.useRealTimers();
    document.body.innerHTML = "";
  });

  it("shows the short code and gives the full wording once in a tooltip and to VoiceOver", async () => {
    expect(await hoverLine(episode())).toEqual({
      line: "S4 E2 · Have a Nice Sol",
      label: "Season 4 Episode 2 · Have a Nice Sol",
      tooltips: ["Season 4 Episode 2 · Have a Nice Sol"],
    });
  });

  it("keeps a custom season name for the tooltip", async () => {
    const shown = await hoverLine(
      episode({
        subtitle: "The Final Season Episode 2 · Have a Nice Sol",
        compactSubtitle: "E2 · Have a Nice Sol",
      }),
    );
    expect(shown.line).toBe("E2 · Have a Nice Sol");
    expect(shown.tooltips).toEqual(["The Final Season Episode 2 · Have a Nice Sol"]);
  });

  it("explains the number when the show is unknown and the line is not a link", async () => {
    const shown = await hoverLine(
      episode({
        seriesTitle: undefined,
        seriesID: undefined,
        headline: "Have a Nice Sol",
        subtitle: "Season 4 Episode 2",
        compactSubtitle: "S4 E2",
      }),
    );
    expect(shown.line).toBe("S4 E2");
    expect(shown.tooltips).toEqual(["Season 4 Episode 2"]);
  });

  it("adds no tooltip that only repeats the line", async () => {
    const title = { subtitle: "Have a Nice Sol", compactSubtitle: "Have a Nice Sol" };
    expect((await hoverLine(episode(title))).tooltips).toEqual([]);
    const film = { kind: "movie", subtitle: "1995", compactSubtitle: undefined };
    expect((await hoverLine(episode(film))).tooltips).toEqual([]);
  });
});
