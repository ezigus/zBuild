#!/usr/bin/env bash
# tests/integration/loop-member-waits-test.sh — a stage in a loop runs only
# when something waits on it (audit D, F11; worded with the user 2026-12-13:
# the same "waits on" that ends a loop and fails a stage).
#
# Why: a loop member ran every round whether or not anything was left for it,
# a model call each time. Something waits on a member when an open finding is
# meant for it, a record of a kind it sees waits for its status since its
# latest change, or a record of its own waits on itself; otherwise the engine
# skips it, with no dispatch, and says so. Records are written with the
# library's own writers, as the stages write them, and read through the run's
# input index, by declared type.
#
# W1 [change] a record waiting for a member's status: the member runs
# W2 [change] nothing waits on a member: it is not dispatched, the engine says
#     so naming the member, and the loop ends with nothing open
# W3 [change] a finding meant for a member brings it back the next round, and
#     the raiser runs after it to close it; a member nothing waits on that
#     round is skipped
# W4 [change] a member whose records cannot be read is run, never skipped as
#     nothing waiting
# W5 [change] a run in which no stage keeps records (the run's who-sees-what and
#     makers empty, as the engine makes them from stages that keep none): every
#     member runs, under set -u
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a stage in a loop runs only when something waits on it (audit D)"
setup_test_env "loop-member-waits"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"; mkdir -p "$ZBUILD_STATE_DIR"
export ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins" ZBUILD_RUN_ID="run-w" ZBUILD_STAGE_TRY=1
# shellcheck source=../../core/pipeline/cycle-orchestrator.sh
source "$REPO_ROOT/core/pipeline/cycle-orchestrator.sh"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"

TPL="$TEST_TEMP_DIR/loop.yaml"
cat > "$TPL" <<'EOF'
id: waits-loop
name: A loop whose members run when something waits on them
defaults:
  strategy: fanout
flow:
  - intake
  - work_loop
work_loop:
  type: cycle
  flow:
    - design
    - build
  max_iterations: 3
  on_max: halt
intake:
  gate: auto
design:
  gate: auto
build:
  gate: auto
EOF

ART="$ZBUILD_STATE_DIR/artifacts"
LOG="$TEST_TEMP_DIR/dispatch.log"
_ans() { zb_rec_answer "$1" "$2" "$(zb_rec_message engine "$2" "$3" "$3" "$5")" "$3" "$4" "checked" '{}' "$5" > /dev/null; }
# What each member does when dispatched, with the library's writers:
# design states its status on intake's requirement and makes a design part (or
# answers build's finding about it); build states its status on the part and,
# in the rounds BUILD_FINDS names, raises a finding meant for design; a finding
# design answered, build closes.
# shellcheck disable=SC2329  # called by the orchestrator
cycle_dispatch_stage() {
    local stage="$1" iter="$2" _id _f
    printf '%s|iter=%s\n' "$stage" "$iter" >> "$LOG"
    _CYCLE_DISPATCH_VERDICT="pass"; _CYCLE_DISPATCH_STATUS="complete"; _CYCLE_DISPATCH_REPORT="{}"
    case "$stage" in
        design)
            [[ -n "$_RQ" ]] && _ans "$ART/design-records.json" design "$_RQ" holds "$ART/intake-records.json"
            if [[ -z "${_DP:-}" ]]; then
                zb_rec_new_v _DP "$ART/design-records.json" design design-part DSPART "the flag is read once" \
                    '{"type": "decision"}' > /dev/null
            fi
            _f="$(jq -r '[.records[]? | select(.kind == "finding" and .state == "open") | .id][0] // ""' "$ART/build-records.json" 2>/dev/null)"
            [[ -n "$_f" ]] && _ans "$ART/design-records.json" design "$_f" fixed "$ART/build-records.json"
            ;;
        build)
            _ans "$ART/build-records.json" build "$_DP" holds "$ART/design-records.json"
            _f="$(jq -r '[.records[]? | select(.kind == "finding" and .state == "open") | .id][0] // ""' "$ART/build-records.json" 2>/dev/null)"
            [[ -n "$_f" ]] && zb_rec_move "$ART/build-records.json" build "$_f" closed > /dev/null
            if [[ " ${BUILD_FINDS:-} " == *" $iter "* ]]; then
                zb_rec_new_v _id "$ART/build-records.json" build finding BUFIX "the part misses the flag's default" \
                    "$(jq -cn --arg d "$_DP" '{type: "handed", about: $d, fix: "design-part"}')" > /dev/null
            fi
            ;;
    esac
    return 0
}

