#!/usr/bin/env bash
# tests/unit/record-history-test.sh — a record's history, not notes (audit
# 2026-12-10 A2: F3, D2; ADR-077, amended 2026-12-11).
#
# Why: a stage could note a record — a history entry keeping its state, marked
# noted — and two readings of "its latest change" disagreed about notes (one
# ignored them, one counted a note that changed the words). A record reworded by
# a note kept the statuses given before it. A validator's holds was a note
# disguised as text. A stage answered its own finding only when it was typed
# own-check by a validator call.
#
# H1 [change] there are no notes: a note is no change the library makes
# H2 [change] a record said again in new words, in the state it is in, is a
#             change: its words are the new ones, its latest change moves, and
#             the statuses given before it no longer count (it starts over)
# H3 [change] said again in the same words, nothing changes
# H4 [change] one latest change: the library's (the message's after) and the
#             stages' shared reading (rec_lastmove) agree on every record
# H5 [change] a check states holds on its own stage's record as a status — an
#             answer, in the words every stage uses; a writing call's holds is
#             a problem; rec_held reads that status, and it counts only while
#             the record is unchanged since; the file with it passes the
#             file check
# H6 [change] a stage answers a finding its check raised (it names its check):
#             the answer closes nothing; a question its writing call raised
#             its check decides: the writing call answers it, never closes it
#             (ADR-077 §5); another of its own records is moved, never
#             answered with a word its kind lacks
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"
# shellcheck source=../../scripts/lib/record-view.sh
source "$REPO_ROOT/scripts/lib/record-view.sh"

print_test_header "a record's history, not notes (audit A2)"
setup_test_env "record-history"
export ZBUILD_RUN_ID="history" ZBUILD_STAGE_TRY=1

DS="$TEST_TEMP_DIR/design-output.json"
TA="$TEST_TEMP_DIR/test-author-output.json"
_p="" _f="" _g=""
zb_rec_new_v _p "$DS" design design-part DSSTEP "release the lock in the trap" '{"type":"decision"}'
zb_rec_new_v _f "$DS" design finding DSCHCK "the step names no file" \
    '{"type":"own-check","about":"'"$_p"'","fix":"design-part","quote":"the issue | release the lock","check":"validator:file"}'
WR='{"by":"design","prefix":"DS","creates":["design-part","finding"],"edits":true}'
CK='{"by":"design","prefix":"DS","creates":["design-part","finding"],"closes":true}'
_ops="" _probs=""
_rd() {   # <stage> <reply> — the parser's changes and problems for design's file
    local m; m="$(zb_rec_message engine design "$_p $_f${_g:+ $_g}" "" "$DS")"
    zb_rec_reply_ops_v _ops _probs "$DS" "$m" "$1" "$2"
}
_lm() {   # <id> — the stages' shared reading of its latest change
    jq "${ZB_REC_RULES_ARGS[@]}" -r --arg i "$1" "$ZB_REC_JQ"'.records[] | select(.id == $i) | rec_lastmove' "$DS"
}
_after() {   # <id> — the library's: the message's after
    zb_rec_message engine test-author "$1" "" "$DS" | jq -r --arg i "$1" '.after[$i]'
}

print_test_section "H1: no notes"
zb_rec_apply "$DS" design '[{"op":"note","id":"'"$_p"'","at":"proposed","note":{"text":"looked again"}}]' > /dev/null 2>&1; _rc1=$?
assert_eq "[H1] a note is no change the library makes" "1" "$_rc1"
assert_eq "[H1] ...and nothing joined the history" "1" "$(jq -r --arg i "$_p" '.records[] | select(.id == $i) | .history | length' "$DS")"

print_test_section "H2: new words are a change"
_m2="$(zb_rec_message engine test-author "$_p" "$_p" "$DS")"
zb_rec_answer "$TA" test-author "$_m2" "$_p" holds "the trap releases it" > /dev/null 2>&1
_lm0="$(_lm "$_p")"
_rd "$WR" "$_p: proposed — release the lock in the trap and on exit"
assert_eq "[H2] the reply's line is a rewording, no problem" "|reword" "$_probs|$(jq -r '.[0].op' <<< "$_ops")"
zb_rec_apply "$DS" design "$_ops" > /dev/null 2>&1; _rc2=$?
assert_eq "[H2] ...written" "0" "$_rc2"
assert_eq "[H2] ...its words are the new ones" "release the lock in the trap and on exit" \
    "$(jq "${ZB_REC_RULES_ARGS[@]}" -r --arg i "$_p" "$ZB_REC_JQ"'.records[] | select(.id == $i) | rec_words' "$DS")"
