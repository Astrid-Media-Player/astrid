// @vitest-environment node
//
// The development-mode HTML transform: the Vite dev server relaxes the CSP just
// enough for HMR (`@vite/client` + its inline preamble + the HMR WebSocket),
// while the production build keeps the strict policy (see dist.test.ts). These
// tests exercise the plugin directly so they need no long-running server.
import { describe, expect, it } from "vitest";
import config from "../vite.config";

const plugins = (config as { plugins?: unknown[] }).plugins ?? [];
const devServer = plugins.find(
  (plugin): plugin is { name: string; transformIndexHtml: (html: string) => string } =>
    typeof plugin === "object" &&
    plugin !== null &&
    "name" in plugin &&
    (plugin as { name: string }).name === "astrid-webkit-dev-server",
);
const fileBundle = plugins.find(
  (plugin): plugin is { name: string; transformIndexHtml: (html: string) => string } =>
    typeof plugin === "object" &&
    plugin !== null &&
    "name" in plugin &&
    (plugin as { name: string }).name === "astrid-webkit-file-bundle",
);

const source = `<html><head>
<!-- comment mentioning script-src 'self' and connect-src 'none' -->
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'self'; connect-src 'none'; img-src 'self' data: http: https:; media-src 'none'; object-src 'none'" />
</head></html>`;

describe("vite dev-server plugin", () => {
  it("exists and applies only to the dev server", () => {
    const raw = plugins.find(
      (plugin) =>
        typeof plugin === "object" &&
        plugin !== null &&
        "name" in plugin &&
        (plugin as { name: string }).name === "astrid-webkit-dev-server",
    ) as { apply?: string } | undefined;
    expect(devServer).toBeDefined();
    expect(raw?.apply).toBe("serve");
  });

  it("relaxes only the CSP meta content for HMR", () => {
    const html = devServer!.transformIndexHtml(source);
    const content = html.match(/content="([^"]*)"/)?.[1] ?? "";
    expect(content).toContain("script-src 'self' 'unsafe-inline'");
    expect(content).toContain("connect-src 'self' ws://localhost:* ws://127.0.0.1:*");
    // Leaves the explanatory comment untouched.
    expect(html).toContain("<!-- comment mentioning script-src 'self' and connect-src 'none' -->");
    // Never widens images, media, objects or default-src.
    expect(content).toContain("default-src 'none'");
    expect(content).toContain("media-src 'none'");
    expect(content).toContain("object-src 'none'");
  });
});

describe("vite production bundle plugin", () => {
  it("removes module/crossorigin attributes from the built index", () => {
    const built = `<html><head><link rel="stylesheet" crossorigin href="./assets/a.css"></head><body><script type="module" crossorigin src="./assets/a.js"></script></body></html>`;
    const html = fileBundle!.transformIndexHtml(built);
    expect(html).not.toMatch(/crossorigin/);
    expect(html).not.toMatch(/type="module"/);
    expect(html).toMatch(/<script defer src="\.\/assets\/a\.js"><\/script>/);
  });
});
