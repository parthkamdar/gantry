# lib.sh — loads the executor adapter named by HARNESS_EXECUTOR. Part of the agent harness.
#
# Sourced by wp.sh and install.sh after harness.config. An adapter is core/executors/<name>.sh
# and defines:
#   executor_bin                  print the CLI's path, or return 1 if it isn't installed
#   executor_command PROMPT TITLE fill the EXEC_CMD array with one unattended run
#   executor_install              (in the project dir) write the CLI's permission/config files
#   EXECUTOR_FILES                files executor_install generates (protected from executors)

executor_load() {  # adapter dir
  # Default: antigravity. A pre-1.0 config (any HARNESS_OPENCODE_* key, no HARNESS_EXECUTOR)
  # keeps opencode, so existing installs don't silently switch executors.
  if [[ -z "${HARNESS_EXECUTOR:-}" ]]; then
    if [[ -n "${HARNESS_OPENCODE_MODEL+x}${HARNESS_OPENCODE_BIN+x}${HARNESS_OPENCODE_ALLOW+x}${HARNESS_OPENCODE_DENY+x}" ]]
    then HARNESS_EXECUTOR=opencode; else HARNESS_EXECUTOR=antigravity; fi
  fi
  # Pre-1.0 configs used HARNESS_OPENCODE_*; they still work as aliases for opencode.
  if [[ "$HARNESS_EXECUTOR" == opencode ]]; then
    HARNESS_EXECUTOR_MODEL="${HARNESS_EXECUTOR_MODEL:-${HARNESS_OPENCODE_MODEL:-}}"
    HARNESS_EXECUTOR_BIN="${HARNESS_EXECUTOR_BIN:-${HARNESS_OPENCODE_BIN:-}}"
    HARNESS_EXECUTOR_ALLOW="${HARNESS_EXECUTOR_ALLOW:-${HARNESS_OPENCODE_ALLOW:-}}"
    HARNESS_EXECUTOR_DENY="${HARNESS_EXECUTOR_DENY:-${HARNESS_OPENCODE_DENY:-}}"
  fi
  HARNESS_EXECUTOR_MODEL="${HARNESS_EXECUTOR_MODEL:-}"
  HARNESS_EXECUTOR_BIN="${HARNESS_EXECUTOR_BIN:-}"
  HARNESS_EXECUTOR_ALLOW="${HARNESS_EXECUTOR_ALLOW:-}"
  HARNESS_EXECUTOR_DENY="${HARNESS_EXECUTOR_DENY:-}"
  HARNESS_EXECUTOR_SANDBOX="${HARNESS_EXECUTOR_SANDBOX:-0}"
  [[ "$HARNESS_EXECUTOR" =~ ^[a-z0-9_-]+$ && -f "$1/$HARNESS_EXECUTOR.sh" ]] || {
    echo "unknown executor '$HARNESS_EXECUTOR' (available: $(cd "$1" && ls ./*.sh | sed 's|^\./||; s/\.sh$//' | grep -v '^lib$' | paste -sd' ' -))" >&2
    return 1
  }
  # shellcheck disable=SC1090
  source "$1/$HARNESS_EXECUTOR.sh"
}

# First existing candidate: the configured bin, then PATH, then the given fallbacks.
executor_find() {  # name fallback...
  local name="$1" c; shift
  for c in "$HARNESS_EXECUTOR_BIN" "$(command -v "$name" 2>/dev/null || true)" "$@"; do
    [[ -n "$c" && -x "$c" ]] && { echo "$c"; return 0; }
  done
  return 1
}
