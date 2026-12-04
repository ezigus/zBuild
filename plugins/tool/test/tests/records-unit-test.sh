#!/usr/bin/env bash
# plugins/tool/test/tests/records-unit-test.sh — the test stage keeps its
# failures as records (#2677 R1/R3/R5, ADR-077).
#
# Why: test sent build one line per failing FILE ("(and N more failing checks
# in this file)"), so every check after the first was a count, not a thing
# anyone could answer. Now each failing check is one finding record in test's
# own records file, which it alone changes: a check that passes again is
# closed, one that fails again is reopened, never given a second id.
#
# R1 [change] one finding per failing check: its text names the file, the
#             check and why; its fields the check, the file (and what the
#             failure points at) and the log; ids are TE, a code from the file
#             and a number
# R2 [change] next try: a check that passes is closed, a new failure is new,
#             one still failing keeps its record; one that fails again is
#             reopened under its id
# R3 [change] test's own checks (an assertion file changed after its tests
#             were written, a test file far slower than the rest) are records
# R4 [change] one try's records are one write (one jq and one mv); a passing
#             try with no records file writes none
# R5 [change] records that cannot be written fail the run, the reason in
#             zb_rec_status_line's words; a file that cannot be used is the
#             library's to name (rc 2), never a jq error
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "test keeps its failures as records (#2677)"
setup_test_env "test-records"
# shellcheck source=../plugin.sh
source "$REPO_ROOT/plugins/tool/test/plugin.sh"

ART="$TEST_TEMP_DIR/state/artifacts"; mkdir -p "$ART"
OUT="$ART/test-results.json"; REC="$ART/test-records.json"
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
_failures() { jq -cn --argjson f "$1" '{outcome: "fail", data: {failures: $f}}' > "$OUT"; }
_open() { jq -r '[.records[] | select(.state == "open") | "\(.id) \(.fields.check)"] | join("|")' "$REC"; }
_TEST_FP_FINDINGS=(); _TEST_SLOW_FINDINGS=()

# ── R1 ───────────────────────────────────────────────────────────────────────
_failures '[{"file": "tests/unit/guard-test.sh", "reason": "x", "points_at": ["plugins/x/a.sh"],
             "checks": [{"check": "no forbidden pipe", "detail": "found 1"}, {"check": "no bare head", "detail": ""}]},
            {"file": "tests/unit/state-test.sh", "reason": "timed out before finishing", "points_at": [], "checks": []}]'
_test_records_write test "$ART" "$OUT"; _rc=$?
assert_eq "[R1] one record per failing check, and one for a file that failed with none" "0|3" "$_rc|$(jq '.records | length' "$REC")"
assert_eq "[R1] ids: test's prefix, a code from the file, a number" "TEGUAR-1 TEGUAR-2 TESTAT-1" "$(jq -r '[.records[].id] | join(" ")' "$REC")"
assert_eq "[R1] its text names the file, the check and why" "tests/unit/guard-test.sh fails: no forbidden pipe — found 1" "$(jq -r '.records[0].text' "$REC")"
assert_eq "[R1] its fields: the check, the file and what it points at, the log" \
    "no forbidden pipe|tests/unit/guard-test.sh,plugins/x/a.sh|$ART/test-output.log" \
    "$(jq -r '.records[0].fields | "\(.check)|\(.about | join(","))|\(.log)"' "$REC")"
assert_eq "[R1] a file with no failing check: its reason is the check" "tests/unit/state-test.sh fails: timed out before finishing|timed out before finishing" \
    "$(jq -r '.records[2] | "\(.text)|\(.fields.check)"' "$REC")"
assert_eq "[R1] the file is sound by the rules" "0" "$(zb_rec_check "$REC" >/dev/null 2>&1; echo $?)"

# ── R2 ───────────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_TRY=2
_failures '[{"file": "tests/unit/guard-test.sh", "reason": "x", "points_at": [],
             "checks": [{"check": "no bare head", "detail": ""}, {"check": "no sleep", "detail": "a sleep"}]}]'
_test_records_write test "$ART" "$OUT"
assert_eq "[R2] still failing keeps its id; a new failure is new; passing ones are closed" \
    "TEGUAR-2 no bare head|TEGUAR-3 no sleep" "$(_open)"
assert_eq "[R2] ...closed, not removed" "closed closed" "$(jq -r '[.records[] | select(.id == "TEGUAR-1" or .id == "TESTAT-1") | .state] | join(" ")' "$REC")"
export ZBUILD_STAGE_TRY=3
_failures '[{"file": "tests/unit/guard-test.sh", "reason": "x", "points_at": [],
             "checks": [{"check": "no forbidden pipe", "detail": "found 2"}]}]'
