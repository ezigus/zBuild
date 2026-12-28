#!/usr/bin/env bash
# tests/unit/record-reply-fix-named-test.sh — a refused line is quoted back with
# what to write instead, and a finding about an owed record is its answer
# (#2800, ADR-067 §5, ADR-077 §6).
#
# Why: the re-ask named a refused line by its number and the general form alone,
# and the model wrote the same line again; and a check that raised a
# finding about a requirement it owed a status on was refused for owing it.
#
# F2 [change] the re-ask quotes, after each problem on a line, what that line
#             says; the problem itself never echoes the reply's words (#2678)
# F3 [change] an owed record that is not a finding is answered by the about of
#             a new finding born open, of a type that is no question or note,
#             judged again on what the stage keeps after its hold
#             (intake-records-test IR12); nothing else answers it; an owed
#             finding still needs an answer
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"

print_test_header "a refused line quoted back; a finding answers an owed record (#2800)"
setup_test_env "record-reply-fix-named"

T="$(cd "$TEST_TEMP_DIR" && pwd)"
export ZBUILD_RUN_ID="run-f" ZBUILD_STAGE_TRY=1
_rq="" _f1="" _c1=""
_yes() { "$@" && echo yes || echo no; }
IN="$T/records-intake.json"; TE="$T/records-test.json"; BU="$T/records-build.json"
zb_rec_new_v _rq "$IN" intake requirement RQEXIT "the tool exits 0 on success"
zb_rec_new_v _f1 "$TE" test finding TELOCK "the lock is not released on error"
zb_rec_new_v _c1 "$BU" build change BUTRAP "release the lock in the trap"
ST='{"by": "build", "prefix": "BU", "creates": ["change", "finding"]}'
_ops=""; _probs=""
_msg="$(zb_rec_message engine build "$_rq $_f1 $_c1" "$_rq $_f1" "$IN" "$TE" "$BU")"
_parse() { zb_rec_reply_ops_v _ops _probs "$BU" "$_msg" "$ST" "$1"; }
_ans="$_f1: fixed — released"

# ── F2: the re-ask quotes each refused line ─────────────────────────────────
_msg2="$(zb_rec_message engine build "$_f1 $_c1" "$_f1" "$TE" "$BU")"
_ask() {   # first reply $_bad, then a good one; each prompt kept
    _n=$(( $(cat "$T/n" 2>/dev/null || echo 0) + 1 )); echo "$_n" > "$T/n"; printf '%s\n' "$1" > "$T/prompt.$_n"
    if (( _n == 1 )); then printf '%s\n' "$_bad"; else printf '%s\n' "$_ans"; fi
}
_take() { rm -f "$T/n" "$T/prompt."*; cp "$BU" "$T/b.json"; zb_rec_reply_take "$T/b.json" "$_msg2" "$ST" _ask "do the work" > /dev/null 2> "$T/err"; }
_long="I looked at the whole change and it is fine, nothing to raise at all here"
# The owed answer is not given, so the reply is asked again; the lines left out are named beside it (#2887).
_bad="BUGOOD: open — a change that reads"$'\n'"$_long"$'\n\n'"$_c1 fixed the lock"$'\n\n'"$_c1: Moved — x"$'\r'"under it, $(printf '\033')[31m"
_take
_p2="$(cat "$T/prompt.2" 2>/dev/null)"
assert_contains "[F2] a sentence of one's own is quoted after its problem, cut at 60 characters" "$_p2" \
    "leave out any sentence of your own; you wrote \"${_long:0:59}…\""
assert_contains "[F2] a line with no colon is quoted" "$_p2" "line 4: not in the form: a record line is <id or code>: <state> — <text>; a field, <field>: <value>; a \"| \" line carries on the one above; leave out any sentence of your own; you wrote \"$_c1 fixed the lock\""
assert_contains "[F2] a record line not in its form is quoted" "$_p2" "line 6: a record line is <id or code>: <state> — <text>; you wrote \"$_c1: Moved — x\""
assert_contains "[F2] lines are counted as the reader counts them (a carriage return ends one), control characters left out" "$_p2" \
    "line 7: a control character: write the line without it; you wrote \"under it, [31m\""
