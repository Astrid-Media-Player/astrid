import { describe, expect, it } from "vitest";
import { measureBackdropHeight } from "../src/features/detail/measureBackdropHeight";

function header(base: number, panel?: number, expanded = false) {
  const element = document.createElement("div");
  element.getBoundingClientRect = () => new DOMRect(0, 0, 900, base + (panel ?? 0));
  if (panel !== undefined) {
    const episodes = document.createElement("div");
    episodes.className = "astrid-episodes-panel";
    episodes.getBoundingClientRect = () => new DOMRect(0, 0, 900, panel);
    element.append(episodes);
  }
  if (expanded) {
    const toggle = document.createElement("button");
    toggle.className = "astrid-detail__overview-toggle";
    toggle.setAttribute("aria-expanded", "true");
    element.append(toggle);
  }
  return element;
}

describe("title backdrop sizing", () => {
  it("keeps the same crop for closed, loading, filtered and full seasons", () => {
    for (const panel of [undefined, 310, 82.5, 1380.75]) {
      expect(measureBackdropHeight(header(720.25, panel))).toBe(720.25);
    }
  });

  it("accepts a resized header and preserves the previous crop during overview expansion", () => {
    expect(measureBackdropHeight(header(860, 310))).toBe(860);
    expect(measureBackdropHeight(header(980, 310, true))).toBeUndefined();
  });
});
