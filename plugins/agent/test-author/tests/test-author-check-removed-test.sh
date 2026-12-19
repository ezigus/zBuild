#!/usr/bin/env bash
# plugins/agent/test-author/tests/test-author-check-removed-test.sh —
# test-author's check judges its findings about a test that was removed and
# about a SPEC design removed (#2775, ADR-068 §6).
#
# Why: on run 50431245069 (#2662) design's check never judged again its
# findings about a part design had removed, so they stayed open and design ran
# out of tries. Test-author's check judged only the tests still written and the
# SPECs design has now: a finding about a removed test, or about a SPEC design
# removed, was never judged again either.
#
# TR1 [change] a SPEC design removed that its untestable finding is about is
#              shown removed and judged, with the rule; not raised again, the
#              finding closes
# TR2 [guard]  ...raised again, it stays open
# TR4 [change] a reply that says nothing of the removed SPEC does not close
#              its finding
# TR3 [change] a removed test that one of its findings is about is shown
#              removed and judged, with the rule; not raised again, the
#              finding closes
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "test-author's check and a removed test or SPEC (#2775)"
setup_test_env "test-author-check-removed"
# shellcheck source=../plugin.sh
source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
# shellcheck source=../../../../tests/lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="check-removed" ZBUILD_STAGE_TRY=1 ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
export ZBUILD_CURRENT_STAGE=test-author   # the stage its code runs as (ADR-054)
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json" ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/ev"
mkdir -p "$ZBUILD_EVENTS_DIR"; export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/e.jsonl"; : > "$ZBUILD_EVENTS_JSONL"

TEST1='assert_eq "[DSTHNG-1] thing holds" "1" "$(thing --empty; echo $?)"'
DESIGN=$'DSTHNG: proposed — the thing holds on an empty input\ntype: spec\ntag: code\nrequirements: RQTHNG-1\nparts: When: thing runs with --empty\nparts: Then: it exits 1\n\nDSFAST: proposed — the thing answers within a second\ntype: spec\ntag: code\nrequirements: RQFAST-1\nparts: When: thing runs\nparts: Then: it answers within a second'
# One case's repository, design and test records: <case>.
_fresh() {
    R="$TEST_TEMP_DIR/$1/repo"; A="$TEST_TEMP_DIR/$1/art"; mkdir -p "$R/tests" "$A"
    git -C "$R" init -q -b main; git -C "$R" config user.email t@e.st; git -C "$R" config user.name t
    git -C "$R" commit -q --allow-empty -m base; git -C "$R" checkout -q -b work
    printf '%s\n' "$TEST1" > "$R/tests/acc-test.sh"
    export ZBUILD_REPO_ROOT="$R"
    D="$(zb_test_design "$A" "$DESIGN")"
    _TA_CONTRACT_DIR="" _TA_SPEC_KEY=""; _ta_records_set "$A" add > /dev/null 2>&1
    TR="$(jq -r '[.records[] | select(.kind == "test")][0].id // ""' "$A/test-author-output.json" 2>/dev/null)"
}
REPLY=""; P="$TEST_TEMP_DIR/prompt.txt"
# Faked at the model's wrapper, under the router and redaction (ADR-012).
_route_call_claude() { printf '%s' "$2" > "$P"; _ROUTE_RESPONSE="$REPLY"; return 0; }
_judge() { REPLY="$1"; : > "$P"; _ta_check "$D" "$R" T2 "$A" > /dev/null 2>&1; }
_state() { jq -r --arg c "$1" '[.records[] | select(.kind == "finding" and .fields.check == $c) | .state] | join(" ")' "$A/test-author-output.json" 2>/dev/null; }
UNTEST=$'TACHCK: open — DSFAST-1 cannot be proven by a test: no time is given to measure against — ACCEPTED IF: the SPEC names what a test sees\ncheck: untestable\nabout: DSFAST-1'

print_test_section "TR1-TR2: a SPEC design removed"
_fresh tr1
_judge "$TR: holds — it holds"$'\n\n'"$UNTEST"
assert_eq "[TR1] the untestable finding is open" "open" "$(_state validator:untestable)"
ZBUILD_STAGE_TRY=2 zb_test_design "$A" "DSFAST-1: removed — no test can see it" > /dev/null
_judge $'DSFAST-1: holds — removed: nothing is left to prove'
_p="$(tr -s '[:space:]' ' ' < "$P")"
assert_contains "[TR1] the SPEC is shown removed" "$_p" "DSFAST-1: removed from the design"
assert_contains "[TR1] ...with the rule" "$_p" "The finding stands only if removing the record left the problem in place"
assert_eq "[TR1] not raised again: the finding closes" "closed|0" "$(_state validator:untestable)|$_TA_CHECK_OPEN"
_fresh tr2
_judge "$TR: holds — it holds"$'\n\n'"$UNTEST"
ZBUILD_STAGE_TRY=2 zb_test_design "$A" "DSFAST-1: removed — no test can see it" > /dev/null
_judge "$UNTEST"
assert_eq "[TR2] raised again: it stays open" "open|1" "$(_state validator:untestable)|$_TA_CHECK_OPEN"

print_test_section "TR3: a removed test"
_fresh tr3
_judge $'TACHCK: open — the test runs thing in the user\'s own folder — ACCEPTED IF: it runs in its sandbox\ncheck: cleanup\nabout: '"$TR"$'\nquote: tests/acc-test.sh | '"$TEST1"
assert_eq "[TR3] the cleanup finding is open" "open" "$(_state validator:cleanup)"
mv "$R/tests/acc-test.sh" "$TEST_TEMP_DIR/tr3/gone-test.sh"
# A new try reads the repository again: the files each SPEC has are found again.
_TA_CONTRACT_DIR="" _TA_SPEC_KEY=""; _ta_records_set "$A" all > /dev/null 2>&1
assert_eq "[TR3] the test record is removed" "removed" "$(jq -r --arg i "$TR" '.records[] | select(.id == $i) | .state' "$A/test-author-output.json")"
_judge "$TR: holds — the test is gone"
assert_contains "[TR3] the test is shown removed" "$(cat "$P")" "$TR: removed"
assert_contains "[TR3] ...with the rule" "$(tr -s '[:space:]' ' ' < "$P")" "The finding stands only if removing the record left the problem in place"
assert_eq "[TR3] not raised again: the finding closes" "closed|0" "$(_state validator:cleanup)|$_TA_CHECK_OPEN"

print_test_section "TR4: a reply silent on the removed SPEC"
_fresh tr4
_judge "$TR: holds — it holds"$'\n\n'"$UNTEST"
ZBUILD_STAGE_TRY=2 zb_test_design "$A" "DSFAST-1: removed — no test can see it" > /dev/null
_judge "LOOP_COMPLETE"
assert_eq "[TR4] a reply that says nothing of the removed SPEC does not close its finding" "open" "$(_state validator:untestable)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
