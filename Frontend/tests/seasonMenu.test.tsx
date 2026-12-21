import { describe, expect, it } from "vitest";
import { createRoot } from "react-dom/client";
import { act } from "react";
import type { SeasonSummaryPayload } from "../src/bridge/types";
import { SeasonCard } from "../src/features/detail/TitleDetailScreen";

(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function season(overrides: Partial<SeasonSummaryPayload> = {}): SeasonSummaryPayload {
  return {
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
    ...overrides,
  };
}

function mount(element: React.ReactElement): { container: HTMLDivElement; root: ReturnType<typeof createRoot> } {
  const container = document.createElement("div");
  document.body.appendChild(container);
  const root = createRoot(container);
  act(() => root.render(element));
  return { container, root };
}

// A season card on the title page: right-clicking offers "Mark season
// watched / unwatched", which the page sends as the seasonWatched action, and
// a fully watched season carries a check badge.
describe("SeasonCard context menu", () => {
  it("offers marking an unwatched season watched and calls back", () => {
    let toggled = 0;
    const { container, root } = mount(
      <SeasonCard season={season()} selected={false} onSelect={() => {}} onToggleWatched={() => { toggled += 1; }} />,
    );
    act(() => {
      container.querySelector(".astrid-season-card__open")?.dispatchEvent(new MouseEvent("contextmenu", { bubbles: true }));
    });
    const items = Array.from(document.querySelectorAll(".astrid-context-menu [role=menuitem]")).map((el) => el.textContent);
    expect(items.some((text) => text?.includes("Mark season watched"))).toBe(true);
    const watched = Array.from(document.querySelectorAll(".astrid-context-menu [role=menuitem]")).find((el) =>
      el.textContent?.includes("Mark season watched"),
    ) as HTMLElement;
    act(() => watched.click());
    expect(toggled).toBe(1);
    act(() => root.unmount());
    document.body.innerHTML = "";
  });

  it("offers marking a watched season unwatched and shows the watched badge", () => {
    const { container, root } = mount(
      <SeasonCard season={season({ isPlayed: true })} selected={false} onSelect={() => {}} onToggleWatched={() => {}} />,
    );
    expect(container.querySelector(".astrid-watched-badge svg")?.getAttribute("fill")).toBe("var(--success)");
    act(() => {
      container.querySelector(".astrid-season-card__open")?.dispatchEvent(new MouseEvent("contextmenu", { bubbles: true }));
    });
    const items = Array.from(document.querySelectorAll(".astrid-context-menu [role=menuitem]")).map((el) => el.textContent);
    expect(items.some((text) => text?.includes("Mark season unwatched"))).toBe(true);
    act(() => root.unmount());
    document.body.innerHTML = "";
  });
});
