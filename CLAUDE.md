# Claude Code instructions

Durable project rules live in [AGENTS.md](AGENTS.md).
Keep shared rules there and add only Claude Code-specific guidance here.

@AGENTS.md

## Claude Code tools

- `/check [swift|frontend|ci|full]` runs the checks that cover the change.
- `/unslop` edits prose with the shared writing skill in
  `.agents/skills/unslop`.
- `.claude/settings.json` pre-allows read-only Git and GitHub inspection and
  `git fetch origin`, requires approval for repository scripts, package
  commands, commits, pushes and GitHub writes, and denies the Read tool on
  ignored secret files except `.env.example`.
- Put personal overrides in `.claude/settings.local.json`,
  `CLAUDE.local.md` or `.claude/worktrees/`. Those paths are ignored.
