#!/usr/bin/env bash
# tests/integration/test-checks-own-run-test.sh — test checks its own run
# (#2372, ADR-069, ADR-068).
#
# Why: a check that reads one stage's output belongs to that stage. test runs
# the suite, then the checks that were the shape-floor and acceptance-gate
# stages, and checks that the assertion files are the ones their author wrote
# (was assertion-integrity). test has no model to go back to: it fails with
# every failure as one of its records (#2677), and the build loop goes round.
#
# R1 [change] an assertion file changed since it was fingerprinted: test fails,
#             naming the file
# R2 [guard]  unchanged since fingerprinted: no finding from that check
# R3 [change] no earlier output carries fingerprints: a warning, never a failure
# R4 [change] the acceptance check runs inside test: an untagged requirement
#             fails test; the finding is one of test's records (#2677), not a
#             list in the check's result, and test's reason names the check
# R6 [change] test-author's Records shows the acceptance check's finding
#             that a requirement has no tagged assertion, once; design's and
#             build's do not (#2569: a test must fix it; #2677: it says so)
# R8 [change] a failing check, in one of the design's test files or not, is
#             one of test's records, and no output by topic holds it (#2677)
# R9 [change] (#2677) a records file test cannot use fails the run as
#             terminal: the setup's to fix, never a round for build; records
#             that cannot be written (rc 3) fail it, saying why
# R10 [change] the check's quick part runs before the suite: a requirement
#             no test carries the label of fails test with no suite run and
#             none of the check's runs of the tests; with every label there,
#             the suite runs
# R11 [change] the check reads the new code's results from the suite: with
#             the suite run on the same commit, the check runs no test in the
#             repository itself, only on the code from before the change
# R12 [change] a try on the commit a suite passed on reuses that suite: it
#             does not run again; a new commit, or a suite that failed, runs it
# R15 [change] a retry narrowed to some files hands the check their results:
#             the check runs none of them again in the repository
# R16 [change] the suite's results are refused for a copy at another commit
#             with no process
# R14 [change] a retry narrowed to some files closes the finding of a file it
#             saw pass, through the test stage itself (ADR-069 §6)
# R17 [change] the suite's results, kept for the next try, are kept where a
#     run's upload leaves out (a scratch folder): a secret a failing test
#     prints gains no copy there (ADR-004 §6)
# R18 [change] the check's later runs of the same files read the first one's
#     result: the suite's lines are read once, not once per target (ADR-065)
# R13 [change] a try says it ran out of time until it finishes: while its
#             suite runs (where a stop at the limit lands) its result reads
#             "ran out of time", with its records, and no earlier check's
#             result is left for a reader
# R5 [change] shape-floor, acceptance-gate and assertion-integrity are no
#             longer stages; test declares the checks' outputs
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "test checks its own run (#2372)"
setup_test_env "test-checks-own-run"

# shellcheck source=../../plugins/tool/test/plugin.sh
export ZBUILD_CURRENT_STAGE=test   # the stage its code runs as (ADR-054)
source "$REPO_ROOT/plugins/tool/test/plugin.sh"
export ZBUILD_TEST_FRAMEWORK=0

