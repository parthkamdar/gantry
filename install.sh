#!/usr/bin/env bash
#
# install.sh — install or update the agent harness in a project.
#
#   ./install.sh <project-dir>     first install, or update (safe to re-run)
#
# What it does:
#   managed (replaced every run):  .harness/            ← core/ from this repo, + VERSION
#                                  .claude/agents/{scout,verifier,scribe,packager,diagnoser}.md
#                                  opencode.json        ← generated from harness.config
#                                  git hooks path       → .harness/githooks
#   created only if missing:       harness.config, CLAUDE.md, AGENTS.md, docs/STATE.md,
#                                  docs/conventions.md, docs/changelog.md, packages/
#   ensured:                       .gitignore entries (.verify/, docs/repo-index.md)
#
# It never overwrites project-owned files. Commit the result in the project yourself.
set -euo pipefail

HARNESS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="${1:-}"
[[ -n "$TARGET" ]] || { sed -n '3,17p' "$0"; exit 1; }
TARGET="$(cd "$TARGET" && pwd)"
git -C "$TARGET" rev-parse --git-dir >/dev/null 2>&1 || { echo "error: $TARGET is not a git repository" >&2; exit 1; }
[[ "$TARGET" != "$HARNESS_DIR" ]] || { echo "error: target is the harness repo itself" >&2; exit 1; }

say() { printf '  %-10s %s\n' "$1" "$2"; }
echo "agent harness → $TARGET"

# 1. Managed core.
mkdir -p "$TARGET/.harness"
rsync -a --delete "$HARNESS_DIR/core/" "$TARGET/.harness/"
VERSION="$(git -C "$HARNESS_DIR" rev-parse --short HEAD 2>/dev/null || echo unversioned)"
[[ -z "$(git -C "$HARNESS_DIR" status --porcelain 2>/dev/null)" ]] || VERSION="$VERSION-dirty"
echo "$VERSION $(date +%F)" > "$TARGET/.harness/VERSION"
chmod +x "$TARGET"/.harness/*.sh "$TARGET"/.harness/githooks/*
say managed ".harness/ (harness $VERSION)"

# 2. Project-owned starter files: create only if missing.
seed() {  # template, destination
  local src="$HARNESS_DIR/core/templates/$1" dst="$TARGET/$2"
  if [[ -e "$dst" ]]; then say kept "$2"; else mkdir -p "$(dirname "$dst")"; cp "$src" "$dst"; say created "$2"; fi
}
seed harness.config harness.config
seed CLAUDE.md CLAUDE.md
seed AGENTS.md AGENTS.md
seed STATE.md docs/STATE.md
seed conventions.md docs/conventions.md
seed changelog.md docs/changelog.md
mkdir -p "$TARGET/packages"; [[ -n "$(ls -A "$TARGET/packages")" ]] || touch "$TARGET/packages/.gitkeep"

# 3. Subagents (managed; other agents in .claude/agents are left alone).
mkdir -p "$TARGET/.claude/agents"
for a in "$HARNESS_DIR"/core/agents/*.md; do cp "$a" "$TARGET/.claude/agents/"; done
say managed ".claude/agents/ ($(ls "$HARNESS_DIR"/core/agents | sed 's/\.md$//' | paste -sd, -))"

# 4. opencode.json, generated from the base + the project's harness.config.
(
  cd "$TARGET"
  HARNESS_TYPECHECK_CMD=""; HARNESS_LINT_CMD=""; HARNESS_TEST_CMD=""; HARNESS_BUILD_CMD=""; HARNESS_LINT_FILES_CMD=""
  HARNESS_OPENCODE_DENY=""; HARNESS_OPENCODE_ALLOW=""; HARNESS_OPENCODE_MODEL=""
  # shellcheck disable=SC1091
  source harness.config
  export HARNESS_TYPECHECK_CMD HARNESS_LINT_CMD HARNESS_TEST_CMD HARNESS_BUILD_CMD HARNESS_LINT_FILES_CMD \
         HARNESS_OPENCODE_DENY HARNESS_OPENCODE_ALLOW HARNESS_OPENCODE_MODEL
  python3 - <<'PY'
import json, os, shlex
cfg = json.load(open(".harness/templates/opencode.base.json"))
bash = cfg["permission"]["bash"]
# The gate's own commands are always allowed (prefix match).
for k in ("HARNESS_TYPECHECK_CMD", "HARNESS_LINT_CMD", "HARNESS_TEST_CMD", "HARNESS_BUILD_CMD", "HARNESS_LINT_FILES_CMD"):
    v = os.environ.get(k, "").strip()
    if v:
        bash[v + "*"] = "allow"
for p in shlex.split(os.environ.get("HARNESS_OPENCODE_ALLOW", "")):
    bash[p] = "allow"
for p in shlex.split(os.environ.get("HARNESS_OPENCODE_DENY", "")):
    bash[p] = "deny"
# "*" first, denials last, so the most specific rule is easy to read.
ordered = {"*": bash.pop("*")}
ordered.update({k: v for k, v in bash.items() if v != "deny"})
ordered.update({k: v for k, v in bash.items() if v == "deny"})
cfg["permission"]["bash"] = ordered
model = os.environ.get("HARNESS_OPENCODE_MODEL", "").strip()
if model:
    cfg["model"] = model
json.dump(cfg, open("opencode.json", "w"), indent=2)
open("opencode.json", "a").write("\n")
PY
)
say generated "opencode.json (edit harness.config, not this file)"

# 5. .gitignore and git hooks.
touch "$TARGET/.gitignore"
for line in ".verify/" "docs/repo-index.md"; do
  grep -qxF "$line" "$TARGET/.gitignore" || { printf '%s\n' "$line" >> "$TARGET/.gitignore"; say ignored "$line"; }
done
git -C "$TARGET" config core.hooksPath .harness/githooks
say hooks "core.hooksPath = .harness/githooks"

(cd "$TARGET" && .harness/repo-index.sh >/dev/null 2>&1) && say indexed "docs/repo-index.md" || say skipped "repo index (no commits yet?)"

echo
echo "done. Next: review harness.config + docs/conventions.md, then commit in the project."
echo "Note: git hooks path is per-clone; re-run this script after cloning the project elsewhere."
