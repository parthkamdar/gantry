#!/usr/bin/env bash
#
# tests/run.sh — self-tests for Gantry. Plain bash, no dependencies beyond
# what Gantry itself needs (git, python3, rsync).
#
#   tests/run.sh            run every test
#   tests/run.sh gate_      run only tests whose name contains "gate_"
#
# Each test builds a scratch git project, installs Gantry into it, and drives
# wp.sh exactly as the orchestrator would. Executor output is simulated by writing files.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FILTER="${1:-}"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/gantry-tests.XXXXXX")"
trap 'rm -rf "$SCRATCH"' EXIT

PASSED=0; FAILED=0; FAILURES=()

# Install from a scratch copy of Gantry, plus a test-only "fake" executor adapter that
# runs $FAKE_SCRIPT, so dispatch can be tested without a real CLI.
GANTRY="$SCRATCH/gantry"
rsync -a --exclude .git "$ROOT/" "$GANTRY/"
cat > "$GANTRY/core/executors/fake.sh" <<'EOF'
EXECUTOR_FILES=""
executor_bin() { echo /bin/sh; }
executor_command() { EXEC_CMD=(/bin/sh "$FAKE_SCRIPT" "$1"); }
executor_install() { :; }
EOF
export GIT_AUTHOR_NAME=gantry-test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=gantry-test GIT_COMMITTER_EMAIL=test@example.invalid

# --- helpers ------------------------------------------------------------------------------
fail() { echo "    assertion failed: $*" >&2; return 1; }
assert_eq() { [[ "$1" == "$2" ]] || fail "expected '$2', got '$1'${3:+ ($3)}"; }
assert_contains() { grep -qF -- "$2" "$1" || fail "'$1' does not contain '$2'"; }
assert_not_contains() { ! grep -qF -- "$2" "$1" || fail "'$1' unexpectedly contains '$2'"; }

# Fresh project with Gantry installed and committed on main, plus WP-001 committed.
# Project layout: src/add.sh (impl), src/*.test.sh (tests), db/migrations (immutable).
new_project() {
  P="$SCRATCH/$1"; mkdir -p "$P"; cd "$P" || return 1
  git init -q -b main
  mkdir -p src db/migrations
  echo 'create table users (id int);' > db/migrations/001_init.sql
  printf '#!/bin/sh\n# placeholder\n' > src/util.sh
  git add -A && git commit -q -m init
  "$GANTRY/install.sh" "$P" >/dev/null || return 1
  cat > gantry.config <<'EOF'
GANTRY_TRUNK="main"
GANTRY_TYPECHECK_CMD=""
GANTRY_LINT_CMD="true"
GANTRY_TEST_CMD='for t in src/*.test.sh; do sh "$t" || exit 1; done'
GANTRY_BUILD_CMD=""
GANTRY_LINT_FILES_CMD="true"
GANTRY_PROTECTED=""
GANTRY_IMMUTABLE_DIRS="db/migrations"
GANTRY_MAX_DIFF_LINES=50
GANTRY_TEST_FILE_RE='\.test\.sh$'
GANTRY_INDEX_SRC_DIRS="src"
GANTRY_INDEX_EXT='\.sh$'
GANTRY_EXECUTOR="fake"
GANTRY_DISPATCH_TIMEOUT=5
EOF
  cat > packages/WP-001.md <<'EOF'
# WP-001: add two numbers

## Test files
- `src/add.test.sh`

## Files in scope
- `src/add.sh` — the function
- `db/migrations/001_init.sql`
EOF
  git add -A && git commit -q -m "gantry + WP-001"
}

set_config() { sed -i.bak "/^$1=/d" gantry.config && rm -f gantry.config.bak && echo "$1=$2" >> gantry.config; }

# A stub executor CLI: a script that plays the executor's part (writes files, result.md).
stub() { printf '#!/bin/sh\n%s\n' "$2" > "$1"; chmod +x "$1"; }

