# agent-harness

A reusable harness for building software with a **token-frugal Claude orchestrator** and a
**cheap external executor** (opencode on a free model).

| Persona | Who | Does |
|---|---|---|
| Architect | Claude master thread (Opus) | Decides, decomposes, judges verdicts |
| Support | Claude subagents (Haiku/Sonnet) | scout · packager · verifier · diagnoser · scribe |
| Executor | opencode | Writes all test and implementation code |

Claude drives the executor itself: `wp.sh dispatch` runs opencode unattended through its CLI
in the background (`opencode run --auto`), sends the full transcript to a log file, gates the
result, and hands Claude one summary line. You review runs as opencode sessions if you want to.
Nobody relays prompts.

Work moves in **work packages** (`packages/WP-NNN.md`). Each package runs as two executor
threads: Thread A writes tests from the spec, then Thread B implements against those frozen
tests. Each thread is checked by a mechanical gate (`verify.sh`) that judges from git, not from
the executor's report: scope, protected files, frozen tests, immutable dirs, suppression
markers, diff size, then typecheck, lint, test and build. On a pass, the orchestrator reads a
~300-byte bundle and never the diff.

## Install into a project

```bash
~/Projects/agent-harness/install.sh /path/to/project
```

Then edit `harness.config` (trunk, commands, protected and immutable paths) and
`docs/conventions.md`, and commit. Re-run the same command at any time to update. It replaces
only the managed parts (`.harness/`, the five subagents, `opencode.json`) and never touches
project-owned files.

## Layout

```
install.sh            install / update into a project
core/                 → copied to <project>/.harness/
  ORCHESTRATOR.md     Claude's contract (imported by the project's CLAUDE.md)
  EXECUTOR.md         opencode's contract (loaded via opencode.json)
  verify.sh           the gate (always run from the package's baseline commit)
  wp.sh               lifecycle: start / dispatch / verify / reset / accept-tests / accept / status
  repo-index.sh       structural index for scouts (gitignored, refreshed by githooks/)
  agents/             subagent definitions → <project>/.claude/agents/
  templates/          project starter files + WP template + opencode base config
```

## Project-owned vs managed

| Project-owned (yours) | Managed (replaced on update) |
|---|---|
| `harness.config`, `CLAUDE.md`, `AGENTS.md` | `.harness/` |
| `docs/STATE.md`, `docs/conventions.md`, `docs/changelog.md` | `.claude/agents/{scout,verifier,scribe,packager,diagnoser}.md` |
| `packages/` | `opencode.json` (generated from `harness.config`) |

## Changing the harness

Edit it here, commit, then re-run `install.sh` in each project and commit there. Each project
records the harness version it runs in `.harness/VERSION`.
