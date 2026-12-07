#!/usr/bin/env bash
# tests/unit/checks-handoff-test.sh — test-author's check waits on a SPEC it
# handed to design (#2574 R1 review; ADR-072 §5, amended 2026-11-20).
#
# Build's step check (plugins/agent/build/tests/build-step-handoff-test.sh) and
# issue-acceptance (issue-acceptance-per-item-test.sh PI7) wait on a part handed
# on; so does test-author's check. A lens waits on nothing: it reviews the whole
# change every round (#2584, lens-fresh-test.sh LF5). Design's check cannot: design has no output that carries a finding to
# another stage (ADR-072 §5, amended 2026-11-20).
#
# (TH1: test-author's check raises a SPEC no test can prove as a finding about
#  design's part, which reaches design by its kind and waits, open, until design
#  has run — ADR-077; test-author-reply-form-test.sh TR3, design-records-test.sh
#  DR6.)
# TH2 [change] the cap counts waits, not writes: a second not mine while the
#              part waits leaves the count at 1 and the wait's start unchanged
# TH3 [change] a receiver is a stage that runs before the waiting stage in the
#              run: a stage after it is none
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

cleanup_test_env
print_test_results
exit $((FAIL > 0))