write_tests() {
  cat > src/add.test.sh <<'EOF'
. src/add.sh
[ "$(add 2 3)" = 5 ] || { echo "add 2 3 != 5"; exit 1; }
EOF
}
write_impl() { printf 'add() { echo $(( $1 + %s )); }\n' "${1:-\$2}" > src/add.sh; }

# Run a wp.sh command; sets OUT (combined output file) and CODE.
wp() { OUT="$SCRATCH/out.txt"; .gantry/wp.sh "$@" > "$OUT" 2>&1; CODE=$?; }

# Start WP-001 and get Thread A accepted, ready for impl.
to_impl() { wp start WP-001 && write_tests && wp verify WP-001 tests && wp accept-tests WP-001; }

# --- install ------------------------------------------------------------------------------
test_install_creates_layout() {
  new_project p || return 1
  for f in .gantry/verify.sh .gantry/wp.sh .gantry/VERSION gantry.config CLAUDE.md AGENTS.md \
           docs/STATE.md docs/conventions.md docs/changelog.md .claude/agents/scout.md; do
    [[ -e "$f" ]] || fail "missing $f" || return 1
  done
  assert_eq "$(git config core.hooksPath)" ".gantry/githooks" || return 1
  assert_contains .gitignore ".verify/"
}

test_install_keeps_project_files() {
  new_project p || return 1
  echo "# mine" > CLAUDE.md
  "$GANTRY/install.sh" "$P" >/dev/null || return 1
  assert_eq "$(cat CLAUDE.md)" "# mine" && assert_contains gantry.config 'GANTRY_MAX_DIFF_LINES=50'
}

test_install_rejects_non_repo() {
  mkdir -p "$SCRATCH/plain"
  ! "$GANTRY/install.sh" "$SCRATCH/plain" >/dev/null 2>&1 || fail "install into a non-repo succeeded"
}

test_install_records_version_and_manifest() {
  new_project p || return 1
  assert_contains .gantry/VERSION "$(cat "$ROOT/VERSION")" && assert_contains .gantry/MANIFEST ".claude/agents/scout.md"
}

test_uninstall_removes_only_managed() {
  new_project p || return 1
  echo "mine" > .claude/agents/my-agent.md
  "$GANTRY/install.sh" --uninstall "$P" >/dev/null || return 1
  [[ ! -e .gantry && ! -e .claude/agents/scout.md ]] || fail "managed files left behind" || return 1
  [[ -f .claude/agents/my-agent.md && -f gantry.config && -f CLAUDE.md ]] || fail "removed a project file" || return 1
  [[ -z "$(git config --get core.hooksPath)" ]] || fail "hooksPath still set"
}

# A project as the pre-rename installer (agent-harness 1.x) left it: .harness/ committed,
# harness.config with HARNESS_* keys, CLAUDE.md importing @.harness/ORCHESTRATOR.md. Built by
# hand, not from the v1.1.0 tag, because CI checks out without tags.
legacy_project() {
  P="$SCRATCH/$1"; mkdir -p "$P"; cd "$P" || return 1
  git init -q -b main
  mkdir -p .harness/githooks .claude/agents docs packages
  printf '#!/bin/sh\necho legacy\n' > .harness/wp.sh; chmod +x .harness/wp.sh
  echo "# Installed by the agent harness (.harness/agents)." > .claude/agents/scout.md; echo ".claude/agents/scout.md" > .harness/MANIFEST
  printf 'HARNESS_TRUNK="main"\nHARNESS_TEST_CMD="make mytest"\nHARNESS_PROTECTED=".harness/custom"\nHARNESS_EXECUTOR="fake"\n' > harness.config
  printf '@.harness/ORCHESTRATOR.md\n\nTrunk: HARNESS_TRUNK in harness.config.\nMine: keep this line.\n' > CLAUDE.md
  echo 'Contract: .harness/EXECUTOR.md' > AGENTS.md
  echo 'Run .harness/wp.sh verify WP-007 tests' > packages/WP-007.md
  echo "unrelated notes" > docs/notes.md
  echo ".verify/" > .gitignore
  git config core.hooksPath .harness/githooks
  git add -A && git commit -q -m "legacy install"
}

