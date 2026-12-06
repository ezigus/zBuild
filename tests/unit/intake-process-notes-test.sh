#!/usr/bin/env bash
# tests/unit/intake-process-notes-test.sh — a note about how or when to run the
# work is not a requirement (ADR-070 §1, amended 2026-11-06, #2476).
#
# Why: #1805's "Order: do not run this in parallel with #1714" became ORDE-1.
# No code or test can show it, so it stayed UNSURE through every round of run
# 42127743259: one of the run's ten open items.
#
# P1 [change] the writing call is told a note about order, scheduling or what
#             to run alongside is not a requirement
# P2 [change] the check call is told it may move one to removed, saying why
#             (#2678: the check answers in the record form)
# P3 [change] an item the check moves to removed leaves the list, kept as
#             removed with the check's reason, so it never comes back
# P4 [guard]  a removal of an id the list does not have is asked again
# P5 [change] (#2527) the check call is shown each removed item with its words
#             and why, not only its id, and told such an item needs no line
# P6 [change] (#2527) ...and a removal of an id the list does not have is
#             asked again, saying it is not in what it was shown, never "name a
#             listed id".
#             #1805 run 43130129438: shown only removed ids, the check named the
#             removed cycle note again as RQTEST-2; told to name a listed id, it
#             named RQRESU-4, a real requirement, and that left the list.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
print_test_header "a note about how or when to run the work is not a requirement (#2476)"
setup_test_env "intake-process-notes"
# shellcheck source=../../plugins/agent/intake/tests/intake-test-lib.sh
source "$REPO_ROOT/plugins/agent/intake/tests/intake-test-lib.sh"
set +e
# #2678: intake keeps its list as records; _REQ is that list read back after
# each run (zb_test_intake_list).
_REQ="$TEST_TEMP_DIR/intake-list.json"
assert_not_contains() {
    if grep -qF -- "$3" <<< "$2"; then assert_fail "$1" "found: $3"; else assert_pass "$1"; fi
}

declare -a REPLY=()
route_to_model() {
    local n; n=$(( $(cat "$TEST_TEMP_DIR/calls" 2>/dev/null || echo 0) + 1 ))
    printf '%s' "$n" > "$TEST_TEMP_DIR/calls"
    printf '%s' "$2" > "$TEST_TEMP_DIR/prompt-$n"
    printf '%s\n' "${REPLY[$n]:-LOOP_COMPLETE}"
    return 0
}
_intake() {
    rm -f "$TEST_TEMP_DIR"/calls "$TEST_TEMP_DIR"/prompt-* "$_REQ" "$ARTIFACT_DIR/intake-records.json"
    unset ZBUILD_GOAL 2>/dev/null || true
    export ZBUILD_ISSUE="$_ZB_ID"
    intake_run "intake" "$STATE_FILE" >/dev/null 2>&1
    zb_test_intake_list "$ARTIFACT_DIR" "$_REQ" >/dev/null
    OUTCOME="$(jq -r '.outcome // "MISSING"' "$ARTIFACT_DIR/intake-result.json" 2>/dev/null || echo MISSING)"
}
_ids() { jq -r '[.requirements[]?.id] | join(" ")' "$_REQ" 2>/dev/null; }
_prompt() { tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/prompt-$1" 2>/dev/null; }

_set_gh_mock "Rehydrate on resume" $'1. Rehydrate every stage.\n\nOrder: do not run this in parallel with #1714.' 0

# ── P1 / P2 / P3 ─────────────────────────────────────────────────────────────
REPLY=([1]=$'REQUIREMENT: RQRHYD-1 Rehydrate every stage. (from P1)\nREQUIREMENT: RQORDE-1 Do not run this in parallel with #1714. (from P1)'
       [2]=$'RQORDE-1: removed — it says when to run the work; no change can show it')
_intake
assert_contains "[P1] the writing call is told a note about when to run the work is not a requirement" \
    "$(_prompt 1)" "how or when to do the work"
assert_contains "[P2] the check call may move it to removed, saying why (#2678: the record form)" "$(_prompt 2)" "LOOP-2: removed — <why>"
assert_eq "[P3] the note leaves the list" "RQRHYD-1" "$(_ids)"
assert_eq "[P3] ...kept as removed, with the check's reason" \
    "RQORDE-1|Do not run this in parallel with #1714.|it says when to run the work; no change can show it" \
    "$(jq -r '.removed[]? | select(.id == "RQORDE-1") | "\(.id)|\(.text)|\(.reason)"' "$_REQ" 2>/dev/null)"
assert_eq "[P3] intake passes" "pass" "$OUTCOME"

# ── P4 ───────────────────────────────────────────────────────────────────────
REPLY=([1]=$'REQUIREMENT: RQRHYD-1 Rehydrate every stage. (from P1)'
       [2]=$'RQNOPE-1: removed — never listed'
       [3]=$'LOOP_COMPLETE')
_intake
assert_contains "[P4] a removal of an id the list lacks is asked again" "$(_prompt 3)" "RQNOPE-1"
assert_eq "[P4] ...and answered right, intake passes with its list" "RQRHYD-1" "$(_ids)"
assert_contains "[P6] ...told the id is not in what it was shown" "$(_prompt 3)" "RQNOPE-1 is not in this message"
assert_not_contains "[P6] ...never to name a listed id" "$(_prompt 3)" "name only a listed id"

# ── P5 ───────────────────────────────────────────────────────────────────────
# The last run removed the order note (P3's list); the issue has since changed,
# so both calls are made again.
REPLY=([1]=$'REQUIREMENT: RQRHYD-1 Rehydrate every stage. (from P1)\nREQUIREMENT: RQORDE-1 Do not run this in parallel with #1714. (from P1)'
       [2]=$'RQORDE-1: removed — it says when to run the work; no change can show it')
_intake
_set_gh_mock "Rehydrate on resume" $'1. Rehydrate every stage, in order.\n\nOrder: do not run this in parallel with #1714.' 0
REPLY=([1]=$'REQUIREMENT: RQRHYD-1 Rehydrate every stage, in order. (from P1)' [2]=$'LOOP_COMPLETE')
rm -f "$TEST_TEMP_DIR"/calls "$TEST_TEMP_DIR"/prompt-*
intake_run "intake" "$STATE_FILE" >/dev/null 2>&1
zb_test_intake_list "$ARTIFACT_DIR" "$_REQ" >/dev/null
assert_contains "[P5] the check is shown a removed item's words" "$(_prompt 2)" "RQORDE-1 — Do not run this in parallel with #1714."
assert_contains "[P5] ...and why it was removed" "$(_prompt 2)" "it says when to run the work; no change can show it"
assert_contains "[P5] ...and told it needs nothing" "$(_prompt 2)" "An item already removed needs nothing"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
