#!/usr/bin/env bash
# tests/unit/stage-router-test.sh — one router decides what a stage is shown,
# what its reply may answer and what it owes (audit 2026-12-10 B: F1, D1, F2,
# F29, F31; ADR-077).
#
# Why: what a stage was shown (Previous work) and what its reply was read
# against (its message: what it carries and owes) came from two routers that
# disagreed — on a not-mine answer's re-pointing, on the 25-record cap, on the
# records it sees. A stage could be shown a finding it was refused for
# answering, or owe an answer to one it never saw, and the take ended
# unusable; build and test-author could not state holds on the design parts
# and tests they see. Now one selection makes both.
#
# SR1 [change] for each stage, the records Previous work draws for it are
#              exactly those its message carries, and it owes exactly the
#              findings meant for it drawn in full with no current answer of
#              its own
# SR2 [change] a not-mine answer re-points a finding by kind: the kind's
#              creator is then shown it and owes it an answer
# SR3 [change] (F2) a stage's message carries the records of the kinds it
#              sees: build's reply stating holds on a design part it sees is
#              read with no problem, an answer in its own file
# SR4 [change] the cap: of more findings than a group shows, those shown are
#              those carried and owed; the rest wait, said so
# SR5 [change] (F29) records are read only through the input index: a records
#              file in the folder that the index does not name routes nothing
# SR6 [change] the cap holds back only what a stage has answered: with the
#              findings it was shown answered and still open, the ones that
#              waited are shown and owed next
# SR7 [change] a stage's own records are never capped: each stays in its
#              message, so its reply can move any of them
# SR8 [change] SR1 for a lens, a stage a map lists (ADR-054): its records, written
#              under its stage id (lens-correctness), are its own
#              in Previous work as in its message
# SR9 [guard] the one-line cap: a group shows 40 of the records a stage has
#              stated its status on; the rest are not carried, and said so
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "one router: what a stage is shown, may answer and owes (audit B)"
setup_test_env "stage-router"
unset ZBUILD_STAGE_INPUTS ZBUILD_INPUTS_FLOW ZBUILD_MAP_ELEMENT ZBUILD_RECORDS_MAKERS ZBUILD_RECORDS_SEEN ZBUILD_RECORDS_KINDS 2>/dev/null || true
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
# shellcheck source=../../scripts/lib/stage-record-answers.sh
source "$REPO_ROOT/scripts/lib/stage-record-answers.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"

load_template "$REPO_ROOT/config/templates/simple.yaml" >/dev/null 2>&1 || assert_fail "simple.yaml loads" "load_template failed"
PROOT="$REPO_ROOT/plugins"
STATE="$TEST_TEMP_DIR/state"; ART="$STATE/artifacts"; mkdir -p "$ART"
export ZBUILD_STATE_DIR="$STATE" ZBUILD_ARTIFACT_DIR="$ART" ZBUILD_RUN_ID=run-1 ZBUILD_STAGE_TRY=1
init_state "$STATE/pipeline-state.json" run-1 7 >/dev/null 2>&1

