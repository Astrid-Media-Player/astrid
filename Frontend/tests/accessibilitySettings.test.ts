import { describe, expect, it } from "vitest";
import {
  badgeNeedsContrast,
  displaySummary,
  matchingShortcuts,
} from "../src/features/settings/AccessibilitySettings";
import { searchSettings } from "../src/features/settings/settingsIndex";
import { posterBadgeColours } from "../src/components/media/PosterAppearance";
import { posterTooltipLabel, posterTooltipText } from "../src/components/media/PosterCard";
import { isClipped } from "../src/components/common/Tooltip";

describe("Accessibility settings", () => {
  it("summarises the current display choices in reading order without guessing unavailable values", () => {
    const size = {
      key: "ui.text_scale",
      value: "large",
      options: [{ value: "large", label: "Large" }],
    };
    const weight = {
      key: "ui.text_weight",
      value: "strong",
      options: [{ value: "strong", label: "Strong" }],
    };
    const contrast = { key: "ui.high_contrast", value: true, options: [] };
    expect(displaySummary([weight, contrast, size])).toBe("Large · Strong · High contrast");
    expect(displaySummary([{ ...contrast, value: false }])).toBe("Standard contrast");
    expect(displaySummary([{ ...size, value: "unknown" }])).toBe("");
    expect(displaySummary([])).toBe("");
  });

  it("distinguishes the two default choices", () => {
    const defaults = { value: "default", options: [{ value: "default", label: "Default" }] };
    expect(
      displaySummary([
        { ...defaults, key: "ui.text_scale" },
        { ...defaults, key: "ui.text_weight" },
      ]),
    ).toBe("Default size · Default weight");
  });

  it("finds the shortcut and badge sections in Settings", () => {
    expect(searchSettings(null, "keyboard shortcuts")[0]?.target).toBe("shortcuts");
    expect(searchSettings(null, "poster badge preview")[0]?.target).toBe("badges");
  });

  it("filters shortcuts by action, key name and symbol", () => {
    expect(matchingShortcuts("context menu")[0]?.[1]).toContain("⌃ Return");
    expect(matchingShortcuts("command left")[0]?.[0]).toBe("Previous or next episode");
    expect(matchingShortcuts("⇧").map((row) => row[0])).toContain("Subtitles");
    expect(matchingShortcuts("⌘ F").map((row) => row[0])).toEqual(["Search"]);
    expect(matchingShortcuts("unassigned")).toEqual([]);
  });

  it("checks saved colours over dark and bright art, including transparency", () => {
    expect(badgeNeedsContrast("#928c85", "#58534e")).toBe(true);
    expect(badgeNeedsContrast("#ffffff", "#00000044")).toBe(true);
    expect(badgeNeedsContrast("#757575", "#00000000")).toBe(true);
    expect(badgeNeedsContrast("#ffffff55", "#000000")).toBe(true);
    expect(badgeNeedsContrast("#ffffff", "#000000")).toBe(false);
    const fallback = posterBadgeColours({ style: { textColor: "bad", background: "bad" } });
    expect(badgeNeedsContrast(fallback.color, fallback.backgroundColor)).toBe(false);
  });

  it("reveals the author together with a clipped book title", () => {
    const card = document.createElement("div");
    card.innerHTML =
      '<button class="astrid-poster-card__title">Middlemarch</button><span class="astrid-poster-card__subtitle">George Eliot</span>';
    const author = card.querySelector("span")!;
    expect(posterTooltipLabel(author, author)).toBe("George Eliot");
    Object.defineProperty(card.querySelector("button")!, "scrollWidth", { value: 120 });
    expect(posterTooltipLabel(author, author)).toBe("Middlemarch · George Eliot");
  });

  it("reveals only the hovered line in Continue Listening and both clipped lines from the cover", () => {
    const slot = document.createElement("div");
    slot.setAttribute("data-square-book", "");
    slot.innerHTML =
      '<div><button class="astrid-poster-card__open"><img alt=""></button><button class="astrid-poster-card__title">The Cartographer’s Guide to the Isles Beyond the Northern Sea</button><span class="astrid-poster-card__subtitle">Alexandra Montgomery and Rebecca Ashford</span></div>';
    const card = slot.querySelector("div")!;
    const cover = card.querySelector(".astrid-poster-card__open")!;
    const artwork = cover.querySelector("img")!;
    const title = card.querySelector<HTMLElement>(".astrid-poster-card__title")!;
    const author = card.querySelector("span")!;
    Object.defineProperty(author, "scrollWidth", { value: 230 });

    expect(posterTooltipText(card, artwork)).toBe(author);
    expect(posterTooltipLabel(author, artwork)).toBe(author.textContent);
    Object.defineProperty(title, "scrollWidth", { value: 260 });
    expect(posterTooltipText(card, artwork)).toBe(author);
    expect(posterTooltipText(card, cover)).toBe(author);
    expect(posterTooltipText(card, title)).toBe(title);
    expect(posterTooltipText(card, author)).toBe(author);
    expect(posterTooltipLabel(title, title)).toBe(title.textContent);
    expect(posterTooltipLabel(author, author)).toBe(author.textContent);
    expect(posterTooltipLabel(author, artwork)).toBe(
      `${title.textContent} · ${author.textContent}`,
    );
  });

  it("detects horizontal ellipsis and clamped lines but leaves fitting labels alone", () => {
    const element = document.createElement("span");
    Object.defineProperties(element, {
      clientHeight: { value: 32 },
      clientWidth: { value: 120 },
      scrollWidth: { value: 120, writable: true },
      scrollHeight: { value: 32, writable: true },
    });
    expect(isClipped(element)).toBe(false);
    Object.defineProperty(element, "scrollWidth", { value: 150 });
    expect(isClipped(element)).toBe(true);
    Object.defineProperty(element, "scrollWidth", { value: 120 });
    Object.defineProperty(element, "scrollHeight", { value: 48 });
    expect(isClipped(element)).toBe(true);
  });
});
