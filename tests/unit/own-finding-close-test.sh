#!/usr/bin/env bash
# tests/unit/own-finding-close-test.sh — a stage answers any finding of its
# own fixed or wrong, or closes it; one it raised itself has no check to read
# an answer, so an answer closes it (ADR-077 §5).
#
# Why: on #1762 run 51106280091 build's model raised a handed finding, design
# answered it fixed, and build's next calls answered their own finding ("wrong
# — not reproduced") instead of closing it: the finding waited on its raiser
# for the rest of the run. The parser let a stage answer a finding its model
# raised and refused it the close.
#
# OF1 [change] a stage's call closes a finding its writing call raised, with
#              its reason, in any call
# OF2 [change] an answer word on a finding its writing call raised closes it,
#              the answer its reason: it never waits on an answer no check
#              reads (ADR-077 §5, one rule since #2863)
# OF3 [guard]  a finding its check raised (any finding no writing call made:
#              a check call's, or its check code's) is answered by the writing
#              call and its check decides; the writing call may close it too
#              (one rule since #2863)
# OF4 [change] each finding names its raiser (raised): a writing call's the
#              stage, a check call's its check; no reply sets it
# OF5 [change] the records file refuses an answer by a stage to a finding its
#              writing call raised, whoever writes it: no check would read it
# OF6 [change] every stage that answers findings is told, in one wording, the
#              one rule for a finding of its own: answer it fixed or wrong, or
#              close it once it no longer finds it (#2863)
# OF7 [change] a stage's own finding is drawn with no raiser mark, its
#              reply's and its check's alike, to it and to another stage (#2863)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"
# shellcheck source=../../scripts/lib/record-render.sh
source "$REPO_ROOT/scripts/lib/record-render.sh"

print_test_header "only the raiser closes its finding; a stage never answers its own (ADR-077 §5)"
setup_test_env "own-finding-close"

T="$(cd "$TEST_TEMP_DIR" && pwd)"
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
_yes() { "$@" && echo yes || echo no; }
BU="$T/build-output.json"
_mf="" _cf="" _ops="" _probs=""
W='{"by": "build", "prefix": "BU", "creates": ["change", "finding"]}'
C='{"by": "build", "prefix": "BU", "creates": ["finding", "change"], "closes": true}'
# One raised by build's writing call (a handed finding), through the reader and
# the write every reply goes through; one by build's check code.
zb_rec_reply_ops_v _ops _probs "$BU" "$(zb_rec_message engine build "" "" "$BU")" "$W" "BUFIND: open — the step needs a flag design never named
kind: finding
type: handed
about: DSSTEP-1
fix: design-part"
_mf="$(zb_rec_apply "$BU" build "$_ops")"
zb_rec_new_v _cf "$BU" build finding BUSTEP "the change traces to no design step" '{"type": "own-check", "check": "change-check", "about": "BUCHG-1", "fix": "change"}'
_msg="$(zb_rec_message engine build "$_mf $_cf" "" "$BU")"

# ── OF1 ──────────────────────────────────────────────────────────────────────
for _st in "$W" "$C"; do
    zb_rec_reply_ops_v _ops _probs "$BU" "$_msg" "$_st" "$_mf: closed — design named the flag in DSSTEP-1"; _rc=$?
    assert_eq "[OF1] a call closes a finding its model raised, with its reason ($(jq -r '.closes // "writing"' <<< "$_st"))" \
        "0|move|closed|design named the flag in DSSTEP-1|" \
        "$_rc|$(jq -r '.[0] | "\(.op)|\(.to)|\(.note.text)"' <<< "$_ops")|$_probs"
done

# ── OF2 ──────────────────────────────────────────────────────────────────────
for _w in fixed wrong; do
    zb_rec_reply_ops_v _ops _probs "$BU" "$_msg" "$W" "$_mf: $_w — not reproduced"; _rc=$?
    assert_eq "[OF2] $_w on a finding its model raised closes it, the answer its reason" "0||move|closed|$_w — not reproduced" \
        "$_rc|$_probs|$(jq -r '.[0] | "\(.op)|\(.to)|\(.note.text)"' <<< "$_ops")"
done

# ── OF3 ──────────────────────────────────────────────────────────────────────
zb_rec_reply_ops_v _ops _probs "$BU" "$_msg" "$W" "$_cf: fixed — the change now names DSSTEP-1"; _rc=$?
assert_eq "[OF3] the writing call answers a finding its check raised; the check decides" "0|answer|fixed" \
    "$_rc|$(jq -r '.[0] | "\(.op)|\(.state)"' <<< "$_ops")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_msg" "$W" "$_cf: closed — gone"; _rc=$?
