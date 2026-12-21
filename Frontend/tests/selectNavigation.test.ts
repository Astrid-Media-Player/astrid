import { describe, expect, it } from "vitest";
import {
  isSearchableSelectTarget,
  menuBounds,
  nextOption,
} from "../src/components/forms/selectNavigation";

describe("Astrid select menus", () => {
  it("skips unavailable options without moving past either end", () => {
    const options = [{ disabled: false }, { disabled: true }, { disabled: false }];
    expect(nextOption(options, 0, 1)).toBe(2);
    expect(nextOption(options, 2, -1)).toBe(0);
    expect(nextOption(options, 2, 1)).toBe(2);
    expect(nextOption(options, 0, -1)).toBe(0);
  });

  it("anchors to the control and opens upward near the bottom right", () => {
    const lower = menuBounds({ top: 540, bottom: 570, left: 700, width: 140 }, 900, 600);
    expect(lower).toMatchObject({ bottom: 64, right: 60, maxHeight: 320 });
    const upper = menuBounds({ top: 40, bottom: 70, left: 20, width: 190 }, 900, 600);
    expect(upper).toMatchObject({ top: 74, left: 20, minWidth: 190 });
  });

  it("recognises keyboard targets inside a searchable select popup", () => {
    const menu = document.createElement("div");
    menu.className = "astrid-searchable-select-menu";
    const search = document.createElement("input");
    menu.append(search);
    document.body.append(menu);
    expect(isSearchableSelectTarget(search)).toBe(true);
    expect(isSearchableSelectTarget(document.body)).toBe(false);
    menu.remove();
  });
});
