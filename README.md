# agent-harness

Build software with **Claude Code as the architect** and a **cheap coding CLI as the hands**.

Claude makes the decisions. Small Claude subagents do the support work. An external executor
CLI (Google's Antigravity CLI by default, or opencode, on whatever model you choose, free ones included)
writes all the code. A mechanical gate judges every change from git, so Claude never has to read a diff. The
goal is to keep Claude's own context small, so long projects don't burn through your Claude
plan.

```
 you ──▶ Claude Code (orchestrator) ── decides, never writes code
            │
            ├─▶ Claude subagents ── scout · packager · test-reviewer · verifier · diagnoser · scribe
            │
            └─▶ .harness/wp.sh dispatch ──▶ executor CLI (antigravity | opencode), unattended
                                                │ writes tests, then code
                                                ▼
                                         .harness/verify.sh ── the gate, judged from git
                                                │
                                                ▼
                                   ONE summary line back to Claude
```

> **Status:** v1. The orchestrator must be Claude Code. Executors: Antigravity CLI (default)
> and opencode.

## Contents
1. [Quickstart](#quickstart)
2. [Prerequisites](#prerequisites)
3. [How a change flows](#how-a-change-flows)
4. [Configuration](#configuration)
5. [Executors](#executors)
6. [Testing modes](#testing-modes)
7. [Safety model](#safety-model)
8. [Adding an executor](#adding-an-executor)
9. [Limitations and FAQ](#limitations-and-faq)
10. [Walkthrough: one package, start to finish](#walkthrough-one-package-start-to-finish)
11. [Developing the harness](#developing-the-harness)

## Quickstart

```bash
git clone https://github.com/parthkamdar/multi-agent-harness.git ~/agent-harness
```

```bash
~/agent-harness/install.sh /path/to/your/project
```

To pin a release instead of the checkout you cloned, use `install.sh --version v1.1.0 <project>`.

The installer looks at your project and fills in the gate commands it already has: npm, pnpm,
yarn or bun scripts, pytest/ruff/mypy, Go or Cargo. It prints what it found
(`detected  npm project — gate runs: npm test`). The defaults work as they are, so to start:

1. Run `.harness/wp.sh doctor`. It checks the prerequisites, the gate commands and the
   executor CLI (Antigravity by default, `agy`, installed and logged in).
2. Commit what the installer created.
3. Start Claude Code in the project and describe what you want built. `CLAUDE.md` loads the
   orchestrator contract, and Claude takes it from there: it designs, writes work packages,
   dispatches the executor, and reports back.

Then tinker. Everything you'd change lives in `harness.config` (commands, executor and model,
testing preset, protected paths), `docs/conventions.md` (your code rules, read by Claude and
the executor) and `CLAUDE.md`/`AGENTS.md` (extra instructions). After changing the executor
keys, re-run `install.sh` so generated files match.

Re-run `install.sh` at any time to update the harness. It replaces only the managed files and
never overwrites yours. `install.sh --uninstall <project>` removes the managed files and keeps
yours.

## Prerequisites

| Need | Why |
|---|---|
| macOS or Linux, `bash` 3.2+, `git`, `python3`, `rsync` | The harness is shell scripts. Windows works through WSL only. |
| [Claude Code](https://claude.com/claude-code) | The orchestrator and its subagents. |
| One executor CLI, installed and logged in | Antigravity CLI (`agy`, the default) or [opencode](https://opencode.ai). |
| A project with scriptable checks | The gate runs your typecheck, lint, test and build commands. Any language works; empty commands are skipped. |

## How a change flows

Work moves in **work packages**: `packages/WP-NNN.md`, a spec precise enough that the executor
makes no design decisions (objective, exact file lists, fixed interfaces, a test-case table).
Each package runs on its own branch, `wp/WP-NNN`, in two threads:

1. **Thread A, tests.** The executor writes only the files under `## Test files`. The gate
   checks scope and lints them. Then the tests are frozen (tagged).
2. **Thread B, implementation.** The executor writes only the files under `## Files in scope`,
   against the frozen tests. The gate checks scope and runs typecheck, lint, test and build.
3. **Accept.** The branch fast-forwards into the trunk and is logged in `docs/changelog.md`.

`.harness/wp.sh` runs every step and prints one line each:

| Command | Does |
|---|---|
| `start WP-001` | Branch `wp/WP-001` off the trunk and tag the baseline |
| `dispatch WP-001 tests\|impl` | Run the executor unattended (with a timeout), gate the result, print one summary line ending in `next: …` |
| `verify WP-001 tests\|impl` | Gate the working tree by hand (after a manual or human-written change) |
| `approve-tests WP-001` | Record that the tests were reviewed (when the review stage is on) |
| `accept-tests WP-001` | Commit and freeze Thread A's tests |
| `accept WP-001 [--by-human]` | Commit Thread B, fast-forward into the trunk, log it |
| `reset WP-001 tests\|impl` | Throw away a thread's work before re-dispatching |
| `status` · `stages WP-001` | Open packages · who handles each testing stage |
| `doctor` | Check prerequisites, config, executor CLI and git hooks |

**The gate** (`verify.sh`) judges only from git, never from what the executor says it did. Any
of these makes a run **void** (exit 2), and void runs are never salvaged:

- a changed file not listed in the package (or a non-test file in Thread A, a test file in
  Thread B)
- a protected file changed: `.harness/`, `harness.config`, `CLAUDE.md`, `AGENTS.md`, executor
  config, `packages/`, `docs/`, lockfiles, build and lint config, plus your `HARNESS_PROTECTED`
- an existing file modified in an immutable dir (`HARNESS_IMMUTABLE_DIRS`, e.g. migrations)
- a suppression marker added: `.skip(`, `.only(`, `eslint-disable`, `@ts-ignore`, `: any`,
  `# type: ignore`, and similar
- more added lines than `HARNESS_MAX_DIFF_LINES`

Otherwise a failing check is a **fail** (exit 1) and everything green is a **pass** (exit 0).
The gate always runs the copy of `verify.sh` committed at the package's baseline, so an
executor can't weaken it. It writes a short `review-bundle.md` to `.verify/<WP>/<mode>/`, and
that bundle is all Claude reads.

## Configuration

Everything project-specific lives in `harness.config`. It's plain bash, sourced by the scripts,
and the executor can't change it. Every key and its default:

| Key | Default | Meaning |
|---|---|---|
| `HARNESS_TRUNK` | `main` | Branch packages start from and merge into |
| `HARNESS_TYPECHECK_CMD` · `LINT_CMD` · `TEST_CMD` · `BUILD_CMD` | detected at install | Gate commands; empty skips one. They run with no input, so they must never prompt. |
| `HARNESS_LINT_FILES_CMD` | detected (e.g. `npx --no eslint`) | Lints only the new test files in Thread A |
| `HARNESS_PROTECTED` | empty | Extra globs no package may change |
| `HARNESS_IMMUTABLE_DIRS` | empty | Dirs where files may be added, never changed |
| `HARNESS_MAX_DIFF_LINES` | `600` | Added-line cap per thread |
| `HARNESS_TEST_FILE_RE` · `HARNESS_FORBIDDEN_RE` | built in | What counts as a test file · a suppression marker |
| `HARNESS_EXECUTOR` | `antigravity` | `antigravity` or `opencode` |
| `HARNESS_EXECUTOR_MODEL` | CLI default | Model passed to the executor |
| `HARNESS_EXECUTOR_BIN` | PATH | Executor binary, if it isn't on PATH |
| `HARNESS_EXECUTOR_ALLOW` · `DENY` | empty | opencode only: extra shell allow/deny patterns |
| `HARNESS_EXECUTOR_SANDBOX` | `0` | antigravity only: `1` runs with `--sandbox` |
| `HARNESS_DISPATCH_TIMEOUT` | `1200` | Seconds before a run is killed and failed |
| `HARNESS_AGENT_MODELS` | empty | Subagent model overrides, e.g. `"scout=sonnet packager=opus"` |
| `HARNESS_TESTING` · `HARNESS_STAGE_*` | `balanced` | [Testing modes](#testing-modes) |
| `HARNESS_INDEX_*` | `src`, common extensions | What `repo-index.sh` maps for the scouts |

After changing the executor keys or `HARNESS_AGENT_MODELS`, re-run `install.sh` so the
generated files match.

**What install.sh writes**

| Yours (created once, never overwritten) | Managed (replaced on every install) |
|---|---|
| `harness.config`, `CLAUDE.md`, `AGENTS.md` | `.harness/` (the scripts and contracts) |
| `docs/STATE.md`, `docs/conventions.md`, `docs/changelog.md` | `.claude/agents/` (the six harness subagents; other agents are left alone) |
| `packages/` | Executor config (`opencode.json` for opencode) |

It also adds `.verify/` and `docs/repo-index.md` to `.gitignore` and sets `core.hooksPath` so
the repo index stays current. Git hook paths are per clone, so re-run `install.sh` after a
fresh clone.

## Executors

An executor is any coding CLI that can run one prompt unattended. Each one has an adapter in
`core/executors/<name>.sh`. Every dispatch prompt tells the executor to read
`.harness/EXECUTOR.md` and your `AGENTS.md` first, so no CLI-specific instruction file is
needed.

| Executor | Run as | Protection beyond the gate |
|---|---|---|
| `antigravity` | `agy --dangerously-skip-permissions --print …` | **None per project.** Every tool call is approved. `HARNESS_EXECUTOR_SANDBOX=1` adds `--sandbox` (terminal restrictions). |
| `opencode` | `opencode run --auto` | Per-command shell rules in a generated `opencode.json`: a broad deny list (git writes, package installs, network tools, deletes, and more) plus your `HARNESS_EXECUTOR_ALLOW`/`DENY`. |

For either one, the gate is what decides what lands. A run that touches anything outside its
package is voided, whatever the executor's own rules allowed.

## Testing modes

You choose who handles each testing stage. Pick a preset in `harness.config`:

| Stage | Options | `autopilot` | `balanced` (default) | `hands-on` |
|---|---|---|---|---|
| Test-case table | `subagent` · `human` | subagent | subagent | human |
| Write tests (Thread A) | `executor` · `human` · `skip` | executor | executor | human |
| Review tests before impl | `none` · `subagent` · `human` | none | subagent | human |
| Diagnose failures | `subagent` · `orchestrator` · `human` | subagent | subagent | human |
| Accept into the trunk | `auto` · `human` | auto | auto | human |

```bash
HARNESS_TESTING="balanced"
HARNESS_STAGE_ACCEPT="human"     # optional per-stage override of the preset
```

A single package can override any stage in its own `## Testing` section:

```markdown
## Testing
- tests: human
- review: human
```

`wp.sh` enforces each stage it can see. With `tests=human` it won't dispatch Thread A. With a
review stage on, `accept-tests` refuses until `approve-tests` runs, and any new run of the tests
clears that approval. With `accept=human`, `accept` refuses without `--by-human`, which Claude
is told to pass only after your explicit yes. The review stage exists because the gate can lint
tests but can't tell whether they're thorough. The `test-reviewer` subagent checks them against
the package's test-case table before they freeze.

> Installs from before v1 have no `HARNESS_TESTING` key. They behave as `autopilot`, the
> previous behaviour, until you add one.

## Safety model

**Read this before you run an executor unattended.**

- **This is not a sandbox.** Executors run with auto-approval on your machine, as you. The
  opencode deny list and the gate reduce what a bad run can do and what can land, but neither
  stops a misbehaving model from reading files or running commands while it works.
- Run the harness in a container, a VM or a throwaway machine. Never point it at a repo or a
  machine that holds production credentials.
- Keep secrets out of the repo. `.env*` files are protected from changes, but the executor can
  still read whatever is on disk.
- **What the gate guarantees:** nothing outside a package's declared files, nothing protected,
  no edits to frozen tests, no suppression markers and no oversized diffs reach the trunk
  through `wp.sh accept`. It judges from git, and it runs the copy of itself committed at the
  baseline.
- The gate doesn't judge code quality, security or design. That is what packages, the test
  review stage and your own review are for.

## Adding an executor

Create `core/executors/<name>.sh` with three functions and one variable:

```bash
EXECUTOR_FILES=""   # config files executor_install generates, for the installer to report

executor_bin() { executor_find mycli "$HOME/.mycli/bin/mycli"; }   # path, or return 1

executor_command() {  # $1 prompt, $2 title → fill EXEC_CMD with one unattended run
  EXEC_CMD=("$(executor_bin)" --non-interactive --yes)
  [[ -n "$HARNESS_EXECUTOR_MODEL" ]] && EXEC_CMD+=(--model "$HARNESS_EXECUTOR_MODEL")
  EXEC_CMD+=("$1")
}

executor_install() { :; }   # runs in the project dir; write the CLI's permission config here
```

Then:

1. If the CLI writes a config file into the project, add it to `BASE_PROTECTED` in
   `core/verify.sh`.
2. Add an adapter test to `tests/run.sh` (a stub binary that records its arguments; see
   `test_adapter_antigravity_command`).
3. Do a real proof run: one small package through both threads with the CLI installed and
   logged in.
4. Add a row to the [Executors](#executors) table, with an honest protection level.

## Limitations and FAQ

- **Only Claude Code can orchestrate.** The contracts and subagents use Claude Code features
  (subagents, `@` imports, background commands).
- **Does it save tokens?** That's the design goal: Claude reads one-line results and short
  bundles instead of diffs and transcripts. It hasn't been measured yet, so this README makes no
  numeric claim.
- **Free models change.** If dispatches start failing at setup, check that your
  `HARNESS_EXECUTOR_MODEL` still exists (`agy models` or `opencode models`).
- **Dependency and config changes** can't go through packages, because those files are
  protected. Make them yourself, or let Claude propose them as setup work for you to approve.
- **Windows** is untested outside WSL.
- **Why two threads?** Tests written from the spec, before any implementation exists, can't be
  bent to fit the implementation. Freezing them makes Thread B prove it meets the spec.

## Walkthrough: one package, start to finish

You ask Claude for a `slugify(title)` helper. Claude decides the design, and the `packager`
subagent commits `packages/WP-001.md` on the trunk:

```markdown
# WP-001: slugify titles for URLs

## Objective
A pure function that turns a post title into a URL slug.

## Test files
- `src/lib/slugify.test.ts`

## Files in scope
- `src/lib/slugify.ts`

## Interfaces (fixed — do not redesign)
export function slugify(title: string): string;

## Test case table
| # | Input | Expected |
|---|-------|----------|
| 1 | "Hello World" | "hello-world" |
| 2 | "  Café & Bar! " | "cafe-bar" |
| 3 | "" | "" |
```

Claude then runs, each as one line (preset `balanced`):

```
$ .harness/wp.sh start WP-001
started WP-001 on branch wp/WP-001 — dispatch Thread A (tests)

$ .harness/wp.sh dispatch WP-001 tests        # in the background
WP-001 tests: gate pass (exit 0) · antigravity exit 0, 56s · executor reported: complete · … · next: test-reviewer, then approve-tests …
```

The `test-reviewer` answers `verdict: approve`, so Claude runs `approve-tests` and
`accept-tests`, then:

```
$ .harness/wp.sh dispatch WP-001 impl
WP-001 impl: gate pass (exit 0) · antigravity exit 0, 47s · executor reported: complete · … · next: accept

$ .harness/wp.sh accept WP-001
accepted WP-001 into main (3f2c1ab) — dispatch scribe to update docs/STATE.md
```

If Thread B had failed, the line would end in `next: diagnoser`. The `diagnoser` reads the
bundle and names the cause, Claude fixes the package, and runs `reset` and `dispatch` again. If
the executor had touched a file outside its package, the run would be void, and Claude would fix
the package's scope rather than try to salvage the change.

## Developing the harness

```
install.sh            install / update into a project
core/                 → copied to <project>/.harness/
  ORCHESTRATOR.md     Claude's contract (imported by the project's CLAUDE.md)
  EXECUTOR.md         the executor's contract
  verify.sh           the gate
  wp.sh               the lifecycle commands
  stages.sh           testing-stage resolution
  executors/          one adapter per executor CLI
  repo-index.sh       structural index for the scouts (refreshed by githooks/)
  agents/             subagent definitions → <project>/.claude/agents/
  templates/          starter files, the package template, the opencode base config
tests/run.sh          self-tests (CI runs them on Linux and macOS)
docs/decisions/       design decisions
```

Run the self-tests before every change:

```bash
tests/run.sh
```

Projects record the harness version they run in `.harness/VERSION`. Releases are tagged
`vX.Y.Z`; see [CHANGELOG.md](CHANGELOG.md). Edit the harness here,
never in a project's `.harness/`, and re-run `install.sh` to roll a change out.

## License

[MIT](LICENSE)