# _run <name> <design's reply (its records, #2678) or ""> <fingerprint json or "">
_run() {
    local d="$TEST_TEMP_DIR/$1"; R="$d/repo"; S="$d/state"; A="$S/artifacts"
    mkdir -p "$A" "$R/tests" "$R/.zbuild"
    # The repository's test commands (ADR-078 §1): the result lines R_LINES,
    # by default one passed test.
    # Each command leaves a mark beside the repository, so a case can tell which ran.
    printf 'test:\n  build: ""\n  run: "echo run >> %s/suite-runs; touch %s/suite-ran; exit %s"\n  run_some: "pwd -P >> %s/some-dirs; touch %s/some-ran"\n  results: cat .res\n' "$d" "$d" "${R_RUN_RC:-0}" "$d" "$d" > "$R/.zbuild/config.yaml"
    printf '%s\n' "${R_LINES:-$'passed\ttests/a-test.sh\tx'}" > "$R/.res"
    ( cd "$R" && git init -q -b main . && git config user.email t@e.st && git config user.name t \
        && git add -A && git commit -q -m seed \
        && git checkout -q -b zbuild/issue-1 && printf 'echo hi\n' > app.sh \
        && printf '%s\n' "${A_TEST_BODY:-assert_eq \"x\" 1 1}" > tests/a-test.sh \
        && { [[ -z "${EXTRA_TEST_FILE:-}" ]] || printf 'echo x\n' > "$EXTRA_TEST_FILE"; } \
        && git add -A && git commit -q -m change ) >/dev/null 2>&1
    # #2517: the design's test file is written on the issue's branch, as test-author does.
    printf '{"schema_version":1}' > "$S/pipeline-state.json"
    git -C "$R" diff main HEAD > "$A/diff.patch"
    # Build's change record for the diff, as a run has before test: what test's
    # findings are about (audit D5/F22).
    zb_test_change_record "$A" > /dev/null
    local idx="$S/stage-inputs.json"; local -a ins=()
    if [[ -n "$2" ]]; then
        ZBUILD_RUN_ID="own-$1" ZBUILD_STAGE_TRY=1 zb_test_design "$A" "$2" > /dev/null
        ins+=("design_records=$A/design-output.json")
    fi
    if [[ -n "$3" ]]; then printf '%s' "$3" > "$A/test-author-output.json"; ins+=("test_author_result=$A/test-author-output.json"); fi
    zb_test_stage_index "$idx" ${ins[@]+"${ins[@]}"}
    export ZBUILD_REPO_ROOT="$R" ZBUILD_STAGE_INPUTS="$idx" ZBUILD_ARTIFACT_DIR="$A"
    export ZBUILD_EVENTS_JSONL="$d/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
    ( cd "$R" && test_run test "$S/pipeline-state.json" ) >/dev/null 2>&1
    OUTCOME="$(jq -r '.outcome // "MISSING"' "$A/test-output.json" 2>/dev/null || echo MISSING)"
    FINDINGS="$(jq -r '.records[]? | select(.state == "open") | "\(.text)\(if (.fields.failure // "") != "" then " — \(.fields.failure)" else "" end)"' "$A/test-output.json" 2>/dev/null || true)"
}
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
APP_DESIGN=$'DSAPPH: proposed — the app says hi\ntype: spec\ntag: code\nrequirements: RQAPPH-1\nparts: When: the app runs\nparts: Then: it says hi\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
_fp() {   # _fp <hash> — an earlier output carrying a fingerprint of tests/a-test.sh
    jq -nc --arg h "$1" '{output: 1, outcome:"pass", reason:"x", data:{testfiles:{"tests/a-test.sh":$h}}}'
}

# ── R1 / R2 ──────────────────────────────────────────────────────────────────
_run r1 "" "$(_fp 0000000000000000000000000000000000000000)"
assert_eq "[R1] a changed assertion file fails test" "fail" "$OUTCOME"
assert_contains "[R1] ...naming the file" "$FINDINGS" "tests/a-test.sh"
_h="$(git -C "$R" hash-object tests/a-test.sh)"
# #2677: in R1's folder, its fingerprint now right, R1's record closes.
_fp "$_h" > "$TEST_TEMP_DIR/r1/state/artifacts/test-author-output.json"
( cd "$TEST_TEMP_DIR/r1/repo" && ZBUILD_REPO_ROOT="$TEST_TEMP_DIR/r1/repo" ZBUILD_ARTIFACT_DIR="$TEST_TEMP_DIR/r1/state/artifacts" \
    ZBUILD_STAGE_INPUTS="$TEST_TEMP_DIR/r1/state/stage-inputs.json" test_run test "$TEST_TEMP_DIR/r1/state/pipeline-state.json" ) >/dev/null 2>&1
assert_eq "[R2] the file checked again and unchanged closes its record (#2677)" "closed" \
    "$(jq -r '[.records[] | select(.fields.check == "an assertion file changed after its tests were written")][0].state' "$TEST_TEMP_DIR/r1/state/artifacts/test-output.json")"
_run r2 "" "$(_fp "$_h")"
assert_eq "[R2] unchanged since fingerprinted: no finding about it" "0" "$(grep -c 'tests/a-test.sh' <<< "$FINDINGS" || true)"
assert_eq "[R2] ...and test passes" "pass" "$OUTCOME"

# ── R3 ───────────────────────────────────────────────────────────────────────
_run r3 "" ""
assert_eq "[R3] no fingerprints: test still passes" "pass" "$OUTCOME"
assert_contains "[R3] ...with a warning that the assertions were not checked" \
    "$(cat "$A/test-failures-summary.md" 2>/dev/null)" "not fingerprinted"
assert_contains "[R3] ...and an event saying so" "$(cat "$ZBUILD_EVENTS_JSONL")" '"test.assertions.unchecked"'

# ── R10 ──────────────────────────────────────────────────────────────────────
# One requirement a test carries the label of, one none does: the check's
# slow part would run the tests of the first.
A_TEST_BODY="assert_eq \"$(acceptance_spec_tag DSAPPH-1) hi\" 1 1"
_run quick "$APP_DESIGN"$'\n\nDSAPPB: proposed — the app says bye\ntype: spec\ntag: code\nrequirements: RQAPPH-1\nparts: When: the app runs\nparts: Then: it says bye' ""
unset A_TEST_BODY
assert_eq "[R10] an untagged requirement fails test" "fail" "$OUTCOME"
assert_contains "[R10] ...naming it" "$FINDINGS" "DSAPPB-1: untagged spec"
assert_file_not_exists "[R10] ...with no suite run" "$TEST_TEMP_DIR/quick/suite-ran"
assert_file_not_exists "[R10] ...nor any of the check's runs of the tests" "$TEST_TEMP_DIR/quick/some-ran"
assert_eq "[R10] ...and no record is answered as if the suite had run" "" \
    "$(jq -r '.answers[]? | select((.text // "") | test("suite ran to its end")) | .id' "$A/test-output.json" 2>/dev/null)"
printf '["tests/a-test.sh"]' > "$A/test-red-set.json"
( cd "$R" && test_run test "$S/pipeline-state.json" ) >/dev/null 2>&1
assert_file_exists "[R10] ...and the files still failing are kept for the next try" "$A/test-red-set.json"

# ── R11 ──────────────────────────────────────────────────────────────────────
A_TEST_BODY="assert_eq \"$(acceptance_spec_tag DSAPPH-1) hi\" 1 1"
R_LINES=$'passed\ttests/a-test.sh\t[#1/DSAPPH-1] hi'
_run reuse "$APP_DESIGN" ""
unset A_TEST_BODY R_LINES
_R11_REPO="$(cd "$R" && pwd -P)"
assert_file_exists "[R11] (setup) the check ran the tests on the code from before the change" "$TEST_TEMP_DIR/reuse/some-dirs"
if grep -qxF -- "$_R11_REPO" "$TEST_TEMP_DIR/reuse/some-dirs" 2>/dev/null; then
    assert_fail "[R11] the check runs no test in the repository itself: the suite's results are read" "$(cat "$TEST_TEMP_DIR/reuse/some-dirs")"
else
    assert_pass "[R11] the check runs no test in the repository itself: the suite's results are read"
fi

# ── R16 ──────────────────────────────────────────────────────────────────────
# The check's run of the tests on the code from before the change (a copy at
# another commit) cannot use the suite's results: it is told so with no process.
_R16_OLD="$TEST_TEMP_DIR/r16-old"; git -C "$R" worktree add -q --detach "$_R16_OLD" main >/dev/null 2>&1
pushd "$R" >/dev/null && test_run test "$S/pipeline-state.json" >/dev/null 2>&1; popd >/dev/null || true
_R16_BIN="$TEST_TEMP_DIR/r16-bin"; mkdir -p "$_R16_BIN"; : > "$TEST_TEMP_DIR/r16-git.log"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> %q\nexec %q "$@"\n' "$TEST_TEMP_DIR/r16-git.log" "$(command -v git)" > "$_R16_BIN/git"; chmod +x "$_R16_BIN/git"
_r16_rc=0; ( PATH="$_R16_BIN:$PATH"; _acceptance_suite_lines "$_R16_OLD" "$TEST_TEMP_DIR/r16.out" tests/a-test.sh ) || _r16_rc=$?
assert_eq "[R16] (setup) the suite's results do not stand for the code from before the change" "1" "$_r16_rc"
assert_eq "[R16] ...which is told with no git process" "" "$(cat "$TEST_TEMP_DIR/r16-git.log")"

# ── R18 ──────────────────────────────────────────────────────────────────────
(
    ZB_SUITE_LINES="$TEST_TEMP_DIR/r18.lines"; zb_branch_commit_v ZB_SUITE_COMMIT "$R"
    _ACCEPTANCE_RUN_CACHE_DIR="$TEST_TEMP_DIR/r18.memo"; mkdir -p "$_ACCEPTANCE_RUN_CACHE_DIR"
    printf 'passed\ttests/a-test.sh\tx\n' > "$ZB_SUITE_LINES"
    acceptance_spec_run "$R" "$TEST_TEMP_DIR/r18.a" /dev/null 60 tests/a-test.sh
    printf 'failed\ttests/a-test.sh\tx\n' > "$ZB_SUITE_LINES"
    acceptance_spec_run "$R" "$TEST_TEMP_DIR/r18.b" /dev/null 60 tests/a-test.sh
) >/dev/null 2>&1
assert_eq "[R18] (setup) the first run read the suite's lines" "passed"$'\t'"tests/a-test.sh"$'\t'"x" "$(cat "$TEST_TEMP_DIR/r18.a" 2>/dev/null)"
assert_eq "[R18] a later run of the same files reads the first one's result, not the lines again" \
    "$(cat "$TEST_TEMP_DIR/r18.a" 2>/dev/null)" "$(cat "$TEST_TEMP_DIR/r18.b" 2>/dev/null)"

# ── R15 ──────────────────────────────────────────────────────────────────────
# A retry narrowed to the failing file: the check reads that file's results from it too.
A_TEST_BODY="assert_eq \"$(acceptance_spec_tag DSAPPH-1) hi\" 1 1"
R_LINES=$'failed\ttests/a-test.sh\t[#1/DSAPPH-1] hi\tboom'
_run tgt "$APP_DESIGN" ""
unset A_TEST_BODY R_LINES
: > "$TEST_TEMP_DIR/tgt/some-dirs"
( cd "$R" && printf 'echo bye\n' >> app.sh && git commit -qam more ) >/dev/null 2>&1
printf '["tests/a-test.sh"]' > "$A/test-red-set.json"
( cd "$R" && ZBUILD_TEST_RED_SET="$A/test-red-set.json" test_run test "$S/pipeline-state.json" ) >/dev/null 2>&1
assert_eq "[R15] (setup) the retry ran only the failing file" "targeted" "$(jq -r '.data.run_mode // ""' "$A/test-output.json" 2>/dev/null)"
_R15_REPO="$(cd "$R" && pwd -P)"; _r15_n=0
while IFS= read -r _l; do [[ "$_l" == "$_R15_REPO" ]] && _r15_n=$((_r15_n + 1)); done < "$TEST_TEMP_DIR/tgt/some-dirs"
assert_eq "[R15] the check runs that file in the repository not at all: the retry ran it in its own copy" "0" "$_r15_n"

# ── R17 ──────────────────────────────────────────────────────────────────────
_r17_sec="q8Zr2LkP9x""Vt4NwYb7HsJd3Fm6Gc1Re5"   # secret-scan:allow — a fake key, made from pieces
R_LINES="failed"$'\t'"tests/a-test.sh"$'\t'"exited 1: API_KEY=\"$_r17_sec\""
_run leak "" ""
unset R_LINES
assert_contains "[R17] (setup) the failing test's line was read" "$FINDINGS" "tests/a-test.sh"
_r17_at=""
while IFS= read -r -d '' _f; do
    [[ "$_f" == */scratch/* ]] && continue
    grep -qF "$_r17_sec" "$_f" 2>/dev/null && _r17_at+="${_f#"$S"/} "
done < <(find "$S/runtime" -type f -print0)
assert_eq "[R17] the kept results are nowhere a run's upload takes" "" "$_r17_at"

# ── R12 ──────────────────────────────────────────────────────────────────────
_again() { ( cd "$R" && test_run test "$S/pipeline-state.json" ) >/dev/null 2>&1; }
_runs() { local n=0; while IFS= read -r _; do n=$((n + 1)); done < "$1/suite-runs"; printf '%s' "$n"; }
_run again "" ""
_again
assert_eq "[R12] a second try on the same commit reuses the suite that passed" "1" "$(_runs "$TEST_TEMP_DIR/again")"
assert_eq "[R12] ...and reads the same outcome" "pass" "$(jq -r '.outcome // ""' "$A/test-output.json")"
( cd "$R" && printf 'echo bye\n' >> app.sh && git commit -qam more ) >/dev/null 2>&1
_again
assert_eq "[R12] a new commit runs the suite again" "2" "$(_runs "$TEST_TEMP_DIR/again")"
R_LINES=$'failed\ttests/a-test.sh\tx'
_run againfail "" ""
unset R_LINES
_again
assert_eq "[R12] a suite that failed runs again" "2" "$(_runs "$TEST_TEMP_DIR/againfail")"
# A suite whose command failed (a tier that aborted leaves no lines, so the
# lines it did leave may all pass) is not whole: it is never reused.
R_RUN_RC=1 _run againabort "" ""
_again
assert_eq "[R12] a suite whose command failed runs again, whatever its lines say" "2" "$(_runs "$TEST_TEMP_DIR/againabort")"

# ── R13 ──────────────────────────────────────────────────────────────────────
A_TEST_BODY="assert_eq \"$(acceptance_spec_tag DSAPPH-1) hi\" 1 1"
R_LINES=$'passed\ttests/a-test.sh\t[#1/DSAPPH-1] hi'
_run midtry "$APP_DESIGN" ""
unset A_TEST_BODY R_LINES
assert_file_exists "[R13] (setup) the first try left its check's result" "$A/acceptance-gate-result.json"
_R13="$TEST_TEMP_DIR/midtry"
( cd "$R" && printf 'test:\n  build: ""\n  run: "cp %s/test-output.json %s/seen.json; ls %s > %s/seen-files"\n  run_some: "true"\n  results: cat .res\n' "$A" "$_R13" "$A" "$_R13" > .zbuild/config.yaml \
    && printf 'echo bye\n' >> app.sh && git commit -qam more ) >/dev/null 2>&1
_again
assert_eq "[R13] mid-try, the result reads ran out of time" "timed_out" "$(jq -r '.outcome // ""' "$_R13/seen.json" 2>/dev/null)"
assert_contains "[R13] ...and says so" "$(jq -r '.reason // ""' "$_R13/seen.json" 2>/dev/null)" "ran out of time"
if grep -qx 'acceptance-gate-result.json' "$_R13/seen-files" 2>/dev/null; then
    assert_fail "[R13] mid-try, no earlier check's result is left" "acceptance-gate-result.json was there"
else
    assert_pass "[R13] mid-try, no earlier check's result is left"
fi

# A try after one that left an open finding: mid-try, the finding is still there.
R_LINES=$'failed\ttests/a-test.sh\tc1\t'
_run midrec "" ""
unset R_LINES
_R13b="$TEST_TEMP_DIR/midrec"; _r13b_open="$(jq -r '[.records[]? | select(.state == "open") | .id] | sort | join(" ")' "$A/test-output.json" 2>/dev/null)"
assert_contains "[R13] (setup) the first try left an open finding" "$_r13b_open" "-"
( cd "$R" && printf 'test:\n  build: ""\n  run: "cp %s/test-output.json %s/seen.json"\n  run_some: "true"\n  results: cat .res\n' "$A" "$_R13b" > .zbuild/config.yaml \
    && printf 'echo bye\n' >> app.sh && git commit -qam more ) >/dev/null 2>&1
_again
assert_eq "[R13] mid-try, the result that says ran out of time keeps the open findings" "$_r13b_open" \
    "$(jq -r '[.records[]? | select(.state == "open") | .id] | sort | join(" ")' "$_R13b/seen.json" 2>/dev/null)"

# ── R14 ──────────────────────────────────────────────────────────────────────
# A retry narrowed to the files that failed: b now runs to its end and passes, a still fails.
R_LINES=$'failed\ttests/a-test.sh\tc1\t\nfailed\ttests/b-test.sh\tb1\t'; EXTRA_TEST_FILE="tests/b-test.sh"
_run narrow "" ""
unset R_LINES EXTRA_TEST_FILE
_checks_open() { jq -r '[.records[]? | select(.state == "open") | .fields.check // empty] | sort | join("|")' "$A/test-output.json" 2>/dev/null; }
assert_eq "[R14] (setup) both files' findings open" "b1|c1" "$(_checks_open)"
( cd "$R" && printf 'failed\ttests/a-test.sh\tc1\t\npassed\ttests/b-test.sh\tb1\t\npassed\ttests/b-test.sh\ttests/b-test.sh\t\n' > .res \
    && git commit -qam "b fixed" ) >/dev/null 2>&1
printf '["tests/a-test.sh","tests/b-test.sh"]' > "$A/test-red-set.json"
( cd "$R" && ZBUILD_TEST_RED_SET="$A/test-red-set.json" test_run test "$S/pipeline-state.json" ) >/dev/null 2>&1
assert_eq "[R14] (setup) the retry ran only those files" "targeted" "$(jq -r '.data.run_mode // ""' "$A/test-output.json" 2>/dev/null)"
assert_eq "[R14] the file the narrowed retry saw pass has its finding closed; the failing one keeps its" "c1" "$(_checks_open)"

# ── R4 ───────────────────────────────────────────────────────────────────────
_run r4 "$APP_DESIGN" ""
assert_eq "[R4] an untagged requirement fails test" "fail" "$OUTCOME"
assert_contains "[R4] ...the finding one of test's records" "$FINDINGS" "DSAPPH-1: untagged spec"
assert_eq "[R4] ...and no findings list in the check's result" "null" "$(jq -c '.data.findings' "$A/acceptance-gate-result.json" 2>/dev/null)"
assert_contains "[R4] ...whose reason names the check" "$(jq -r '.reason // ""' "$A/test-output.json")" "the acceptance check failed"
# #2677: a try the check skips on (no acceptance block) checked nothing: its record stays open.
zb_test_stage_index "$S/no-design-inputs.json"
( cd "$R" && ZBUILD_STAGE_INPUTS="$S/no-design-inputs.json" test_run test "$S/pipeline-state.json" ) >/dev/null 2>&1
assert_eq "[R4] a try the check skips on leaves its record open" "open" \
    "$(jq -r '[.records[] | select(.text == "DSAPPH-1: untagged spec")][0].state' "$A/test-output.json")"

# ── R6 ───────────────────────────────────────────────────────────────────────
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
# shellcheck source=../../core/pipeline/state_helpers.sh
source "$REPO_ROOT/core/pipeline/state_helpers.sh"
unset ZBUILD_STAGE_INPUTS ZBUILD_STAGE_RECORDS
init_state "$S/pipeline-state.json" run-1 1 >/dev/null 2>&1
_update_stage_status "$S/pipeline-state.json" test complete
_zbuild_state_set_stage_verdict "$S/pipeline-state.json" test fail
_TPL_STAGES=(test design test-author build)
_ap="DSAPPH-1: untagged spec"
_pw6() { local idx; idx="$(_inputs_resolve_stage "$1" "$REPO_ROOT/plugins" "$S" 2>/dev/null)"
         _stage_block_previous_work "$1" "$S" "$REPO_ROOT/plugins" "$idx" "$R" "$REPO_ROOT/config/stages/$1.yaml" 2>/dev/null; }
_pwd="$(_pw6 design)"; _pwb="$(_pw6 build)"; _pwt="$(_pw6 test-author)"
assert_contains "[R6] test-author is shown the acceptance check's finding, by its record's id (#2569, #2677)" "$_pwt" ": ${_ap:0:40}"
assert_eq "[R6] ...once" "1" \
    "$(grep -E '^- TE[A-Z0-9]+-[0-9]+( \([^)]*\))?: ' <<< "$_pwt" | grep -cF -- "${_ap:0:40}")"
assert_eq "[R6] design is not shown it" "0" "$(grep -cF -- "${_ap:0:40}" <<< "$_pwd" || true)"
assert_eq "[R6] build is not shown it" "0" "$(grep -cF -- "${_ap:0:40}" <<< "$_pwb" || true)"

# ── R7 ───────────────────────────────────────────────────────────────────────
# A check that fails with no findings and a reason over two lines gets ONE
# finding: the reason is one item, not one per line (#2428 review).
acceptance_gate_run() { stage_result_write "$ZBUILD_ARTIFACT_DIR/acceptance-gate-result.json" fail $'line one\nline two'; }
_test_own_checks test "$S/pipeline-state.json" "$A/test-output.json" "$R" >/dev/null 2>&1
_r7="$(jq -r '[.records[] | select(.fields.check == "acceptance: failed")] | "\(length)|\(.[0].fields.failure)|\([.[].fields.fix | splits(" +")] | unique | join(","))"' "$A/test-output.json" 2>/dev/null)"
# #2569 (review), #2677: nothing says what must change, so every stage that can is shown it.
assert_eq "[R7] a two-line reason is one finding, naming every kind that can fix it, holding both lines" \
    "1|the acceptance check failed: line one line two|change,design-part,test" "$_r7"

# ── R5 ───────────────────────────────────────────────────────────────────────
for _p in tool/shape-floor agent/spec-acceptance tool/assertion-integrity; do
    assert_eq "[R5] $_p is no longer a plugin" "absent" "$([[ -d "$REPO_ROOT/plugins/$_p" ]] && echo present || echo absent)"
done
for _s in shape-floor acceptance-gate assertion-integrity; do
    assert_eq "[R5] simple.yaml has no $_s stage" "0" "$(grep -cE "^$_s:|- $_s\$|stage: $_s," "$REPO_ROOT/config/templates/simple.yaml" || true)"
done
_out="$(sed -n '/^outputs:/,/^[a-z]/p' "$REPO_ROOT/config/stages/test.yaml")"
assert_contains "[R5] test declares the acceptance check's result" "$_out" "acceptance-gate-result.json"
assert_eq "[R5] ...and no shape-floor result (#2556)" "0" "$(grep -c 'shape-floor' <<< "$_out" || true)"

# ── R8 ───────────────────────────────────────────────────────────────────────
# The suite fails in the design's test file and in another test file.
R_LINES=$'failed\ttests/a-test.sh\tA-CHECK\texpected: 1, got: 2\nfailed\ttests/other-test.sh\tOTHER-CHECK\texpected: 1, got: 3'
# #2508: the design's test file is the test-folder file holding its SPEC's tag.
A_TEST_BODY="assert_eq \"$(acceptance_spec_tag DSAPPH-1) hi\" 1 1"
EXTRA_TEST_FILE=tests/other-test.sh
_run r8 "$APP_DESIGN" ""
unset A_TEST_BODY EXTRA_TEST_FILE R_LINES
assert_file_exists "[R10] every label there: the suite runs" "$TEST_TEMP_DIR/r8/suite-ran"
# #2677: each failing check is one of test's records.
assert_contains "[R8] the design's test file's failing check is a record" "$FINDINGS" "tests/a-test.sh fails: A-CHECK — expected: 1, got: 2"
assert_contains "[R8] another test file's too" "$FINDINGS" "tests/other-test.sh fails: OTHER-CHECK — expected: 1, got: 3"
assert_eq "[R8] ...and no output by topic holds either" "no|no" "$([[ -e "$A/test-code-output.json" ]] && echo yes || echo no)|$([[ -e "$A/test-test-output.json" ]] && echo yes || echo no)"

# ── R9 ───────────────────────────────────────────────────────────────────────
_run r9 "" ""
assert_eq "[R9] setup: the run is not terminal before the records file breaks" "none" "$(jq -r '.data.severity // "none"' "$A/test-output.json")"
printf '{"output": 1, "by": "test", "records": "x"}' > "$A/test-output.json"
( cd "$R" && test_run test "$S/pipeline-state.json" ) >/dev/null 2>&1
assert_eq "[R9] a records file test cannot use fails the run as terminal" "fail|terminal" "$(jq -r '"\(.outcome)|\(.data.severity // "none")"' "$A/test-output.json")"
assert_contains "[R9] ...saying why" "$(jq -r '.reason' "$A/test-output.json")" "test-output.json"
_run r10 "" ""
_test_write_result "$A/x.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" '[{"file": "tests/a-test.sh", "reason": "x", "points_at": [], "checks": [], "finished": false}]' >/dev/null 2>&1
ZBUILD_RUN_ID=r ZBUILD_STAGE_TRY=1 _test_records_write test "$A" "$A/x.json"
mkdir -p "$TEST_TEMP_DIR/no-rules"
( cd "$R" && ZBUILD_RECORD_RULES="$TEST_TEMP_DIR/no-rules" bash -c 'source "$1/scripts/lib/helpers.sh"; source "$1/plugins/tool/test/plugin.sh"; test_run test "$2"' _ "$REPO_ROOT" "$S/pipeline-state.json" ) >/dev/null 2>&1
assert_eq "[R9] records that cannot be written (rc 3) fail the run, not as terminal, saying why" "fail|none|yes" \
    "$(jq -r '"\(.outcome)|\(.data.severity // "none")"' "$A/test-output.json")|$([[ "$(jq -r .reason "$A/test-output.json")" == *"test-output.json"* ]] && echo yes || echo no)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
