# Astrid frontend

React, TypeScript and CSS run inside Astrid’s WKWebView. Keep
`src/bridge/types.ts` aligned with `Astrid/Web/WebBridgeMessages.swift`.
See the [bridge contract](../docs/ARCHITECTURE.md#3-bridge),
[UI guidelines](../docs/UI-GUIDELINES.md) and
[Reuse and duplication](../CONTRIBUTING.md#reuse-and-duplication).

## Commands

From the repository root, run `Scripts/check-frontend.sh` after installing
dependencies. CI runs its `--lint` and `--build` phases as separate steps. The
lint phase checks local edits and untracked source files by default.
Set `BASE=origin/main` to check committed formatting changes against that
ref as CI does. The build phase compares a temporary build with `dist/`.
When you need to regenerate assets, run `Scripts/check-frontend.sh --update-dist`
from the root. It runs the full frontend gate and publishes the single checked
build to `dist/` after the checks pass. Review the generated changes before
staging. CI independently rebuilds and compares against the committed assets.
Run `Scripts/check-staged.sh` from the root to check exactly what is staged.

Use these individual commands from `Frontend/` for setup or focused work.
Skip steps already covered by the gate. For interface copy or components that use strings,
follow the [interface text workflow](../CONTRIBUTING.md#interface-translations)
before building.

```sh
npm ci
npm run lint
npm run format:check -- --changed --since=origin/main
npm test
npm run build
```

Use a test file selector during iteration, for example `npm test -- tests/path.test.ts`.
`npm run build` already runs TypeScript, so use `npm run typecheck` on its own
only when you need a typecheck without building.

Biome checks correctness and suspicious patterns across the frontend.
Run `npx biome lint` to include advisory warnings. CI checks formatting on
files changed by the pull request or push.
Use `npm run format -- src/path/to/file.ts` to format specific files locally.
The Git comparison above covers committed changes.

Commit `dist/` with the source. The Vite production build emits a deferred
classic script for loading from `file://`. Keep production CSP restrictions
intact. Only the [Debug launcher](../CONTRIBUTING.md#local-development) needs loopback
access for hot reload.

## Localisation

Follow the [interface text workflow](../CONTRIBUTING.md#interface-translations)
for messages, formatting and new locales. The helpers live in
`src/i18n/index.ts`.

Native resolves the interface language and sends the tag over the bridge.
`App.tsx` applies it with `applyResolvedLanguage()` and `useLocale()`
re-renders the tree. [Silo integration](../docs/API-INTEGRATION.md) §11p has
the resolution and matching rules.
