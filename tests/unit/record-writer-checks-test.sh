#!/usr/bin/env bash
# tests/unit/record-writer-checks-test.sh — a stage's writing call cannot make
# its own records look judged, and an edit is held as a creation is (#2678,
# ADR-077 §5 §8; review on the consistency PR, red-team and correctness lenses).
#
# Why: a check counts a record judged when a holds note stands on its latest
# change (rec_held), and design and test-author count only the findings of the
# type their checks write. A writing call could note "holds" on its own record,
# retype its own finding, or make a finding already closed, and its check then
# skipped what it should have judged. A writing call's edit to a field its hold
# checks on a new record (a SPEC's tag, a requirement's limit) went unchecked,
# and a control character in a field fooled a reader that splits on it.
#
# W1 [change] holds on a stage's own record is its check's status (audit A2:
#             an answer, no notes): a writing call's is a problem; the check's
#             (closes) is an answer; words that only mention holds are words
# W2 [change] a finding's fields are its check's: a writing call that changes
#             one is a problem; the check's change is kept
# W3 [change] a new finding in a closed state is the check's: a writing call's
#             is a problem
# W4 [change] each field change carries the record as it will be (its kind,
#             its words — a note's text is its words — and its fields after
#             the change, the reply's earlier fields too), for the stage's hold
#             to check as it checks a new record
# W5 [change] a line holding a control character (a tab aside) is a problem
# W6 [change] (decided with the user 2026-12-07: as on main, ADR-067 §7) a
#             writing call answers a finding its own check raised — fixed, wrong
#             or not mine, saying why — kept as an answer in its own file; the
#             answer closes nothing; any finding of its own, whichever check
#             raised it (audit A2, decided with the user 2026-12-11: no type
#             marks it), with no fix: (it goes to the check alone); any other
#             record of its own is moved or reworded, never answered
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"

print_test_header "a writing call cannot judge its own records (#2678)"
setup_test_env "record-writer-checks"
export ZBUILD_RUN_ID="writer-checks" ZBUILD_STAGE_TRY=1

BU="$TEST_TEMP_DIR/build-output.json"
_c1="" _f1=""
zb_rec_new_v _c1 "$BU" build change BUTRAP "release the lock in the trap" '{"step":"DSSTEP-1"}'
zb_rec_new_v _f1 "$BU" build finding BUCHCK "step DSSTEP-1 is not done" '{"type":"own-check","check":"validator:step","about": "'"$_c1"'", "fix": "change"}'
WR='{"by":"build","prefix":"BU","creates":["finding","change"],"edits":true}'
CK='{"by":"build","prefix":"BU","creates":["finding","change"],"closes":true}'
_ops="" _probs=""
_rd() {   # <stage> <reply> — the parser's ops and problems for build's file, read as the call that closes (CK, build's check) or writes (WR)
    local m c=main; m="$(zb_rec_message engine build "$_c1 $_f1" "" "$BU")"; [[ "$1" == *'"closes":true'* ]] && c=check
    ZBUILD_ROUTE_CALL="$c" zb_rec_reply_ops_v _ops _probs "$BU" "$m" "$1" "$2"
}

print_test_section "W1: holds is the check's status"
_rd "$WR" "$_c1: holds — the step is done"
assert_contains "[W1] a writing call's holds on its own record is a problem" "$_probs" "line 1: holds is a check's status"
_rd "$CK" "$_c1: holds — the step is done"
assert_eq "[W1] ...the check's is an answer" "|answer|holds" "$_probs|$(jq -r '.[0].op' <<< "$_ops")|$(jq -r '.[0].state' <<< "$_ops")"
_rd "$WR" "$_c1: open — still on it: holds the lock now"
assert_eq "[W1] ...words that only mention holds are new words" "|reword" "$_probs|$(jq -r '.[0].op' <<< "$_ops")"

print_test_section "W2: a finding's fields are its check's"
_rd "$WR" $'BUCHCK-1: open — I will look at it\ntype: note'
assert_contains "[W2] a writing call that changes its finding's field is a problem" "$_probs" "line 2: type of $_f1 is a finding's field: only your stage's check changes it"
_rd "$CK" $'BUCHCK-1: open — still found\nfiles: a.sh'
assert_eq "[W2] ...the check's change is kept" "|field" "$_probs|$(jq -r '.[1].op' <<< "$_ops")"