test_migrate_moves_legacy_install() {
  legacy_project p || return 1
  "$GANTRY/install.sh" "$P" > "$SCRATCH/out.txt" 2>&1 || return 1
  assert_contains "$SCRATCH/out.txt" "harness.config → gantry.config" || return 1
  # Managed files the run regenerates (.claude/agents/) must not be reported as stale.
  assert_not_contains "$SCRATCH/out.txt" "still mention" || return 1
  assert_not_contains .claude/agents/scout.md ".harness" || return 1
  [[ ! -e .harness && ! -e harness.config ]] || fail "old .harness/ or harness.config left behind" || return 1
  [[ -x .gantry/wp.sh && -f .gantry/MANIFEST ]] || fail ".gantry/ not installed" || return 1
  # The project's own settings survive, renamed, and are not replaced by detected defaults.
  assert_contains gantry.config 'GANTRY_TEST_CMD="make mytest"' || return 1
  assert_contains gantry.config 'GANTRY_PROTECTED=".gantry/custom"' || return 1
  assert_not_contains gantry.config 'HARNESS_' || return 1
  # Project files that pointed at the old paths now point at the new ones; nothing else changes.
  assert_eq "$(head -1 CLAUDE.md)" "@.gantry/ORCHESTRATOR.md" || return 1
  assert_contains CLAUDE.md "Trunk: GANTRY_TRUNK in gantry.config." || return 1
  assert_contains CLAUDE.md "Mine: keep this line." || return 1
  assert_contains AGENTS.md ".gantry/EXECUTOR.md" || return 1
  assert_contains packages/WP-007.md ".gantry/wp.sh verify WP-007 tests" || return 1
  assert_eq "$(cat docs/notes.md)" "unrelated notes" || return 1
  assert_eq "$(git config core.hooksPath)" ".gantry/githooks" || return 1
  # The migrated project is healthy, and a second run has nothing left to migrate.
  wp doctor; assert_eq "$CODE" 0 || return 1
  "$GANTRY/install.sh" "$P" > "$SCRATCH/out.txt" 2>&1 || return 1
  assert_not_contains "$SCRATCH/out.txt" "migrated"
}

test_migrate_refuses_open_packages() {
  legacy_project p || return 1
  git branch wp/WP-009 && git tag wp/WP-009/base
  ! "$GANTRY/install.sh" "$P" > "$SCRATCH/out.txt" 2>&1 || fail "migrated with an open package" || return 1
  assert_contains "$SCRATCH/out.txt" "open work packages (wp/WP-009" || return 1
  [[ -f .harness/wp.sh && -f harness.config && ! -e .gantry && ! -e gantry.config ]] || fail "project was changed anyway"
}

test_migrate_reports_files_it_does_not_rewrite() {
  legacy_project p || return 1
  mkdir -p .claude && echo '{"allow": ["Bash(.harness/wp.sh:*)"]}' > .claude/settings.json
  git add -A && git commit -q -m settings
  "$GANTRY/install.sh" "$P" > "$SCRATCH/out.txt" 2>&1 || return 1
  assert_contains "$SCRATCH/out.txt" "still mention the old names" || return 1
  assert_contains "$SCRATCH/out.txt" ".claude/settings.json" || return 1
  assert_contains .claude/settings.json ".harness/wp.sh"   # reported, never edited
}

test_migrate_keeps_an_existing_gantry_config() {
  legacy_project p || return 1
  echo 'GANTRY_TRUNK="trunk"' > gantry.config
  "$GANTRY/install.sh" "$P" > "$SCRATCH/out.txt" 2>&1 || return 1
  assert_contains "$SCRATCH/out.txt" "gantry.config already exists" || return 1
  assert_contains gantry.config 'GANTRY_TRUNK="trunk"' && assert_contains harness.config 'HARNESS_TRUNK="main"'
}

test_uninstall_points_legacy_project_to_migration() {
  legacy_project p || return 1
  ! "$GANTRY/install.sh" --uninstall "$P" > "$SCRATCH/out.txt" 2>&1 || fail "uninstalled a pre-rename install" || return 1
  assert_contains "$SCRATCH/out.txt" "pre-rename install" && [[ -f .harness/wp.sh ]]
}

