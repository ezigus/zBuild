#!/usr/bin/env bash
# plugins/tool/test/tests/records-fixed-again-test.sh — a fixed answer to a
# finding the suite still finds no longer stands (ADR-077 §5.2).
#
# Why: the raiser reads every answer and decides. A stage that answered a
# failing check fixed, when the same check still fails, would otherwise keep
# its answer standing, and the finding would wait on the test stage, which has
# nothing to do, while the stage that must fix it is never asked again.
#
# R18 [change] the same check failing after a fixed answer: the finding moves
#              (open to confirmed, then back), so the answer no longer stands
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a fixed answer to a finding still found no longer stands"
setup_test_env "test-records-fixed-again"
# shellcheck source=../plugin.sh
source "$REPO_ROOT/plugins/tool/test/plugin.sh"
export ZBUILD_CURRENT_STAGE=test

ART="$TEST_TEMP_DIR/state/artifacts"; mkdir -p "$ART"
OUT="$ART/test-output.json"; REC="$ART/test-output.json"
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
_fails() {   # test's result with one failing check, written by test's writer
    _test_write_result "$OUT" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
        '[{"file": "tests/unit/guard-test.sh", "reason": "x", "points_at": ["plugins/x/a.sh"], "finished": true, "checks": [{"check": "no forbidden pipe", "detail": "found 1"}]}]' >/dev/null 2>&1
}
source "$REPO_ROOT/scripts/lib/record-file.sh"
_trw() { zb_test_index_dir "$2"; _test_records_write "$@"; }
_c=""; zb_rec_new_v _c "$ART/build-output.json" build change BUWORK "the change under test" '{"files": ["plugins/x/a.sh"]}' > /dev/null
_TEST_FP_FINDINGS=(); _TEST_SLOW_FINDINGS=(); _TEST_FP_CHECKED=(); _TEST_SLOW_TIMED=()

_fails; _trw test "$ART" "$OUT"
_f="$(jq -r '.records[0].id' "$REC")"
_fixed() { zb_rec_answer "$ART/build-output.json" build "$(zb_rec_message engine build "$_f" "$_f" "$REC")" \
    "$_f" fixed "the pipe is gone" '{}' "$REC" > /dev/null; }
_stands() { jq -r "${ZB_REC_RULES_ARGS[@]}" --arg f "$_f" --slurpfile b "$ART/build-output.json" "$ZB_REC_JQ"'
    .records[] | select(.id == $f) | rec_lastmove as $lm | .born as $bn
    | [$b[0].answers[]? | select(.id == $f and .of == $bn and .state == "fixed" and rec_current($lm))] | length' "$REC"; }
_state() { jq -r --arg f "$_f" '.records[] | select(.id == $f) | .state' "$REC"; }

_fixed
assert_eq "[R18] (setup) build's fixed answer stands" "open|1" "$(_state)|$(_stands)"
export ZBUILD_STAGE_TRY=2; _fails; _trw test "$ART" "$OUT"
assert_eq "[R18] the same check fails again: the finding moves, and build's fixed no longer stands" "confirmed|0" "$(_state)|$(_stands)"
_fixed; export ZBUILD_STAGE_TRY=3; _fails; _trw test "$ART" "$OUT"
assert_eq "[R18] ...and again after a second fixed: it moves back, the answer void again" "open|0" "$(_state)|$(_stands)"
assert_eq "[R18] one finding throughout" "1" "$(jq '[.records[] | select(.kind == "finding")] | length' "$REC")"

print_test_results