# The records Previous work draws for <stage>, by id, in name order: those in
# full, those one line each, and its own done and closed lists.
_drawn() {
    local idx pw; idx="$(_inputs_resolve_stage "$1" "$PROOT" "$STATE")"
    pw="$(_stage_block_previous_work "$1" "$STATE" "$PROOT" "$idx" "")"
    { grep -oE '^(- |  · )[A-Z]{2}[A-Z][A-Z0-9]{2,3}-[0-9]+( \(|:)' <<< "$pw" | grep -oE '[A-Z]{2}[A-Z][A-Z0-9]{2,3}-[0-9]+'
      grep -E '^(Done, leave as is|Removed, never bring back): ' <<< "$pw" | sed 's/^[^:]*: //' | tr ',' '\n' | tr -d ' '
    } | sort -u | tr '\n' ' '
}
# The ones it draws in full that another stage raised: by its id, whose
# prefix is not the stage's own (no line says who raised it, #2863).
_drawn_full_others() {
    local idx pw px; idx="$(_inputs_resolve_stage "$1" "$PROOT" "$STATE")"
    pw="$(_stage_block_previous_work "$1" "$STATE" "$PROOT" "$idx" "")"
    px="$(sed -n 's/^id_prefix:[[:space:]]*"\{0,1\}\([A-Z][A-Z]\).*/\1/p' "$REPO_ROOT/config/stages/$1.yaml")"
    grep -oE "^- [A-Z]{2}[A-Z][A-Z0-9]{2,3}-[0-9]+:" <<< "$pw" | grep -oE '[A-Z]{2}[A-Z][A-Z0-9]{2,3}-[0-9]+' \
        | grep -v "^${px:-ZZ}" | sort -u | tr '\n' ' '
}
# <stage>'s message, as its take reads its reply against (the one router).
_msg() {
    # shellcheck disable=SC2034  # read by zb_stage_msg_v
    local _m="" _fs=() ZBUILD_STAGE_INPUTS ZBUILD_STAGE_READERS ZBUILD_STAGE_RECORDS
    _inputs_stage_env "$1" "$PROOT" "$STATE"
    zb_stage_msg_v _m _fs "$1" "$REPO_ROOT/config/stages/$1.yaml" "$ART/$1-output.json" || { echo "rc $?"; return; }
    printf '%s\n' "$_m"
}
_carries() { _msg "$1" "$2" | jq -r '.carries | sort | join(" ")' | sed 's/$/ /;s/^ $//'; }
_owes() { _msg "$1" "$2" | jq -r '.owes | sort | join(" ")' | sed 's/$/ /;s/^ $//'; }

# The run's records, each made by its own stage.
_p="" _t="" _c="" _r=""
zb_rec_new_v _r "$ART/intake-output.json" intake requirement RQFLAG "add a flag" > /dev/null
zb_rec_new_v _p "$ART/design-output.json" design design-part DSSTEP "add the flag to the parser" > /dev/null
zb_rec_new_v _t "$ART/test-author-output.json" test-author test TATSTA "the flag test" '{"file": "tests/a-test.sh"}' > /dev/null
zb_rec_new_v _c "$ART/build-output.json" build change BUCHNG "the parser change" '{"step": "'"$_p"'"}' > /dev/null
TE="$ART/test-output.json"
_f1="" _f2="" _f3=""
zb_rec_new_v _f1 "$TE" test finding TEAAAA "a-test fails" "$(jq -cn --arg t "$_t" '{about: $t, fix: "test change"}')" > /dev/null
zb_rec_new_v _f2 "$TE" test finding TEBBBB "the parser drops the flag" "$(jq -cn --arg c "$_c" '{about: $c, fix: "change"}')" > /dev/null
zb_rec_new_v _f3 "$TE" test finding TECCCC "the step is wrong" "$(jq -cn --arg p "$_p" '{about: $p, fix: "design-part"}')" > /dev/null