test_install_version_tag() {
  new_project p || return 1
  local rel="$SCRATCH/release"
  rsync -a "$GANTRY/" "$rel/" && echo "9.9.9" > "$rel/VERSION"
  ( cd "$rel" && git init -q && git add -A && git commit -qm release && git tag v9.9.9 ) || return 1
  "$rel/install.sh" --version v9.9.9 "$P" >/dev/null || return 1
  assert_contains .gantry/VERSION "9.9.9 (v9.9.9)" || return 1
  ! "$rel/install.sh" --version v0.0.1 "$P" >/dev/null 2>&1 || fail "installed a missing tag"
}

test_doctor_healthy_and_broken() {
  new_project p || return 1
  wp doctor; assert_eq "$CODE" 0 || return 1
  assert_contains "$OUT" "executor fake" || return 1
  config_on_main GANTRY_EXECUTOR nope
  wp doctor; assert_eq "$CODE" 1 && assert_contains "$OUT" "unknown GANTRY_EXECUTOR 'nope'"
}

# Install into a bare project with the given files; leaves the detected config in $P.
detect_in() {  # name, then file=content pairs
  P="$SCRATCH/p/$1"; shift; mkdir -p "$P"; cd "$P" || return 1
  git init -q -b main
  local kv; for kv in "$@"; do mkdir -p "$(dirname "${kv%%=*}")"; printf '%s\n' "${kv#*=}" > "${kv%%=*}"; done
  git add -A && git commit -qm init && "$GANTRY/install.sh" "$P" > "$SCRATCH/out.txt" 2>&1
}

test_detect_npm_scripts_only() {
  detect_in npm 'package.json={"scripts":{"test":"node --test","build":"tsc"},"devDependencies":{"eslint":"9"}}' || return 1
  assert_contains gantry.config 'GANTRY_TEST_CMD='"'"'npm test'"'" &&
    assert_contains gantry.config 'GANTRY_BUILD_CMD='"'"'npm run build'"'" &&
    assert_contains gantry.config 'GANTRY_TYPECHECK_CMD='"''" &&
    assert_contains gantry.config 'GANTRY_LINT_FILES_CMD='"'"'npx --no eslint'"'" &&
    assert_contains "$SCRATCH/out.txt" "npm project — gate runs: npm test, npm run build"
}

test_detect_pnpm() {
  detect_in pnpm 'package.json={"scripts":{"lint":"eslint ."}}' 'pnpm-lock.yaml=lockfileVersion: 9' || return 1
  assert_contains gantry.config 'GANTRY_LINT_CMD='"'"'pnpm run lint'"'"
}

test_detect_python_go_unknown() {
  detect_in py 'pyproject.toml=[tool.pytest.ini_options]' || return 1
  assert_contains gantry.config "python3 -m pytest -q" || return 1
  detect_in go 'go.mod=module x' || return 1
  assert_contains gantry.config "go test ./..." || return 1
  detect_in none 'README=hi' || return 1
  assert_contains "$SCRATCH/out.txt" "no gate commands found"
}

test_detect_keeps_existing_config() {
  new_project p || return 1
  echo '{"scripts":{"test":"x"}}' > package.json
  "$GANTRY/install.sh" "$P" >/dev/null || return 1
  assert_contains gantry.config 'for t in src/*.test.sh'
}

test_gate_checks_never_prompt() {
  new_project p || return 1
  # A check that waits for input must fail at once, even when the caller's stdin stays open.
  config_on_main GANTRY_LINT_CMD "'read answer; [ \"\$answer\" = y ]'"
  to_impl || return 1
  write_impl
  local t0=$SECONDS fifo="$SCRATCH/stdin.fifo" writer
  mkfifo "$fifo"; sleep 60 > "$fifo" & writer=$!
  .gantry/wp.sh verify WP-001 impl < "$fifo" > "$SCRATCH/out.txt" 2>&1; CODE=$?; OUT="$SCRATCH/out.txt"
  kill "$writer" 2>/dev/null; rm -f "$fifo"
  assert_eq "$CODE" 1 && assert_contains "$OUT" "lint=fail" &&
    { [[ $((SECONDS - t0)) -lt 20 ]] || fail "gate waited on stdin"; }
}

