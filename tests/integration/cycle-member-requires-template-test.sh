#!/usr/bin/env bash
# tests/integration/cycle-member-requires-template-test.sh — what a loop member
# may require, as the template says it, and what a member taken from the saved
# state meets (#2640, ADR-068 §3; split from cycle-member-requires-test.sh to
# keep each file under 500 lines, ADR-076). The run through the real runner is
# cycle-member-requires-test.sh.
#
# [#2640/SPEC-1] a loop member's requires: names earlier members of its loop;
#                `all` is every one before it; any other name refuses the template
# [#2640/SPEC-1] a member of a map may not require anything (was a parallel group; ADR-078 §6)
# [#2640/SPEC-1] a member taken from the saved state counts as passed this round
#                when it passed
# [#2640/SPEC-1] simple.yaml gives build requires: [test-author]
# [C2] (audit C2, ADR-077) a required member failed by the one rule: it broke,
#      or something open waits on it — not its pass or fail
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "what a loop member may require, as the template says (#2640)"
setup_test_env "cycle-member-requires-template"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"; mkdir -p "$ZBUILD_STATE_DIR"
# shellcheck source=../../core/pipeline/cycle-orchestrator.sh
source "$REPO_ROOT/core/pipeline/cycle-orchestrator.sh"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"

# _tpl <build's requires line> [check's requires line] — a loop of design,
# writer, build and check, where build (and check) may require earlier members.
TPL="$TEST_TEMP_DIR/loop.yaml"
_tpl() {
    cat > "$TPL" <<EOF
id: requires-in-loop
name: A loop member requires earlier members
defaults:
  strategy: fanout
flow:
  - intake
  - build_loop

build_loop:
  type: cycle
  flow:
    - design
    - writer
    - build
    - check
  stop_run_on_fail: [design]
  max_iterations: 3
  on_max: halt

intake:
design:
writer:
  blocking: false
build:
  $1
check:
  ${2:-}
EOF
}
_load() { _TPL_STAGES=(); _TPL_CYCLES=(); load_template "$TPL" 2>"$TEST_TEMP_DIR/load.err" >/dev/null; }

# ── what the template may say ────────────────────────────────────────────────
print_test_section "what a loop member may require"
_tpl "requires: [writer]"
_load; assert_eq "[#2640/SPEC-1] a member requiring an earlier member loads" "0" "$?"
assert_eq "[#2640/SPEC-1] ...and requires it" "writer" "$(template_stage_requires build)"
_tpl "requires: all"
_load; assert_eq "[#2640/SPEC-1] requires: all loads in a loop" "0" "$?"
assert_eq "[#2640/SPEC-1] ...as every member before it in its loop, but one marked not blocking" \
    "design" "$(template_stage_requires build)"
_tpl "requires: [check]"
_load; assert_eq "[#2640/SPEC-1] a member requiring a later member refuses the template" "1" "$?"
assert_contains "[#2640/SPEC-1] ...saying which" "$(cat "$TEST_TEMP_DIR/load.err")" \
    "stage 'build' requires 'check', which is not a member its loop runs before it"
_tpl "requires: [intake]"
_load; assert_eq "[#2640/SPEC-1] a member requiring a stage outside its loop refuses the template" "1" "$?"
cat > "$TPL" <<'EOF'
id: requires-in-group
name: A group member requires a stage
defaults:
  strategy: fanout
flow:
  - intake
  - both
both:
  type: map
  elements:
    - left
    - right
  max_parallel: 2
intake:
left:
  requires: [intake]
right:
EOF
_load; assert_eq "[#2640/SPEC-1] a member of a map requiring a stage refuses the template" "1" "$?"
assert_contains "[#2640/SPEC-1] ...saying it runs inside a group" "$(cat "$TEST_TEMP_DIR/load.err")" "runs inside a group"

