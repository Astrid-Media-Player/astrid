# Astrid frontend

React, TypeScript and CSS run inside Astrid’s WKWebView. Keep
`src/bridge/types.ts` aligned with `Astrid/Web/WebBridgeMessages.swift`.
See the [bridge contract](../docs/ARCHITECTURE.md#3-bridge) and
[UI guidelines](../docs/UI-GUIDELINES.md).

## Commands

From the repository root, run `Scripts/check-frontend.sh` after installing
dependencies. CI runs its `--lint` and `--build` phases as separate steps. The
lint phase checks local edits and untracked source files by default.
Set `BASE=origin/main` to check committed formatting changes against that
ref as CI does. The build phase compares a temporary build with `dist/`.
Run `Scripts/check-staged.sh` from the root to check exactly what is staged.

Run the individual npm commands below from `Frontend/`. For interface copy or components that use strings,
follow the [interface text workflow](../CONTRIBUTING.md#interface-translations)
before building.

```sh
npm ci
npm run lint
npm run format:check -- --changed --since=origin/main
npm run typecheck
npm test
npm run build
```

Biome checks correctness and suspicious patterns across the frontend.
Run `npx biome lint` to include advisory warnings. CI checks formatting on
files changed by the pull request or push.
Use `npm run format -- src/path/to/file.ts` to format specific files locally.
The Git comparison above covers committed changes.

Commit `dist/` with the source. The Vite production build emits a deferred
classic script for loading from `file://`. Keep production CSP restrictions
intact. Only the [Debug launcher](../README.md#development) needs loopback
access for hot reload.

## Localisation

Astrid ships English only. Pass English source text to `t` from
`src/i18n/index.ts`, as in `t("Track {number}", { number })`. Use
`formatDate`, `formatInstant` and `formatCount` for locale-aware values.
Future locales can register a flat map through `registerLocale`. Missing
messages fall back to the source text.

The interface language is **the acting profile's Silo `ui.app_language`**
([Silo integration](../docs/API-INTEGRATION.md) §11p), not a separate Astrid preference. Native resolves it
(falling back to the device language list, then English) and reports the
resolved tag on the `app.stateChanged` snapshot (`language`) and on a change as
`app.languageChanged`; `App.tsx` applies it with `applyResolvedLanguage()` and
`useLocale()` re-renders the tree. `matchLocaleTag` mirrors Silo's client
matching rules (`es-MX` → `es`, `pt` → `pt-BR`, `zh-CN` → `zh-Hans`, `no` → `nb`).