test_doctor_flags_missing_script() {
  new_project p || return 1
  echo '{"scripts":{"test":"x"}}' > package.json
  config_on_main GANTRY_BUILD_CMD "'npm run build'"
  wp doctor; assert_contains "$OUT" "script 'build' is not in package.json"
}

# --- lifecycle ----------------------------------------------------------------------------
test_lifecycle_happy_path() {
  new_project p || return 1
  wp start WP-001;              assert_eq "$CODE" 0 "start" || return 1
  write_tests
  wp verify WP-001 tests;       assert_eq "$CODE" 0 "verify tests" || return 1
  wp accept-tests WP-001;       assert_eq "$CODE" 0 "accept-tests" || return 1
  write_impl
  wp verify WP-001 impl;        assert_eq "$CODE" 0 "verify impl" || return 1
  assert_contains "$OUT" "All gates green" || return 1
  wp accept WP-001;             assert_eq "$CODE" 0 "accept" || return 1
  assert_eq "$(git branch --show-current)" main || return 1
  assert_contains docs/changelog.md "WP-001: add two numbers" || return 1
  [[ -z "$(git tag -l 'wp/*')" ]] || fail "package tags left behind"
}

test_lifecycle_start_needs_clean_tree() {
  new_project p || return 1
  echo x > src/stray.sh
  wp start WP-001; assert_eq "$CODE" 1
}

test_lifecycle_accept_needs_pass() {
  new_project p || return 1
  to_impl || return 1
  write_impl 99
  wp verify WP-001 impl
  wp accept WP-001; assert_eq "$CODE" 1 && assert_contains "$OUT" "impl gate has not passed"
}

test_lifecycle_reset_discards_work() {
  new_project p || return 1
  to_impl || return 1
  write_impl; echo junk > src/junk.sh
  wp reset WP-001 impl; assert_eq "$CODE" 0 || return 1
  [[ ! -e src/add.sh && ! -e src/junk.sh ]] || fail "reset left files behind"
}

test_lifecycle_status() {
  new_project p || return 1
  to_impl || return 1
  wp status; assert_contains "$OUT" "WP-001 · impl pending · add two numbers"
}

# --- gate ---------------------------------------------------------------------------------
test_gate_tests_out_of_scope() {
  new_project p || return 1
  wp start WP-001; write_tests; echo 'true' > src/other.test.sh
  wp verify WP-001 tests; assert_eq "$CODE" 2 && assert_contains "$OUT" "out-of-scope: src/other.test.sh"
}

test_gate_tests_non_test_file() {
  new_project p || return 1
  wp start WP-001; write_tests; write_impl
  wp verify WP-001 tests; assert_eq "$CODE" 2 && assert_contains "$OUT" "non-test-file-changed-in-tests: src/add.sh"
}

test_gate_tests_none_written() {
  new_project p || return 1
  wp start WP-001
  wp verify WP-001 tests; assert_eq "$CODE" 1
}

test_gate_protected_file() {
  new_project p || return 1
  to_impl || return 1
  write_impl; echo 'GANTRY_MAX_DIFF_LINES=9999' >> gantry.config
  wp verify WP-001 impl; assert_eq "$CODE" 2 && assert_contains "$OUT" "protected-file-changed: gantry.config"
}

test_gate_tampered_verify_is_ignored() {
  new_project p || return 1
  to_impl || return 1
  write_impl 99   # wrong implementation
  printf '#!/usr/bin/env bash\nexit 0\n' > .gantry/verify.sh
  wp verify WP-001 impl
  assert_eq "$CODE" 2 && assert_contains "$OUT" "protected-file-changed: .gantry/verify.sh"
}

