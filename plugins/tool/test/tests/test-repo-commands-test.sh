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
# #1208's outcome under ADR-078: the counts are the repository's own, never made up.
assert_eq "[#1208/SPEC-7a] passed is what the repository's results declare" "1" "$(_out ts3b .data.passed)"
assert_eq "[#1208/SPEC-7b] failed is what the repository's results command declares" "fail|2" "$(_out ts3b '.outcome + "|" + (.data.failed | tostring)')"
# TR4's outcome: what failed reaches the error channel the next stage reads.
_errs="$(cat "$ART/test-errors.log" 2>/dev/null)"
assert_contains "[TR4] the failing test's message reaches the error channel" "$_errs" "expected 1, got 2"
assert_contains "[TR4] ...and so does the not-built test's" "$_errs" "cannot import x"
assert_eq "[TS3] the files to re-run are the failing tests' files" '["a_test.py","c_test.py"]' "$(jq -c 'sort' "$ART/test-red-set.json" 2>/dev/null)"
R="$(_fx ts3c "$STD" "")"
_stage "$R" ts3c
assert_eq "[TS3] no result line at all → broken" "broken" "$(_out ts3c .outcome)"
assert_eq "[#1208/SPEC-7c] ...with no count made up" "null|null" "$(_out ts3c '(.data.passed | tostring) + "|" + (.data.failed | tostring)')"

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

# ── TS5: the run's output, and an exit code that is no stop, are never read ──
R="$(_fx ts5 "$STD" "passed${T}a_test.py${T}adds")"
RUN_RC=1 _stage "$R" ts5
assert_eq "[TS5] a run that exits 1 and prints 'Tests: 3 failed' passes on its result lines" "pass" "$(_out ts5 .outcome)"

# ── TS6: a re-run runs run_some with the failing tests' files ────────────────
R="$(_fx ts6 "$STD" "failed${T}t/a_test.py${T}drops")"
mkdir -p "$R/t"; : > "$R/t/a_test.py"; git -C "$R" add -A; git -C "$R" -c user.name=t -c user.email=t@t commit -qm t
printf '["t/a_test.py"]' > "$TEST_TEMP_DIR/red.json"
ZBUILD_TEST_RED_SET="$TEST_TEMP_DIR/red.json" _stage "$R" ts6
assert_contains "[TS6] the re-run is run_some with the failing test's file" "$(cat "$TEST_TEMP_DIR/ts6.log" 2>/dev/null)" "some t/a_test.py"

# ── TS7: the commands are the committed tree's ───────────────────────────────
R="$(_fx ts7 "$STD" "failed${T}t/a_test.py${T}drops")"
printf 'test:\n  build: ""\n  run: "true"\n  run_some: "true"\n  results: printf "passed\\tt.py\\tx\\n"\n' > "$R/.zbuild/config.yaml"
_stage "$R" ts7
assert_eq "[TS7] an uncommitted edit to the config decides nothing: the committed commands ran" "fail" "$(_out ts7 .outcome)"
assert_contains "[TS7] ...the committed run ran" "$(cat "$TEST_TEMP_DIR/ts7.log" 2>/dev/null)" "run"

# ── TS8: a run stopped by a signal, with no usable result, is interrupted ────
R="$(_fx ts8 'test:
  build: ""
  run: kill -TERM $$
  run_some: kill -TERM $$
  results: cat results.out' "")"
_stage "$R" ts8
assert_eq "[TS8] a run killed by TERM that left no result is interrupted, not broken" "interrupted" "$(_out ts8 .outcome)"
R="$(_fx ts8b 'test:
  build: ""
  run: exit 1
  run_some: exit 1
  results: cat results.out' "")"
_stage "$R" ts8b
assert_eq "[TS8] a run that exits 1 and left no result is broken" "broken" "$(_out ts8b .outcome)"

export ZBUILD_STAGE_SCRATCH="$TEST_TEMP_DIR/scratch-test"; mkdir -p "$ZBUILD_STAGE_SCRATCH"   # as the engine sets it at dispatch
# ── TS9 (#2888, ADR-069 §6): the suite's checks that are no test file ──────
# The stage names them from its own result lines (the lint is a test of the
# file that declares it, ADR-078 §3), for the acceptance check's put-back.
R="$(_fx ts9 "$STD" "passed${T}tests/a-test.sh${T}A"$'\n'"passed${T}package.json${T}lint"$'\n'"passed${T}tests/a-test.sh${T}B"$'\n')"
ZB_SUITE_CHECK_FILES=""; _test_run_inner "" "$R" "$ART/ts9.json" >/dev/null 2>&1 || true
assert_eq "[TS9] the stage names the suite's checks that are no test file, each once" "pass|package.json" "$(_out ts9 .outcome)|$ZB_SUITE_CHECK_FILES"
# A later round that runs only some test files (a red one, so no full run
# follows) still names the suite's checks: kept from its last full run.
mkdir -p "$R/tests"; printf 'true\n' > "$R/tests/a-test.sh"; printf '%s' "failed${T}tests/a-test.sh${T}A"$'\n'"passed${T}package.json${T}lint"$'\n' > "$R/canned.txt"
git -C "$R" add -A; git -C "$R" -c user.name=t -c user.email=t@t commit -qm red
_test_run_inner "" "$R" "$ART/ts9.json" >/dev/null 2>&1 || true   # a full run that fails: the stage writes its red set
printf '%s' "failed${T}tests/a-test.sh${T}A"$'\n' > "$R/canned.txt"; git -C "$R" -c user.name=t -c user.email=t@t commit -qam "red, lint not run"
ZB_SUITE_CHECK_FILES=""; ZBUILD_TEST_RED_SET="$ART/test-red-set.json" _test_run_inner "" "$R" "$ART/ts9.json" >/dev/null 2>&1 || true
assert_eq "[TS9] a round that ran only some test files names the checks of its last full run" "fail|package.json" "$(_out ts9 .outcome)|$ZB_SUITE_CHECK_FILES"
assert_eq "[TS9] ...kept in the stage's scratch folder, never among its outputs (ADR-058 §2 §3)" "no" "$([[ -e "$ART/test-suite-checks.txt" ]] && echo yes || echo no)"

cleanup_test_env
print_test_results  # exits with $FAIL
