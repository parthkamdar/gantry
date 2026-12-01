#!/usr/bin/env bash
#
# wp.sh — work-package lifecycle. One command per step with compact output, so the
# orchestrator spends tokens on decisions, not git plumbing. Part of the agent harness.
#
#   .harness/wp.sh start  WP-001          branch wp/WP-001 off the trunk, tag the base
#   .harness/wp.sh dispatch WP-001 tests  run Thread A in opencode unattended, then gate it
#   .harness/wp.sh verify WP-001 tests    gate Thread A only (after a manual opencode run)
#   .harness/wp.sh accept-tests WP-001    commit Thread A's tests, tag wp/WP-001/tests
#   .harness/wp.sh dispatch WP-001 impl   run Thread B in opencode unattended, then gate it
#   .harness/wp.sh verify WP-001 impl     gate Thread B only
#   .harness/wp.sh accept WP-001          commit impl, ff-merge into trunk, log changelog, clean up
#   .harness/wp.sh reset WP-001 tests|impl discard the thread's work (back to its baseline) before a re-dispatch
#   .harness/wp.sh status                 one line per open package
#
# verify prints the review bundle plus the executor's reported deviations, gaps and
# assumptions from .verify/<WP>/<mode>/result.md: one call, everything needed.
#
# dispatch is meant to run in the background (the orchestrator is notified when it exits).
# opencode's entire output goes to .verify/<WP>/<mode>/opencode.log and never to stdout:
# the only output is one summary line, so the executor's transcript never reaches Claude.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

HARNESS_TRUNK="main"
HARNESS_OPENCODE_BIN=""
HARNESS_OPENCODE_MODEL=""
HARNESS_DISPATCH_TIMEOUT=1200
# shellcheck disable=SC1091
[[ -f harness.config ]] && source harness.config
TRUNK="$HARNESS_TRUNK"

die() { echo "wp: $*" >&2; exit 1; }
need_wp() { [[ "${1:-}" =~ ^WP-[0-9]{3}[a-z]?$ ]] || die "expected an id like WP-001, got '${1:-}'"; }
# Package title without the "# WP-NNN:" prefix.
title_of() { git show "$TRUNK:packages/$1.md" 2>/dev/null | head -n1 | sed -E 's/^# *(WP-[0-9]+[a-z]?: *)?//'; }