test_gate_frozen_tests() {
  new_project p || return 1
  to_impl || return 1
  write_impl; echo 'exit 0' > src/add.test.sh
  wp verify WP-001 impl; assert_eq "$CODE" 2 && assert_contains "$OUT" "test-file-changed-in-impl: src/add.test.sh"
}

test_gate_forbidden_marker() {
  new_project p || return 1
  to_impl || return 1
  write_impl; echo '# eslint-disable' >> src/add.sh
  wp verify WP-001 impl; assert_eq "$CODE" 2 && assert_contains "$OUT" "forbidden-pattern"
}

test_gate_wrong_impl_fails() {
  new_project p || return 1
  to_impl || return 1
  write_impl 99
  wp verify WP-001 impl; assert_eq "$CODE" 1 && assert_contains "$OUT" "test=fail"
}

test_gate_immutable_dir() {
  new_project p || return 1
  to_impl || return 1
  write_impl; echo 'drop table users;' >> db/migrations/001_init.sql
  wp verify WP-001 impl; assert_eq "$CODE" 2 && assert_contains "$OUT" "immutable-file-changed: db/migrations/001_init.sql"
}

test_gate_diff_cap() {
  new_project p || return 1
  to_impl || return 1
  write_impl; for i in $(seq 1 60); do echo "# line $i" >> src/add.sh; done
  wp verify WP-001 impl; assert_eq "$CODE" 2 && assert_contains "$OUT" "diff-too-large"
}

test_gate_reports_executor_result() {
  new_project p || return 1
  to_impl || return 1
  write_impl
  mkdir -p .verify/WP-001/impl
  printf '## Status\n\ndone\n\n## Assumptions\n\n- inputs are integers\n' > .verify/WP-001/impl/result.md
  wp verify WP-001 impl; assert_eq "$CODE" 0 && assert_contains "$OUT" "inputs are integers"
}

# --- dispatch -----------------------------------------------------------------------------
TESTS_BODY='printf ". src/add.sh\n[ \"\$(add 2 3)\" = 5 ] || exit 1\n" > src/add.test.sh'
IMPL_BODY='printf "add() { echo \$((\$1 + \$2)); }\n" > src/add.sh; mkdir -p .verify/WP-001/impl; printf "## Status\n\ndone\n" > .verify/WP-001/impl/result.md'

test_dispatch_full_cycle() {
  new_project p || return 1
  wp start WP-001
  export FAKE_SCRIPT="$SCRATCH/exec.sh"
  stub "$FAKE_SCRIPT" "$TESTS_BODY"
  wp dispatch WP-001 tests; assert_eq "$CODE" 0 || return 1
  assert_contains "$OUT" "gate pass" || return 1
  [[ $(wc -l < "$OUT") -eq 1 ]] || fail "dispatch printed more than one line" || return 1
  wp accept-tests WP-001
  stub "$FAKE_SCRIPT" "$IMPL_BODY"
  wp dispatch WP-001 impl; assert_eq "$CODE" 0 || return 1
  assert_contains "$OUT" "executor reported: done"
}

test_dispatch_timeout() {
  new_project p || return 1
  export FAKE_SCRIPT="$SCRATCH/exec.sh"; stub "$FAKE_SCRIPT" "sleep 30"
  set_config GANTRY_DISPATCH_TIMEOUT 2; git commit -qam "short timeout"
  wp start WP-001
  wp dispatch WP-001 tests; assert_eq "$CODE" 1 && assert_contains "$OUT" "TIMED OUT after 2s" &&
    assert_eq "$(wc -l < "$OUT" | tr -d ' ')" 1 "dispatch output lines"
}

test_dispatch_unknown_executor() {
  new_project p || return 1
  wp start WP-001
  set_config GANTRY_EXECUTOR nope
  wp dispatch WP-001 tests; assert_eq "$CODE" 1 && assert_contains "$OUT" "unknown executor 'nope'"
}

test_dispatch_impl_needs_accepted_tests() {
  new_project p || return 1
  wp start WP-001
  wp dispatch WP-001 impl; assert_eq "$CODE" 1 && assert_contains "$OUT" "tests not accepted yet"
}

