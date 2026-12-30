#!/usr/bin/env bash
# tests/unit/record-call-take-test.sh — the one take of a stage whose call is a
# single model call (#2678; decided with the user 2026-12-07): design's writing
# call and its check, intake's three calls, test-author's check, build's step
# check. Its reply is the reply file when the call wrote one, else its final
# answer.
#
# C1 [change] a reply file the call wrote is the reply (its final answer aside),
#             and the call's rc is kept beside it
# C2 [change] a reply file left empty: the final answer is the reply
# C3 [change] with no reply file, the final answer is the reply
# C4 [change] a call that fails is the call's rc, never a reply (take rc 4)
# C5 [change] (#2679) an answer to a lens's finding routed to the stage is an
#             answer on that record, in the stage's own records file; no
#             answers file is written
# C6 [change] (#2679) a signal that lands during a call ends the take: it is
#             not asked again, nothing is written, rc 4 with the call's 130 —
#             a stage that stops on a signal never asks the model once more
#             (the lens's own loop did this, L6; now the take does, for every stage)
# C7 [change] (#2679) a reply whose only problems are soft is asked again once;
#             a second reply that cannot be used leaves the first: it is
#             written, with its soft problems as notes — a soft problem never
#             costs the reply (the lens's own loop kept the first report, LU7)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/router/route.sh
source "$REPO_ROOT/core/router/route.sh" >/dev/null 2>&1
# shellcheck source=../../scripts/lib/record-takes.sh
source "$REPO_ROOT/scripts/lib/record-takes.sh"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
print_test_header "one take for a single model call (#2678)"
setup_test_env "record-call-take"
export ZBUILD_RUN_ID="call-take" ZBUILD_STAGE_TRY=1
# The run's events file, which the router's redaction writes to.
mkdir -p "$(dirname "$ZBUILD_EVENTS_JSONL")"; : > "$ZBUILD_EVENTS_JSONL"

A="$TEST_TEMP_DIR/art"; mkdir -p "$A"; REC="$A/design-output.json"; RF="$TEST_TEMP_DIR/reply.txt"
# Design is the caller that passes a reply file and an answers file.
ST='{"by":"design","prefix":"DS","creates":["design-part","finding"]}'
MSG="$(zb_rec_message engine design "" "" "$REC")"
_FILE_REPLY="" _ANSWER="" _CALL_RC=0
# The model, at its wrapper: it may write the reply file, then answers.
_route_call_claude() { [[ -n "$_FILE_REPLY" ]] && printf '%s\n' "$_FILE_REPLY" > "$RF"; _ROUTE_RESPONSE="$_ANSWER"; return "$_CALL_RC"; }
_texts() { jq -r '[.records[]? | .text] | join("|")' "$REC" 2>/dev/null; }

print_test_section "C1–C3: where the reply is"
_FILE_REPLY=$'DSFILE: proposed — from the reply file\nkind: design-part\ntype: decision' _ANSWER=$'DSANSW: proposed — from the final answer\nkind: design-part\ntype: decision'
zb_rec_call_take "$REC" "$MSG" "$ST" "" "the prompt" T1 "$RF" > /dev/null 2>&1; _rc=$?
assert_eq "[C1] the reply file the call wrote is the reply" "0|from the reply file" "$_rc|$(_texts)"
assert_eq "[C1] ...and the call's rc is kept beside it" "0" "$(cat "$RF.rc" 2>/dev/null)"
_FILE_REPLY="" _ANSWER=$'DSEMPT: proposed — the answer when the file is empty\nkind: design-part\ntype: decision'
zb_rec_call_take "$REC" "$(zb_rec_message engine design "" "" "$REC")" "$ST" "" "the prompt" T1 "$RF" > /dev/null 2>&1; _rc=$?
assert_eq "[C2] a reply file left empty: the final answer is the reply" "0|from the reply file|the answer when the file is empty" "$_rc|$(_texts)"
_ANSWER=$'DSNOFL: proposed — the answer with no reply file\nkind: design-part\ntype: decision'
zb_rec_call_take "$REC" "$(zb_rec_message engine design "" "" "$REC")" "$ST" "" "the prompt" T1 > /dev/null 2>&1; _rc=$?
assert_contains "[C3] with no reply file, the final answer is the reply" "$_rc|$(_texts)" "the answer with no reply file"

print_test_section "C4: a failed call"
_ANSWER="" _CALL_RC=1
zb_rec_call_take "$REC" "$(zb_rec_message engine design "" "" "$REC")" "$ST" "" "the prompt" T1 "$RF" > /dev/null 2>&1; _rc=$?
assert_eq "[C4] a call that fails is the call's: take rc 4, never a reply" "4|yes" "$_rc|$([[ "$_ZB_REC_TAKE_ASK_RC" != 0 ]] && echo yes || echo no)"
_CALL_RC=0

