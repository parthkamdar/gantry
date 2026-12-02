#!/usr/bin/env bash
#
# install.sh — install, update or remove the agent harness in a project.
#
#   ./install.sh <project-dir>                    install, or update to this checkout (safe to re-run)
#   ./install.sh --version <tag> <project-dir>    install a released version, e.g. v1.0.0
#   ./install.sh --uninstall <project-dir>        remove the managed files (yours are kept)
#
# What it does:
#   managed (replaced every run):  .harness/            ← core/ from this repo, + VERSION, MANIFEST
#                                  .claude/agents/{scout,packager,test-reviewer,verifier,diagnoser,scribe}.md
#                                  executor config      ← generated from harness.config by the
#                                                          adapter (opencode: opencode.json)
#                                  git hooks path       → .harness/githooks
#   created only if missing:       harness.config, CLAUDE.md, AGENTS.md, docs/STATE.md,
#                                  docs/conventions.md, docs/changelog.md, packages/
#   ensured:                       .gitignore entries (.verify/, docs/repo-index.md)
#
# It never overwrites project-owned files. Commit the result in the project yourself.
# Check a project's setup afterwards with: .harness/wp.sh doctor
set -euo pipefail

HARNESS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '3,20p' "$0"; exit 1; }
MODE=install; REF=""
case "${1:-}" in
  --version) REF="${2:-}"; [[ -n "$REF" ]] || usage; shift 2 ;;
  --uninstall) MODE=uninstall; shift ;;
  -h|--help|"") usage ;;