# --- adapters (a stub CLI records its arguments) ------------------------------------------
test_adapter_opencode_command() {
  new_project p || return 1
  stub "$SCRATCH/opencode" "printf '%s\n' \"\$@\" > $SCRATCH/args; $TESTS_BODY"
  set_config GANTRY_EXECUTOR opencode
  set_config GANTRY_EXECUTOR_BIN "$SCRATCH/opencode"
  set_config GANTRY_EXECUTOR_MODEL opencode/some-model
  git commit -qam "use opencode"; wp start WP-001
  wp dispatch WP-001 tests; assert_eq "$CODE" 0 || return 1
  assert_contains "$SCRATCH/args" "--auto" && assert_contains "$SCRATCH/args" "opencode/some-model" &&
    assert_contains "$SCRATCH/args" "Read .gantry/EXECUTOR.md and AGENTS.md first"
}

test_adapter_antigravity_command() {
  new_project p || return 1
  stub "$SCRATCH/agy" "printf '%s\n' \"\$@\" > $SCRATCH/args; $TESTS_BODY"
  set_config GANTRY_EXECUTOR antigravity
  set_config GANTRY_EXECUTOR_BIN "$SCRATCH/agy"
  set_config GANTRY_EXECUTOR_MODEL some-model
  git commit -qam "use antigravity"; wp start WP-001
  wp dispatch WP-001 tests; assert_eq "$CODE" 0 || return 1
  for a in --dangerously-skip-permissions some-model --print "packages/WP-001.md as Thread A"; do
    assert_contains "$SCRATCH/args" "$a" || return 1
  done
}

test_adapter_default_executor() {
  new_project p || return 1
  sed -i.bak '/^GANTRY_EXECUTOR=/d' gantry.config && rm -f gantry.config.bak
  git commit -qam "no executor key"
  wp doctor; assert_contains "$OUT" "executor antigravity" || return 1
  echo 'GANTRY_OPENCODE_MODEL="opencode/x"' >> gantry.config; git commit -qam "legacy key"
  wp doctor; assert_contains "$OUT" "executor opencode"
}

test_adapter_opencode_install_config() {
  new_project p || return 1
  set_config GANTRY_EXECUTOR opencode
  set_config GANTRY_OPENCODE_MODEL opencode/legacy-model   # pre-1.0 alias
  set_config GANTRY_EXECUTOR_DENY "\"'docker *'\""
  "$GANTRY/install.sh" "$P" >/dev/null || return 1
  python3 -c '
import json
c = json.load(open("opencode.json")); b = c["permission"]["bash"]
assert c["model"] == "opencode/legacy-model", c.get("model")
assert b["docker *"] == "deny", b
assert b["true*"] == "allow", b
' || fail "opencode.json is wrong"
}

test_adapter_agent_models() {
  new_project p || return 1
  set_config GANTRY_AGENT_MODELS '"scout=sonnet diagnoser=opus"'
  "$GANTRY/install.sh" "$P" >/dev/null || return 1
  assert_contains .claude/agents/scout.md "model: sonnet" && assert_contains .claude/agents/diagnoser.md "model: opus" &&
    assert_contains .claude/agents/scribe.md "model: haiku"
}

test_gate_executor_config_protected() {
  new_project p || return 1
  to_impl || return 1
  write_impl; mkdir -p .gemini; echo '{}' > .gemini/settings.json
  wp verify WP-001 impl; assert_eq "$CODE" 2 && assert_contains "$OUT" "protected-file-changed: .gemini/settings.json"
}

# --- testing stages -----------------------------------------------------------------------
# Set a config key and commit it on main, so the package's baseline sees it.
config_on_main() { set_config "$1" "$2" && git commit -qam "config $1"; }
# Append a "## Testing" section to WP-001 on main.
package_testing() { printf '\n## Testing\n%s\n' "$1" >> packages/WP-001.md && git commit -qam "WP-001 testing"; }

