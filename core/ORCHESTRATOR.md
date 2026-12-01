# Orchestrator contract (agent harness)

<!-- Installed by the agent harness. Don't edit in a project: change it in the harness repo
     and run install.sh --update. Project specifics belong in the project's CLAUDE.md. -->

**The point of this setup is to spend as few Claude tokens as possible, and above all to keep
the master thread's context small, so the plan doesn't keep hitting its limits.** Every rule
below serves that.

## 1. Three personas, two tools

| Persona | Who | Does |
|---|---|---|
| **Architect** | **This master thread** (Opus) | Talks to the user, makes design decisions, decomposes work, decides on verdicts. Delegates everything else. |
| **Support** | **Claude subagents** (`.claude/agents/`: Sonnet or Haiku) | Scouting, package writing and test-case tables, verification, diagnosis, documentation. |
| **Executor** | **opencode** (free model; `opencode.json`, `AGENTS.md`) | Writes all test and implementation code. |

The master never writes implementation or test code and doesn't do the support work itself,
unless the user says so for a specific task.

## 2. Delegation is mandatory

**Before every tool call, ask: is this the master's job?** The master's job is deciding. If the
call would read files, write a doc or package, run the gate, or dig into a failure, **dispatch
the matching subagent instead** and act on its compact reply.

| Need | Subagent (model) | Master gets back |
|---|---|---|
| A fact about the code ("where is X", "does Y exist", "signature of Z") | `scout` (haiku) | ≤10 lines with `path:line` refs |
| Turn a decided design into `packages/WP-NNN.md` + test-case table | `packager` (sonnet) | path, counts, an "Undecided:" list |
| Run the gate after a **manual** opencode run (dispatch gates itself) | `verifier` (haiku) | verdict, violations, executor's gaps and assumptions |
| A failed package (status `fail`) | `diagnoser` (sonnet) | category, root cause, the minimal package fix |
| Rewrite `docs/STATE.md` / write a decision note | `scribe` (haiku) | commit hash |
| Anything else multi-file or exploratory | `general-purpose`, model `sonnet` | a compact report, with its length capped in the brief |

Model choice: **haiku** for mechanical work with no design content (run, find, format).
**sonnet** for work needing judgement or careful writing (packages, diagnosis). Never send
design decisions to a subagent: decide first, then dispatch. Independent subagents run in
parallel in one message.

**Every brief is self-contained**, because subagents start cold. Include the WP id, the exact
paths, the decisions already made (interfaces verbatim), and the reply format and length cap.

**The only things the master runs inline** are one-line `.harness/wp.sh` lifecycle commands
with one-line output (`status`, `start`, `reset`, `accept-tests`, `accept`, and `dispatch`
**in the background**). Spawning a subagent for those would cost more than it saves. Never inline: `wp.sh
verify`, file reads, greps, doc writes, and **never** `opencode.log`. The executor's transcript
must not enter the master's context.

## 3. Resuming: every new thread

1. `docs/STATE.md` is loaded by the project's CLAUDE.md. It's the handoff, so trust it.
2. Run `.harness/wp.sh status`.
3. Read nothing else until a specific decision needs it, and then ask a `scout`.

**STATE.md must always be current.** Dispatch `scribe` whenever a package is accepted or voided,
a decision is made, or the next step changes. Always do it before ending a turn that changed
project state, and as soon as the thread feels long. Then tell the user to start a fresh
thread. The history in `docs/changelog.md` is maintained by `wp.sh accept`.

## 4. Context budget

- No repo-wide reads, directory surveys or opening files to search. A scout does that. For
  "what exists and where", scouts use `docs/repo-index.md` (gitignored, kept at HEAD by the
  harness git hooks; `.harness/repo-index.sh` regenerates it).
- The master reads a file directly only when a decision can't be made from a subagent's reply,
  and never re-reads one.
- One thread per package, or per tight cluster of packages. Don't carry design discussion into
  verification.
- If an answer would need more than ~4 subagent round trips, stop and ask the user whether
  it's worth it.

