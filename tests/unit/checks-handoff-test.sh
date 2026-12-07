#!/usr/bin/env bash
# tests/unit/checks-handoff-test.sh — test-author's check waits on a SPEC it
# handed to design (#2574 R1 review; ADR-072 §5, amended 2026-11-20).
#
# issue-acceptance (issue-acceptance-per-item-test.sh PI7) waits on a part
# handed on. A lens waits on nothing: it reviews the whole change every round
# (#2584, lens-fresh-test.sh LF5). Build and test-author keep records (#2678):
# a finding reaches the stage its kinds name, and waits open until it runs.
#
# (TH1: test-author's check raises a SPEC no test can prove as a finding about
#  design's part, which reaches design by its kind and waits, open, until design
#  has run — ADR-077; test-author-reply-form-test.sh TR3, design-records-test.sh
#  DR6.)
# TH2 [change] the cap counts waits, not writes: a second not mine while the
#              part waits leaves the count at 1 and the wait's start unchanged
# TH3 [change] a receiver is a stage that runs before the waiting stage in the
#              run: a stage after it is none
# HO5 [change] (from build-step-handoff-test.sh, #2574) the stages a finding is
#              handed to are the stages of this run that take the topic of the
#              output carrying it
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "test-author's check waits on a SPEC handed to design (#2574)"
setup_test_env "checks-handoff"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"

print_test_section "TH2: the cap counts waits, not writes"
# shellcheck source=../../scripts/lib/judge.sh
source "$REPO_ROOT/scripts/lib/judge.sh"
H="$TEST_TEMP_DIR/th2"; mkdir -p "$H/runtime/dispatched" "$H/a"
KF="$H/a/x-judged.json"
ZBUILD_STATE_DIR="$H" judge_handoff_put "$KF" step-1 test-author "not mine" "f"
_judge_handoff_paths HP HC "$KF" step-1   # the writer's own paths (#2611: in handoffs/)
touch -t 202001010000 "$HP"; : > "$H/after"
ZBUILD_STATE_DIR="$H" judge_handoff_put "$KF" step-1 test-author "not mine again" "f"; _rc=$?
assert_eq "[TH2] a second not mine while it waits: taken, rc 0" "0" "$_rc"
assert_eq "[TH2] ...the count stays at 1" "1" "$(cat "$HC")"
assert_eq "[TH2] ...and the wait's start is unchanged" "old" "$([[ "$HP" -nt "$H/after" ]] && echo new || echo old)"
assert_eq "[#2611] the hand-off is in its own folder" "$H/a/handoffs/x-judged-handed-step-1" "$HP"

print_test_section "TH3: a receiver runs before the waiting stage"
_rcv=""
ZBUILD_INPUTS_FLOW="design build test-author" ZBUILD_CURRENT_STAGE=build \
    judge_handoff_own_receivers_v _rcv "$REPO_ROOT/plugins/agent/test-author/manifest.yaml"
assert_eq "[TH3] test-author's handoff topic is design's; design runs before build" "design" "$_rcv"
ZBUILD_INPUTS_FLOW="build design" ZBUILD_CURRENT_STAGE=build \
    judge_handoff_own_receivers_v _rcv "$REPO_ROOT/plugins/agent/test-author/manifest.yaml"
assert_eq "[TH3] design after build: no receiver" "" "$_rcv"

print_test_section "HO5: who a finding is handed to"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
AD="$TEST_TEMP_DIR/ho5"; mkdir -p "$AD"
export ZBUILD_INPUTS_FLOW="design test-author build test issue-acceptance"
judge_handoff_receivers_v _rcv "$REPO_ROOT/plugins/agent/issue-acceptance/manifest.yaml" "$AD" "IAFND-9"
assert_eq "[HO5] no output of issue-acceptance's carries IAFND-9: no stage" "" "$_rcv"
stage_result_write "$AD/issue-acceptance-test-result.json" fail "one" \
    '{"findings":[{"n":1,"id":"IAFND-9","text":"IAFND-9: tests/claim-test.sh: it pins the old label"}]}' >/dev/null
judge_handoff_receivers_v _rcv "$REPO_ROOT/plugins/agent/issue-acceptance/manifest.yaml" "$AD" "IAFND-9"
assert_eq "[HO5] its test-findings output carries it: test-author, a stage of this run" "test-author" "$_rcv"
ZBUILD_INPUTS_FLOW="design build" judge_handoff_receivers_v _rcv "$REPO_ROOT/plugins/agent/issue-acceptance/manifest.yaml" "$AD" "IAFND-9"
assert_eq "[HO5] ...no test-author in the run: no stage" "" "$_rcv"
unset ZBUILD_INPUTS_FLOW

cleanup_test_env
print_test_results
exit $((FAIL > 0))
