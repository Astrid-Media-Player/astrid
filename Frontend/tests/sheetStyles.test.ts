import { expect, it } from "vitest";
import search from "../src/features/search/SearchField.css?inline";
import base from "../src/styles/base.css?inline";
import layout from "../src/styles/layout.css?inline";
import screens from "../src/styles/screens.css?inline";
import tokens from "../src/styles/tokens.css?inline";

const sheets = [tokens, base, layout, screens].join("\n").replace(/\/\*[\s\S]*?\*\//g, "");

it("lets High Contrast reach sheets by leaving text and lines to the page's tokens", () => {
  const overlay = /\.astrid-settings-overlay \{([^}]*)\}/.exec(sheets)![1]!;
  expect(overlay).toContain("--surface-raised:");
  expect(overlay).not.toMatch(/--(text|border|separator|accent)[\w-]*:/);
  expect(sheets).not.toContain("--settings-modal");
});

it("does not restyle shared controls for one kind of sheet", () => {
  expect(sheets).not.toMatch(
    /-overlay \.astrid-(button|input|switch|segmented|checkbox|field|chip|notice)\b/,
  );
});

it("only moves dialogs and sheets when motion is enabled", () => {
  const motion = screens.slice(
    screens.indexOf("--dialog-exit: 150ms"),
    screens.indexOf(".astrid-dialog__title {"),
  );
  const [base, preferences] = motion.split("@media (prefers-reduced-motion: no-preference)");
  const [lift, reduced] = preferences!.split("@media (prefers-reduced-motion: reduce)");
  expect(base).toContain("--dialog-exit: 150ms");
  expect(lift).toContain("translateY(10px) scale(0.99)");
  expect(lift).toContain("translateY(8px) scale(0.965)");
  expect(lift).toContain("translateY(4px) scale(0.985)");
  expect(reduced).toContain("--dialog-exit: 120ms");
  expect(base + reduced!).not.toContain("transform");
});

it("reads only custom properties that something defines", () => {
  const set = new Set(sheets.match(/--[\w-]+(?=\s*:)/g));
  // Set from the host page or inline by a component.
  const given = [/^--accent$/, /^--tooltip-arrow-x$/, /^--slider-fill$/, /^--expandable-lines$/];
  const unknown = [...sheets.matchAll(/var\((--[\w-]+)\)/g)]
    .map((match) => match[1]!)
    .filter((name) => !set.has(name) && !given.some((known) => known.test(name)));
  expect([...new Set(unknown)]).toEqual([]);
});

it("keeps the toast shadow outside the scroll clip", () => {
  const region = /\.astrid-toast-region \{([^}]*)\}/.exec(sheets)![1]!;
  expect(region).toContain("filter: drop-shadow(");
  expect(region).not.toContain("overflow");
  expect(sheets).toMatch(/\.astrid-toast-stack \{[^}]*overflow-y: auto/);
  expect(/\.astrid-toast \{([^}]*)\}/.exec(sheets)![1]).not.toContain("box-shadow");
});

it("uses the brand colour for sliders and progress with a higher contrast alternative", () => {
  expect(base).toContain("var(--playback-progress) var(--slider-fill)");
  expect(tokens).toContain("--playback-progress: var(--accent);");
  expect(tokens).toMatch(
    /data-contrast="high"\] \{[^}]*--playback-progress: var\(--accent-glyph\)/,
  );
  expect(screens).toMatch(
    /\.astrid-poster-card__progress span \{[^}]*background: var\(--playback-progress\)/,
  );
});

it("shares the dialog shade with context menus while keeping toast surfaces separate", () => {
  expect(screens).toMatch(/\.astrid-dialog \{[^}]*background: var\(--surface-dialog\)/);
  expect(base).toMatch(/\.astrid-context-menu \{[^}]*background: var\(--surface-dialog\)/);
  expect(base).toMatch(/\.astrid-toast \{[^}]*background: var\(--surface-toast\)/);
  expect(tokens).toContain("--surface-toast: var(--surface-overlay);");
  expect(tokens).toContain("--surface-overlay: #121725;");
  expect(tokens).toContain("--surface-dialog: #131827;");
});

it("keeps shortcut examples borderless and enabled switches on the brand colour", () => {
  const keys = /\.astrid-shortcut-keys \{([^}]*)\}/.exec(screens)![1]!;
  expect(keys).not.toMatch(/checkbox-border|border:/);
  expect(keys).toContain("var(--text-caption2)");
  expect(screens).toMatch(/\.astrid-switch\[data-on\] \{[^}]*background: var\(--accent\)/);
  expect(tokens).toContain("--accent-glyph: var(--accent);");
  expect(tokens).toContain("--focus-ring: var(--text-primary);");
});

it("keeps selection checks as legible as their labels on tinted rows", () => {
  expect(screens).toMatch(/\.astrid-episode-nav__check \{[^}]*color: inherit;/);
  expect(base).toMatch(/\.astrid-select-menu \.astrid-menu-item svg \{[^}]*color: inherit;/);
});

it("uses a single field edge for forms and search, with distinct errors and High Contrast", () => {
  expect(base).toMatch(/\.astrid-input:focus \{[^}]*border-color: var\(--field-focus\)/);
  expect(screens).toMatch(
    /\.astrid-search-field:has\(\.astrid-search-field__input:focus\) \{[^}]*border-color: var\(--field-focus\)/,
  );
  expect(base).toMatch(
    /\.astrid-input\[aria-invalid="true"\]:focus \{[^}]*inset 0 0 0 1px var\(--danger\)/,
  );
  expect(base).toMatch(
    /data-contrast="high"\]\s+:is\([^)]*\.astrid-input:focus[^}]*outline: 2px solid var\(--focus-ring\)/,
  );
});

it("distinguishes toolbar search at rest and leaves the focus edge to the shared field", () => {
  const field = /\.astrid-toolbar \.astrid-global-search \{([^}]*)\}/.exec(search)![1]!;
  expect(field).toContain("background: var(--surface-raised)");
  expect(field).toContain("border-color: var(--border-strong)");
  expect(search).toMatch(
    /\.astrid-search-field__icon,\s*\.astrid-toolbar \.astrid-global-search > \.astrid-search-field__input::placeholder \{\s*color: var\(--text-secondary\)/,
  );
  const focused = /\.astrid-global-search:focus-within \{([^}]*)\}/.exec(search)![1]!;
  expect(focused).toContain("background: var(--surface-active)");
  expect(focused).not.toMatch(/border|outline|box-shadow/);
});