print_test_section "a member taken from the saved state"
# A resumed round takes the members before where it starts from the run's state
# (as --from-stage and a resume do); one saved as passed counts this round.
SF="$TEST_TEMP_DIR/from-state.json"
jq -n '{schema_version:1, stage_statuses:{}, updated_at:"seed"}' > "$SF"
_TPL_STAGES=(); _TPL_CYCLES=(); _tpl "requires: [writer]"; _load
_cycle_state_write_member_atomic "$SF" writer complete pass
blob="{}"; _CYCLE_ROUND_PASSED=" "; _cycle_member_from_state writer "$SF"
_u=""; _cycle_requires_unmet_v _u build
assert_eq "[#2640/SPEC-1] a member saved as passed meets what requires it" "" "$_u"
# Audit C2 (ADR-077): failed is the one rule — it broke, or something open
# waits on it; a member that judged its work "fail" with nothing waiting on it
# did not fail.
_cycle_state_write_member_atomic "$SF" writer complete error
blob="{}"; _CYCLE_ROUND_PASSED=" "; _cycle_member_from_state writer "$SF"
_u=""; _cycle_requires_unmet_v _u build
assert_eq "[#2640/SPEC-1] ...one saved as failed does not" "writer" "$_u"
_cycle_state_write_member_atomic "$SF" writer complete fail
blob="{}"; _CYCLE_ROUND_PASSED=" "; _cycle_member_from_state writer "$SF"
_u=""; state_dir="$TEST_TEMP_DIR/c2-state" _cycle_requires_unmet_v _u build
assert_eq "[C2] a member saved as judging its work fail, nothing waiting on it, meets what requires it" "" "$_u"
_cycle_state_write_member_atomic "$SF" writer complete pass
blob="{}"; _CYCLE_ROUND_PASSED=" "; _cycle_member_from_state writer "$SF"
# shellcheck source=../../scripts/lib/record-file.sh
declare -F zb_rec_new_v > /dev/null || source "$REPO_ROOT/scripts/lib/record-file.sh"
# The member writer is a stage of its own (ADR-078): its file runs the
# test-author plugin, so it is what makes tests in this run.
_c2s="$TEST_TEMP_DIR/c2-stages"; mkdir -p "$_c2s"; cp "$REPO_ROOT"/config/stages/*.yaml "$_c2s/"
sed 's/^id: test-author/id: writer/' "$_c2s/test-author.yaml" > "$_c2s/writer.yaml"
mv "$_c2s/test-author.yaml" "$TEST_TEMP_DIR/"   # its id prefix is writer's now
export ZBUILD_STAGES_ROOT="$_c2s"
unset ZBUILD_RECORDS_MAKERS ZBUILD_RECORDS_SEEN   # a run's own: this is another
mkdir -p "$TEST_TEMP_DIR/c2-state/artifacts"; _c2f=""
_c2t=""; ZBUILD_RUN_ID=c2 ZBUILD_STAGE_TRY=1 zb_rec_new_v _c2t "$TEST_TEMP_DIR/c2-state/artifacts/test-author-records.json" writer test TAFLAG "the flag prints its value" > /dev/null
ZBUILD_RUN_ID=c2 ZBUILD_STAGE_TRY=1 zb_rec_new_v _c2f "$TEST_TEMP_DIR/c2-state/artifacts/test-author-records.json" writer finding TAMISS "the flag's test checks nothing" \
    "$(jq -cn --arg i "$_c2t" '{about: $i, fix: "test"}')" > /dev/null
_u=""; state_dir="$TEST_TEMP_DIR/c2-state" _cycle_requires_unmet_v _u build
assert_eq "[C2] (setup) an open finding the writer raised" "TAMISS-1" "$_c2f"
assert_eq "[C2] a member saved as passing, with an open finding waiting on it, does not meet it" "writer" "$_u"
# The CI review: one ask for all it requires, as the run's gate (RQ13) — the
# records read once, not once a member. Counted by calling through the real one.
_TPL_STAGES=(); _TPL_CYCLES=(); _tpl "requires: [design, writer]"; _load
_cycle_state_write_member_atomic "$SF" design complete pass
# shellcheck disable=SC2034  # blob is read by _cycle_member_from_state
blob="{}"; _CYCLE_ROUND_PASSED=" "; _cycle_member_from_state design "$SF"; _cycle_member_from_state writer "$SF"
eval "_c2_real_$(declare -f zb_loop_waits_v)"; C2_N=0
# shellcheck disable=SC2329  # called by _cycle_requires_unmet_v
zb_loop_waits_v() { C2_N=$(( C2_N + 1 )); _c2_real_zb_loop_waits_v "$@"; }
_u=""; state_dir="$TEST_TEMP_DIR/c2-state" _cycle_requires_unmet_v _u build
assert_eq "[C2] two it requires, one with a finding waiting on it: that one named, the records read once" "writer|1" "$_u|$C2_N"
eval "$(declare -f _c2_real_zb_loop_waits_v | sed '1s/^_c2_real_//')"

print_test_section "zBuild's templates"
# simple.yaml's build loop has test-author; deployed.yaml's has none (design,
# build, test), so its build requires nothing and the template still loads.
_TPL_STAGES=(); _TPL_CYCLES=()
load_template "$REPO_ROOT/config/templates/simple.yaml" >/dev/null 2>&1
assert_eq "[#2640/SPEC-1] simple.yaml: build requires test-author" "test-author" "$(template_stage_requires build)"
_TPL_STAGES=(); _TPL_CYCLES=()
load_template "$REPO_ROOT/config/templates/deployed.yaml" >/dev/null 2>&1
assert_eq "[#2640/SPEC-1] deployed.yaml loads" "0" "$?"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