cmd="${1:-}"; shift || true
case "$cmd" in
  start)
    WP="${1:-}"; need_wp "$WP"
    [[ "$(git branch --show-current)" == "$TRUNK" ]] || die "start from $TRUNK"
    [[ -z "$(git status --porcelain)" ]] || die "working tree not clean"
    git cat-file -e "$TRUNK:packages/$WP.md" 2>/dev/null || die "commit packages/$WP.md on $TRUNK first"
    git switch -q -c "wp/$WP"
    git tag "wp/$WP/base"
    echo "started $WP on branch wp/$WP — dispatch Thread A (tests)"
    ;;

  verify)
    WP="${1:-}"; MODE="${2:-}"; need_wp "$WP"
    [[ "$MODE" == tests || "$MODE" == impl ]] || die "mode must be tests|impl"
    if [[ "$MODE" == tests ]]; then BASE="refs/tags/wp/$WP/base"; else BASE="refs/tags/wp/$WP/tests"; fi
    git rev-parse -q --verify "$BASE" >/dev/null || die "missing $BASE"
    set +e
    bash <(git show "$BASE:.harness/verify.sh") "$WP" "$MODE" "$BASE" >/dev/null 2>&1
    CODE=$?
    set -e
    DIR=".verify/$WP/$MODE"
    [[ -f "$DIR/review-bundle.md" ]] || die "verify.sh produced no bundle (exit $CODE)"
    cat "$DIR/review-bundle.md"
    if [[ -f "$DIR/result.md" ]]; then
      echo
      echo "---- executor report (status + deviations/gaps/assumptions/not done) ----"
      awk '/^## (Status|Deviations|Gaps|Assumptions|Not done)/{f=1} /^## (What was implemented)/{f=0} f' "$DIR/result.md"
    else
      echo; echo "(no $DIR/result.md from the executor)"
    fi
    exit $CODE
    ;;

  dispatch)
    WP="${1:-}"; MODE="${2:-}"; need_wp "$WP"
    [[ "$MODE" == tests || "$MODE" == impl ]] || die "mode must be tests|impl"
    [[ "$(git branch --show-current)" == "wp/$WP" ]] || die "not on wp/$WP (run start first)"
    if [[ "$MODE" == impl ]]; then
      git rev-parse -q --verify "refs/tags/wp/$WP/tests" >/dev/null || die "tests not accepted yet (accept-tests first)"
      THREAD="Thread B (implementation)"
    else
      THREAD="Thread A (tests only)"
    fi
    BIN="$HARNESS_OPENCODE_BIN"
    [[ -n "$BIN" ]] || BIN="$(command -v opencode 2>/dev/null || true)"
    [[ -n "$BIN" ]] || BIN="$HOME/.opencode/bin/opencode"
    [[ -x "$BIN" ]] || die "opencode not found (set HARNESS_OPENCODE_BIN in harness.config)"

    DIR=".verify/$WP/$MODE"; mkdir -p "$DIR"
    LOG="$DIR/opencode.log"; rm -f "$DIR/result.md" "$DIR/.timeout"
    PROMPT="Execute packages/$WP.md as $THREAD, per AGENTS.md. This is an unattended run: no human will answer questions or approve anything. Never wait for input. If you are blocked, write $DIR/result.md with status blocked and stop."
    ARGS=(run --auto --title "$WP · $MODE")
    [[ -n "$HARNESS_OPENCODE_MODEL" ]] && ARGS+=(--model "$HARNESS_OPENCODE_MODEL")

    START=$(date +%s)
    "$BIN" "${ARGS[@]}" "$PROMPT" < /dev/null > "$LOG" 2>&1 &
    OPID=$!
    ( sleep "$HARNESS_DISPATCH_TIMEOUT" && touch "$DIR/.timeout" && kill -TERM "$OPID" 2>/dev/null ) >/dev/null 2>&1 &
    WPID=$!
    disown "$WPID" 2>/dev/null || true   # no "Terminated" job notices when we stop the watchdog
    set +e; wait "$OPID"; OCODE=$?; set -e
    { pkill -P "$WPID"; kill "$WPID"; } >/dev/null 2>&1 || true
    SECS=$(( $(date +%s) - START ))
    RUN="opencode exit $OCODE, ${SECS}s"
    [[ -f "$DIR/.timeout" ]] && RUN="opencode TIMED OUT after ${HARNESS_DISPATCH_TIMEOUT}s"

    if [[ "$MODE" == tests ]]; then BASE="refs/tags/wp/$WP/base"; else BASE="refs/tags/wp/$WP/tests"; fi
    set +e
    bash <(git show "$BASE:.harness/verify.sh") "$WP" "$MODE" "$BASE" >/dev/null 2>&1
    GCODE=$?
    set -e
    VERDICT="$(sed -n 's/^# .* — \*\*\([a-z]*\)\*\*.*/\1/p' "$DIR/review-bundle.md" 2>/dev/null | head -1)"
    REPORTED="$(awk '/^## Status/{getline; while ($0 ~ /^[[:space:]]*$/) getline; print; exit}' "$DIR/result.md" 2>/dev/null)"
    echo "$WP $MODE: gate ${VERDICT:-error} (exit $GCODE) · $RUN · executor reported: ${REPORTED:-no result.md} · bundle $DIR/review-bundle.md · log $LOG"
    exit $GCODE
    ;;

  accept-tests)
    WP="${1:-}"; need_wp "$WP"
    grep -q '"status": "pass"' ".verify/$WP/tests/verify-output.json" 2>/dev/null || die "tests gate has not passed"
    git add -A
    git commit -q -m "test($WP): $(title_of "$WP")" -m "Thread A tests, gated by verify.sh (tests mode)."
    git tag "wp/$WP/tests"
    echo "tests locked for $WP — dispatch Thread B (impl)"
    ;;

  accept)
    WP="${1:-}"; need_wp "$WP"
    [[ "$(git branch --show-current)" == "wp/$WP" ]] || die "not on wp/$WP"
    grep -q '"status": "pass"' ".verify/$WP/impl/verify-output.json" 2>/dev/null || die "impl gate has not passed"
    TITLE="$(title_of "$WP")"
    git add -A
    git commit -q -m "feat($WP): $TITLE" -m "Implementation gated by verify.sh (impl mode)."
    git switch -q "$TRUNK"
    git merge -q --ff-only "wp/$WP"
    LINE="- $(date +%F) · $WP: $TITLE · \`$(git rev-parse --short HEAD)\`"
    python3 - "$LINE" <<'PY'
import sys, pathlib
p = pathlib.Path("docs/changelog.md"); line = sys.argv[1]
s = p.read_text() if p.exists() else "# Changelog\n"
marker = "## Work packages\n"
if marker not in s:
    s = s.rstrip("\n") + "\n\n" + marker + "\n"
head, tail = s.split(marker, 1)
p.write_text(head + marker + "\n" + line + "\n" + tail.lstrip("\n"))
PY
    git add docs/changelog.md
    git commit -q -m "docs: log $WP in changelog"
    git branch -q -d "wp/$WP"
    git tag -d "wp/$WP/base" "wp/$WP/tests" >/dev/null
    echo "accepted $WP into $TRUNK ($(git rev-parse --short HEAD)) — dispatch scribe to update docs/STATE.md"
    ;;

  reset)
    WP="${1:-}"; MODE="${2:-}"; need_wp "$WP"
    [[ "$MODE" == tests || "$MODE" == impl ]] || die "mode must be tests|impl"
    [[ "$(git branch --show-current)" == "wp/$WP" ]] || die "not on wp/$WP — reset only works on a package branch"
    if [[ "$MODE" == tests ]]; then BASE="refs/tags/wp/$WP/base"; else BASE="refs/tags/wp/$WP/tests"; fi
    git rev-parse -q --verify "$BASE" >/dev/null || die "missing $BASE"
    git reset -q --hard "$BASE"
    git clean -qfd            # untracked files only; ignored files (.verify/) are kept
    echo "reset wp/$WP to $(git rev-parse --short HEAD) ($MODE baseline) — ready to dispatch again"
    ;;

  status)
    git for-each-ref --format='%(refname:short)' refs/heads/wp/ | while read -r b; do
      WP="${b#wp/}"
      stage="impl pending"; git rev-parse -q --verify "refs/tags/wp/$WP/tests" >/dev/null || stage="tests pending"
      echo "$WP · $stage · $(title_of "$WP")"
    done
    echo "on: $(git branch --show-current) · harness $(cat .harness/VERSION 2>/dev/null || echo '?')"
    ;;

  *)
    sed -n '3,23p' "$0"; exit 1 ;;
esac