_rq2="$(cat "$T/err")$_ZB_REC_TAKE_NOTES"
assert_eq "[F2] the problems themselves never echo the reply's words (#2678)" "no|no" \
    "$(_yes grep -qF "fixed the lock" <<< "$_rq2")|$(_yes grep -qF "I looked" <<< "$_rq2")"

# ── F3: a finding about an owed record answers it ───────────────────────────
_fnd() { printf 'BUTWO: open — %s\nkind: finding\ntype: %s\nabout: %s\nfix: design-part\nquote: core/x.sh | x' "$2" "${3:-misread}" "$1"; }
_qst() { printf 'BUASKQ: open — %s\nkind: finding\nabout: %s\nquote: core/x.sh | x' "$2" "$1"; }
_parse "$(_fnd "$_rq" "the requirement reads two ways")"$'\n\n'"$_ans"; _rc=$?
assert_eq "[F3] a new finding about an owed requirement is not refused for it: it is judged with the due ones, on what the stage keeps" "no|yes" \
    "$(_yes grep -qF "$_rq is owed" <<< "$_probs")|$(_yes grep -qw -- "$_rq" <<< "$_ZB_REC_REPLY_DUE")"
_parse "$(_qst "$_rq" "exit could mean two things; ASSUMED: the tool's")"$'\n\n'"$_ans"; _rc=$?
assert_eq "[F3] one with no type is no answer: the stage's hold may make it a question" "yes" \
    "$(_yes grep -qF "$_rq is owed an answer and has none" <<< "$_probs")"
_parse "$(_fnd "$_rq" "exit could mean two things" question)"$'\n\n'"$_ans"; _rc=$?
assert_eq "[F3] a question about it is no answer" "yes" "$(_yes grep -qF "$_rq is owed an answer and has none" <<< "$_probs")"
# Intake's own setup: its check owes a status on its own requirement, and closes.
SI='{"by": "intake", "prefix": "RQ", "creates": ["requirement", "finding"], "closes": true}'
_rqi=""; zb_rec_new_v _rqi "$IN" intake requirement RQCODE "keep the exit code"
_msgi="$(zb_rec_message engine intake "$_rqi" "$_rqi" "$IN")"
_parsei() { zb_rec_reply_ops_v _ops _probs "$IN" "$_msgi" "$SI" "$1"; }
_parsei "$(printf 'RQMISR: open — the list says code\nkind: finding\ntype: misread\nabout: %s\nquote: Keep the exit code.' "$_rqi")"; _rc=$?
assert_eq "[F3] (intake) a misread finding about its own requirement is not refused for it" "no|yes" \
    "$(_yes grep -qF "$_rqi is owed" <<< "$_probs")|$(_yes grep -qF "@$_rqi" <<< "$_ZB_REC_REPLY_DUE")"
_parsei "$(printf 'RQMISR: closed — the list says code\nkind: finding\ntype: misread\nabout: %s\nquote: Keep the exit code.' "$_rqi")"; _rc=$?
assert_eq "[F3] (intake) a finding born closed is no answer" "yes" "$(_yes grep -qF "$_rqi is owed an answer and has none" <<< "$_probs")"
_parsei "$(printf 'RQSTAT: open — keep the exit status\nsource: HYTEXT-2:2\ntag: %s' "$_rqi")"; _rc=$?
assert_eq "[F3] (intake) a new requirement naming it in a field is no answer" "yes" "$(_yes grep -qF "$_rqi is owed an answer and has none" <<< "$_probs")"
_parse "$(_fnd "$_f1" "the lock finding is not so")"$'\n\n'"$_rq: holds — checked"; _rc=$?
assert_eq "[F3] an owed finding is not answered by a finding about it" "yes" \
    "$(_yes grep -qF "$_f1 is owed an answer and has none" <<< "$_probs")"
_parse "$_ans"; _rc=$?
assert_eq "[F3] (guard) with neither, the requirement is still owed" "yes" \
    "$(_yes grep -qF "$_rq is owed an answer and has none" <<< "$_probs")"

print_test_results
