#!/usr/bin/env bash
# tests/unit/stage-sees-test.sh — each stage lists, in its manifest, the kinds
# it answers (gives each a status; a record waits on it) and the kinds it only
# sees, each kind on one list (ADR-077, ADR-067 §2): Records shows both, and a
# stage's own text copies no record, so a kind a stage works from is listed.
#
# SE1 [change] each lens answers the change and the tests, scope the
#     requirements and the plan's parts too; every other lens sees the issue
#     and the plan's parts, tests the requirements too
# SE2 [change] design, test-author and issue-acceptance see the issue's text,
#     issue-acceptance the plan's parts too; intake answers it; what each
#     answers is unchanged
# SE3 [change] a kind a stage only sees: Records draws its record in full,
#     the call owes it no status, and the record does not wait on the stage
# SE4 [change] Records tells the stage a kind it only sees is not its to
#     answer
# SE5 [change] a kind a stage only sees is drawn whole: no part of it waits
#     for an answer the stage never gives
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$REPO_ROOT/scripts/lib/helpers.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "each stage lists the kinds it answers and those it only sees"
setup_test_env "stage-sees"
unset ZBUILD_STAGE_INPUTS ZBUILD_INPUTS_FLOW ZBUILD_MAP_ELEMENT ZBUILD_RECORDS_SEEN ZBUILD_RECORDS_MAKERS 2>/dev/null || true
# shellcheck source=../../scripts/lib/manifest-records.sh
source "$REPO_ROOT/scripts/lib/manifest-records.sh"

# _list <stage> <answers|sees> — its kinds, sorted, one line
_list() {
    local s=""; zb_manifest_records_v s "$REPO_ROOT/config/stages/$1.yaml" "$2"
    tr ' ' '\n' <<< "$s" | sort | tr '\n' ' ' | sed 's/ $//'
}

print_test_section "SE1: each lens"
for l in correctness performance red-team rules security sre; do
    assert_eq "[SE1] lens-$l answers the change and the tests" "change test" "$(_list "lens-$l" answers)"
    assert_eq "[SE1] lens-$l sees the issue and the plan's parts" "design-part issue-text" "$(_list "lens-$l" sees)"
done
assert_eq "[SE1] lens-tests answers the change and the tests" "change test" "$(_list lens-tests answers)"
assert_eq "[SE1] lens-tests sees the issue, the plan's parts and the requirements" "design-part issue-text requirement" "$(_list lens-tests sees)"
assert_eq "[SE1] lens-scope answers the requirements and the plan's parts too" "change design-part requirement test" "$(_list lens-scope answers)"
assert_eq "[SE1] lens-scope sees the issue" "issue-text" "$(_list lens-scope sees)"

print_test_section "SE2: the stages that work from the issue"
assert_eq "[SE2] design answers the requirements" "requirement" "$(_list design answers)"
assert_eq "[SE2] design sees the issue" "issue-text" "$(_list design sees)"
assert_eq "[SE2] test-author answers the plan's parts and the requirements" "design-part requirement" "$(_list test-author answers)"
assert_eq "[SE2] test-author sees the issue" "issue-text" "$(_list test-author sees)"
assert_eq "[SE2] issue-acceptance answers the requirements and the change" "change requirement" "$(_list issue-acceptance answers)"
assert_eq "[SE2] issue-acceptance sees the plan's parts and the issue" "design-part issue-text" "$(_list issue-acceptance sees)"
assert_eq "[SE2] intake answers the issue" "issue-text" "$(_list intake answers)"
assert_eq "[SE2] build answers the plan's parts and the tests, and sees nothing more" "design-part test|" "$(_list build answers)|$(_list build sees)"

print_test_section "SE3: a kind a stage only sees"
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
# shellcheck source=../../scripts/lib/records-seen.sh
source "$REPO_ROOT/scripts/lib/records-seen.sh"
load_template "$REPO_ROOT/config/templates/simple.yaml" >/dev/null 2>&1 || assert_fail "simple.yaml loads" "load_template failed"
PROOT="$REPO_ROOT/plugins"
STATE="$TEST_TEMP_DIR/state"; ART="$STATE/artifacts"; mkdir -p "$ART"
export ZBUILD_STATE_DIR="$STATE" ZBUILD_ARTIFACT_DIR="$ART" ZBUILD_RUN_ID=run-1 ZBUILD_STAGE_TRY=1
init_state "$STATE/pipeline-state.json" run-1 7 >/dev/null 2>&1
zb_test_stages_root >/dev/null 2>&1
# Design's step, held by every stage that answers the plan's parts.
_s=""; zb_rec_new_v _s "$ART/design-output.json" design design-part DSSTEP "add the flag --keep" '{"type":"step","areas":["cli.sh"],"serves":["DSPRNT-1"],"work":["add --keep — serves DSPRNT-1"]}' >/dev/null
for _st in test-author build lens-scope; do
    zb_rec_answer "$ART/$_st-output.json" "$_st" "$(zb_rec_message engine "$_st" "$_s" "" "$ART/design-output.json")" "$_s" holds "it holds" '{}' >/dev/null 2>&1
