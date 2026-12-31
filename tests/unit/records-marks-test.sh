#!/usr/bin/env bash
# tests/unit/records-marks-test.sh — Records marks what a call answers and what
# changed since the stage answered it, and numbers a record's list fields
# (ADR-067 §2): the engine alone says so, the same for every stage.
#
# RM1 [change] a record the stage sees and has not answered is marked
#     "answer this"
# RM2 [change] a record the stage answered, changed since, is marked "changed
#     since you answered it" and "answer this" again
# RM3 [change] a record's list field is numbered, so a part can be cited
# RM4 [change] a check's call: Records marks only what it answers (its stage's
#     choice), and draws in full a record a marked one names
# RM5 [change] the main call after it is marked by the main call's rule again
# RM6 [change] a record changed since the stage answered it shows its words
#     from then, so what changed is seen
# RM7 [change] a status voided only by a commit is not marked changed: the
#     record did not change
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "Records marks what a call answers and what changed (ADR-067 §2)"
setup_test_env "records-marks"
unset ZBUILD_STAGE_INPUTS ZBUILD_INPUTS_FLOW ZBUILD_MAP_ELEMENT ZBUILD_CALL_JUDGES 2>/dev/null || true
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
# shellcheck source=../../core/state/resume.sh
source "$REPO_ROOT/core/state/resume.sh"
# shellcheck source=../../core/pipeline/state_helpers.sh
source "$REPO_ROOT/core/pipeline/state_helpers.sh"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
# shellcheck source=../../scripts/lib/stage-record-answers.sh
source "$REPO_ROOT/scripts/lib/stage-record-answers.sh"

load_template "$REPO_ROOT/config/templates/simple.yaml" >/dev/null 2>&1 || assert_fail "simple.yaml loads" "load_template failed"
PROOT="$REPO_ROOT/plugins"
STATE="$TEST_TEMP_DIR/state"; ART="$STATE/artifacts"; mkdir -p "$ART"
export ZBUILD_STATE_DIR="$STATE" ZBUILD_ARTIFACT_DIR="$ART" ZBUILD_RUN_ID=run-1 ZBUILD_STAGE_TRY=1
init_state "$STATE/pipeline-state.json" run-1 7 >/dev/null 2>&1
zb_test_stages_root >/dev/null 2>&1

# The plan's step and a SPEC with its parts, as design writes them; then
# build's dispatch: the engine's blocks.
_s=""; zb_rec_new_v _s "$ART/design-output.json" design design-part DSSTEP "add the flag --keep" '{"type":"step","areas":["cli.sh"],"serves":["DSPRNT-1"],"work":["add --keep — serves DSPRNT-1"]}' >/dev/null
_p=""; zb_rec_new_v _p "$ART/design-output.json" design design-part DSPRNT "the tool prints its name" '{"type":"spec","tag":"code","requirements":["RQPRNT-1"],"parts":["When: the tool runs","Then: it prints its name"]}' >/dev/null
_update_stage_status "$STATE/pipeline-state.json" design complete
_records() {   # build's Records, drawn as a dispatch draws it
    local _idx _b
    _idx="$(_inputs_resolve_stage build "$PROOT" "$STATE")"
    _b=""; stage_blocks_write_v _b build "$STATE" "$REPO_ROOT/config/stages/build.yaml" "$PROOT" "$_idx" "$TEST_TEMP_DIR/repo-$1"
    cat "$_b/previous-work.md"
}
_line() { grep -F -- "- $2 " <<< "$1"; grep -F -- "- $2:" <<< "$1"; }

# ── RM1 / RM3 ────────────────────────────────────────────────────────────────
R1="$(_records 1)"
assert_contains "[RM1] a record build sees and has not answered is marked answer this" "$(_line "$R1" "$_s")" "- $_s (answer this): add the flag --keep"
assert_contains "[RM3] a list field is numbered" "$(_line "$R1" "$_p")" "parts: [1] When: the tool runs [2] Then: it prints its name"