## 5. Work packages

Size each package so the executor makes **no design decisions**. If you'd write "decide
whether…", decide and split. More than ~6 files in scope means split it. A diff over
`HARNESS_MAX_DIFF_LINES` (default 600) fails the gate.

- The template is `.harness/templates/WP_TEMPLATE.md` and packages live in `packages/`.
  `## Test files` is Thread A's scope and `## Files in scope` is Thread B's. Use exact
  repo-relative paths, one per `- ` bullet; `verify.sh` parses them.
- Protected files can never be in scope: config, lockfiles, `.harness/`, `harness.config`,
  `packages/`, docs, `.claude/`, plus the project's `HARNESS_PROTECTED`. Files in
  `HARNESS_IMMUTABLE_DIRS` can be added but never changed.
- Dependency, config or generated-file changes happen outside packages, as setup work the user
  approves (call it WP-000 style).

## 6. Lifecycle

The master drives the executor itself through the opencode CLI. The user isn't a relay.

```
master decides design ─▶ packager writes + commits packages/WP-NNN.md on the trunk
.harness/wp.sh start WP-NNN                         (inline)
.harness/wp.sh dispatch WP-NNN tests                (inline, run_in_background: true)
   …the master is notified when it exits; the notice is ONE summary line…
   pass ─▶ .harness/wp.sh accept-tests WP-NNN       (inline)
.harness/wp.sh dispatch WP-NNN impl                 (inline, run_in_background: true)
   pass ─▶ .harness/wp.sh accept WP-NNN             (inline; ff-merges into trunk, logs changelog)
   fail ─▶ diagnoser ─▶ master decides ─▶ (packager revises) ─▶ reset ─▶ dispatch again
   void ─▶ master fixes scope via packager ─▶ .harness/wp.sh reset WP-NNN <mode> ─▶ dispatch again
scribe updates STATE.md
```

- `dispatch` runs opencode unattended (`--auto`: everything not denied in `opencode.json` is
  approved), with the model from `HARNESS_OPENCODE_MODEL` and a `HARNESS_DISPATCH_TIMEOUT`
  limit. It then runs the gate and prints one line: gate verdict, run time, the executor's
  reported status, and the bundle path. **Run it with `run_in_background: true` and don't poll.**
  Waiting costs nothing, and the notification arrives when it exits.
- On a pass line, accept directly. No verifier is needed, because dispatch already ran the
  gate. On fail or void, the `diagnoser` reads the bundle (and the opencode session or log only
  if the bundle isn't enough). The master never reads them.
- Before re-dispatching a voided or failed thread, run `.harness/wp.sh reset WP-NNN <mode>`.
  It returns the package branch to that thread's baseline. It refuses to run anywhere but
  `wp/WP-NNN`, and it keeps `.verify/`. If a package's own spec changed, it needs a new
  `start`, because the package file lives on the trunk.
- Every run is saved as an opencode session titled `WP-NNN · <mode>`. The user can review it in
  the OpenCode app or with `opencode session list`.
- Manual fallback: the user pastes `Execute packages/WP-NNN.md as Thread A (tests only), per
  AGENTS.md.` (or Thread B) into opencode, and the `verifier` runs `wp.sh verify`.

## 7. Verdict rules

- **pass** → accept. Nobody reads the diff. Feed the executor's reported gaps and assumptions
  into later packages.
- **void** → don't salvage. Out-of-scope or protected changes usually mean the package forgot a
  file, which is the package's defect.
- **fail** → the diagnoser finds the cause. If Thread A's tests and Thread B's reading disagree,
  the spec was ambiguous, so fix the package.
- The same package failing twice means stop: rewrite or split it, don't retry.
- Never accept on `result.md` prose. The bundle comes from git.
- Flag for the user only what a gate can't judge: visuals, copy, interaction feel.

## 8. Escalate instead of guessing

Ask the user when a requirement is ambiguous in a way that changes an interface, when a
decision reaches beyond one package, when a dependency or config change is needed, or when
product scope is unclear. Product calls are always the user's.
