# 0001 — v1 public release scope

**Date:** 2026-12-02 · **Status:** accepted

## Decisions
1. **Executor CLIs at launch:** opencode and Antigravity CLI (`agy`). Each runs through an
   adapter at `core/executors/<name>.sh`, and both passed a real proof run (opencode with
   deepseek-v4.1-flash-free, Antigravity with gemini-4-hydrogen-medium). Gemini CLI, Codex and
   Claude Code headless are not supported (Claude Code because `CLAUDE.md` belongs to the
   orchestrator).
2. **Testing modes:** adopted as proposed. Each stage (test-case table, write tests, review tests
   before impl, diagnose failures, accept) has a "who does it" setting, with the presets
   `autopilot`, `balanced` and `hands-on`. A stage set to `human` makes `wp.sh` pause and print
   instructions. A package's `## Testing` section can override any stage. A new `test-reviewer` subagent
   (Sonnet) handles "review tests before impl".
3. **License:** MIT.
4. **Orchestrator:** Claude Code only in v1. The README states this.

## Consequences
- The mechanical gate (`core/verify.sh`) stays the safety net for every executor, since
  Antigravity has no per-project permission rules, unlike opencode's deny lists.
- `HARNESS_OPENCODE_*` config keys are replaced by `HARNESS_EXECUTOR_*`; the old keys remain
  as aliases so existing installs keep working.

## Migration notes for existing installs (pre-v1 → v1)
- Re-run `install.sh <project>`. No config edits are required:
  - `HARNESS_OPENCODE_MODEL`/`BIN`/`ALLOW`/`DENY` still work as aliases of `HARNESS_EXECUTOR_*`.
  - Without `HARNESS_TESTING`, a project behaves as `autopilot` (no test review), which matches
    the old behaviour. New installs get `balanced` from the template.
- The executor transcript is now `.verify/<WP>/<mode>/executor.log` (was `opencode.log`). The
  old gate deleted that log when it ran; it is kept now.
- A sixth subagent, `test-reviewer`, is installed into `.claude/agents/`.
- Testing-stage overrides live in a package's `## Testing` section, not YAML frontmatter,
  because line 1 of a package is its title.
