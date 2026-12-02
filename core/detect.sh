# detect.sh — guess a project's gate commands. Part of the agent harness.
#
# Sourced by install.sh when it first creates harness.config. detect_project <dir> prints
# KEY='value' lines for the gate commands and index dirs. A command is set only when the
# project already has it (an npm script, a tool in its dependencies), so a fresh install
# never runs, or downloads, something the project doesn't use. Unknown projects get empty
# commands, which the gate skips.

detect_project() {  # dir
  python3 - "$1" <<'PY'
import json, os, re, sys
d = sys.argv[1]
has = lambda f: os.path.exists(os.path.join(d, f))
read = lambda f: open(os.path.join(d, f), errors="replace").read() if has(f) else ""
out = dict(HARNESS_TYPECHECK_CMD="", HARNESS_LINT_CMD="", HARNESS_TEST_CMD="",
           HARNESS_BUILD_CMD="", HARNESS_LINT_FILES_CMD="", KIND="unknown")

if has("package.json"):
    try:
        pkg = json.loads(read("package.json"))
    except ValueError:
        pkg = {}
    scripts = pkg.get("scripts") or {}
    deps = {**(pkg.get("dependencies") or {}), **(pkg.get("devDependencies") or {})}
    pm = ("pnpm" if has("pnpm-lock.yaml") else "yarn" if has("yarn.lock")
          else "bun" if has("bun.lockb") or has("bun.lock") else "npm")
    run = lambda s: ("npm test" if pm == "npm" and s == "test" else f"{pm} run {s}")
    pick = lambda *names: next((run(n) for n in names if n in scripts), "")
    out["HARNESS_TYPECHECK_CMD"] = pick("typecheck", "type-check", "check-types", "tsc")
    out["HARNESS_LINT_CMD"] = pick("lint")
    out["HARNESS_TEST_CMD"] = pick("test")
    out["HARNESS_BUILD_CMD"] = pick("build")
    if "eslint" in deps:
        out["HARNESS_LINT_FILES_CMD"] = {"npm": "npx --no eslint", "bun": "bunx eslint"}.get(pm, f"{pm} exec eslint")
    out["KIND"] = f"{pm} project"
elif has("pyproject.toml") or has("setup.py") or any(f.startswith("requirements") for f in os.listdir(d)):
    text = read("pyproject.toml") + read("setup.cfg") + "".join(
        read(f) for f in os.listdir(d) if f.startswith("requirements"))
    if re.search(r"\bpytest\b", text): out["HARNESS_TEST_CMD"] = "python3 -m pytest -q"
    if re.search(r"\bruff\b", text):
        out["HARNESS_LINT_CMD"] = "ruff check ."; out["HARNESS_LINT_FILES_CMD"] = "ruff check"
    if re.search(r"\bmypy\b", text): out["HARNESS_TYPECHECK_CMD"] = "mypy ."
    out["KIND"] = "Python project"
elif has("go.mod"):
    out.update(HARNESS_TYPECHECK_CMD="go vet ./...", HARNESS_TEST_CMD="go test ./...",
               HARNESS_BUILD_CMD="go build ./...", KIND="Go module")
elif has("Cargo.toml"):
    out.update(HARNESS_TYPECHECK_CMD="cargo check", HARNESS_TEST_CMD="cargo test",
               HARNESS_BUILD_CMD="cargo build", KIND="Rust crate")

out["HARNESS_INDEX_SRC_DIRS"] = "src" if os.path.isdir(os.path.join(d, "src")) else "."
for k, v in out.items():
    print(f"{k}='{v}'")
PY
}