assert_eq "[H2] ...the old words kept as it was said, the new ones a change in its history" "release the lock in the trap|release the lock in the trap and on exit" \
    "$(jq -r --arg i "$_p" '.records[] | select(.id == $i) | "\(.text)|\([.history[] | .text // empty] | last)"' "$DS")"
_lm1="$(_lm "$_p")"
if [[ -n "$_lm1" && "$_lm1" != "$_lm0" ]]; then assert_pass "[H2] ...its latest change moved"
else assert_fail "[H2] ...its latest change moved" "before $_lm0, after $_lm1"; fi
_st="$(zb_rec_view "$DS" "$TA" 2>/dev/null | jq -r --arg i "$_p" '.[] | select(.id == $i) | [.statuses[].state] | join(",")')"
assert_eq "[H2] ...the status given before it no longer counts" "" "$_st"
_dn="" _wt="" _nb=""; zb_rec_done_v _dn _wt _nb "design-part:test-author" "" "$DS" "$TA"
if [[ "$_dn" != *" $_p "* ]]; then assert_pass "[H2] ...it is not done: it starts over"
else assert_fail "[H2] ...it is not done: it starts over" "done: $_dn"; fi

print_test_section "H3: the same words change nothing"
_n3="$(jq -r --arg i "$_p" '.records[] | select(.id == $i) | .history | length' "$DS")"
_rd "$WR" "$_p: proposed — release the lock in the trap and on exit"
zb_rec_apply "$DS" design "$_ops" > /dev/null 2>&1
assert_eq "[H3] said again in the same words, no history entry joins" "$_n3" \
    "$(jq -r --arg i "$_p" '.records[] | select(.id == $i) | .history | length' "$DS")"
assert_eq "[H3] ...and its latest change stays" "$_lm1" "$(_lm "$_p")"

print_test_section "H4: one latest change"
zb_rec_field "$DS" design "$_p" files '["core/x.sh"]' > /dev/null 2>&1
assert_eq "[H4] after a field change the library and the shared reading agree" "$(_after "$_p")" "$(_lm "$_p")"
_rd "$WR" "$_p: proposed — release the lock in the trap, on exit and on error"
zb_rec_apply "$DS" design "$_ops" > /dev/null 2>&1
assert_eq "[H4] ...and after a rewording" "$(_after "$_p")" "$(_lm "$_p")"
zb_rec_move "$DS" design "$_p" removed '{"text":"not needed"}' > /dev/null 2>&1
assert_eq "[H4] ...and after a move" "$(_after "$_p")" "$(_lm "$_p")"
zb_rec_move "$DS" design "$_p" proposed '{"text":"needed after all"}' > /dev/null 2>&1

print_test_section "H5: a check's holds is a status"
_rd "$WR" "$_p: holds — the step is sound"
assert_contains "[H5] a writing call's holds on its own record is a problem" "$_probs" "line 1:"
_rd "$CK" "$_p: holds — the step is sound"
assert_eq "[H5] a check's holds on its stage's record is an answer, no problem" "|answer|holds" \
    "$_probs|$(jq -r '.[0].op' <<< "$_ops")|$(jq -r '.[0].state' <<< "$_ops")"
zb_rec_apply "$DS" design "$_ops" > /dev/null 2>&1; _rc5=$?
assert_eq "[H5] ...kept as its stage's answer" "0|holds|design" \
    "$_rc5|$(jq -r --arg i "$_p" '[.answers[] | select(.id == $i)][-1].state' "$DS")|$(jq -r --arg i "$_p" '[.answers[] | select(.id == $i)][-1].by' "$DS")"
_held() { jq "${ZB_REC_RULES_ARGS[@]}" -r --arg i "$_p" "$ZB_REC_JQ"'. as $d | .records[] | select(.id == $i) | rec_held($d; "validator:")' "$DS"; }
assert_eq "[H5] ...rec_held reads that status" "true" "$(_held)"
assert_eq "[H5] ...and the file with it passes the file check the engine runs on every output" "0" "$(zb_rec_check "$DS" > /dev/null 2>&1; echo $?)"
_rd "$WR" "$_p: proposed — release the lock in the trap only"
zb_rec_apply "$DS" design "$_ops" > /dev/null 2>&1
assert_eq "[H5] ...and once the record is reworded it no longer counts" "false" "$(_held)"

print_test_section "H6: a stage answers its check's findings; its questions are its check's"
# One its writing call raised, through the reader and the write every reply goes through.
_rd "$WR" $'DSMODL: open — the step may race the trap\nkind: finding\ntype: question\nabout: '"$_p"$'\nfix: design-part\nquote: the issue | release the lock'
_g="$(zb_rec_apply "$DS" design "$_ops")"
_rd "$WR" "$_f: wrong — the step names core/x.sh"
assert_eq "[H6] its answer to a finding its check raised is an answer, no problem" "|answer|wrong" \
    "$_probs|$(jq -r '.[0].op' <<< "$_ops")|$(jq -r '.[0].state' <<< "$_ops")"
zb_rec_apply "$DS" design "$_ops" > /dev/null 2>&1; _rc6=$?
assert_eq "[H6] ...kept in its own file; the finding still open" "0|wrong|open" \
    "$_rc6|$(jq -r --arg i "$_f" '[.answers[] | select(.id == $i)][-1].state' "$DS")|$(jq -r --arg i "$_f" '.records[] | select(.id == $i) | .state' "$DS")"
assert_eq "[H6] ...and the file passes the file check" "0" "$(zb_rec_check "$DS" > /dev/null 2>&1; echo $?)"
# A question is confirmed or closed, never answered fixed or wrong (ADR-077 §5.3,
# ADR-068 §3, decided with the user 2026-12-29): one its writing call raised it closes.
_rd "$WR" "$_g: wrong — no race"
assert_contains "[H6] ...a question its writing call raised is never answered wrong" "$_probs" "$_g is a question of yours: it is never answered fixed or wrong"
_rd "$WR" "$_g: closed — not needed: no race"
assert_eq "[H6] ...it closes it" "|move|closed" "$_probs|$(jq -r '.[0].op' <<< "$_ops")|$(jq -r '.[0].to' <<< "$_ops")"
_rd "$WR" "$_g: closed — the trap holds the lock"
assert_eq "[H6] ...or closed by it (one rule, #2863)" "|closed" "$_probs|$(jq -r '.[0].to' <<< "$_ops")"
_rd "$WR" "$_p: wrong — not my part"
assert_contains "[H6] ...another record of its own is moved, never answered with a word its kind lacks" "$_probs" "line 1:"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
