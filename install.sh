#!/usr/bin/env bash
#
# install.sh — install, update or remove Gantry in a project.
#
#   ./install.sh <project-dir>                    install, or update to this checkout (safe to re-run)
#   ./install.sh --version <tag> <project-dir>    install a released version, e.g. v2.0.0
#   ./install.sh --uninstall <project-dir>        remove the managed files (yours are kept)
#
# What it does:
#   managed (replaced every run):  .gantry/             ← core/ from this repo, + VERSION, MANIFEST
#                                  .claude/agents/{scout,packager,test-reviewer,verifier,diagnoser,scribe}.md
#                                  executor config      ← generated from gantry.config by the
#                                                          adapter (opencode: opencode.json)
#                                  git hooks path       → .gantry/githooks
#   created only if missing:       gantry.config, CLAUDE.md, AGENTS.md, docs/STATE.md,
#                                  docs/conventions.md, docs/changelog.md, packages/
#   ensured:                       .gitignore entries (.verify/, docs/repo-index.md)
#   migrated, once:                a project installed before the rename (agent-harness 1.x:
#                                  .harness/, harness.config, HARNESS_*) is moved to .gantry/,
#                                  gantry.config, GANTRY_*. Accept or discard open work
#                                  packages (wp/* branches) first; the run refuses otherwise.
#
# Apart from that migration it never overwrites project-owned files. Commit the result in
# the project yourself.
# Check a project's setup afterwards with: .gantry/wp.sh doctor
set -euo pipefail

GANTRY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '3,25p' "$0"; exit 1; }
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
[[ "$TARGET" != "$GANTRY_DIR" ]] || { echo "error: target is the Gantry repo itself" >&2; exit 1; }

say() { printf '  %-10s %s\n' "$1" "$2"; }

# --version: unpack that release into a temp dir and run its own installer.
if [[ -n "$REF" ]]; then
  git -C "$GANTRY_DIR" rev-parse -q --verify "refs/tags/$REF^{commit}" >/dev/null \
    || { echo "error: no release tag '$REF' (git -C $GANTRY_DIR fetch --tags; tags: $(git -C "$GANTRY_DIR" tag -l 'v*' | paste -sd' ' -))" >&2; exit 1; }
  TMP="$(mktemp -d "${TMPDIR:-/tmp}/gantry.XXXXXX")"; trap 'rm -rf "$TMP"' EXIT
  git -C "$GANTRY_DIR" archive "$REF" | tar -x -C "$TMP"
  GANTRY_RELEASE="$REF" bash "$TMP/install.sh" "$TARGET"
  exit $?
fi

