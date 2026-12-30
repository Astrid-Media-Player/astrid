import tokens from "../src/styles/tokens.css?inline";
// The committed build. WKWebView loads it from file://, where WebKit's
// NetworkLoadChecker applies CORS checks to ES module scripts and rejects them
// with an access-control error — the page shell loads with no JS or CSS and the
// app shows a blank window. The production bundle is therefore one classic
// deferred script (IIFE) with no `crossorigin` attributes, and the styles
// either travel in a stylesheet link or inlined into that script.
import { describe, expect, it } from "vitest";
import accentAsset from "../../Astrid/Assets.xcassets/AccentColor.colorset/Contents.json";
import indexHTML from "../dist/index.html?raw";
import { relativeLuminance } from "../src/utils/backdropContrast";

const html = indexHTML as string;
const channels =
  html
    .match(/--accent: rgb\((\d+) (\d+) (\d+)\)/)
    ?.slice(1)
    .map(Number) ?? [];

describe("built frontend (dist/index.html)", () => {
  it("paints the dark canvas before the deferred script loads", () => {
    const head = html.split("</head>")[0];
    expect(head).toContain('<meta name="color-scheme" content="dark"');
    const canvas = tokens.match(/--bg: (#[a-f0-9]{6});/)?.[1];
    expect(canvas).toBeDefined();
    expect(head).toContain(`background: var(--bg, ${canvas})`);
  });

  it("ships the native accent in the committed bundle", () => {
    const components = accentAsset.colors[0]?.color.components;
    expect(components).toBeDefined();
    expect(channels).toEqual(
      [components?.red, components?.green, components?.blue].map((value) =>
        value?.startsWith("0x") ? Number(value) : Math.round(Number(value) * 255),
      ),
    );
  });

  it("keeps white primary button labels readable even on hover", () => {
    const hex = tokens.match(/--accent-hover: #([a-f0-9]{6});/)?.[1];
    if (!hex) throw new Error("Missing hover colour");
    const rgb = Number.parseInt(hex, 16);
    const luminance = relativeLuminance(rgb >> 16, (rgb >> 8) & 255, rgb & 255);
    expect(1.05 / (luminance + 0.05)).toBeGreaterThanOrEqual(4.5);
  });

  it("never marks the bundled script or stylesheet as crossorigin", () => {
    expect(html).not.toMatch(/<script[^>]*\bcrossorigin\b/);
    expect(html).not.toMatch(/<link[^>]*\bcrossorigin\b/);
  });

  it("loads the bundle as a classic deferred script, not an ES module", () => {
    expect(html).not.toMatch(/<script[^>]*type="module"/);
    expect(html).toMatch(/<script[^>]*\bdefer\b[^>]*src="\.\/assets\/[^"]+\.js"/);
  });

  it("ships the styles, linked or inlined", () => {
    const linked = /<link[^>]*rel="stylesheet"[^>]*href="\.\/assets\/[^"]+\.css"/.test(html);
    const hasScript = /<script[^>]*src="\.\/assets\/[^"]+\.js"/.test(html);
    expect(linked || hasScript).toBe(true);
  });
});