done
for _st in design test-author build test; do _update_stage_status "$STATE/pipeline-state.json" "$_st" complete; done
export ZBUILD_CURRENT_STAGE=issue-acceptance
_inputs_stage_env issue-acceptance "$PROOT" "$STATE"
_b=""; stage_blocks_write_v _b issue-acceptance "$STATE" "$REPO_ROOT/config/stages/issue-acceptance.yaml" "$PROOT" "$ZBUILD_STAGE_INPUTS" "$TEST_TEMP_DIR"
export ZBUILD_STAGE_BLOCKS="$_b"
_pw="$(awk -v h="$_ZB_SP_PREV" -v e="$_ZB_SP_LIMITS" '$0 == h { on = 1; next } $0 == e { on = 0 } on' <<< "$(stage_prompt_compose_text --fresh own judge limits)")"
assert_contains "[SE3] issue-acceptance's Records draws the plan's step in full, every stage that answers it holding it" "$_pw" "- $_s: add the flag --keep"
_grp() { awk -v g="### $1:" 'index($0, g) == 1 { on = 1; next } on && /^### / { on = 0 } on && NF { print }' <<< "$_pw"; }
_g4="$(_grp design-part)"
assert_eq "[SE4] the plan's parts, which issue-acceptance only reads: drawn, none marked to answer, the group saying it gives no answer" "yes|no|yes" \
    "$([[ "$_g4" == *"- $_s"* ]] && echo yes || echo no)|$([[ "$_g4" == *"answer this"* ]] && echo yes || echo no)|$([[ "$(head -n1 <<< "$_g4")" == *"no answer"* ]] && echo yes || echo no)"
_m=""; _f=(); zb_stage_msg_v _m _f "" "" "$ART/issue-acceptance-output.json" 2>/dev/null
assert_eq "[SE3] its call carries the step and owes it no status" "carried, not owed" \
    "$(jq -r --arg s "$_s" 'if (.carries | index([$s])) then (if (((.owes // []) + (.due // [])) | index([$s])) then "owed" else "carried, not owed" end) else "not carried" end' <<< "$_m" 2>/dev/null)"
_seen=""; zb_records_seen_v _seen "$PROOT" design test-author build test issue-acceptance
assert_eq "[SE3] the step waits on the stages that answer the plan's parts, not on issue-acceptance" "build,test-author" \
    "$(tr ' ' '\n' <<< "$_seen" | sed -n 's/^design-part://p' | tr ',' '\n' | sort | paste -sd, -)"

print_test_section "SE5: a kind a stage only sees is drawn whole"
# 30 parts: a read group is never answered, so none may wait for an answer.
for _i in $(seq 2 30); do zb_rec_new_v _x "$ART/design-output.json" design design-part "DSPT$(printf '%02d' "$_i")" "part $_i" '{"type":"decision"}' >/dev/null; done
_b=""; stage_blocks_write_v _b issue-acceptance "$STATE" "$REPO_ROOT/config/stages/issue-acceptance.yaml" "$PROOT" "$ZBUILD_STAGE_INPUTS" "$TEST_TEMP_DIR"
export ZBUILD_STAGE_BLOCKS="$_b"
_pw="$(awk -v h="$_ZB_SP_PREV" -v e="$_ZB_SP_LIMITS" '$0 == h { on = 1; next } $0 == e { on = 0 } on' <<< "$(stage_prompt_compose_text --fresh own judge limits)")"
_dg="$(awk '/^### design-part:/ { on = 1; next } on && /^### / { on = 0 } on' <<< "$_pw")"
assert_eq "[SE5] all 30 of the plan's parts are drawn, none held back for an answer that never comes" "30|0" \
    "$(grep -c '^- DS' <<< "$_dg" || true)|$(grep -c 'not shown' <<< "$_dg" || true)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
