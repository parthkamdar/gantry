# Changelog

All notable changes to Gantry (called agent-harness up to 1.1.0). Versions follow
[semver](https://semver.org): a breaking change to `gantry.config`, the package format or the
`wp.sh` commands bumps the major version. Each release is a git tag (`v2.0.0`); install one with
`./install.sh --version v2.0.0 <project>`. Entries below keep the names of their release.

## 2.0.0 — 2026-12-02

The project is renamed from agent-harness to Gantry. Installed names change, which is a breaking
change under the rules above, so this is a major release.

### Changed
- Renamed: `.harness/` is now `.gantry/`, `harness.config` is `gantry.config`, every `HARNESS_*`
  key is `GANTRY_*`, and the repo is `parthkamdar/gantry` (clone it to `~/gantry`).
- `install.sh` migrates a pre-rename project in place: it renames and rewrites the config,
  updates the old paths in `CLAUDE.md`, `AGENTS.md`, `docs/STATE.md`, `docs/conventions.md` and
  `packages/*.md`, removes `.harness/`, and lists any other file that still names the old paths.
  It refuses while a work package is open, because the gate reads `.gantry/` from the package's
  starting commit.
- `install.sh --uninstall` on a pre-rename project says to run `install.sh` first.

### Upgrading
1. Accept or discard open work packages (`.harness/wp.sh status` lists them).
2. Run `./install.sh <project>` from a Gantry checkout, then commit the result.
3. Rename any `HARNESS_*` variables you export in your shell or CI to `GANTRY_*`.

`install.sh --version <tag>` with a pre-rename tag (v1.x) installs the old layout.

## 1.1.0 — 2026-12-02

Out-of-the-box fixes, from a fresh-install trial on a plain Node project.

### Changed
- The default executor is now Antigravity CLI (`agy`). A config with no `HARNESS_EXECUTOR`
  that still uses `HARNESS_OPENCODE_*` keys keeps opencode.
- `install.sh` detects the gate commands a project already has (npm/pnpm/yarn/bun scripts,
  pytest/ruff/mypy, Go, Cargo) instead of seeding npm defaults that may not exist.
- `wp.sh doctor` checks that npm scripts and npx tools exist in the project, and an
  uncommitted `harness.config` is a warning, not a failure.
- The executor contract says to run every command in the foreground.

### Fixed
- Gate checks could wait on a prompt or download a tool: with no eslint in the project, the
  default `npx eslint` asked to install it (hanging an executor's self-check) or installed it
  from the network. Checks now run with no stdin and `npm_config_yes=false`.

## 1.0.0 — 2026-12-02

First public release.

### Added
- Executor adapters (`core/executors/`): opencode and Antigravity CLI, selected
  with `HARNESS_EXECUTOR`. New keys: `HARNESS_EXECUTOR_MODEL`, `_BIN`, `_ALLOW`, `_DENY`, `_SANDBOX`.
- Testing stages with the presets `autopilot`, `balanced` and `hands-on` (`HARNESS_TESTING`,
  `HARNESS_STAGE_*`, a package's `## Testing` section). New commands: `wp.sh stages`,
  `wp.sh approve-tests`, `wp.sh accept --by-human`. Every result line ends with `next: …`.
- The `test-reviewer` subagent, which reviews Thread A's tests before they freeze.
- `HARNESS_AGENT_MODELS` to override subagent models.
- `wp.sh doctor`, `install.sh --version <tag>`, `install.sh --uninstall`, and
  `.harness/MANIFEST`.
- Self-tests (`tests/run.sh`) with CI on Linux and macOS. MIT license.

### Changed
- The executor transcript is now `.verify/<WP>/<mode>/executor.log` (was `opencode.log`).
- The dispatch prompt itself tells the executor to read `.harness/EXECUTOR.md` and `AGENTS.md`.

### Fixed
- The gate passed a failing check whose command used `exit`.
- The gate deleted the executor's log before writing its bundle.
- `dispatch` exited silently when the executor wrote no `result.md`, and printed a
  "Terminated" line on timeout.

### Upgrading from pre-1.0
Re-run `install.sh`. Old `HARNESS_OPENCODE_*` keys still work, and a config with no
`HARNESS_TESTING` behaves as `autopilot`, the old behaviour.