if [[ "$MODE" == uninstall ]]; then
  echo "Gantry ✕ $TARGET"
  if [[ ! -f "$TARGET/.gantry/MANIFEST" ]]; then
    if [[ -f "$TARGET/.harness/wp.sh" ]]; then
      echo "error: this project still has a pre-rename install (.harness/). Run ./install.sh $TARGET once to migrate it, then --uninstall." >&2
    else
      echo "error: no .gantry/MANIFEST — not installed here" >&2
    fi
    exit 1
  fi
  while IFS= read -r f; do
    [[ -n "$f" && "$f" != /* && "$f" != *..* ]] || continue
    [[ -e "$TARGET/$f" ]] && { rm -f "$TARGET/$f"; say removed "$f"; }
  done < "$TARGET/.gantry/MANIFEST"
  rm -rf "$TARGET/.gantry"; say removed ".gantry/"
  [[ "$(git -C "$TARGET" config --get core.hooksPath || true)" == ".gantry/githooks" ]] &&
    { git -C "$TARGET" config --unset core.hooksPath; say unset "core.hooksPath"; }
  echo
  echo "done. Kept your files: gantry.config, CLAUDE.md, AGENTS.md, docs/, packages/, .gitignore entries."
  echo "Delete them yourself if you no longer want them, then commit."
  exit 0
fi

echo "Gantry → $TARGET"

# 0. One-time, in-place migration of a project installed before the rename (agent-harness 1.x):
#    .harness/ → .gantry/, harness.config → gantry.config, HARNESS_* → GANTRY_*. Runs before
#    anything else so step 2 finds the migrated config and doesn't re-detect the gate commands.
OLD_IDS='HARNESS_|harness\.config|\.harness/'
MIGRATED=0
rewrite_ids() { sed -e 's/HARNESS_/GANTRY_/g' -e 's/harness\.config/gantry.config/g' -e 's|\.harness/|.gantry/|g' "$1"; }
migrate_legacy() {
  [[ -f "$TARGET/.harness/wp.sh" || -f "$TARGET/harness.config" ]] || return 0
  # The gate runs verify.sh and reads the config from a package's base commit, and that commit
  # has no .gantry/: a package opened before the migration could never be verified or accepted.
  local open p changed=()
  open="$(git -C "$TARGET" for-each-ref --format='%(refname:short)' refs/heads/wp/ refs/tags/wp/ | paste -sd' ' - || true)"
  [[ -z "$open" ]] || { echo "error: open work packages ($open). Accept or discard them (git branch -D / git tag -d), then re-run to migrate from .harness/ to .gantry/." >&2; exit 1; }

  if [[ -f "$TARGET/harness.config" ]]; then
    if [[ -e "$TARGET/gantry.config" ]]; then
      say kept "harness.config (gantry.config already exists; delete the old one yourself)"
    else
      rewrite_ids "$TARGET/harness.config" > "$TARGET/gantry.config.tmp" \
        && mv "$TARGET/gantry.config.tmp" "$TARGET/gantry.config" && rm "$TARGET/harness.config"
      say migrated "harness.config → gantry.config (HARNESS_* → GANTRY_*)"
    fi
  fi
  # Files that point at the old paths: CLAUDE.md imports @.harness/ORCHESTRATOR.md, so leaving
  # it alone would silently drop the orchestrator contract. Only the three identifiers change.
  for p in "$TARGET"/{CLAUDE.md,AGENTS.md} "$TARGET"/docs/{STATE.md,conventions.md} "$TARGET"/packages/*.md; do
    [[ -f "$p" ]] && grep -qE "$OLD_IDS" "$p" || continue
    rewrite_ids "$p" > "$p.tmp" && cat "$p.tmp" > "$p" && rm -f "$p.tmp"
    changed+=("${p#"$TARGET"/}")
  done
  [[ ${#changed[@]} -eq 0 ]] || say migrated "old paths and variable names in ${#changed[@]} file(s): ${changed[*]:0:6}$([[ ${#changed[@]} -gt 6 ]] && echo ' …')"

  if [[ -f "$TARGET/.harness/wp.sh" ]]; then rm -rf "$TARGET/.harness"; say removed ".harness/ (replaced by .gantry/)"; fi
  MIGRATED=1
}
migrate_legacy

# 1. Managed core.
mkdir -p "$TARGET/.gantry"
rsync -a --delete "$GANTRY_DIR/core/" "$TARGET/.gantry/"
VERSION="$(cat "$GANTRY_DIR/VERSION" 2>/dev/null || echo 0.0.0)"
if [[ -n "${GANTRY_RELEASE:-}" ]]; then BUILD="$GANTRY_RELEASE"
else
  BUILD="$(git -C "$GANTRY_DIR" rev-parse --short HEAD 2>/dev/null || echo unversioned)"
  [[ -z "$(git -C "$GANTRY_DIR" status --porcelain 2>/dev/null)" ]] || BUILD="$BUILD-dirty"
fi
echo "$VERSION ($BUILD) $(date +%F)" > "$TARGET/.gantry/VERSION"
chmod +x "$TARGET"/.gantry/*.sh "$TARGET"/.gantry/githooks/*
say managed ".gantry/ (gantry $VERSION, $BUILD)"
MANIFEST=()   # managed files outside .gantry/, for --uninstall

# 2. Project-owned starter files: create only if missing.
seed() {  # template, destination
  local src="$GANTRY_DIR/core/templates/$1" dst="$TARGET/$2"
  if [[ -e "$dst" ]]; then say kept "$2"; else mkdir -p "$(dirname "$dst")"; cp "$src" "$dst"; say created "$2"; fi
}
NEW_CONFIG=0; [[ -e "$TARGET/gantry.config" ]] || NEW_CONFIG=1
seed gantry.config gantry.config
if [[ $NEW_CONFIG == 1 ]]; then
  # Fill in the gate commands this project actually has (never ones it would have to install).
  # shellcheck disable=SC1091
  source "$GANTRY_DIR/core/detect.sh"
  DETECTED="$(detect_project "$TARGET")"
  python3 - "$TARGET/gantry.config" "$DETECTED" <<'PY'
import re, sys
path, detected = sys.argv[1], sys.argv[2]
vals = dict(l.split("=", 1) for l in detected.splitlines() if "=" in l)
s = open(path).read()
for k, v in vals.items():
    if k.startswith("GANTRY_"):
        s = re.sub(rf"^{k}=.*$", lambda m: f"{k}={v}", s, count=1, flags=re.M)
open(path, "w").write(s)
PY
  KIND="$(printf '%s\n' "$DETECTED" | sed -n "s/^KIND='\(.*\)'$/\1/p")"
  CMDS="$(printf '%s\n' "$DETECTED" | sed -nE "s/^GANTRY_(TYPECHECK|LINT|TEST|BUILD)_CMD='(.+)'$/\\2/p" | paste -sd, - | sed 's/,/, /g')"
  if [[ -n "$CMDS" ]]; then say detected "$KIND — gate runs: $CMDS"
  else say detected "$KIND — no gate commands found; set them in gantry.config"; fi
fi
seed CLAUDE.md CLAUDE.md
seed AGENTS.md AGENTS.md
seed STATE.md docs/STATE.md
seed conventions.md docs/conventions.md
seed changelog.md docs/changelog.md
mkdir -p "$TARGET/packages"; [[ -n "$(ls -A "$TARGET/packages")" ]] || touch "$TARGET/packages/.gitkeep"

# 3. Subagents (managed; other agents in .claude/agents are left alone). GANTRY_AGENT_MODELS
#    ("scout=haiku packager=sonnet …") overrides the model pinned in each agent's frontmatter.
AGENT_MODELS="$(cd "$TARGET" && GANTRY_AGENT_MODELS="" && source gantry.config >/dev/null 2>&1; echo "${GANTRY_AGENT_MODELS:-}")"
mkdir -p "$TARGET/.claude/agents"
for a in "$GANTRY_DIR"/core/agents/*.md; do
  name="$(basename "$a" .md)"; model=""
  for pair in $AGENT_MODELS; do [[ "${pair%%=*}" == "$name" ]] && model="${pair#*=}"; done
  if [[ -n "$model" ]]; then
    [[ "$model" =~ ^[A-Za-z0-9._:/-]+$ ]] || { echo "error: bad model '$model' for $name in GANTRY_AGENT_MODELS" >&2; exit 1; }
    sed "s|^model: .*|model: $model|" "$a" > "$TARGET/.claude/agents/$name.md"
  else
    cp "$a" "$TARGET/.claude/agents/"
  fi
  MANIFEST+=(".claude/agents/$name.md")
done
say managed ".claude/agents/ ($(ls "$GANTRY_DIR"/core/agents | sed 's/\.md$//' | paste -sd, -))${AGENT_MODELS:+ · models: $AGENT_MODELS}"

# 4. Executor config, written by the adapter for GANTRY_EXECUTOR.
GENERATED="$(
  cd "$TARGET"
  # shellcheck disable=SC1091
  source gantry.config
  # shellcheck disable=SC1091
  source .gantry/executors/lib.sh
  executor_load .gantry/executors || exit 1
  executor_install || exit 1
  echo "$GANTRY_EXECUTOR|$EXECUTOR_FILES"
)" || { echo "error: executor setup failed — check GANTRY_EXECUTOR in gantry.config" >&2; exit 1; }
EXECUTOR="${GENERATED%%|*}"; FILES="${GENERATED#*|}"
for f in $FILES; do MANIFEST+=("$f"); done
if [[ -n "$FILES" ]]; then say executor "$EXECUTOR → generated $FILES (edit gantry.config, not this file)"
else say executor "$EXECUTOR (no config file needed)"; fi

printf '%s\n' "${MANIFEST[@]}" > "$TARGET/.gantry/MANIFEST"

# 5. .gitignore and git hooks.
touch "$TARGET/.gitignore"
for line in ".verify/" "docs/repo-index.md"; do
  grep -qxF "$line" "$TARGET/.gitignore" || { printf '%s\n' "$line" >> "$TARGET/.gitignore"; say ignored "$line"; }
done
git -C "$TARGET" config core.hooksPath .gantry/githooks
say hooks "core.hooksPath = .gantry/githooks"

(cd "$TARGET" && .gantry/repo-index.sh >/dev/null 2>&1) && say indexed "docs/repo-index.md" || say skipped "repo index (no commits yet?)"

# After a migration: report what still names the old paths. Checked last, so the managed files
# this run regenerated (.claude/agents/, opencode.json) are not listed.
if [[ $MIGRATED == 1 ]]; then
  LEFT="$(cd "$TARGET" && git grep -lE "$OLD_IDS" -- . ':(exclude).harness' ':(exclude).gantry' 2>/dev/null | paste -sd' ' - || true)"
  [[ -z "$LEFT" ]] || say review "still mention the old names, update by hand: $LEFT"
fi

echo
[[ $MIGRATED == 0 ]] || {
  echo "migrated from .harness/: commit .gantry/ and gantry.config together with the removed .harness/ and harness.config."
  echo "Also rename any HARNESS_* variables you export in your shell or CI to GANTRY_*."
  echo
}
echo "done. Next: review gantry.config + docs/conventions.md, run .gantry/wp.sh doctor, then commit."
echo "Note: git hooks path is per-clone; re-run this script after cloning the project elsewhere."
