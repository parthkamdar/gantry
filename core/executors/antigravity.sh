# Antigravity CLI adapter (Google's `agy`, installed to ~/.gemini/bin). Protection:
# --dangerously-skip-permissions approves every tool call, and there is no per-project deny
# list. Set HARNESS_EXECUTOR_SANDBOX=1 to add --sandbox (terminal restrictions).
# The verify.sh gate still voids any out-of-scope or protected change.
EXECUTOR_FILES=""

executor_bin() { executor_find agy "$HOME/.gemini/bin/agy"; }

executor_command() {  # prompt title
  EXEC_CMD=("$(executor_bin)" --dangerously-skip-permissions --output-format text)
  [[ -n "$HARNESS_EXECUTOR_MODEL" ]] && EXEC_CMD+=(--model "$HARNESS_EXECUTOR_MODEL")
  [[ "$HARNESS_EXECUTOR_SANDBOX" == 1 ]] && EXEC_CMD+=(--sandbox)
  EXEC_CMD+=(--print "$1")
}

executor_install() {
  [[ -n "$HARNESS_EXECUTOR_ALLOW$HARNESS_EXECUTOR_DENY" ]] &&
    echo "warning: HARNESS_EXECUTOR_ALLOW/DENY have no effect with antigravity" >&2
  return 0
}
