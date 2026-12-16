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
# (W5 retired, audit D-2: no id record is kept; a finding's id is its record's)
# (W6 retired, #2679: nothing adds findings to a result; they are records)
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
    # The try's design step, as build loads it: what a put-back finding is about (audit D5/F22).
    _BUILD_STEP_IDS=" DSSTEP-1 "
    output_summary_json="$D/build-summary.json"; build_verdict=fail; build_reason=x; scope_violation=true
    scope_violations=(tests/a-test.sh); _build_write_build_summary >/dev/null 2>&1
    echo "try1=$(_rids "$D")"
    scope_violations=(tests/b-test.sh); _build_write_build_summary >/dev/null 2>&1
    echo "try2=$(_rids "$D") list=$(_ids "$D/build-summary.json")"
) > "$TEST_TEMP_DIR/w1.log" 2>&1
assert_contains "[W1] try 1's finding is build's record BUCHCK-1" "$(cat "$TEST_TEMP_DIR/w1.log")" "try1=BUCHCK-1"
if grep -qx "try2=BUCHCK-1 BUCHCK-2 list=" "$TEST_TEMP_DIR/w1.log"; then assert_pass "[W1] try 2's other finding takes BUCHCK-2, never BUCHCK-1 again; no findings list"
else assert_fail "[W1] try 2's other finding takes BUCHCK-2, never BUCHCK-1 again; no findings list" "$(cat "$TEST_TEMP_DIR/w1.log")"; fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
