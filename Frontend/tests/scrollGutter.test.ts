import screens from "../src/styles/screens.css?inline";
import { expect, it } from "vitest";

function escapeRegExp(value: string): string {
  return value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

function declarations(selector: string): string {
  const pattern = new RegExp(`(?:^|[}\\s])${escapeRegExp(selector)}\\s*\\{([^}]*)\\}`, "m");
  const match = screens.match(pattern);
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
