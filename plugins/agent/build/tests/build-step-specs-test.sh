#!/usr/bin/env bash
# plugins/agent/build/tests/build-step-specs-test.sh — build's step check is
# shown the SPECs each step serves, and a changed step is judged as a change
# (#2579 R2 R3; ADR-067 §6 §4, amended 2026-11-21; #2678: design's records,
# build's change records).
#
# Why: on #1764 run 44863026881 step 1 said "filter by the authenticated actor
# before scanning". DSCLA-23 said the code "only reads from comments authored
# by the authenticated actor". Build added a fallback that read any commenter;
# the step's check, shown only the step, passed it. Later step 1 gained the
# actor-filter clause; build answered "not needed — done in prior iterations"
# and the check, shown only the new text, accepted it.
#
# SS1 [R2] the step check is shown the text of each SPEC the step serves, with
#          its parts, and told the answer must not break any
# SS2 [R2] a SPEC a step serves changes: build's answer is judged again, the
#          check shown the SPEC as it is now
# SS3 [R3] a step whose words changed since build's answer was judged: the check
#          is shown the step as it was and as it is now, and told the new part
#          must be shown done — "done before" cannot cover it
# SS4 [R3] ...and build's own prompt marks the step as changed, with its old
#          and new words
# SS9 [review] each side of was / now is capped
# (SS5, SS7, SS8: a kept item text, and a step's place in the list, are gone —
#  build's answers are records by the step's id; record-view-test.sh V9.)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../../../tests/lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
print_test_header "build's step check sees the SPECs and the changes (#2579)"
setup_test_env "plugin-build-step-specs"
export ZBUILD_RUN_ID="build-specs-$$" ZBUILD_STAGE_TRY=1 ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/ev"; mkdir -p "$ZBUILD_EVENTS_DIR"; export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/e.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
# shellcheck source=../plugin.sh
source "$REPO_ROOT/plugins/agent/build/plugin.sh" >/dev/null 2>&1
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=build
set +e

R="$TEST_TEMP_DIR/repo"; A="$TEST_TEMP_DIR/art"; mkdir -p "$R/core" "$A"
( cd "$R" && git init -q -b main && git config user.email t@t && git config user.name t
  printf 'scan() { :; }\n' > core/holder.sh && git add -A && git commit -q -m base
  git checkout -q -b feature && printf 'scan() { :; }\nbody="$(comments_by_actor)"\n' > core/holder.sh && git commit -qam step ) >/dev/null 2>&1
ZBUILD_RUN_START_COMMIT="$(git -C "$R" rev-parse main)"; export ZBUILD_REPO_ROOT="$R" ZBUILD_RUN_START_COMMIT
SPEC23='the holder is read only from comments authored by the authenticated actor'
D="$(zb_test_design "$A" "DSCLAI: proposed — $SPEC23
type: spec
tag: code
requirements: RQCLAI-1
parts: When: another user posts a holder comment
parts: Then: the holder is unchanged

DSSTEP: proposed — scan the comments for the holder
type: step
areas: core/holder.sh
serves: DSCLAI-1")"
RF="$TEST_TEMP_DIR/reply.txt"; PF="$TEST_TEMP_DIR/p.txt"; printf 'p\n' > "$PF"
: > "$TEST_TEMP_DIR/judged"
route_to_model() { printf 'x\n' >> "$TEST_TEMP_DIR/judged"; printf '%s' "$2" > "$TEST_TEMP_DIR/jp"; printf 'BUSTEP-1: holds — it holds\n'; }
_check() { : > "$TEST_TEMP_DIR/judged"; _build_steps_load "$D"; _build_steps_check "$R" "$A" T2; grep -c x "$TEST_TEMP_DIR/judged"; }
_design_note() { zb_test_design "$A" "$1" > /dev/null || echo "fixture: design refused the change" >&2; }
_build_steps_load "$D"
printf 'BUSTEP: done — reads the comments\nstep: DSSTEP-1\nquote: core/holder.sh | body="$(comments_by_actor)"\n' > "$RF"
_BUILD_REPLY_FILE="$RF" _build_take "$R" "$A" "$PF" T2 > /dev/null || echo "fixture: build's take: $_BUILD_TAKE_WHY" >&2

# ── SS1 ──────────────────────────────────────────────────────────────────────
print_test_section "SS1: the check is shown the SPECs the step serves"
_check > /dev/null
_jp="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/jp")"
assert_contains "[SS1] the SPEC's text is under what the check judges against" "$_jp" "DSCLAI-1: $SPEC23"
assert_contains "[SS1] ...with its parts" "$_jp" "Then: the holder is unchanged"
assert_contains "[SS1] ...and the answer must not break any of them" "$_jp" "breaks one of those SPECs does not hold"

# ── SS2 ──────────────────────────────────────────────────────────────────────
print_test_section "SS2: a SPEC the step serves changes"
assert_eq "[SS2] setup: nothing changed, the kept verdict is used" "0" "$(_check)"
_design_note "DSCLAI-1: proposed — the holder is read only from the actor's own comments, never another user's"
assert_eq "[SS2] the SPEC changed: build's answer is judged again" "1" "$(_check)"
assert_contains "[SS2] ...shown the SPEC as it is now" "$(cat "$TEST_TEMP_DIR/jp")" "never another user's"

# ── SS3 / SS4 ────────────────────────────────────────────────────────────────
print_test_section "SS3: the step's words changed"
_design_note "DSSTEP-1: proposed — scan the comments for the holder, filtering by the authenticated actor first"
# Build's prompt is made before its check runs.
_build_steps_load "$D"; _l=""; _build_steps_list_v _l "$A"
assert_contains "[SS4] build's prompt marks the step as changed, with its old words" "$_l" "it was: scan the comments for the holder"
assert_eq "[SS3] the step changed: build's answer is judged again" "1" "$(_check)"
_jp="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/jp")"
assert_contains "[SS3] the check is shown the step as it was" "$_jp" "was: scan the comments for the holder"
assert_contains "[SS3] ...and as it is now" "$_jp" "now: scan the comments for the holder, filtering by the authenticated actor first"
assert_contains "[SS3] ...and told \"done before\" cannot cover the new part" "$_jp" '"done before" cannot cover it'
_build_steps_load "$D"; _l=""; _build_steps_list_v _l "$A"
if [[ "$_l" == *"it was:"* ]]; then assert_fail "[SS4] once its answer is judged again, the step is no longer marked changed" "$_l"
else assert_pass "[SS4] once its answer is judged again, the step is no longer marked changed"; fi

# ── SS9 ──────────────────────────────────────────────────────────────────────
print_test_section "SS9: caps"
_long="$(printf 'a%.0s' {1..1500})"
_e=""; judge_changed_entry_v _e "x" "$_long" "$_long"
assert_eq "[SS9] each side of was / now is capped" "0" "$([[ "$_e" == *"$_long"* ]] && echo 1 || echo 0)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
