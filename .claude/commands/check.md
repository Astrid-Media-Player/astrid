---
description: Run the Astrid checks that cover the current change
argument-hint: "[swift|frontend|ci|full]"
---

Run checks for this working tree from the repository root. Inspect
`git status -sb`, `git diff --stat` and the staged paths first, then choose the
checks that cover the change.

With no argument, run only the checks listed for the changed parts in
[Checks before pushing](../../CONTRIBUTING.md#checks-before-pushing). Compare
with `origin/main` as well, so committed changes count.

- `swift`: `Scripts/check.sh --swift`
- `frontend`: `Scripts/check.sh --frontend`
- `ci`: `Scripts/check-ci.sh`
- `full`: `Scripts/check.sh`

Use `$ARGUMENTS` when it names one of these. Run additional checks only when
matching files changed: `Scripts/check-staged.sh` after staging or when files
are staged, `Scripts/test-checks.sh` after editing check scripts,
`node Scripts/lib/audit-raw-strings.mjs` for interface text, and `Frontend/`
lint plus a rebuild when frontend source changed. Do not run `Scripts/test.sh`
alongside `Scripts/check.sh`. Run commands in the foreground.

Do not fix unrelated failures, commit, push or open a pull request. Report each
command, its result and any check skipped or unavailable. Checks run
repository-controlled scripts, so Claude Code asks for approval before running
them.