# _fresh — a new issue: intake's requirement, nothing else.
_fresh() {
    rm -rf "$ART"; mkdir -p "$ART"; _DP=""; _RQ=""
    zb_rec_new_v _RQ "$ART/intake-records.json" intake requirement RQFLAG "the tool reads the flag once" > /dev/null
}
# _run — the loop, from a fresh state file, over the records in $ART.
_run() {
    : > "$LOG"; : > "$ZBUILD_EVENTS_JSONL"
    local sf="$ZBUILD_STATE_DIR/pipeline-state.json"
    rm -f "$sf" "$sf.bak" "$sf.lock"
    jq -n '{schema_version:1, stage_statuses:{}, updated_at:"seed"}' > "$sf"
    _TPL_STAGES=(); _TPL_CYCLES=()
    load_template "$TPL" >/dev/null 2>&1 || { echo "load_template failed" >&2; return 99; }
    cycle_orchestrator_run work_loop "$ZBUILD_STATE_DIR" "$sf" >/dev/null 2>&1
    RUN_RC=$?
}
_ran() { grep -c "^$1|iter=$2\$" "$LOG" || true; }
_skipped() { jq -r --arg m "$1" --arg i "$2" 'select(.type == "cycle.member.skipped" and .data.stage == $m and .data.iter == $i) | .data.reason' "$ZBUILD_EVENTS_JSONL" 2>/dev/null; }

print_test_section "W1: something waits on each member"
_fresh; _run
assert_eq "[W1] design runs: intake's requirement waits for its status" "1" "$(_ran design 1)"
assert_eq "[W1] build runs: design's part waits for its status" "1" "$(_ran build 1)"
assert_eq "[W1] the loop ends after the round, nothing open: two dispatches, rc 0" "2|0" "$(grep -c '|iter=' "$LOG")|$RUN_RC"

print_test_section "W2: nothing waits on a member"
_run
assert_eq "[W2] the same records again: design is not dispatched" "0" "$(_ran design 1)"
assert_eq "[W2] ...nor build" "0" "$(_ran build 1)"
assert_eq "[W2] the engine says design was skipped, and why" "nothing waits on it" "$(_skipped design 1)"
assert_eq "[W2] ...and build" "nothing waits on it" "$(_skipped build 1)"
assert_eq "[W2] the loop ends with nothing open" "0" "$RUN_RC"

print_test_section "W3: a finding brings back the member it is meant for"
_fresh; BUILD_FINDS="1" _run
assert_eq "[W3] round 2: design runs, build's finding is meant for it" "1" "$(_ran design 2)"
assert_eq "[W3] ...build runs after it: the answered finding waits on its raiser" "1" "$(_ran build 2)"
assert_eq "[W3] round 3 does not run: nothing waits after build closed it" "00" "$(_ran design 3)$(_ran build 3)"
assert_eq "[W3] the loop ends with nothing open" "0" "$RUN_RC"

print_test_section "W4: records that cannot be read"
_fresh; _run
printf 'not json' > "$ART/design-records.json"
_run
assert_eq "[W4] a records file that cannot be read: design is run, not skipped" "1" "$(_ran design 1)"
assert_eq "[W4] ...and no skip is said for it" "" "$(_skipped design 1)"

print_test_section "W5: a run whose stages keep no records"
printf 'id: plain\nruns: none\n' > "$TEST_TEMP_DIR/plain.yaml"
_fresh
( set -u; ZBUILD_RECORDS_SEEN="" ZBUILD_RECORDS_MAKERS=""
  zb_records_seen_v ZBUILD_RECORDS_SEEN "$ZBUILD_PLUGINS_ROOT" "$TEST_TEMP_DIR/plain.yaml"
  zb_records_makers_v ZBUILD_RECORDS_MAKERS "$ZBUILD_PLUGINS_ROOT" "$TEST_TEMP_DIR/plain.yaml"
  export ZBUILD_RECORDS_SEEN ZBUILD_RECORDS_MAKERS; _run; printf '%s' "$RUN_RC" > "$TEST_TEMP_DIR/w5.rc" )
assert_eq "[W5] (fixture) no stage keeps records: the lists are empty" "" "$( source "$REPO_ROOT/scripts/lib/records-seen.sh"; _v=""; zb_records_seen_v _v "$ZBUILD_PLUGINS_ROOT" "$TEST_TEMP_DIR/plain.yaml"; printf '%s' "$_v")"
assert_eq "[W5] design is dispatched, and build" "1|1" "$(_ran design 1)|$(_ran build 1)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
