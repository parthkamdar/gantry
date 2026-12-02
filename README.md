<div align="center">

<img src="docs/assets/hero.svg" alt="Gantry. Claude decides. A cheap CLI types. Git keeps everyone honest." width="100%">

<br>

[![Version](https://img.shields.io/github/v/tag/parthkamdar/gantry?label=version&color=d97757)](CHANGELOG.md)
[![Tests](https://github.com/parthkamdar/gantry/actions/workflows/test.yml/badge.svg)](https://github.com/parthkamdar/gantry/actions/workflows/test.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-macOS%20%7C%20Linux-lightgrey)](#prerequisites)
[![Orchestrator](https://img.shields.io/badge/orchestrator-Claude%20Code-d97757)](https://claude.com/claude-code)

**[Overview](#overview)** · **[Why](#why-gantry)** · **[How it works](#how-it-works)** · **[Get started](#get-started)** · **[Appendix](#appendix)**

</div>

<br>

## Overview

**Gantry is a way to build software with [Claude Code](https://claude.com/claude-code) that spends Claude only where it is irreplaceable: on decisions.**

Claude Code becomes the **architect**. It talks to you, makes the design calls and cuts the work
into small, exact *work packages*. Everything else is handed off:

- **Support subagents** (small Claude models) scout the codebase, write the packages, review the
  tests, diagnose failures and keep the project notes.
- An **executor**, a cheap coding CLI such as Google's Antigravity or [opencode](https://opencode.ai),
  writes every line of test and implementation code. It runs unattended, on whatever model you
  choose, free ones included.
- A **gate**, a plain script, judges every change straight from git. Claude never reads a diff.
  It reads one summary line.

The goal is a Claude thread that stays small, so a long project doesn't burn through your Claude plan.

### Try it

```bash
# 1. Download Gantry (once per machine)
git clone https://github.com/parthkamdar/gantry.git ~/gantry

# 2. Install it into your project (safe to re-run, and it's how you update)
~/gantry/install.sh /path/to/your/project

# 3. Move into your project
cd /path/to/your/project

# 4. Check the prerequisites, the gate commands and the executor CLI
.gantry/wp.sh doctor
```

Then start Claude Code in that project and describe what you want built. The full setup is in
[Get started](#get-started).

> [!NOTE]
> **Status: v1.**  The orchestrator must be Claude Code. Executors: Antigravity CLI (the default) and opencode. Executors run unattended with auto-approval, so read the [safety model](#safety-model) before your first run.

---

## Why Gantry

### The problem

In a single Claude thread, a long coding project gets expensive in four places. All four pile up
in the same ever-growing context:

| Where the tokens go | What it looks like |
|---|---|
| **Orientation** | Reading files, grepping, asking "where is X defined?" |
| **Output** | Writing every line of code itself |
| **Verification** | Reading diffs, test output and build logs |
| **Debugging** | Wading through failure logs and agent transcripts |

None of that needs Claude's judgement. A cheaper model can do most of it, and a script can do the
rest for free. But in one thread it all sits in the same context, which gets heavier with every
turn until the plan's limits arrive.

### The idea

**Separate judgement from labour.** Claude decides what to build and how it should be shaped.
Cheaper workers do the reading, the typing and the checking, and each one hands back a
short, fixed-format answer instead of its working.

### What you get

| You get | Because |
|---|---|
| **A small, long-lived Claude thread** | Support work goes to subagents that return capped replies. `dispatch` prints one line. `docs/STATE.md` lets a fresh thread resume exactly where the last one stopped. |
| **Code written on the model you choose** | The executor is a swappable adapter. Point it at a cheap or free model and Claude never pays for the typing. |
| **Verdicts from git, not from the executor's word** | The gate looks at what actually changed, never at what the executor says it did. It runs the copy of itself committed at the package's baseline, so an executor can't weaken it. |
| **Tests that can't be bent to fit the code** | Tests are written first, from the spec, and then frozen. The implementation has to satisfy them. |
| **A dial for how hands-on you are** | Three presets, from `autopilot` to `hands-on`, with per-stage and per-package overrides. You decide who writes tests, who reviews them and who accepts. |
| **Any language, any stack** | The gate runs your own typecheck, lint, test and build commands. The installer detects npm, pnpm, yarn, bun, pytest, ruff, mypy, Go and Cargo. |
| **Easy to adopt, easy to leave** | Shell scripts and markdown, installed into your repo. `install.sh --uninstall` removes the managed files and keeps yours. |

### Is it for you?

| A good fit if | Probably not if |
|---|---|
| ✓ You use Claude Code on projects big enough to hit plan limits | ✗ You need an orchestrator other than Claude Code (v1 is Claude Code only) |
| ✓ Your project has scriptable checks: tests, lint, typecheck, build | ✗ You need a sandbox out of the box. This is not one. |
| ✓ You can run an unattended CLI in a container, VM or throwaway machine | ✗ You're making a one-line fix. Writing a package costs more than the edit. |
| ✓ You want to choose who handles each step | ✗ Your project has no automated checks, so the gate can enforce scope but not correctness |

> [!NOTE]
> **Does it save tokens?** That is the design goal, and every rule in the orchestrator contract
> serves it. It hasn't been measured yet, so this README makes no numeric claim.

<br>

---

## How it works

Four ideas carry the whole system: **roles**, **work packages**, **two threads** and **a gate**.

### The cast

| Role | Who | Does | What reaches Claude's context |
|---|---|---|---|
| **Architect** | Your Claude Code session | Talks to you, makes design decisions, splits the work, rules on verdicts | n/a |
| `scout` | Claude Haiku | Answers one factual question about the code | ≤ 10 lines with `path:line` refs |
| `packager` | Claude Sonnet | Turns a decided design into `packages/WP-NNN.md` and its test-case table | A path, counts and an "Undecided:" list |
| `test-reviewer` | Claude Sonnet | Checks Thread A's tests against the spec before they freeze | `approve` or `revise`, plus gaps |
| `verifier` | Claude Haiku | Runs the gate after a manual executor run | The verdict and violations |
| `diagnoser` | Claude Sonnet | Finds the root cause of a failed package | Category, cause and the minimal fix |
| `scribe` | Claude Haiku | Rewrites `docs/STATE.md`, writes decision notes | A commit hash |
| **Executor** | Antigravity CLI or opencode | Writes all test and implementation code, unattended | One summary line from `wp.sh` |

**Delegation is mandatory.** The architect doesn't read files, run the gate or write docs
itself. The only things it runs inline are one-line `wp.sh` lifecycle commands. It never opens
the executor's transcript. You can override this for a specific task by telling Claude to.
Subagent models can be changed with [`GANTRY_AGENT_MODELS`](#a-full-configuration-reference).

### Work packages

The unit of work is a **work package**: `packages/WP-NNN.md`, a spec precise enough that the
executor makes no design decisions. It holds an objective, exact file lists, fixed interfaces and
a test-case table. ([See one.](#a-session-end-to-end))

Packages are kept small on purpose: more than about six files in scope means split it, and a
thread that adds more than `GANTRY_MAX_DIFF_LINES` (600 by default) fails the gate.

### Two threads, one gate

Each package runs on its own branch, `wp/WP-NNN`, in two threads. The same gate judges both.

```mermaid
flowchart TB
    pkg(["Work package<br/>packages/WP-001.md"]) --> A

    subgraph A["Thread A · tests"]
        direction LR
        a1["Executor writes<br/>only the test files"] --> a2{{"Gate<br/>scope + lint"}}
        a2 -->|pass| a3["Review<br/>the tests"]
        a3 -->|approve| a4["Tests<br/>frozen"]
        a2 -.->|"fail or void"| a1
    end

    A --> B

    subgraph B["Thread B · implementation"]
        direction LR
        b1["Executor writes only<br/>the files in scope"] --> b2{{"Gate: scope, then<br/>typecheck, lint,<br/>test, build"}}
        b2 -->|pass| b3(["Accepted into the trunk<br/>and logged"])
        b2 -.->|"fail or void"| b1
    end
```

Each dotted arrow is a loop: Claude has the `diagnoser` find the cause (for a fail) or fixes the
package's scope (for a void), runs `reset`, and dispatches again.

**Why two threads?** Tests written from the spec, before any implementation exists, can't be
bent to fit the implementation. Freezing them makes Thread B prove it meets the spec.

### The gate

`verify.sh` decides every verdict **from git alone**, never from what the executor says it did.

```mermaid
flowchart LR
    run(["Executor<br/>finishes"]) --> rules{{"Gate reads the diff.<br/>Any rule broken?"}}
    rules -->|yes| void["VOID · exit 2<br/>never salvaged"]
    rules -->|no| checks{{"Typecheck, lint,<br/>test, build"}}
    checks -->|any red| fail["FAIL · exit 1<br/>diagnoser finds<br/>the cause"]
    checks -->|all green| pass["PASS · exit 0<br/>accept"]

    classDef good fill:#dcfce7,stroke:#16a34a,color:#14532d
    classDef bad fill:#fee2e2,stroke:#dc2626,color:#7f1d1d
    classDef warn fill:#fef3c7,stroke:#d97706,color:#78350f
    class pass good
    class fail bad
    class void warn
```

A run is **void** (exit 2) if any of these is true, and void runs are never salvaged:

- A changed file isn't listed in the package, or it's a non-test file in Thread A, or a test
  file in Thread B.
- A protected file changed: `.gantry/`, `gantry.config`, `CLAUDE.md`, `AGENTS.md`, executor
  config, `packages/`, `docs/`, lockfiles, build and lint config, plus your `GANTRY_PROTECTED`.
- An existing file changed in an immutable directory (`GANTRY_IMMUTABLE_DIRS`, such as
  migrations).
- A suppression marker was added: `.skip(`, `.only(`, `eslint-disable`, `@ts-ignore`, `: any`,
  `# type: ignore` and similar.
- More lines were added than `GANTRY_MAX_DIFF_LINES` allows.

Otherwise a failing check is a **fail** (exit 1) and everything green is a **pass** (exit 0).
Exit 3 means a setup error, such as `gantry.config` not being committed.

The gate always runs the copy of `verify.sh` committed at the package's baseline. It writes a
short `review-bundle.md` to `.verify/<WP>/<mode>/`, and that bundle is all Claude ever reads.

### How Claude stays small

- **One line per result.** `dispatch` runs the executor, runs the gate and prints a single line
  that ends in `next: …`, the one valid next step.
  ```
  WP-001 impl: gate pass (exit 0) · antigravity exit 0, 47s · … · next: accept
  ```
- **Scouts instead of searches.** The architect never greps or surveys the repo. Scouts start
  from `docs/repo-index.md`, a structural index that git hooks keep current.
- **Threads are disposable.** `docs/STATE.md` is the handoff, and `scribe` rewrites it whenever
  state changes. Start a fresh thread whenever this one gets long.
- **Hard stops.** The same package failing twice means rewrite or split it, not retry. If an
  answer needs more than about four subagent round trips, Claude asks you first.

```mermaid
flowchart LR
    A(["New Claude<br/>thread"]) --> B["Loads contract<br/>+ STATE.md"]
    B --> C["Decide,<br/>delegate,<br/>dispatch"]
    C --> D["scribe<br/>rewrites<br/>STATE.md"]
    D -.->|"thread getting long?"| A
```

### Safety model

> [!WARNING]
> **Read this before you run an executor unattended.** The executor is not sandboxed.

- **This is not a sandbox.** Executors run with auto-approval on your machine, as you. The
  opencode deny list and the gate reduce what a bad run can do and what can land, but neither
  stops a misbehaving model from reading files or running commands while it works.
- **Isolate it.** Run Gantry in a container, a VM or a throwaway machine. Never point it at a
  repo or a machine that holds production credentials.
- **Keep secrets out of the repo.** `.env*` files are protected from changes, but the executor
  can still read whatever is on disk.
- **What the gate guarantees:** nothing outside a package's declared files, nothing protected,
  no edits to frozen tests, no suppression markers and no oversized diffs reach the trunk
  through `wp.sh accept`.
- **What it doesn't:** the gate doesn't judge code quality, security or design. That is what
  packages, the test-review stage and your own review are for.

<br>

---

## Get started

### Prerequisites

| You need | Why |
|---|---|
| macOS or Linux, `bash` 3.2+, `git`, `python3`, `rsync` | Gantry is shell scripts. Windows works through WSL only. |
| [Claude Code](https://claude.com/claude-code) | The orchestrator and its subagents. |
| One executor CLI, installed and logged in | Antigravity CLI (`agy`, the default) or [opencode](https://opencode.ai). |
| A project with scriptable checks | The gate runs your typecheck, lint, test and build commands. Any language works, and empty commands are skipped. |

### Install

```bash
# Download Gantry to ~/gantry (once per machine)
git clone https://github.com/parthkamdar/gantry.git ~/gantry

# Copy the scripts, subagents and starter files into your project
~/gantry/install.sh /path/to/your/project
```

The installer looks at your project and fills in the gate commands it already has: npm, pnpm,
yarn or bun scripts, pytest, ruff and mypy, Go or Cargo. It prints what it found:

```
detected  npm project — gate runs: npm test
```

To pin a release instead of the checkout you cloned, use `install.sh --version <tag> <project>`
(for example `v1.1.0`; the tags are listed in [CHANGELOG.md](CHANGELOG.md)).

### First run

1. **Check the setup.** `.gantry/wp.sh doctor` verifies the prerequisites, the gate commands and
   the executor CLI (for Antigravity, `agy` installed and logged in).
2. **Commit what the installer created.** The gate reads `gantry.config` and each package from
   git, so they have to be committed.
3. **Start Claude Code in the project and describe what you want built.** `CLAUDE.md` loads the
   orchestrator contract, and Claude takes it from there: it designs, writes work packages,
   dispatches the executor and reports back.

The defaults work as they are. Tune them whenever you like, in [Configure](#configure).

### A session, end to end

You ask Claude for a `slugify(title)` helper. Claude decides the design, and the `packager`
subagent commits `packages/WP-001.md` on the trunk:

```markdown
# WP-001: slugify titles for URLs

<!-- Line 1 becomes the commit and changelog title. -->

## Objective
<!-- What exists after this package that didn't before: the outcome, not the steps. -->
A pure function that turns a post title into a URL slug.

## Test files
<!-- Thread A: the only files the executor may write while it writes the tests. -->
- `src/lib/slugify.test.ts`

## Files in scope
<!-- Thread B: the only files the executor may write while it implements. -->
- `src/lib/slugify.ts`

## Interfaces (fixed — do not redesign)
<!-- Exact signatures. The executor implements them as written. -->
export function slugify(title: string): string;

## Test case table
<!-- Every behaviour the tests must cover. Anything left out here goes untested. -->
| # | Input | Expected |
|---|-------|----------|
| 1 | "Hello World" | "hello-world" |
| 2 | "  Café & Bar! " | "cafe-bar" |
| 3 | "" | "" |
```

Claude then runs these, each printing one line (preset `balanced`):

```
$ .gantry/wp.sh start WP-001           # branch wp/WP-001 off the trunk, tag baseline
started WP-001 on branch wp/WP-001 — dispatch Thread A (tests)

$ .gantry/wp.sh dispatch WP-001 tests  # run Thread A in the background, then gate it
WP-001 tests: gate pass (exit 0) · antigravity exit 0, 56s · executor reported: complete · … · next: test-reviewer, then approve-tests …
```

The `test-reviewer` answers `verdict: approve`, so Claude runs `approve-tests` and
`accept-tests`, then:

```
$ .gantry/wp.sh dispatch WP-001 impl   # run Thread B on the frozen tests, then gate it
WP-001 impl: gate pass (exit 0) · antigravity exit 0, 47s · executor reported: complete · … · next: accept

$ .gantry/wp.sh accept WP-001          # fast-forward into the trunk and log it
accepted WP-001 into main (3f2c1ab) — dispatch scribe to update docs/STATE.md
```

When something goes wrong:

| Line says | Meaning | What happens next |
|---|---|---|
| `gate fail` · `next: diagnoser` | A check went red. | The `diagnoser` reads the bundle and names the cause. Claude fixes the package, then runs `reset` and `dispatch` again. |
| `gate void` · `next: fix the package's scope, …` | The executor touched something outside its package. | Claude fixes the package's scope instead of trying to salvage the change, then `reset` and `dispatch` again. |

### Commands

`.gantry/wp.sh` runs every step and prints one line for each. Claude drives it for you, and you
can run any of it by hand.

| Command | Does |
|---|---|
| `start WP-001` | Branch `wp/WP-001` off the trunk and tag the baseline |
| `dispatch WP-001 tests\|impl` | Run the executor unattended (with a timeout), gate the result, print one summary line ending in `next: …` |
| `verify WP-001 tests\|impl` | Gate the working tree by hand, after a manual or human-written change |
| `approve-tests WP-001` | Record that the tests were reviewed (when the review stage is on) |
| `accept-tests WP-001` | Commit and freeze Thread A's tests |
| `accept WP-001 [--by-human]` | Commit Thread B, fast-forward into the trunk, log it |
| `reset WP-001 tests\|impl` | Throw away a thread's work before re-dispatching |
| `status` · `stages WP-001` | Open packages · who handles each testing stage |
| `doctor` | Check prerequisites, config, executor CLI and git hooks |

### Configure

Three files are yours. Everything you'd want to change lives in them:

| File | What it's for |
|---|---|
| `gantry.config` | Commands, executor and model, testing preset, protected paths. Plain bash, and the executor can't change it. |
| `docs/conventions.md` | Your code rules. Both Claude and the executor read it. |
| `CLAUDE.md` · `AGENTS.md` | Extra instructions for Claude and for the executor. |

The settings you're most likely to touch:

**Pick the executor and model**
```bash
# Which CLI writes the code: antigravity (the default) or opencode
GANTRY_EXECUTOR="opencode"

# Which model that CLI uses. List the options with `agy models` or `opencode models`
GANTRY_EXECUTOR_MODEL="opencode/<model-id>"
```

**Choose how hands-on you are** (details under [Testing modes](#testing-modes))
```bash
# The preset: autopilot, balanced (the default) or hands-on
GANTRY_TESTING="balanced"

# Optional: override one stage of the preset. Here, you accept changes into the trunk yourself
GANTRY_STAGE_ACCEPT="human"
```

**Say what the executor may never touch**
```bash
# Extra file globs that no package may change (space-separated)
GANTRY_PROTECTED="scripts/deploy.sh infra/*"

# Directories where files may be added but never modified, such as applied migrations
GANTRY_IMMUTABLE_DIRS="db/migrations"
```

**Point the gate at your commands** (the installer fills these in; an empty command is skipped)
```bash
# The command the gate runs for its test check
GANTRY_TEST_CMD="pytest -q"

# An empty command skips that check, so this project has no build step in the gate
GANTRY_BUILD_CMD=""
```

**Change a subagent's model**
```bash
# Run the scout on Sonnet and the packager on Opus instead of their defaults
GANTRY_AGENT_MODELS="scout=sonnet packager=opus"
```

After changing the executor keys or `GANTRY_AGENT_MODELS`, **re-run `install.sh`** so the
generated files match. Every key and its default is listed in the
[full configuration reference](#a-full-configuration-reference).

### Testing modes

You choose who handles each testing stage. Pick a preset in `gantry.config`:

| Stage | Options | `autopilot` | `balanced` (default) | `hands-on` |
|---|---|---|---|---|
| Test-case table | `subagent` · `human` | subagent | subagent | human |
| Write tests (Thread A) | `executor` · `human` · `skip` | executor | executor | human |
| Review tests before impl | `none` · `subagent` · `human` | none | subagent | human |
| Diagnose failures | `subagent` · `orchestrator` · `human` | subagent | subagent | human |
| Accept into the trunk | `auto` · `human` | auto | auto | human |

A single package can override any stage in its own `## Testing` section:

```markdown
## Testing
<!-- Overrides the gantry.config testing stages for this package only. -->
- tests: human     <!-- you write the test files yourself -->
- review: human    <!-- you review them before they freeze -->
```

`wp.sh` enforces each stage it can see:

- With `tests=human`, it won't dispatch Thread A.
- With a review stage on, `accept-tests` refuses until `approve-tests` runs, and any new run of
  the tests clears that approval.
- With `accept=human`, `accept` refuses without `--by-human`. Claude is told to pass that flag
  only after your explicit yes.

The review stage exists because the gate can lint tests but can't tell whether they're
thorough. The `test-reviewer` subagent checks them against the package's test-case table
before they freeze.

> [!NOTE]
> Installs from before v1 have no `GANTRY_TESTING` key. They behave as `autopilot`, the previous
> behaviour, until you add one.

### Executors

An executor is any coding CLI that can run one prompt unattended. Each has an adapter in
`core/executors/<name>.sh`. Every dispatch prompt tells the executor to read
`.gantry/EXECUTOR.md` and your `AGENTS.md` first, so no CLI-specific instruction file is needed.

| Executor | Run as | Protection beyond the gate |
|---|---|---|
| `antigravity` (default) | `agy --dangerously-skip-permissions --print …` | **None per project.** Every tool call is approved. `GANTRY_EXECUTOR_SANDBOX=1` adds `--sandbox` (terminal restrictions). |
| `opencode` | `opencode run --auto` | Per-command shell rules in a generated `opencode.json`: a broad deny list (git writes, package installs, network tools, deletes and more) plus your `GANTRY_EXECUTOR_ALLOW` and `DENY`. |

For either one, **the gate decides what lands.** A run that touches anything outside its package
is voided, whatever the executor's own rules allowed. Want another CLI?
[Add an adapter](#c-adding-an-executor).

<br>

---

## Appendix

[A. Full configuration reference](#a-full-configuration-reference) ·
[B. What `install.sh` writes](#b-what-installsh-writes) ·
[C. Adding an executor](#c-adding-an-executor) ·
[D. FAQ and limitations](#d-faq-and-limitations) ·
[E. Developing Gantry](#e-developing-gantry) ·
[F. Versioning and license](#f-versioning-and-license)

### A. Full configuration reference

Everything project-specific lives in `gantry.config`. It's plain bash, sourced by the scripts.

| Key | Default | Meaning |
|---|---|---|
| `GANTRY_TRUNK` | `main` | Branch packages start from and merge into |
| `GANTRY_TYPECHECK_CMD` · `LINT_CMD` · `TEST_CMD` · `BUILD_CMD` | detected at install | Gate commands. Empty skips one. They run with no input, so they must never prompt. |
| `GANTRY_LINT_FILES_CMD` | detected (e.g. `npx --no eslint`) | Lints only the new test files in Thread A |
| `GANTRY_PROTECTED` | empty | Extra globs no package may change |
| `GANTRY_IMMUTABLE_DIRS` | empty | Dirs where files may be added, never changed |
| `GANTRY_MAX_DIFF_LINES` | `600` | Added-line cap per thread |
| `GANTRY_TEST_FILE_RE` · `GANTRY_FORBIDDEN_RE` | built in | What counts as a test file · a suppression marker |
| `GANTRY_EXECUTOR` | `antigravity` | `antigravity` or `opencode` |
| `GANTRY_EXECUTOR_MODEL` | CLI default | Model passed to the executor |
| `GANTRY_EXECUTOR_BIN` | PATH | Executor binary, if it isn't on PATH |
| `GANTRY_EXECUTOR_ALLOW` · `DENY` | empty | opencode only: extra shell allow and deny patterns |
| `GANTRY_EXECUTOR_SANDBOX` | `0` | antigravity only: `1` runs with `--sandbox` |
| `GANTRY_DISPATCH_TIMEOUT` | `1200` | Seconds before a run is killed and failed |
| `GANTRY_AGENT_MODELS` | empty | Subagent model overrides, e.g. `"scout=sonnet packager=opus"` |
| `GANTRY_TESTING` · `GANTRY_STAGE_*` | `balanced` | [Testing modes](#testing-modes) |
| `GANTRY_INDEX_*` | `src`, common extensions | What `repo-index.sh` maps for the scouts |

### B. What `install.sh` writes

| Yours (created once, never overwritten) | Managed (replaced on every install) |
|---|---|
| `gantry.config`, `CLAUDE.md`, `AGENTS.md` | `.gantry/` (the scripts and contracts) |
| `docs/STATE.md`, `docs/conventions.md`, `docs/changelog.md` | `.claude/agents/` (the six Gantry subagents; other agents are left alone) |
| `packages/` | Executor config (`opencode.json` for opencode) |

It also adds `.verify/` and `docs/repo-index.md` to `.gitignore`, and sets `core.hooksPath` so
the repo index stays current. Git hook paths are per clone, so **re-run `install.sh` after a
fresh clone.**

Re-run `install.sh` at any time to update Gantry. It replaces only the managed files and
never overwrites yours. `install.sh --uninstall <project>` removes the managed files and keeps
yours.

**Upgrading from agent-harness.** Gantry is the new name of agent-harness (v1.x), and the names
it installs changed with it: `.harness/` is now `.gantry/`, `harness.config` is `gantry.config`
and every `HARNESS_*` key is `GANTRY_*`. Run `install.sh` on an existing project and it migrates
in place. It renames and rewrites the config, updates the old paths in `CLAUDE.md`, `AGENTS.md`,
`docs/STATE.md`, `docs/conventions.md` and `packages/*.md`, and removes `.harness/`. It refuses
while a work package is open (a `wp/*` branch), because the gate reads `.gantry/` from the
package's starting commit, so accept or discard those first. Then commit the result, and rename
any `HARNESS_*` variables you export in your shell or CI.

### C. Adding an executor

Create `core/executors/<name>.sh` with three functions and one variable:

```bash
# Config files that executor_install generates, so the installer can report them
EXECUTOR_FILES=""

# Print the CLI's path (GANTRY_EXECUTOR_BIN, then PATH, then its usual install spot),
# or return 1 if it isn't installed
executor_bin() { executor_find mycli "$HOME/.mycli/bin/mycli"; }

# Build the command for one unattended run. $1 is the prompt and $2 is a run title
executor_command() {
  # The CLI plus the flags that make it run without asking for permission
  EXEC_CMD=("$(executor_bin)" --non-interactive --yes)
  # Pass the configured model, if there is one
  [[ -n "$GANTRY_EXECUTOR_MODEL" ]] && EXEC_CMD+=(--model "$GANTRY_EXECUTOR_MODEL")
  # The prompt goes last
  EXEC_CMD+=("$1")
}

# Runs in the project directory. Write the CLI's permission config here, if it has one
executor_install() { :; }
```

Then:

1. If the CLI writes a config file into the project, add it to `BASE_PROTECTED` in
   `core/verify.sh`.
2. Add an adapter test to `tests/run.sh` (a stub binary that records its arguments; see
   `test_adapter_antigravity_command`).
3. Do a real proof run: one small package through both threads, with the CLI installed and
   logged in.
4. Add a row to the [Executors](#executors) table, with an honest protection level.

### D. FAQ and limitations

**Only Claude Code can orchestrate.** The contracts and subagents use Claude Code features:
subagents, `@` imports and background commands.

**Does it save tokens?** That's the design goal: Claude reads one-line results and short
bundles instead of diffs and transcripts. It hasn't been measured yet, so this README makes no
numeric claim.

**Free models change.** If dispatches start failing at setup, check that your
`GANTRY_EXECUTOR_MODEL` still exists (`agy models` or `opencode models`).

**Can I run the executor myself?** Yes. Paste `Read .gantry/EXECUTOR.md and AGENTS.md, then
execute packages/WP-NNN.md as Thread A (tests only).` into your executor (or `Thread B` for the
implementation), then run `.gantry/wp.sh verify WP-NNN tests` (or `impl`) to gate the result.

**What about dependency and config changes?** They can't go through packages, because those
files are protected. Make them yourself, or let Claude propose them as setup work for you to
approve.

**Windows** is untested outside WSL.

### E. Developing Gantry

```
install.sh            install / update into a project
core/                 → copied to <project>/.gantry/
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
# Run Gantry's own self-tests (CI runs the same ones on Linux and macOS)
tests/run.sh
```

Edit Gantry here, never in a project's `.gantry/`, and re-run `install.sh` to roll a
change out.

### F. Versioning and license

Projects record the Gantry version they run in `.gantry/VERSION`. Releases are tagged
`vX.Y.Z`, and a breaking change to `gantry.config`, the package format or the `wp.sh` commands
bumps the major version. See [CHANGELOG.md](CHANGELOG.md).

Released under the [MIT License](LICENSE).