_test_records_write test "$ART" "$OUT"
assert_eq "[R2] one that fails again is reopened under its id" "TEGUAR-1 no forbidden pipe" "$(_open)"
assert_eq "[R2] ...never given a second id" "4" "$(jq '.records | length' "$REC")"

# ── R3 ───────────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_TRY=4
_failures '[]'
_TEST_FP_FINDINGS=("tests/unit/fp-test.sh was changed after its tests were written; the version its author wrote is restored before the next build")
_TEST_SLOW_FINDINGS=("tests/unit/slow-test.sh took 90 s — more than 5 times the slowest test file this change did not touch (a-test.sh, 2 s): make it, or the code it runs, faster")
_test_records_write test "$ART" "$OUT"
assert_eq "[R3] test's own checks are records, each naming its file" \
    "TEFPX-1 an assertion file changed after its tests were written|TESLOW-1 a test file far slower than the rest" "$(_open)"
assert_eq "[R3] ...their text as the check says it" "tests/unit/slow-test.sh took 90 s" "$(jq -r '.records[] | select(.id == "TESLOW-1") | .text' "$REC" | cut -c1-33)"
_TEST_FP_FINDINGS=(); _TEST_SLOW_FINDINGS=()

# ── R4 ───────────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_TRY=5
_failures '[{"file": "tests/unit/a-test.sh", "reason": "x", "points_at": [], "checks": [{"check": "c1", "detail": ""}, {"check": "c2", "detail": ""}, {"check": "c3", "detail": ""}]}]'
_shim="$TEST_TEMP_DIR/shim"; mkdir -p "$_shim"; _pl="$TEST_TEMP_DIR/execs.log"
for _b in jq mv mkdir; do
    _w="$(command -v "$_b")" || continue
    printf '#!/bin/bash\nprintf "%%s\\n" %s >> "%s"\nexec "%s" "$@"\n' "$_b" "$_pl" "$_w" > "$_shim/$_b"; chmod +x "$_shim/$_b"
done
: > "$_pl"; ( PATH="$_shim"; _test_records_write test "$ART" "$OUT" ) > /dev/null 2>&1; _rc=$?
assert_eq "[R4] a try's records are one write: two jq (the changes, the write) and one mv, nothing else" "0|jq jq mv" "$_rc|$(tr '\n' ' ' < "$_pl" | sed 's/ $//')"
_A2="$TEST_TEMP_DIR/pass"; mkdir -p "$_A2"; jq -cn '{outcome: "pass", data: {}}' > "$_A2/test-results.json"
_test_records_write test "$_A2" "$_A2/test-results.json"
assert_eq "[R4] a passing try with no records yet writes none" "no" "$([[ -e "$_A2/test-records.json" ]] && echo yes || echo no)"

# ── R5 ───────────────────────────────────────────────────────────────────────
_A5="$TEST_TEMP_DIR/r5"; mkdir -p "$_A5"; printf '{"schema": 2, "by": "test", "records": "x"}' > "$_A5/test-records.json"
_failures '[{"file": "tests/unit/a-test.sh", "reason": "x", "points_at": [], "checks": []}]'; cp "$OUT" "$_A5/test-results.json"
_test_records_write test "$_A5" "$_A5/test-results.json" 2> "$_A5/err"; _rc=$?
assert_eq "[R5] a records file that cannot be used: rc 2, the library naming it" "2|yes" "$_rc|$(grep -q 'is not a records file' "$_A5/err" && echo yes || echo no)"
stage_result_write "$_A5/test-results.json" fail "1 file failed" '{"failures": [{"file": "tests/unit/a-test.sh", "reason": "x", "points_at": [], "checks": []}]}' >/dev/null 2>&1
acceptance_gate_run() { stage_result_write "$_A5/acceptance-gate-result.json" pass ok; }
_test_own_checks test "$TEST_TEMP_DIR/state/pipeline-state.json" "$_A5/test-results.json" "$TEST_TEMP_DIR" >/dev/null 2>&1
assert_eq "[R5] the run fails, with something to write" "fail" "$(jq -r '.outcome' "$_A5/test-results.json")"
_sl="$(zb_rec_status_line 2 "$_A5/test-records.json" test "" 2>/dev/null | cut -c1-30)"
assert_eq "[R5] ...its reason in zb_rec_status_line's words" "yes|yes" \
    "$([[ -n "$_sl" ]] && echo yes || echo no)|$([[ "$(jq -r '.reason' "$_A5/test-results.json")" == *"$_sl"* ]] && echo yes || echo no)"

print_test_results
exit $((FAIL > 0))