# ── SR1 ──────────────────────────────────────────────────────────────────────
for _s in design:agent/design test-author:agent/test-author build:agent/build; do
    _st="${_s%%:*}"
    assert_eq "[SR1] $_st: what Previous work draws is what its message carries" "$(_drawn "$_st")" "$(_carries "$_st" "${_s#*:}")"
    # Of another stage's records drawn in full, the findings (by kind, as the
    # records say), whoever raised them.
    _fk="$(jq -rs '[.[].records[] | select(.kind == "finding") | .id] | join(" ")' "$ART"/*-output.json)"
    _df=""; for _i in $(_drawn_full_others "$_st"); do [[ " $_fk " == *" $_i "* ]] && _df+="$_i "; done
    assert_eq "[SR1] $_st: it owes the findings meant for it drawn in full" "$_df" "$(_owes "$_st" "${_s#*:}")"
done
assert_contains "[SR1] build owes the failing test (test change) and the finding about its change" "$(_owes build agent/build)" "$_f1 $_f2"
_m=""; _m="$(_owes design agent/design)"
assert_eq "[SR1] design owes the finding about its part" "$_f3 " "$_m"

# ── SR2 ──────────────────────────────────────────────────────────────────────
_no() { if grep -qF -- "$3" <<< "$2"; then assert_fail "$1" "it has: $3"; else assert_pass "$1"; fi; }
_no "[SR2] before any answer, test-author is not meant the finding about the change" "$(_owes test-author agent/test-author)" "$_f2"
_bm="$(_msg build agent/build)"
zb_rec_answer "$ART/build-output.json" build "$_bm" "$_f2" not-mine "the test asserts the old flag name" '{"fix": "test"}' > /dev/null \
    || assert_fail "[SR2] build answers not-mine" "zb_rec_answer failed"
assert_contains "[SR2] a not-mine re-points it by kind: test-author owes it" "$(_owes test-author agent/test-author)" "$_f2"
assert_contains "[SR2] ...and Previous work shows it to test-author" "$(_drawn test-author)" "$_f2"
_no "[SR2] build answered it: it owes it no more" "$(_owes build agent/build)" "$_f2"

# ── SR3 ──────────────────────────────────────────────────────────────────────
_bm="$(_msg build agent/build)"
assert_contains "[SR3] build's message carries the design part it sees" "$(_carries build agent/build)" "$_p"
_ops="" _probs=""
zb_rec_reply_ops_v _ops _probs "$ART/build-output.json" "$_bm" '{"by":"build","prefix":"BU","creates":["finding","change"]}' \
    "$_p: holds — the step says what the change does
$_f1: fixed — the parser reads the flag
$_t: holds — the test asks for the flag"   # build sees tests too: each owes its status (ADR-077)
assert_eq "[SR3] a holds on it is read with no problem" "" "$_probs"
assert_eq "[SR3] ...as an answer of build's" "answer|holds" "$(jq -r --arg p "$_p" '.[] | select(.id == $p) | "\(.op)|\(.word // .state // .to)"' <<< "$_ops")"

# ── SR4 ──────────────────────────────────────────────────────────────────────
for _i in $(seq 1 30); do
    zb_rec_new_v _x "$TE" test finding TEMANY "check $_i fails on the parser" "$(jq -cn --arg c "$_c" '{about: $c, fix: "change"}')" > /dev/null
done
_bo="$(_owes build agent/build)"; _bf="$(_drawn_full_others build | tr ' ' '\n' | grep -E '^TE' | grep -vxF "$_f2" | tr '\n' ' ')"
assert_eq "[SR4] what build is shown in full of test's findings, but the one it answered, is what it owes" "$_bf" "$_bo"
# The group: test's findings for build, those it has not answered first; 25
# of them in full.
_tu="$(jq --arg a "$_f2" '[.records[] | select(.kind == "finding" and .id != $a)] | length' "$TE")"
assert_eq "[SR4] ...25 of test's $_tu unanswered findings (the group is capped at 25 in full)" 25 "$(wc -w <<< "$_bo" | tr -d ' ')"
_idx="$(_inputs_resolve_stage build "$PROOT" "$STATE")"
assert_contains "[SR4] the rest are said to wait" "$(_stage_block_previous_work build "$STATE" "$PROOT" "$_idx" "")" "more not shown yet: they come once these are answered"

# ── SR5 ──────────────────────────────────────────────────────────────────────
# A file the input index does not name: no manifest declares it as an output.
_s5=""; zb_rec_new_v _s5 "$ART/stray-output.json" test finding TESTRY "the parser is slow" "$(jq -cn --arg c "$_c" '{about: $c, fix: "change"}')" > /dev/null 2>&1
if [[ -s "$ART/stray-output.json" ]]; then
    _no "[SR5] a records file the index does not name routes nothing" "$(_carries build agent/build)" "TESTRY"
else
    assert_fail "[SR5] the stray file is written" "zb_rec_new_v wrote nothing"
fi

# ── SR6 ──────────────────────────────────────────────────────────────────────
_bm="$(_msg build agent/build)"
for _o in $_bo; do
    zb_rec_answer "$ART/build-output.json" build "$_bm" "$_o" wrong "the parser reads it" > /dev/null || assert_fail "[SR6] build answers $_o" "zb_rec_answer failed"
done
_bo6="$(_owes build agent/build)"; _w6=""
for _o in $_bo6; do [[ " $_bo " == *" $_o "* ]] || _w6+="$_o "; done
_left=""; for _i in $(seq 1 30); do [[ " $_bo $_bo6 " == *" TEMANY-$_i "* ]] || _left+="TEMANY-$_i "; done
assert_eq "[SR6] with the ones it was shown answered and still open, build owes those that waited: each of the 30 answered or owed" "" "$_left"
assert_gt "[SR6] ...some waited (the cap held them the first time)" "$(wc -w <<< "$_w6" | tr -d ' ')" 0
assert_contains "[SR6] ...and Previous work draws them" "$(_drawn build)" "${_w6%% *}"

# ── SR7 ──────────────────────────────────────────────────────────────────────
for _i in $(seq 1 30); do
    zb_rec_new_v _x "$ART/build-output.json" build change BUMORE "the change for part $_i" '{"step": "'"$_p"'"}' > /dev/null
done
assert_eq "[SR7] all 31 of build's own changes are in its message" "31" \
    "$(_msg build agent/build | jq '[.carries[] | select(startswith("BU"))] | length')"

# ── SR8 ──────────────────────────────────────────────────────────────────────
LZ="$ART/lens-correctness-output.json"; _l8=""
zb_rec_new_v _l8 "$LZ" lens-correctness finding LCWIPE "an empty name wipes the folder" \
    "$(jq -cn --arg c "$_c" '{type: "finding", severity: "high", introduced: true, about: $c, fix: "change"}')" > /dev/null
_update_stage_status "$STATE/pipeline-state.json" lens-correctness complete >/dev/null 2>&1
_lidx="$(_inputs_resolve_stage lens-correctness "$PROOT" "$STATE")"
_lpw="$(_stage_block_previous_work lens-correctness "$STATE" "$PROOT" "$_lidx" "")"
_lm="" _lf=(); _inputs_stage_env lens-correctness "$PROOT" "$STATE"
zb_stage_msg_v _lm _lf lens-correctness "$REPO_ROOT/config/stages/lens-correctness.yaml" "$LZ"
unset ZBUILD_STAGE_INPUTS ZBUILD_STAGE_READERS ZBUILD_STAGE_RECORDS
assert_contains "[SR8] the lens's message carries its own finding" "$(jq -r '.carries | join(" ")' <<< "$_lm")" "$_l8"
assert_contains "[SR8] ...and Previous work draws it as the lens's own" "$_lpw" "### finding: "
assert_contains "[SR8] ...in full" "$_lpw" "- $_l8:"

# ── SR9 ──────────────────────────────────────────────────────────────────────
# The one-line cap: of another stage's records a stage has stated its status
# on, a group shows 40, one line each; the rest are neither carried nor owed,
# said so. Build answers holds on each design part as it is shown in full,
# round by round, until it has answered all of them.
for _i in $(seq 1 45); do
    zb_rec_new_v _x "$ART/design-output.json" design design-part DSMANY "part $_i of the parser" > /dev/null
done
for _r in 1 2 3 4; do
    _bm="$(_msg build agent/build)"
    _full="$(jq -r '[.carries[] as $i | select(.kinds[$i] == "design-part") | $i] | join(" ")' <<< "$_bm")"
    _n=0
    for _i in $_full; do
        jq -e --arg i "$_i" '[.answers[]? | select(.id == $i and .by == "build")] | length > 0' "$ART/build-output.json" > /dev/null 2>&1 && continue
        zb_rec_answer "$ART/build-output.json" build "$_bm" "$_i" holds "it says what the change does" > /dev/null && _n=$((_n + 1))
    done
    (( _n == 0 )) && break
done
_dp="$(jq '[.records[] | select(.kind == "design-part" and .state != "removed")] | length' "$ART/design-output.json")"
assert_eq "[SR9] with every design part answered, build's message carries 40 of them" "40" \
    "$(_msg build agent/build | jq '[.carries[] as $i | select(.kinds[$i] == "design-part")] | length')"
assert_contains "[SR9] ...and Previous work says the rest are not shown" \
    "$(_stage_block_previous_work build "$STATE" "$PROOT" "$(_inputs_resolve_stage build "$PROOT" "$STATE")" "")" "($(( _dp - 40 )) more not shown)"

print_test_results
