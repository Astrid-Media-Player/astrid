# Claude Code instructions

Durable project rules live in [AGENTS.md](AGENTS.md). Claude Code imports that
file below, so every shared instruction loads automatically. Keep shared rules
in AGENTS.md and add only Claude Code-specific guidance here.

@AGENTS.md

## Start of task

1. Run `git status -sb` and `git fetch origin`. Work on a `<type>/<short-topic>`
   branch from current `origin/main`. Never commit or push to `main`.
2. Read the guides that AGENTS.md names for the area you will change, then
   inspect the current code before editing. For server work, inspect the current
   Silo Server repository as AGENTS.md and the integration guide require.
3. Keep the change focused and preserve unrelated work. Do not bump
   `MARKETING_VERSION` or `CURRENT_PROJECT_VERSION`, publish a release, create a
   pull request, merge or delete a branch unless the developer asks. Ask before
   any version bump.
4. Use the project scripts from the repository root. Do not start `xcodebuild`,
   Vite or Astrid by hand alongside `Scripts/start-dev.sh`. Run `Scripts/test.sh`
   and `Scripts/check.sh` in the foreground, never together.
5. Report the commands you ran, their results, skipped or unavailable checks and
   remaining limitations.

## Project commands

- Full local suite: `Scripts/check.sh`. It includes `Scripts/test.sh` and
  `Scripts/check-staged.sh`, so do not start another test run.
- Targeted checks: `Scripts/check.sh --swift` or `Scripts/check.sh --frontend`.
- Native tests: `Scripts/test.sh [SuiteName[/test]]` in the foreground.
- Frontend: run `npm run lint`, `npm run typecheck`, `npm test` and `npm run build`
  in `Frontend/` after `npm ci`. Commit rebuilt `Frontend/dist/` with the source.
- Formatting and lint: `Scripts/swiftformat.sh --lint` and
  `Scripts/swiftlint.sh lint --strict`.
- Interface text: `node Scripts/lib/audit-raw-strings.mjs`.
- Scripts and workflows: `Scripts/check-ci.sh`, plus `Scripts/test-checks.sh`
  after changing check scripts.
- Staged files: `Scripts/check-staged.sh` after staging.
- Setup diagnosis: `Scripts/doctor.sh`. It can fetch the pinned Swift tools.

## Claude Code tools

- `/check [swift|frontend|ci|full]` runs the checks that cover the change.
- `/unslop` edits prose with the shared writing skill in
  `.agents/skills/unslop`.
- `.claude/settings.json` pre-allows read-only git and GitHub inspection and
  `git fetch origin`, requires approval for repository scripts, package commands,
  commits, pushes and GitHub writes, and denies the Read tool on ignored secret
  files except `.env.example`. Put personal overrides in
  `.claude/settings.local.json`, `CLAUDE.local.md` or `.claude/worktrees/`.
  Those paths are ignored.