esac
TARGET="${1:-}"
[[ -n "$TARGET" && $# -eq 1 ]] || usage
TARGET="$(cd "$TARGET" && pwd)"
git -C "$TARGET" rev-parse --git-dir >/dev/null 2>&1 || { echo "error: $TARGET is not a git repository" >&2; exit 1; }
[[ "$TARGET" != "$HARNESS_DIR" ]] || { echo "error: target is the harness repo itself" >&2; exit 1; }

say() { printf '  %-10s %s\n' "$1" "$2"; }

# --version: unpack that release into a temp dir and run its own installer.
if [[ -n "$REF" ]]; then
  git -C "$HARNESS_DIR" rev-parse -q --verify "refs/tags/$REF^{commit}" >/dev/null \
    || { echo "error: no release tag '$REF' (git -C $HARNESS_DIR fetch --tags; tags: $(git -C "$HARNESS_DIR" tag -l 'v*' | paste -sd' ' -))" >&2; exit 1; }
  TMP="$(mktemp -d "${TMPDIR:-/tmp}/agent-harness.XXXXXX")"; trap 'rm -rf "$TMP"' EXIT
  git -C "$HARNESS_DIR" archive "$REF" | tar -x -C "$TMP"
  HARNESS_RELEASE="$REF" bash "$TMP/install.sh" "$TARGET"
  exit $?
fi

if [[ "$MODE" == uninstall ]]; then
  echo "agent harness ✕ $TARGET"
  [[ -f "$TARGET/.harness/MANIFEST" ]] || { echo "error: no .harness/MANIFEST — not installed here, or installed by a pre-1.0 harness (remove .harness/ by hand)" >&2; exit 1; }
  while IFS= read -r f; do
    [[ -n "$f" && "$f" != /* && "$f" != *..* ]] || continue
    [[ -e "$TARGET/$f" ]] && { rm -f "$TARGET/$f"; say removed "$f"; }
  done < "$TARGET/.harness/MANIFEST"
  rm -rf "$TARGET/.harness"; say removed ".harness/"
  [[ "$(git -C "$TARGET" config --get core.hooksPath || true)" == ".harness/githooks" ]] &&
    { git -C "$TARGET" config --unset core.hooksPath; say unset "core.hooksPath"; }
  echo
  echo "done. Kept your files: harness.config, CLAUDE.md, AGENTS.md, docs/, packages/, .gitignore entries."
  echo "Delete them yourself if you no longer want them, then commit."
  exit 0
fi

echo "agent harness → $TARGET"

# 1. Managed core.
mkdir -p "$TARGET/.harness"
rsync -a --delete "$HARNESS_DIR/core/" "$TARGET/.harness/"
VERSION="$(cat "$HARNESS_DIR/VERSION" 2>/dev/null || echo 0.0.0)"
if [[ -n "${HARNESS_RELEASE:-}" ]]; then BUILD="$HARNESS_RELEASE"
else
  BUILD="$(git -C "$HARNESS_DIR" rev-parse --short HEAD 2>/dev/null || echo unversioned)"
  [[ -z "$(git -C "$HARNESS_DIR" status --porcelain 2>/dev/null)" ]] || BUILD="$BUILD-dirty"
fi
echo "$VERSION ($BUILD) $(date +%F)" > "$TARGET/.harness/VERSION"
chmod +x "$TARGET"/.harness/*.sh "$TARGET"/.harness/githooks/*
say managed ".harness/ (harness $VERSION, $BUILD)"
MANIFEST=()   # managed files outside .harness/, for --uninstall

# 2. Project-owned starter files: create only if missing.
seed() {  # template, destination
  local src="$HARNESS_DIR/core/templates/$1" dst="$TARGET/$2"
  if [[ -e "$dst" ]]; then say kept "$2"; else mkdir -p "$(dirname "$dst")"; cp "$src" "$dst"; say created "$2"; fi
}
NEW_CONFIG=0; [[ -e "$TARGET/harness.config" ]] || NEW_CONFIG=1
seed harness.config harness.config
if [[ $NEW_CONFIG == 1 ]]; then
  # Fill in the gate commands this project actually has (never ones it would have to install).
  # shellcheck disable=SC1091
  source "$HARNESS_DIR/core/detect.sh"
  DETECTED="$(detect_project "$TARGET")"
  python3 - "$TARGET/harness.config" "$DETECTED" <<'PY'
import re, sys
path, detected = sys.argv[1], sys.argv[2]
vals = dict(l.split("=", 1) for l in detected.splitlines() if "=" in l)
s = open(path).read()
for k, v in vals.items():
    if k.startswith("HARNESS_"):
        s = re.sub(rf"^{k}=.*$", lambda m: f"{k}={v}", s, count=1, flags=re.M)
open(path, "w").write(s)
PY
  KIND="$(printf '%s\n' "$DETECTED" | sed -n "s/^KIND='\(.*\)'$/\1/p")"
  CMDS="$(printf '%s\n' "$DETECTED" | sed -nE "s/^HARNESS_(TYPECHECK|LINT|TEST|BUILD)_CMD='(.+)'$/\\2/p" | paste -sd, - | sed 's/,/, /g')"
  if [[ -n "$CMDS" ]]; then say detected "$KIND — gate runs: $CMDS"
  else say detected "$KIND — no gate commands found; set them in harness.config"; fi
fi
seed CLAUDE.md CLAUDE.md
seed AGENTS.md AGENTS.md
seed STATE.md docs/STATE.md
seed conventions.md docs/conventions.md
seed changelog.md docs/changelog.md
mkdir -p "$TARGET/packages"; [[ -n "$(ls -A "$TARGET/packages")" ]] || touch "$TARGET/packages/.gitkeep"

# 3. Subagents (managed; other agents in .claude/agents are left alone). HARNESS_AGENT_MODELS
#    ("scout=haiku packager=sonnet …") overrides the model pinned in each agent's frontmatter.
AGENT_MODELS="$(cd "$TARGET" && HARNESS_AGENT_MODELS="" && source harness.config >/dev/null 2>&1; echo "${HARNESS_AGENT_MODELS:-}")"
mkdir -p "$TARGET/.claude/agents"
for a in "$HARNESS_DIR"/core/agents/*.md; do
  name="$(basename "$a" .md)"; model=""
  for pair in $AGENT_MODELS; do [[ "${pair%%=*}" == "$name" ]] && model="${pair#*=}"; done
  if [[ -n "$model" ]]; then
    [[ "$model" =~ ^[A-Za-z0-9._:/-]+$ ]] || { echo "error: bad model '$model' for $name in HARNESS_AGENT_MODELS" >&2; exit 1; }
    sed "s|^model: .*|model: $model|" "$a" > "$TARGET/.claude/agents/$name.md"
  else
    cp "$a" "$TARGET/.claude/agents/"
  fi
  MANIFEST+=(".claude/agents/$name.md")
done
say managed ".claude/agents/ ($(ls "$HARNESS_DIR"/core/agents | sed 's/\.md$//' | paste -sd, -))${AGENT_MODELS:+ · models: $AGENT_MODELS}"

# 4. Executor config, written by the adapter for HARNESS_EXECUTOR.
GENERATED="$(
  cd "$TARGET"
  # shellcheck disable=SC1091
  source harness.config
  # shellcheck disable=SC1091
  source .harness/executors/lib.sh
  executor_load .harness/executors || exit 1
  executor_install || exit 1
  echo "$HARNESS_EXECUTOR|$EXECUTOR_FILES"
)" || { echo "error: executor setup failed — check HARNESS_EXECUTOR in harness.config" >&2; exit 1; }
EXECUTOR="${GENERATED%%|*}"; FILES="${GENERATED#*|}"
for f in $FILES; do MANIFEST+=("$f"); done
if [[ -n "$FILES" ]]; then say executor "$EXECUTOR → generated $FILES (edit harness.config, not this file)"
else say executor "$EXECUTOR (no config file needed)"; fi

printf '%s\n' "${MANIFEST[@]}" > "$TARGET/.harness/MANIFEST"

# 5. .gitignore and git hooks.
touch "$TARGET/.gitignore"
for line in ".verify/" "docs/repo-index.md"; do
  grep -qxF "$line" "$TARGET/.gitignore" || { printf '%s\n' "$line" >> "$TARGET/.gitignore"; say ignored "$line"; }
done
git -C "$TARGET" config core.hooksPath .harness/githooks
say hooks "core.hooksPath = .harness/githooks"

(cd "$TARGET" && .harness/repo-index.sh >/dev/null 2>&1) && say indexed "docs/repo-index.md" || say skipped "repo index (no commits yet?)"

echo
echo "done. Next: review harness.config + docs/conventions.md, run .harness/wp.sh doctor, then commit."
echo "Note: git hooks path is per-clone; re-run this script after cloning the project elsewhere."