# ── RM2 ──────────────────────────────────────────────────────────────────────
zb_rec_answer "$ART/build-output.json" build "$(zb_rec_message engine build "$_s" "" "$ART/design-output.json")" "$_s" holds "the step stands as written" '{}' >/dev/null 2>&1
R2="$(_records 2)"
if [[ "$(_line "$R2" "$_s")" == *"answer this"* ]]; then assert_fail "[RM2] [setup] once answered, it is no longer marked" "$(_line "$R2" "$_s")"
else assert_pass "[RM2] [setup] once answered, it is no longer marked"; fi
zb_rec_apply "$ART/design-output.json" design "$(jq -cn --arg i "$_s" '[{op: "reword", id: $i, at: "proposed", note: {text: "add the flag --keep, kept across runs"}}]')" >/dev/null 2>&1
R3="$(_records 3)"
assert_contains "[RM2] changed since build answered it: marked so, and answer this again" "$(_line "$R3" "$_s")" "- $_s (answer this; changed since you answered it): add the flag --keep, kept across runs"
assert_contains "[RM6] ...with its words when build answered it, so what changed is seen" "$(_line "$R3" "$_s")" "(when you answered it: add the flag --keep)"

# ── RM4 / RM5 ────────────────────────────────────────────────────────────────
# A check's call: its message owes build's own change, which names the step.
_c=""; zb_rec_new_v _c "$ART/build-output.json" build change BUFLAG "the flag is added" "$(jq -cn --arg s "$_s" '{type: "step-work", step: $s}')" >/dev/null
_idx="$(_inputs_resolve_stage build "$PROOT" "$STATE")"
_b=""; stage_blocks_write_v _b build "$STATE" "$REPO_ROOT/config/stages/build.yaml" "$PROOT" "$_idx" "$TEST_TEMP_DIR/repo-4"
export ZBUILD_STAGE_BLOCKS="$_b" ZBUILD_CURRENT_STAGE=build
_pw() { awk -v h="$_ZB_SP_PREV" -v e="$_ZB_SP_LIMITS" '$0 == h { on = 1; next } $0 == e { on = 0 } on' <<< "$1"; }
P4="$(_pw "$(stage_prompt_compose_text --answers "$_c" --fresh "own" "judge" "limits")")"
assert_contains "[RM4] a check's call: the record it answers, its stage's choice, is marked answer this" "$(_line "$P4" "$_c")" "- $_c (answer this): the flag is added"
assert_contains "[RM4] ...the step that record names is drawn in full, not marked" "$(_line "$P4" "$_s")" "- $_s (changed since you answered it): add the flag --keep, kept across runs"
if [[ "$P4" == *"$_s (answer this"* ]]; then assert_fail "[RM4] ...nothing else is marked" "$P4"
else assert_pass "[RM4] ...nothing else is marked"; fi
P5="$(_pw "$(stage_prompt_compose_text "own" "judge" "limits")")"
assert_contains "[RM5] the stage's main call after it: marked by the main call's rule again — the step its own change names is its word on it" "$(_line "$P5" "$_s")" "- $_s (changed since you answered it):"
if [[ "$P5" == *"$_c (answer this"* ]]; then assert_fail "[RM5] ...and the record the check answered is not marked" "$(_line "$P5" "$_c")"
else assert_pass "[RM5] ...and the record the check answered is not marked"; fi

# ── RM7 ──────────────────────────────────────────────────────────────────────
# A lens answers build's change at one commit; the branch moves on: its status
# is void, but the record itself did not change.
_ch=""; zb_rec_new_v _ch "$ART/build-output.json" build change BUKEEP "the flag is kept" "$(jq -cn --arg s "$_s" '{type: "step-work", step: $s}')" >/dev/null
export ZBUILD_BRANCH_COMMIT=aaaa
zb_test_index_dir "$ART"
_lm="" _lf=(); zb_stage_msg_v _lm _lf lens-correctness "$REPO_ROOT/config/stages/lens-correctness.yaml" "$ART/lens-correctness-output.json"
zb_rec_answer "$ART/lens-correctness-output.json" lens-correctness "$_lm" "$_ch" holds "it holds" '{}' >/dev/null 2>&1
export ZBUILD_BRANCH_COMMIT=bbbb
_l7="$(_line "$(zb_test_records_of lens-correctness "$ART"/*-output.json)" "$_ch")"
assert_contains "[RM7] (setup) a commit since voids the lens's status: answer this again" "$_l7" "(answer this"
if [[ "$_l7" == *"changed since you answered it"* ]]; then assert_fail "[RM7] ...but the record did not change: not marked changed" "$_l7"
else assert_pass "[RM7] ...but the record did not change: not marked changed"; fi
unset ZBUILD_BRANCH_COMMIT

cleanup_test_env
print_test_results
exit $((FAIL > 0))