test_stages_default_is_autopilot() {
  new_project p || return 1
  wp stages WP-001
  assert_contains "$OUT" "cases=subagent tests=executor review=none diagnose=subagent accept=auto (preset autopilot)"
}

test_stages_balanced_needs_review() {
  new_project p || return 1
  config_on_main GANTRY_TESTING balanced
  export FAKE_SCRIPT="$SCRATCH/exec.sh"; stub "$FAKE_SCRIPT" "$TESTS_BODY"
  wp start WP-001
  wp dispatch WP-001 tests; assert_contains "$OUT" "next: test-reviewer" || return 1
  wp accept-tests WP-001;  assert_eq "$CODE" 1 && assert_contains "$OUT" "approve-tests first" || return 1
  wp approve-tests WP-001; assert_eq "$CODE" 0 || return 1
  wp accept-tests WP-001;  assert_eq "$CODE" 0
}

test_stages_reverify_drops_approval() {
  new_project p || return 1
  config_on_main GANTRY_TESTING balanced
  wp start WP-001; write_tests
  wp verify WP-001 tests; wp approve-tests WP-001
  wp verify WP-001 tests
  wp accept-tests WP-001; assert_eq "$CODE" 1
}

test_stages_hands_on() {
  new_project p || return 1
  config_on_main GANTRY_TESTING hands-on
  wp start WP-001; assert_contains "$OUT" "tests=human" || return 1
  wp dispatch WP-001 tests; assert_eq "$CODE" 1 && assert_contains "$OUT" "the user writes the tests" || return 1
  write_tests; wp verify WP-001 tests; assert_contains "$OUT" "next: the user reviews the tests" || return 1
  wp approve-tests WP-001; wp accept-tests WP-001; assert_eq "$CODE" 0 || return 1
  write_impl; wp verify WP-001 impl
  wp accept WP-001; assert_eq "$CODE" 1 && assert_contains "$OUT" "only the user can accept" || return 1
  wp accept WP-001 --by-human; assert_eq "$CODE" 0
}

test_stages_package_overrides_config() {
  new_project p || return 1
  config_on_main GANTRY_STAGE_TESTS human
  config_on_main GANTRY_TEST_CMD true   # no test files exist when tests are skipped
  package_testing '- tests: skip'
  wp stages WP-001; assert_contains "$OUT" "tests=skip" || return 1
  wp start WP-001; assert_contains "$OUT" "dispatch Thread B" || return 1
  wp dispatch WP-001 tests; assert_eq "$CODE" 1 || return 1
  write_impl
  wp verify WP-001 impl; assert_eq "$CODE" 0
}

test_stages_rejects_bad_value() {
  new_project p || return 1
  config_on_main GANTRY_STAGE_REVIEW sometimes
  wp start WP-001; assert_eq "$CODE" 1 && assert_contains "$OUT" "stage 'review' cannot be 'sometimes'"
}

test_stages_fail_points_to_diagnoser() {
  new_project p || return 1
  to_impl || return 1
  write_impl 99; wp verify WP-001 impl; assert_contains "$OUT" "next: diagnoser"
}

# --- runner -------------------------------------------------------------------------------
TESTS="$(declare -F | awk '{print $3}' | grep '^test_' | grep -F -- "$FILTER" || true)"
[[ -n "$TESTS" ]] || { echo "no tests match '$FILTER'"; exit 1; }
for t in $TESTS; do
  if ( set +e; "$t" ) 2> "$SCRATCH/err.txt"; then
    PASSED=$((PASSED + 1)); echo "ok   ${t#test_}"
  else
    FAILED=$((FAILED + 1)); FAILURES+=("$t"); echo "FAIL ${t#test_}"
    sed 's/^/    /' "$SCRATCH/err.txt"
    [[ -f "$SCRATCH/out.txt" ]] && { echo "    last wp output:"; tail -n 15 "$SCRATCH/out.txt" | sed 's/^/      /'; }
  fi
  rm -rf "${SCRATCH:?}"/p "$SCRATCH/out.txt"
done
echo
echo "$PASSED passed, $FAILED failed"
[[ $FAILED -eq 0 ]]