print_test_section "C5: an answer to another stage's routed finding (#2679)"
source "$REPO_ROOT/scripts/lib/record-file.sh"
LREC="$A/lens-correctness-output.json"; _jid=""
zb_rec_new_v _jid "$LREC" lens-correctness finding LCCONF 'a missing config file is skipped — ACCEPTED IF: it is refused' \
    '{"type":"finding","severity":"high","introduced":true,"about": "DSSTEP-1", "fix": "design-part", "outcome": "no case of it happens","quote":"core/x.sh | x=1"}' > /dev/null
_FILE_REPLY="" _ANSWER="$_jid: fixed — the config is read now"$'\n\nDSANS5: proposed — a finding of its own\nkind: design-part\ntype: decision'
zb_rec_call_take "$REC" "$(zb_rec_message engine design "$_jid" "$_jid" "$REC" "$LREC")" "$ST" "" "the prompt" T1 "$RF" > /dev/null 2>&1; _rc=$?
assert_eq "[C5] the answer is on the lens's record, in the stage's own records file; its own record is written" "0|fixed|yes" \
    "$_rc|$(jq -r --arg i "$_jid" '[.answers[]? | select(.id == $i and .by == "design") | .state] | last // ""' "$REC")|$([[ "$(_texts)" == *"a finding of its own"* ]] && echo yes || echo no)"
assert_eq "[C5] ...and no answers file is written" "no" "$(compgen -G "$A/*-judge-answers.txt" > /dev/null && echo yes || echo no)"

print_test_section "C6: a signal during the call ends the take"
# A real child shell: the signal is sent to it, and its trap runs there.
_c6="$TEST_TEMP_DIR/c6.sh"; _c6n="$TEST_TEMP_DIR/c6-n"; printf '0' > "$_c6n"
cat > "$_c6" <<'C6'
set -uo pipefail
source "$REPO_ROOT/scripts/lib/helpers.sh"
source "$REPO_ROOT/core/router/route.sh" >/dev/null 2>&1
source "$REPO_ROOT/scripts/lib/record-takes.sh"
source "$REPO_ROOT/scripts/lib/stage-signal.sh"
_route_call_claude() { printf '%s' "$(( $(cat "$C6N") + 1 ))" > "$C6N"; kill -TERM $$; _ROUTE_RESPONSE="not in the form"; return 0; }
_c6_cb() { :; }
stage_signal_begin _c6_cb
zb_rec_call_take "$C6REC" "$(zb_rec_message engine design "" "" "$C6REC")" '{"by":"design","prefix":"DS","creates":["finding"]}' "" "the prompt" T1 >/dev/null 2>&1
printf '%s|%s' "$?" "$_ZB_REC_TAKE_ASK_RC"
C6
_c6r="$(REPO_ROOT="$REPO_ROOT" C6N="$_c6n" C6REC="$A/c6-output.json" ZBUILD_RUN_ID=c6 ZBUILD_STAGE_TRY=1 \
    ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_JSONL" bash "$_c6" 2>/dev/null)"
assert_eq "[C6] not asked again after a signal" "1" "$(cat "$_c6n")"
assert_eq "[C6] ...the take ends rc 4, the call's 130" "4|130" "$_c6r"
assert_eq "[C6] ...nothing written" "no" "$([[ -e "$A/c6-output.json" ]] && echo yes || echo no)"

print_test_section "C7: a re-ask answered worse leaves the first reply"
# The stage's hook: a soft problem on every reply it holds.
_c7_hold() { _ZB_REC_HOLD_OPS="$1"; _ZB_REC_HOLD_HARD=""; _ZB_REC_HOLD_SOFT="DSSOFT is soft: say more"; }
_n7="$TEST_TEMP_DIR/n7"; printf '0' > "$_n7"
_route_call_claude() { local n; n=$(( $(cat "$_n7") + 1 )); printf '%s' "$n" > "$_n7"
    if (( n == 1 )); then _ROUTE_RESPONSE=$'DSSOFT: proposed — the first reply\nkind: design-part\ntype: decision'; else _ROUTE_RESPONSE="prose, not the form"; fi; return 0; }
REC7="$A/c7-output.json"
zb_rec_call_take "$REC7" "$(zb_rec_message engine design "" "" "$REC7")" "$ST" _c7_hold "the prompt" T1 > /dev/null 2>&1; _rc=$?
assert_eq "[C7] asked again once" "2" "$(cat "$_n7")"
assert_eq "[C7] ...the first reply is written: rc 0" "0|the first reply" "$_rc|$(jq -r '[.records[]?.text] | join("|")' "$REC7" 2>/dev/null)"
assert_contains "[C7] ...its soft problem a note" "$_ZB_REC_TAKE_NOTES" "DSSOFT is soft: say more"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
