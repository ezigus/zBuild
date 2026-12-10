#!/usr/bin/env bash
# tests/unit/finding-ids-writers-test.sh — every writer keeps the id record, a
# finding sent to several topics has one id, and an answer is read only by the
# finding it names (review of #2574; ADR-068 §5 §6, ADR-072 §4).
#
# W1 [change] build's own findings are its records: two tries with different
#             findings give different ids, never one given again
# (W2-W4 retired, #2679: no stage writes a finding to several topic outputs,
#  keeps a verdict, or reads an answer from a result: findings and answers are
#  records, ADR-077)
# W5 [change] the id record is written whole (atomic_write); a record that
#             cannot be written leaves an event
# W6 [change] stage_findings_add to a file not there yet never reads the
#             caller's stdin (it waited on it, or took what was on it)
# (W7 retired, #2679: no verdict is kept)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "finding ids: every writer, every topic, every reader (#2574 review)"
setup_test_env "finding-ids-writers"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
# shellcheck source=../../core/event-bus/event-bus.sh
source "$REPO_ROOT/core/event-bus/event-bus.sh"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
# shellcheck source=../../scripts/lib/stage-summary.sh
source "$REPO_ROOT/scripts/lib/stage-summary.sh"
# shellcheck source=../../scripts/lib/stage-handoff.sh
source "$REPO_ROOT/scripts/lib/stage-handoff.sh"
# shellcheck source=../../scripts/lib/judge.sh
source "$REPO_ROOT/scripts/lib/judge.sh"
_ids() { jq -r '[.data.findings[]? | .id] | join(" ")' "$1" 2>/dev/null; }

print_test_section "W1: build's own findings take its records' ids (#2677)"
_rids() { jq -r '[.records[]? | select(.state == "open") | .id] | join(" ")' "$1/build-records.json" 2>/dev/null; }
(
    # shellcheck source=../../plugins/agent/build/lib/summary.sh
    source "$REPO_ROOT/plugins/agent/build/lib/summary.sh"
    export ZBUILD_RUN_ID="w1-$$"
    D="$TEST_TEMP_DIR/w1"; mkdir -p "$D"; artifact_dir="$D"
    output_summary_json="$D/build-summary.json"; build_verdict=fail; build_reason=x; scope_violation=true
    scope_violations=(tests/a-test.sh); _build_write_build_summary >/dev/null 2>&1
    echo "try1=$(_rids "$D")"
    scope_violations=(tests/b-test.sh); _build_write_build_summary >/dev/null 2>&1
    echo "try2=$(_rids "$D") list=$(_ids "$D/build-summary.json")"
) > "$TEST_TEMP_DIR/w1.log" 2>&1
assert_contains "[W1] try 1's finding is build's record BUCHCK-1" "$(cat "$TEST_TEMP_DIR/w1.log")" "try1=BUCHCK-1"
if grep -qx "try2=BUCHCK-1 BUCHCK-2 list=" "$TEST_TEMP_DIR/w1.log"; then assert_pass "[W1] try 2's other finding takes BUCHCK-2, never BUCHCK-1 again; no findings list"
else assert_fail "[W1] try 2's other finding takes BUCHCK-2, never BUCHCK-1 again; no findings list" "$(cat "$TEST_TEMP_DIR/w1.log")"; fi

print_test_section "W5: the id record is written whole"
D5="$TEST_TEMP_DIR/w5"; mkdir -p "$D5"
printf 'a\n' | stage_findings_json "$D5" BUFND >/dev/null
assert_eq "[W5] written" "1" "$(jq -r .highest "$D5/finding-ids-BUFND.json" 2>/dev/null)"
chmod a-w "$D5"
printf 'b\n' | stage_findings_json "$D5" BUFND >/dev/null 2>&1
chmod u+w "$D5"
assert_contains "[W5] a record that could not be written leaves an event" "$(cat "$ZBUILD_EVENTS_JSONL")" "stage.finding_ids.write_failed"

print_test_section "W6: stage_findings_add to a file not there yet"
D6="$TEST_TEMP_DIR/w6"; mkdir -p "$D6"
stage_findings_add "$D6/new-result.json" '[{"text":"its own finding"}]' TAFND <<< '{"data":{"findings":[{"n":1,"text":"stdin, not its"}]}}'
assert_eq "[W6] only its own finding" "its own finding" "$(jq -r '[.data.findings[].text] | join("|")' "$D6/new-result.json" 2>/dev/null)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
