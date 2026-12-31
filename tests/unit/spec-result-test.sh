#!/usr/bin/env bash
# tests/unit/spec-result-test.sh — a SPEC's result comes from the repository's
# result lines (ADR-078 §5): test-author's run on the old code, the acceptance
# check's run on the old and new code, and its put-back check run the SPECs'
# files with `run_some`, then `results`, and never read a test's own output.
#
# The fixture repository's runner prints, for each test file, the result lines
# that file lists for the code it finds (impl.txt: old or new) — and prints a ✓
# for every one of them, which no check may read. It exits 1 when a test
# failed, as a runner does.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-spec-result}" ZBUILD_STAGE_TRY=1
unset ZBUILD_ISSUE
# shellcheck source=../../plugins/agent/test-author/plugin.sh
source "$REPO_ROOT/plugins/agent/test-author/plugin.sh"
# shellcheck source=../../scripts/lib/acceptance-reachability.sh
source "$REPO_ROOT/scripts/lib/acceptance-reachability.sh"

print_test_header "a SPEC's result comes from the repository's result lines (ADR-078 §5)"
setup_test_env "spec-result"

# _repo <name> <run_some> <results> — a repository on main with impl.txt "old"
# and its test commands; branch `work` sets impl.txt to "new".
_repo() {
    local r; r="$(setup_git_temp_repo "$1")"
    (
        cd "$r" || exit 1
        mkdir -p .zbuild tests
        printf 'test:\n  build: ""\n  run: %s\n  run_some: %s\n  results: %s\n' "$2" "$2" "$3" > .zbuild/config.yaml
        cat > .zbuild/run.sh <<'EOF'
#!/usr/bin/env bash
# For each file: the lines it lists for the code impl.txt holds, as result lines.
s="$(cat impl.txt)"; : > .zbuild/.results
for f in "$@"; do
    while IFS=$'\t' read -r st status id; do
        [[ "$st" == "$s" ]] || continue
        printf '%s\t%s\t%s\n' "$status" "$f" "$id" >> .zbuild/.results
        printf '  ✓ %s\n' "$id"
    done < "$f"
done
# A test that failed makes the run exit 1, as a runner's does.
grep -qE $'^(failed|not-built)\t' .zbuild/.results && exit 1
exit 0
EOF
        printf 'old\n' > impl.txt
        git add -A && git commit -q -m commands && git checkout -q -b work
        printf 'new\n' > impl.txt
    ) >/dev/null 2>&1
    printf '%s' "$r"
}
# _lines <state> <status> <id> ... — a test file's table: one line per triple.
_lines() { while (( $# >= 3 )); do printf '%s\t%s\t%s\n' "$1" "$2" "$3"; shift 3; done; }

RS='bash .zbuild/run.sh {files}'
RES='cat .zbuild/.results'

# ── SR1: the result of one SPEC, from lines ──────────────────────────────────
L="$TEST_TEMP_DIR/sr1.lines"
{
    printf 'passed\ttests/a\t[X-1] holds\nfailed\ttests/a\t[X-1] also holds\n'
    printf 'passed\ttests/a\t[X-2] holds\nnot-built\ttests/b\t[X-2]\n'
    printf 'passed\ttests/a\t[X-3] one\npassed\ttests/b\t[X-3] two\n'
    printf 'skipped\ttests/a\t[X-4] one\n'
    printf 'passed\ttests/a\t[X-5] one\nskipped\ttests/a\t[X-5] two\n'
    printf 'passed\ttests/a\t[X-60] other\n'
    printf 'failed\ttests/a\t[X-7] here\npassed\ttests/b\t[X-7] there\n'
} > "$L"
_res() { local v=""; acceptance_spec_result_v v "$L" "$@"; printf '%s' "$v"; }
assert_eq "[SR1] any failed test fails the SPEC" "failed" "$(_res X-1)"
assert_eq "[SR1] a not-built test fails it" "failed" "$(_res X-2)"
assert_eq "[SR1] tests that all passed pass it" "passed" "$(_res X-3)"
assert_eq "[SR1] tests that were all skipped are no result: skipped" "skipped" "$(_res X-4)"
assert_eq "[SR1] a passed and a skipped test are not all passed: skipped" "skipped" "$(_res X-5)"
assert_eq "[SR1] no test holds its marker: untested ([X-6] is not in [X-60])" "untested" "$(_res X-6)"
assert_eq "[SR1] one file's lines only, when a file is given" "passed" "$(_res X-7 tests/b)"
_I="$(zb_test_issue)"; export ZBUILD_ISSUE="$_I"
printf 'failed\ttests/a\tTestI%s_X_8_holds\npassed\ttests/a\t[#%s/X-9] holds\npassed\ttests/a\t[X-10] bare\npassed\ttests/a\tTestI%s_X_11_x\n' "$_I" "$_I" "$_I" > "$L"
assert_eq "[SR1] under an issue, I<issue>_<id with - as _>_ marks a test" "failed" "$(_res X-8)"
assert_eq "[SR1] ...and so does [#<issue>/<id>]" "passed" "$(_res X-9)"
assert_eq "[SR1] ...and a bare [<id>] does not" "untested" "$(_res X-10)"
assert_eq "[SR1] ...nor another id's marker (X_1 is not X_11)" "untested" "$(_res X-1)"
unset ZBUILD_ISSUE

# ── SR2: the acceptance check's run on the old and new code ──────────────────
A="$(_repo sr2 "$RS" "$RES")"
_lines old failed '[DSSRES-1] it works'   new passed '[DSSRES-1] it works' \
       old passed '[DSSRES-2] always'     new passed '[DSSRES-2] always' \
       old skipped '[DSSRES-3] skipped'   new passed '[DSSRES-3] skipped' \
       old failed '[DSSRES-4] at head'    new not-built '[DSSRES-4] at head' \
       old failed '[DSSRES-6] new skip'   new skipped '[DSSRES-6] new skip' > "$A/tests/sr-test.txt"
printf '# [DSSRES-5] the runner prints no line for it\n' >> "$A/tests/sr-test.txt"
( cd "$A" && git add -A && git commit -q -m work ) >/dev/null 2>&1
DM="$(zb_test_design_specs "$TEST_TEMP_DIR/d2" "SRES|code|it works" "SRES|code|always" "SRES|code|skipped" \
    "SRES|code|at head" "SRES|code|unnamed" "SRES|code|new skip")"
OUT="$(acceptance_negctl_check "$DM" "$A" 2>/dev/null)"
assert_contains "[SR2] failed on the old code, passed on the new: a control" "$OUT" "NEGCTL PASS DSSRES-1"
assert_contains "[SR2] passed on the old code: tautology, though nothing printed ✗" "$OUT" "NEGCTL FAIL DSSRES-2 tautology"
assert_contains "[SR2] skipped on the old code: no result there, saying skipped" "$OUT" "NEGCTL FAIL DSSRES-3 no_result_at_base skipped"
assert_contains "[SR2] not-built on the new code: not passing at head" "$OUT" "NEGCTL FAIL DSSRES-4 not_passing_at_head"
assert_contains "[SR2] no line names it: no result, saying untested" "$OUT" "NEGCTL FAIL DSSRES-5 no_result_at_base untested"
assert_contains "[SR2] skipped on the new code: no result there" "$OUT" "NEGCTL FAIL DSSRES-6 no_result_at_head skipped"

# ── SR3: the put-back check ──────────────────────────────────────────────────
B="$(_repo sr3 "$RS" "$RES")"
_lines old failed '[DSSRES-1] it works' new passed '[DSSRES-1] it works' > "$B/tests/sr-test.txt"
( cd "$B" && printf 'x\n' > other.txt && git add -A && git commit -q -m work ) >/dev/null 2>&1
DM3="$(zb_test_design_specs "$TEST_TEMP_DIR/d3" "SRES|code|it works")"
OUT="$(acceptance_reachability_check "$DM3" "$B" 2>/dev/null)"
assert_contains "[SR3] putting impl.txt back fails the SPEC: the change is tested" "$OUT" "REACHABILITY PASS change impl.txt"
assert_contains "[SR3] putting other.txt back changes no result: untested" "$OUT" "REACHABILITY FAIL untested_change other.txt"

B2="$(_repo sr3b "$RS" "$RES")"
_lines old failed '[DSSRES-1] it works' new skipped '[DSSRES-1] it works' > "$B2/tests/sr-test.txt"
( cd "$B2" && git add -A && git commit -q -m work ) >/dev/null 2>&1
OUT="$(acceptance_reachability_check "$DM3" "$B2" 2>/dev/null)"
assert_contains "[SR3] no test passes on the new code: putting it back could not be checked" "$OUT" "REACHABILITY FAIL no_result impl.txt"
assert_eq "[SR3] ...never that every test still passed" "" "$(grep 'untested_change' <<< "$OUT" || true)"
B3="$(_repo sr3c "$RS" "grep -q new impl.txt && echo not a result line || cat .zbuild/.results")"
_lines old failed '[DSSRES-1] it works' new passed '[DSSRES-1] it works' > "$B3/tests/sr-test.txt"
( cd "$B3" && git add -A && git commit -q -m work ) >/dev/null 2>&1
OUT="$(acceptance_reachability_check "$DM3" "$B3" 2>/dev/null)"
assert_contains "[SR3] a result unusable on the new code is said of the new code" "$OUT" "REACHABILITY ERROR results_unusable on the new code:"

# ── SR4: test-author's run on the old code ───────────────────────────────────
C="$(_repo sr4 "$RS" "$RES")"
( cd "$C" && git add -A && git commit -q -m work ) >/dev/null 2>&1
_lines old failed '[DSSRES-1] it works' \
       old passed '[DSSRES-2] always' \
       old skipped '[DSSRES-3] skipped' > "$C/tests/sr-test.txt"
printf '# [DSSRES-4] the runner prints no line for it\n' >> "$C/tests/sr-test.txt"
DM4="$(zb_test_design_specs "$TEST_TEMP_DIR/d4" "SRES|code|it works" "SRES|code|always" "SRES|code|skipped" "SRES|code|unnamed")"
export ZBUILD_REPO_ROOT="$C"; _ta_before_run "$DM4" "$C" ""; unset ZBUILD_REPO_ROOT
F="$(printf '%s\n' "${_TA_BEFORE_FINDINGS[@]}")"
assert_eq "[SR4] a test that fails on the old code is no finding" "0" "$(grep -c '^DSSRES-1:' <<< "$F")"
assert_contains "[SR4] one that passes there is" "$F" "DSSRES-2: tests/sr-test.txt passes on the code from before this change"
assert_contains "[SR4] one skipped there is no result, saying so" "$F" "DSSRES-3: tests/sr-test.txt gave no result for it on the code from before this change — its tests were skipped"
assert_contains "[SR4] one no line names is no result, saying so" "$F" "DSSRES-4: tests/sr-test.txt gave no result for it on the code from before this change — no test's id holds [DSSRES-4]"

# ── SR5: a run stopped before its end is not measured ────────────────────────
D="$(_repo sr5 "bash -c 'kill -TERM \$\$' {files}" "$RES")"
_lines old failed '[DSSRES-1] it works' new passed '[DSSRES-1] it works' > "$D/tests/sr-test.txt"
( cd "$D" && git add -A && git commit -q -m work ) >/dev/null 2>&1
DM5="$(zb_test_design_specs "$TEST_TEMP_DIR/d5" "SRES|code|it works")"
OUT="$(acceptance_negctl_check "$DM5" "$D" 2>/dev/null)"
assert_contains "[SR5] a run that was stopped is interrupted, never a result" "$OUT" "NEGCTL ERROR interrupted:DSSRES-1"
# A run stopped after its runner wrote some lines: a failed test is a result,
# since nothing after it can undo it. Anything else may be cut short — a passed
# line from a file stopped before its next test, a skipped or not-built one, or
# no line at all — so the SPEC is interrupted.
G="$(_repo sr5b "bash .zbuild/run.sh {files}; kill -TERM \$\$" "$RES")"
_lines old failed '[DSSRES-1] it works' new failed '[DSSRES-1] it works' \
       old failed '[DSSRES-2] at head' new passed '[DSSRES-2] at head' new not-built '[DSSRES-2] at head' \
       old failed '[DSSRES-4] half run' new passed '[DSSRES-4] half run' \
       old skipped '[DSSRES-5] skipped' new skipped '[DSSRES-5] skipped' > "$G/tests/sr-test.txt"
printf '# [DSSRES-3] the runner prints no line for it\n' >> "$G/tests/sr-test.txt"
( cd "$G" && git add -A && git commit -q -m work ) >/dev/null 2>&1
DM5B="$(zb_test_design_specs "$TEST_TEMP_DIR/d5b" "SRES|code|it works" "SRES|code|at head" "SRES|code|unnamed" "SRES|code|half run" "SRES|code|skipped")"
OUT="$(acceptance_negctl_check "$DM5B" "$G" 2>/dev/null)"
assert_contains "[SR5] a stopped run's failed test is a result: failing on the new code" "$OUT" "NEGCTL FAIL DSSRES-1 not_passing_at_head"
assert_contains "[SR5] ...a SPEC with a passed and a not-built test is interrupted" "$OUT" "NEGCTL ERROR interrupted:DSSRES-2"
assert_contains "[SR5] ...and one no line names" "$OUT" "NEGCTL ERROR interrupted:DSSRES-3"
assert_contains "[SR5] ...and one whose tests only passed: the stop may have cut the rest" "$OUT" "NEGCTL ERROR interrupted:DSSRES-4"
assert_contains "[SR5] ...and one whose tests were skipped" "$OUT" "NEGCTL ERROR interrupted:DSSRES-5"
OUT="$(acceptance_reachability_check "$DM5B" "$G" 2>/dev/null)"
assert_contains "[SR5] the put-back check reads a stopped run's failed test too" "$OUT" "REACHABILITY FAIL not_passing_at_head impl.txt"
# One side stopped and the other finished: what the finished side decides stands.
G2="$(_repo sr5d "grep -q old impl.txt && kill -TERM \$\$; bash .zbuild/run.sh {files}" "$RES")"
_lines new failed '[DSSRES-1] it works' > "$G2/tests/sr-test.txt"
( cd "$G2" && git add -A && git commit -q -m work ) >/dev/null 2>&1
OUT="$(acceptance_negctl_check "$DM5" "$G2" 2>/dev/null)"
assert_contains "[SR5] the old code's run stopped, the new code's failed: failing on the new code" "$OUT" "NEGCTL FAIL DSSRES-1 not_passing_at_head"
G3="$(_repo sr5e "grep -q new impl.txt && kill -TERM \$\$; bash .zbuild/run.sh {files}" "$RES")"
_lines old passed '[DSSRES-1] it works' > "$G3/tests/sr-test.txt"
( cd "$G3" && git add -A && git commit -q -m work ) >/dev/null 2>&1
OUT="$(acceptance_negctl_check "$DM5" "$G3" 2>/dev/null)"
assert_contains "[SR5] the old code's run passed, the new code's stopped: a tautology" "$OUT" "NEGCTL FAIL DSSRES-1 tautology"
H="$(_repo sr5c "bash .zbuild/run.sh {files}; kill -TERM \$\$" "$RES")"
( cd "$H" && git add -A && git commit -q -m work ) >/dev/null 2>&1
_lines old failed '[DSSRES-1] it works' old passed '[DSSRES-4] half run' > "$H/tests/sr-test.txt"
printf '# [DSSRES-3] the runner prints no line for it\n' >> "$H/tests/sr-test.txt"
export ZBUILD_REPO_ROOT="$H"; _ta_before_run "$DM5B" "$H" ""; unset ZBUILD_REPO_ROOT
F="$(printf '%s\n' "${_TA_BEFORE_FINDINGS[@]}")"
assert_eq "[SR5] test-author reads a stopped run's lines: a test failing there is no finding" "0" "$(grep -c '^DSSRES-1:' <<< "$F")"
assert_eq "[SR5] ...nor is the run called unusable" "0" "$(grep -c 'gave no usable result' <<< "$F")"
assert_contains "[SR5] ...one it left unmeasured is a finding saying the run was stopped" "$F" \
    "DSSRES-3: tests/sr-test.txt gave no result for it on the code from before this change — the run was stopped before its end"
assert_contains "[SR5] ...and so is one whose test only passed before the stop" "$F" \
    "DSSRES-4: tests/sr-test.txt gave no result for it on the code from before this change — the run was stopped before its end"

# ── SR6: a result the check cannot use, or commands it cannot use ────────────
E="$(_repo sr6 "$RS" "echo not a result line")"
_lines old failed '[DSSRES-1] it works' new passed '[DSSRES-1] it works' > "$E/tests/sr-test.txt"
( cd "$E" && git add -A && git commit -q -m work ) >/dev/null 2>&1
OUT="$(acceptance_negctl_check "$DM5" "$E" 2>/dev/null)"
assert_contains "[SR6] an unusable result is said, quoting the line" "$OUT" "NEGCTL ERROR results_unusable"
assert_contains "[SR6] ...quoting the line" "$OUT" "not a result line"
assert_contains "[SR6] ...of the old code's run" "$OUT" "NEGCTL ERROR results_unusable on the code from before this change:"
assert_contains "[SR6] ...and of the new code's, in the same pass" "$OUT" "NEGCTL ERROR results_unusable on the new code:"
( cd "$E" && printf 'test:\n  build: ""\n' > .zbuild/config.yaml && git commit -qam nocmds ) >/dev/null 2>&1
OUT="$(acceptance_negctl_check "$DM5" "$E" 2>/dev/null)"
assert_contains "[SR6] commands not declared are said, naming the keys" "$OUT" "NEGCTL ERROR test_commands_unusable"
OUT="$(acceptance_reachability_check "$DM5" "$E" 2>/dev/null)"
assert_contains "[SR6] ...by the put-back check too" "$OUT" "REACHABILITY ERROR test_commands_unusable"

( cd "$C" && printf 'test:\n  build: ""\n' > .zbuild/config.yaml && git commit -qam nocmds ) >/dev/null 2>&1
export ZBUILD_REPO_ROOT="$C"; _ta_before_run "$DM4" "$C" ""; unset ZBUILD_REPO_ROOT
F="$(printf '%s\n' "${_TA_BEFORE_FINDINGS[@]}")"
assert_contains "[SR6] test-author says commands it cannot use of each file" "$F" \
    "tests/sr-test.txt was not run: .zbuild/config.yaml: test: needs run, run_some, results"
assert_contains "[SR6] ...and a result it cannot use" "$(
    cd "$C" && printf 'test:\n  build: ""\n  run: %s\n  run_some: %s\n  results: echo not a result line\n' "$RS" "$RS" > .zbuild/config.yaml \
        && git commit -qam cmds >/dev/null 2>&1
    export ZBUILD_REPO_ROOT="$C"; _ta_before_run "$DM4" "$C" ""; printf '%s\n' "${_TA_BEFORE_FINDINGS[@]}")" \
    "tests/sr-test.txt gave no usable result on the code from before this change: "
assert_contains "[SR6] ...quoting the line it could not read" "$(
    export ZBUILD_REPO_ROOT="$C"; _ta_before_run "$DM4" "$C" ""; printf '%s\n' "${_TA_BEFORE_FINDINGS[@]}")" \
    "not a result line"

# ── SR8: one run's time limit is its files' limits added up ──────────────────
assert_eq "[SR8] two files with no measured time: twice the stage's limit" "120" \
    "$(ZBUILD_NEGCTL_TIMING_LOG="" _acceptance_files_timeout 60 tests/a-test.sh tests/b-test.sh)"
# The acceptance check runs its files under that sum, on the engine's timer: the
# run command (outside the repo, so the old code has it too) waits for each new
# arming of the `acceptance` limit and logs it.
T8="$TEST_TEMP_DIR/sr8-timers"; mkdir -p "$T8"; TLOG="$TEST_TEMP_DIR/tlog"; : > "$TLOG"
S8="$(_repo sr8 "bash $TEST_TEMP_DIR/sr8.sh {files}" "$RES")"
cat > "$TEST_TEMP_DIR/sr8.sh" <<EOF
for _i in {1..400}; do a="\$(cat "$T8/acceptance.armed" 2>/dev/null)"; [[ -n "\$a" ]] && ! grep -qxF "\$a" "$TLOG" && break; sleep 0.05; done
printf '%s\n' "\$a" >> "$TLOG"
exec bash .zbuild/run.sh "\$@"
EOF
_lines old failed '[DSSRES-1] it works' new passed '[DSSRES-1] it works' > "$S8/tests/sr-test.txt"
_lines old failed '[DSSRES-1] it works' new passed '[DSSRES-1] it works' > "$S8/tests/sr2-test.txt"
( cd "$S8" && git add -A && git commit -q -m work ) >/dev/null 2>&1
DM8="$(zb_test_design_specs "$TEST_TEMP_DIR/d8" "SRES|code|it works")"
( _ZB_TEST_TIMER_DIR="$T8" ZBUILD_NEGCTL_TIMEOUT=70 ZBUILD_NEGCTL_KILL_GRACE=60 ZBUILD_NEGCTL_TIMING_LOG="" \
    acceptance_negctl_check "$DM8" "$S8" ) >/dev/null 2>&1
assert_eq "[SR8] the acceptance check runs its two files under 70 + 70 s, on each side" "2" "$(grep -c ' 140$' "$TLOG")"

# ── SR7: the acceptance check, as the test stage runs it ─────────────────────
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
# _gate <repo> <design> — the gate on <repo>: RESULT, its result file.
_gate() {
    local st="$TEST_TEMP_DIR/gate-${1##*/}"
    mkdir -p "$st/artifacts" "$st/events"
    cp "$2" "$st/artifacts/design-output.json"
    zb_test_stage_index "$st/stage-inputs.json" "$st/artifacts"
    (
        export ZBUILD_EVENTS_DIR="$st/events" ZBUILD_EVENTS_JSONL="$st/events/events.jsonl" ZBUILD_STAGE_INPUTS="$st/stage-inputs.json"
        cd "$1" || exit 99
        # shellcheck disable=SC1090
        source "$REPO_ROOT/plugins/tool/test/plugin.sh"
        acceptance_gate_run acceptance-gate "$st/pipeline-state.json"
    ) >/dev/null 2>&1
    RESULT="$(cat "$st/artifacts/acceptance-gate-result.json" 2>/dev/null || echo '{}')"
}
_gate "$E" "$DM5"
assert_eq "[SR7] commands it cannot use: the check is broken" "broken" "$(jq -r .outcome <<< "$RESULT")"
assert_contains "[SR7] ...its reason naming the keys not declared" "$(jq -r .reason <<< "$RESULT")" "test: needs run, run_some, results"
( cd "$E" && printf 'test:\n  build: ""\n  run: %s\n  run_some: %s\n  results: echo not a result line\n' "$RS" "$RS" > .zbuild/config.yaml && git commit -qam cmds ) >/dev/null 2>&1
_gate "$E" "$DM5"
assert_eq "[SR7] a result it cannot use: broken" "broken" "$(jq -r .outcome <<< "$RESULT")"
assert_contains "[SR7] ...its reason quoting the line" "$(jq -r .reason <<< "$RESULT")" "not a result line"
_gate "$A" "$DM"
assert_contains "[SR7] no result on the old code is a finding saying which" "$(jq -r .reason <<< "$RESULT")" \
    "DSSRES-3: its tests were skipped on the code from before this change"
assert_contains "[SR7] ...and so is no test at all" "$(jq -r .reason <<< "$RESULT")" \
    "DSSRES-5: no test's result names it on the code from before this change"
assert_contains "[SR7] ...and on the new code" "$(jq -r .reason <<< "$RESULT")" \
    "DSSRES-6: its tests were skipped on the new code"

_gate "$B2" "$DM3"
assert_eq "[SR7] a file that could not be put back for want of a passing test: fail, for the test's author" "fail recoverable" \
    "$(jq -r '"\(.outcome) \(.severity)"' <<< "$RESULT")"
assert_contains "[SR7] ...its reason says why it could not be checked" "$(jq -r .reason <<< "$RESULT")" \
    "putting impl.txt back could not be checked: no requirement's test passed on the new code"

cleanup_test_env
print_test_results  # exits with $FAIL