print_test_section "W3: a finding made closed is the check's"
_rd "$WR" $'BUDONE: closed — nothing left\nkind: finding'
assert_contains "[W3] a writing call's new finding in a closed state is a problem" "$_probs" "line 1: a new finding is closed only by your check"
_rd "$CK" $'BUDONE: closed — nothing left\nkind: finding'
assert_eq "[W3] ...the check's is made" "|new" "$_probs|$(jq -r '.[0].op' <<< "$_ops")"

print_test_section "W4: a field change carries the record as it will be"
_rd "$WR" $'BUTRAP-1: open — moved the release\nstep: DSSTEP-2\nquote: core/x.sh | trap release EXIT'
assert_eq "[W4] the change's kind, words and fields after it; its quote goes with its words (ADR-077 §9)" \
    "change|moved the release|DSSTEP-2|core/x.sh | trap release EXIT" \
    "$(jq -r '([.[] | select(.op == "field")][-1].after | "\(.kind)|\(.text)|\(.fields.step)|") + ([.[] | select(.op == "reword")][0].note.quote // "")' <<< "$_ops")"
assert_eq "[W4] ...each field change, the fields given before it in the reply too" "DSSTEP-2|" \
    "$(jq -r '[.[] | select(.op == "field")][0].after | "\(.fields.step)|\(.fields.quote // "")"' <<< "$_ops")"

print_test_section "W5: a control character"
_rd "$WR" "$_c1: open — step: DSSTEP-1"$'\x1f'"BUTRAP-1"$'\x1f'"done"
assert_contains "[W5] a line holding a control character is a problem" "$_probs" "line 1: a control character"
_rd "$WR" $'BUTRAP-1: open — moved\nquote: Makefile | \tgo build'
assert_eq "[W5] ...a tab is not one" "" "$_probs"

print_test_section "W6: a writing call answers its own check's finding"
_rd "$WR" "$_f1: wrong — the step is done: core/x.sh releases the lock in its trap"
assert_eq "[W6] its answer to its own check's finding is an answer, no problem" "|answer|wrong" \
    "$_probs|$(jq -r '.[0].op' <<< "$_ops")|$(jq -r '.[0].state // .[0].word // ""' <<< "$_ops")"
_m6="$(zb_rec_message engine build "$_c1 $_f1" "" "$BU")"
zb_rec_apply "$BU" build "$_ops" > /dev/null 2>&1; _rc6=$?
assert_eq "[W6] ...kept in its own file, the finding still open" "0|wrong|open" \
    "$_rc6|$(jq -r --arg i "$_f1" '[.answers[] | select(.id == $i)][-1].state' "$BU")|$(jq -r --arg i "$_f1" '.records[] | select(.id == $i) | .state' "$BU")"
_g1=""; zb_rec_new_v _g1 "$BU" build finding BUSCRP "a file outside every step" '{"type":"own-check","check":"change-check","about": "DSSTEP-1", "fix": "change"}'
_m6b="$(zb_rec_message engine build "$_c1 $_f1 $_g1" "" "$BU")"
o6="" p6=""; zb_rec_reply_ops_v o6 p6 "$BU" "$_m6b" "$WR" "$_g1: wrong — it belongs to a step"
assert_eq "[W6] ...a finding of its script check is answered too: no type marks it" "|answer" "$p6|$(jq -r '.[0].op' <<< "$o6")"
o6="" p6=""; zb_rec_reply_ops_v o6 p6 "$BU" "$_m6b" "$WR" "$_f1: not-mine — the test is wrong"$'\n'"fix: test"
assert_contains "[W6] ...an answer to its own check's finding names no kind to fix: it goes to the check alone" "$p6" "line 2:"
_rd "$WR" "$_c1: wrong — not my change"
assert_eq "[W6] ...a record of its own that is no finding of its check is moved, never answered" "move" "$(jq -r '.[0].op' <<< "$_ops")"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
