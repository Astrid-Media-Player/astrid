import accentAsset from "../Astrid/Assets.xcassets/AccentColor.colorset/Contents.json";
import react from "@vitejs/plugin-react";
import { defineConfig } from "vitest/config";
import type { Plugin } from "vite";

// WKWebView loads the bundle from `file://`, where WebKit's NetworkLoadChecker
// applies CORS checks to `type="module"` scripts (crossorigin or not) and
// rejects them with an access-control error — the page shell loads with no JS.
// The production bundle is one self-contained script with no imports, so it is
// emitted as an IIFE and loaded as a classic `defer` script, which a file://
// page may load. `crossorigin` attributes are stripped for the same reason.
function webKitFileBundle(): Plugin {
  return {
    name: "astrid-webkit-file-bundle",
    apply: "build",
    enforce: "post",
    transformIndexHtml(html) {
      return html
        .replace(/\s+crossorigin(?:="[^"]*")?(?=[\s>])/g, "")
        .replace(/<script type="module"([^>]*)>/g, "<script defer$1>")
        .replace(/<script([^>]*)><\/script>/g, "<script$1></script>")
        .replace(/<\/script>$/, "</script>");
    },
  };
}

// The Vite development server (HMR) is the only thing that may load remote
// content. `index.html` carries the production policy (`connect-src 'none'`,
// `script-src 'self'`), which also blocks Vite's WebSocket HMR client and its
// inline preamble. This dev-server-only transform relaxes the policy just
// enough for HMR against this origin; the production build never runs it, so
// the packaged `WebAssets/index.html` keeps the strict policy.
function webKitDevServer(): Plugin {
  return {
    name: "astrid-webkit-dev-server",
    apply: "serve",
    enforce: "post",
    transformIndexHtml(html) {
      // HMR client: module from the dev server plus the inline preamble that
      // Vite injects into index.html. `connect-src` allows the HMR WebSocket
      // (same origin) over http and ws. Only the CSP meta tag's `content`
      // attribute is rewritten — not the explanatory HTML comment above it.
      return html.replace(
        /(<meta\s+http-equiv="Content-Security-Policy"\s+content=")([^"]*)(")/,
        (_match, open: string, policy: string, close: string) => {
          const relaxed = policy
            .replace("script-src 'self'", "script-src 'self' 'unsafe-inline'")
            .replace("connect-src 'none'", "connect-src 'self' ws://localhost:* ws://127.0.0.1:*");
          return `${open}${relaxed}${close}`;
        },
      );
    },
  };
}

// The frontend is packaged as static assets inside the macOS app bundle and
// loaded by WKWebView from the bundle's Resources in production; during
// development WKWebView can load the Vite dev server instead (see
// WebDevelopmentServer.swift and the "Run with Web Dev Server" scheme). The
// production bundle is unchanged: `base: "./"` keeps every asset reference
// relative so `index.html` and its hashed JS/CSS resolve from a `file://` URL.
export default defineConfig({
  base: "./",
  plugins: [
    react(),
    webKitFileBundle(),
    webKitDevServer(),
    {
      // Share the native sRGB asset with both the dev server and bundled UI.
      name: "astrid-accent",
      transformIndexHtml() {
        const [accent] = accentAsset.colors;
        if (!accent || accentAsset.colors.length !== 1 || accent.color["color-space"] !== "srgb") {
          throw new Error("AccentColor must contain one universal sRGB colour.");
        }
        const { red, green, blue } = accent.color.components;
        // Xcode writes either hex bytes or normalized decimal components.
        const channels = [red, green, blue].map((value) =>
          value.startsWith("0x") ? Number(value) : Math.round(Number(value) * 255),
        );
        return [{ tag: "style", children: `:root { --accent: rgb(${channels.join(" ")}); }` }];
      },
    },
  ],
  server: {
    // Loopback only: the dev server is for the local WKWebView in development,
    // never exposed to the network. Standalone Vite uses a fixed port.
    // dev-server.mjs allows fallback and reports the bound port to the launcher.
    host: "127.0.0.1",
    port: 5173,
    strictPort: true,
  },
  build: {
    // Production output lands in Frontend/dist/ (committed). The Xcode target
    // packages that folder into the app bundle's Resources/WebAssets via a Copy
    // Bundle Resources phase (a folder reference preserves the `assets/`
    // structure, which the synchronized Astrid group would otherwise flatten).
    outDir: "dist",
    emptyOutDir: true,
    sourcemap: false,
    modulePreload: { polyfill: false },
    rollupOptions: {
      output: {
        // One classic script, not an ES module: file:// pages may load it
        // without a CORS check in WKWebView.
        format: "iife",
        inlineDynamicImports: true,
      },
    },
  },
  test: {
    environment: "jsdom",
    // Let jsdom supply storage for each test environment.
    execArgv: ["--no-experimental-webstorage"],
    css: { include: [/(tokens|base|layout|screens|seasonal|posterGlow|SearchField)\.css/] },
    globals: true,
    include: ["tests/**/*.test.{ts,tsx}"],
    setupFiles: ["./tests/setup.ts"],
  },
});
