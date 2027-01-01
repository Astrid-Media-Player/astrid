---
description: Run the Astrid checks that cover the current change
argument-hint: "[swift|frontend|ci|full]"
---

Inspect `git status -sb` and committed paths against current `origin/main`
(three-dot diff). Select [changed-area checks](../../CONTRIBUTING.md#checks-before-pushing)
across committed, staged, unstaged and new files.

With no argument run only those checks. For an explicit $ARGUMENTS mode,
map swift, frontend and full to `Scripts/check.sh` with `--swift`, `--frontend`
and `--all` respectively, and ci to `Scripts/check-ci.sh`. Include applicable
checks the mode omits. Check staged content once if present. Compare assets
without replacing them. Report results and gaps. Do not edit or publish.
