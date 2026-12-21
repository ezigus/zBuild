#!/usr/bin/env bash
# Tests: ADR-078 §4 — the test stage builds, runs and reads its result only
# through the repository's declared commands, and never from the run's own
# exit code or output.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "test stage — the repository's commands (ADR-078 §4)"
setup_test_env "test-repo-commands"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"
ART="$TEST_TEMP_DIR/state/artifacts"; mkdir -p "$ART"
export ZBUILD_ARTIFACT_DIR="$ART"
# shellcheck source=../plugin.sh
source "$REPO_ROOT/plugins/tool/test/plugin.sh"

# _fx <name> <config> <results> — a repository whose commands are <config>.
# run.sh and run_some log their arguments outside the copy the stage tests, and
# leave <results> for `cat results.out`; the log tells whether a command ran.
_fx() {
    local r="$TEST_TEMP_DIR/$1"; mkdir -p "$r/.zbuild"
    git -C "$r" init -q
    printf '%s\n' "$2" > "$r/.zbuild/config.yaml"
    printf '%s' "$3" > "$r/canned.txt"
    printf 'printf "%%s %%s\\n" "$1" "${*:2}" >> "%s"\ncp canned.txt results.out\necho "Tests: 3 failed"\nexit "${RUN_RC:-0}"\n' "$TEST_TEMP_DIR/$1.log" > "$r/run.sh"
    git -C "$r" add -A
    git -C "$r" -c user.name=t -c user.email=t@t commit -qm fixture
    printf '%s' "$r"
}
STD='test:
  build: ""
  run: bash run.sh run
  run_some: bash run.sh some {files}
  results: cat results.out'
T=$'\t'
_out() { jq -r "$2" "$ART/$1.json" 2>/dev/null; }
# _stage <repo> <name> — the test stage on <repo>, its result at $ART/<name>.json.
_stage() { ( _test_run_inner "" "$1" "$ART/$2.json" ) >/dev/null 2>&1 || true; }

# ── TS1: commands not declared → broken, nothing runs ────────────────────────
R="$(_fx ts1 'test:
  run: bash run.sh run' "")"
_stage "$R" ts1
assert_eq "[TS1] a repository without its four commands is broken" "broken" "$(_out ts1 .outcome)"
assert_contains "[TS1] the reason names the keys not declared" "$(_out ts1 .reason)" "needs build, run_some, results"
assert_eq "[TS1] no command runs" "no" "$([[ -e "$TEST_TEMP_DIR/ts1.log" ]] && echo yes || echo no)"

# ── TS2: a failed build → fail, one finding, no test runs ────────────────────
R="$(_fx ts2 'test:
  build: echo "compile error: no member x"; exit 1
  run: bash run.sh run
  run_some: bash run.sh some {files}
  results: cat results.out' "passed${T}a_test.py${T}a")"
_stage "$R" ts2
assert_eq "[TS2] a build that fails fails the suite" "fail" "$(_out ts2 .outcome)"
assert_contains "[TS2] its finding quotes the build's output" "$(_out ts2 '.data.failures | tostring')" "compile error: no member x"
assert_eq "[TS2] no test runs after a failed build" "no" "$([[ -e "$TEST_TEMP_DIR/ts2.log" ]] && echo yes || echo no)"

# ── TS3: the result comes from the result lines ──────────────────────────────
R="$(_fx ts3a "$STD" "passed${T}a_test.py${T}adds
passed${T}a_test.py${T}keeps
skipped${T}b_test.py${T}slow")"
_stage "$R" ts3a
assert_eq "[TS3] every line passed → pass" "pass" "$(_out ts3a .outcome)"
assert_eq "[TS3] passed counts the passed lines" "2" "$(_out ts3a .data.passed)"
assert_eq "[TS3] failed counts none" "0" "$(_out ts3a .data.failed)"
R="$(_fx ts3b "$STD" "passed${T}a_test.py${T}adds
failed${T}a_test.py${T}drops${T}expected 1, got 2
not-built${T}c_test.py${T}c${T}cannot import x")"
_stage "$R" ts3b
assert_eq "[TS3] a failed or not-built line → fail" "fail" "$(_out ts3b .outcome)"
assert_eq "[TS3] failed counts failed and not-built lines" "2" "$(_out ts3b .data.failed)"
F="$(_out ts3b '.data.failures | tostring')"
assert_contains "[TS3] a finding names the failing test" "$F" "drops"
assert_contains "[TS3] the finding carries its message" "$F" "expected 1, got 2"
assert_contains "[TS3] the finding is about the test's file" "$F" "a_test.py"
assert_contains "[TS3] a not-built test is a finding" "$F" "cannot import x"
assert_eq "[TS3] the files to re-run are the failing tests' files" '["a_test.py","c_test.py"]' "$(jq -c 'sort' "$ART/test-red-set.json" 2>/dev/null)"
R="$(_fx ts3c "$STD" "")"
_stage "$R" ts3c
assert_eq "[TS3] no result line at all → broken" "broken" "$(_out ts3c .outcome)"

# ── TS4: an unusable result → broken, quoting the line ───────────────────────
R="$(_fx ts4 "$STD" "passed a_test.py adds")"
_stage "$R" ts4
assert_eq "[TS4] a line not in the form → broken" "broken" "$(_out ts4 .outcome)"
assert_contains "[TS4] the reason quotes the line" "$(_out ts4 .reason)" "passed a_test.py adds"

R="$(_fx ts4b 'test:
  build: ""
  run: bash run.sh run
  run_some: bash run.sh some {files}
  results: cat results.out; exit 4' "passed${T}a_test.py${T}adds")"
_stage "$R" ts4b
assert_eq "[TS4] a results command that exits non-zero → broken, whatever it printed" "broken" "$(_out ts4b .outcome)"
assert_contains "[TS4] the reason says how it exited" "$(_out ts4b .reason)" "exited 4"

# ── TS5: the run's own exit code and output are never read ───────────────────
R="$(_fx ts5 "$STD" "passed${T}a_test.py${T}adds")"
RUN_RC=1 _stage "$R" ts5
assert_eq "[TS5] a run that exits 1 and prints 'Tests: 3 failed' passes on its result lines" "pass" "$(_out ts5 .outcome)"

# ── TS6: a re-run runs run_some with the failing tests' files ────────────────
R="$(_fx ts6 "$STD" "failed${T}t/a_test.py${T}drops")"
mkdir -p "$R/t"; : > "$R/t/a_test.py"; git -C "$R" add -A; git -C "$R" -c user.name=t -c user.email=t@t commit -qm t
printf '["t/a_test.py"]' > "$TEST_TEMP_DIR/red.json"
ZBUILD_TEST_RED_SET="$TEST_TEMP_DIR/red.json" _stage "$R" ts6
assert_contains "[TS6] the re-run is run_some with the failing test's file" "$(cat "$TEST_TEMP_DIR/ts6.log" 2>/dev/null)" "some t/a_test.py"

cleanup_test_env
print_test_results  # exits with $FAIL