assert_eq "[OF3] ...and may close it too" "0||closed" "$_rc|$_probs|$(jq -r '.[0].to' <<< "$_ops")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_msg" "$C" "$_cf: closed — the check passes now"; _rc=$?
assert_eq "[OF3] ...the check closes it" "0|closed" "$_rc|$(jq -r '.[0].to' <<< "$_ops")"

# ── OF4 ──────────────────────────────────────────────────────────────────────
assert_eq "[OF4] (and fixture) a writing call's new finding names the stage; the check's names the check" "BUFIND-1|build|change-check" \
    "$_mf|$(jq -r --arg i "$_mf" '.records[] | select(.id == $i) | .fields.raised' "$BU")|$(jq -r --arg i "$_cf" '.records[] | select(.id == $i) | .fields.raised // ""' "$BU")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_msg" "$C" "BUNEWF: open — the trap is missing
kind: finding
about: DSSTEP-1
fix: change
check: change-check"; _rc=$?
assert_eq "[OF4] ...a check call's new finding names its check" "0|change-check" "$_rc|$(jq -r '.[0].fields.raised // ""' <<< "$_ops")"
for _st in "$W" "$C"; do
    zb_rec_reply_ops_v _ops _probs "$BU" "$_msg" "$_st" "BUNEWF: open — the trap is missing
kind: finding
about: DSSTEP-1
fix: change
raised: check"; _rc=$?
    assert_eq "[OF4] no reply sets the mark itself ($(jq -r '.closes // "writing"' <<< "$_st"))" "1|yes" \
        "$_rc|$(_yes grep -qF "line 5: raised: is set for you, never by a reply" <<< "$_probs")"
done

# ── OF5 ──────────────────────────────────────────────────────────────────────
_ans() { jq -cn --arg id "$1" '[{op: "answer", id: $id, kind: "finding", state: "wrong", seen: "open", of: $id, after: $id, text: "not reproduced", note: {}}]'; }
_ZB_REC_ERR=""; zb_rec_apply "$BU" build "$(_ans "$_mf")" > /dev/null 2>&1; _rc=$?
assert_eq "[OF5] the records file refuses an answer to a finding the stage's model raised" "1|yes|0" \
    "$_rc|$(_yes grep -qF "$_mf is a finding this file raised itself, with no check to read an answer: it is closed, never answered" <<< "$_ZB_REC_ERR")|$(jq '.answers | length' "$BU")"
_ZB_REC_ERR=""; zb_rec_apply "$BU" build "$(_ans "$_cf")" > /dev/null 2>&1; _rc=$?
assert_eq "[OF5] ...and keeps one to a finding its check raised" "0|1" "$_rc|$(jq '.answers | length' "$BU")"

# ── OF6 ──────────────────────────────────────────────────────────────────────
_af=""; zb_record_answer_form_v _af "change finding"
assert_eq "[OF6] a finding of its own: answered fixed or wrong, or closed once it no longer finds it" "yes" \
    "$([[ "$_af" == *"A finding of yours: answer it fixed or wrong by its id, saying why, or close it once you no longer find it:"$'\n'"<its id>: closed — <why you no longer find it>"* ]] && echo yes || echo no)"
assert_eq "[OF6] ...in one wording: none for how it was raised" "0|0" "$(grep -c 'raised by you' <<< "$_af")|$(grep -c 'your own check raised' <<< "$_af")"

# ── OF7 ──────────────────────────────────────────────────────────────────────
_v=""; zb_rec_render_sections_v _v build "" "change:build finding:build @BU:build" "" "" "" "$BU"
_lc="$(grep -F -- "- $_cf: " <<< "$_v")"; _lm="$(grep -F -- "- $_mf: " <<< "$_v")"
assert_eq "[OF7] its reply's finding and its check's are drawn with no raiser mark" "yes|yes" \
    "$([[ -n "$_lm" && "$_lm" != *"raised by"* ]] && echo yes || echo "no: $_lm")|$([[ -n "$_lc" && "$_lc" != *"raised by"* ]] && echo yes || echo "no: $_lc")"
_o=""; zb_rec_render_sections_v _o design "" "change:build finding:build design-part:design @BU:build @DS:design" "" "" "" "$BU"
_lo="$(grep -E -- "^- $_mf( \([^)]*\))?: " <<< "$_o")"
assert_eq "[OF7] ...and so to another stage, which is shown it" "yes" "$([[ -n "$_lo" && "$_lo" != *"raised by"* && "$_lo" != *"opened by"* ]] && echo yes || echo "no: $_lo")"

print_test_results
