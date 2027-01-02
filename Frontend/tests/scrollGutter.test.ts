import base from "../src/styles/base.css?inline";
import search from "../src/features/search/SearchField.css?inline";
import filters from "../src/components/filters/filters.css?inline";
import screens from "../src/styles/screens.css?inline";
import { expect, it } from "vitest";

function escapeRegExp(value: string): string {
  return value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

function declarations(selector: string, css = screens): string {
  const pattern = new RegExp(`^${escapeRegExp(selector)}\\s*\\{([^}]*)\\}`, "m");
  const match = css.match(pattern);
  expect(match, `Expected a CSS rule for ${selector}`).not.toBeNull();
  return match![1]!;
}

// WebKit reserves the classic 17px gutter for `overflow-y: auto` with
// `scrollbar-gutter: stable`, then swaps to the custom 9px scrollbar once
// content overflows. Always scrolling keeps the reserved gutter at 9px, so
// opening or closing a settings disclosure cannot shift the layout sideways.
it("always reserves the custom scrollbar gutter on scrolling surfaces", () => {
  for (const selector of [".astrid-page", ".astrid-settings__content", ".astrid-match__results"]) {
    const rule = declarations(selector);
    expect(rule).toMatch(/overflow-y:\s*scroll/);
    expect(rule).toMatch(/scrollbar-gutter:\s*stable/);
  }
});

it("keeps menu rows one width whether or not the menu scrolls", () => {
  for (const [selector, css] of [
    [".astrid-select-menu", base],
    [".astrid-searchable-select__options", base],
    [".astrid-episode-nav__menu", screens],
    [".astrid-quick-search__list", search],
  ] as const) {
    expect(declarations(selector, css)).toMatch(/overflow-y:\s*scroll/);
  }
});

it("draws every vertical scrollbar from the shared rules", () => {
  // Strips that hide their scrollbar are the only ones with rules of their own.
  for (const css of [screens, search, filters]) {
    for (const [, body] of css.matchAll(/::-webkit-scrollbar[\w-]*[^{]*\{([^}]*)\}/g)) {
      expect(body).toMatch(/^\s*display:\s*none;?\s*$/);
    }
  }
});

it("keeps scrollbars clear of rounded corners", () => {
  for (const selector of [
    ".astrid-settings__content",
    ".astrid-edit-profile",
    ".astrid-live-program",
    ".astrid-collection-content__scroll",
    ".astrid-select-menu",
    ".astrid-searchable-select__options",
    ".astrid-episode-nav__menu",
    ".astrid-quick-search__list",
  ]) {
    const rule = new RegExp(
      `${escapeRegExp(selector)}::-webkit-scrollbar-track[^{}]*\\{[^}]*margin-[^}]*--radius-`,
    );
    expect(base).toMatch(rule);
  }
});
