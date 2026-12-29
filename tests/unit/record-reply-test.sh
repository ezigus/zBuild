#!/usr/bin/env bash
# tests/unit/record-reply-test.sh — one plain-line reply form for every stage,
# turned into changes to the stage's own records by one parser (#2676, #2677,
# ADR-067 §5).
#
# Why: each stage read its model's reply with a parser of its own; an unknown
# id or a missing owed answer was dropped by some and re-asked by others. A
# model never writes JSON (ADR-077): it writes plain lines. Each stage keeps its
# own records (#2677): a line on its own record moves or rewords it, a line on
# another stage's record is an answer kept in its own file.
#
# P1 [change] a new record's line makes it in the stage's file, its kind from
#             its kind: line or the stage's first kind, its fields below
# P2 [change] a line on the stage's own record moves it, or rewords it in its
#             state now; on another stage's record it is an answer, with the
#             state the message showed, and why, accepted if and quote
# P3 [change] a line starting "| " carries on, any other is a problem; a blank
#             line ends an item; the stop
#             word, and a word like FIXME:, are not record lines
# P4 [change] every problem is named by its line, and nothing is written
# P5 [change] asked again once, naming each wrong line; the corrected reply is
#             written in one go; still wrong, rc 2, nothing written
# P6 [change] what the model cannot fix is rc 3 before it is asked; a failed
#             call rc 4, not asked again
# P8 [change] a reply closes none of the findings its stage's check raised
#             unless it is the stage's validator (its spec's closes: true;
#             #2677 step 8); any other move of its own records stands (one its
#             model raised: own-finding-close-test.sh)
# P10 [change] a field its kind marks lines is written one item a line, in
#             order, never split at a comma; drawn back one line an item
# P11 [change] a stage whose spec says edits: true changes a set field of its
#             own record under a move or a rewording (a change); any other only
#             fills an empty one
# P12 [change] under a not-mine answer, fix: names the kind that must change
#             (each a kind of the rules), kept with the answer: it re-points it
# P13 [change] a new record may name a state its kind's first state moves to:
#             made in its first state and moved, in one write
# P14 [change] a refusal says what is wrong (#2773): a record line whose code
#             is no code says what a code is, and the lines under it are not
#             refused one by one; a carried-on line under a one-word field
#             (type:, kind:) or under nothing says where a record's words go
# P7 [change] a reply's field fills only an empty one (quote too, when the
#             kind has it); a take is at most
#             four programs and the ids alone reach stdout
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"
# shellcheck source=../../scripts/lib/record-render.sh
source "$REPO_ROOT/scripts/lib/record-render.sh"

print_test_header "one reply form, one parser (#2676, #2677, ADR-067 §5)"
setup_test_env "record-reply"

T="$(cd "$TEST_TEMP_DIR" && pwd)"
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
# Ids the writers set by name (zb_rec_new_v), declared here for shellcheck.
_c1="" _c2="" _f1="" _f2="" _q1="" _c3="" _rq1=""
_yes() { "$@" && echo yes || echo no; }
TE="$T/records-test.json"; BU="$T/records-build.json"
zb_rec_new_v _f1 "$TE" test finding TELOCK "the lock is not released on error"
zb_rec_new_v _f2 "$TE" test finding TEFAST "the suite is slower"
zb_rec_new_v _c1 "$BU" build change BUTRAP "release the lock in the trap"
# Build answers; its own change rides along. Messages are made by their writer.
_msg="$(zb_rec_message engine build "$_f1 $_f2 $_c1" "$_f1" "$TE" "$BU")"
ST='{"by": "build", "prefix": "BU", "creates": ["change", "finding"]}'
_ops=""; _probs=""
_parse() { zb_rec_reply_ops_v _ops _probs "$BU" "$_msg" "$ST" "$1"; }
_ask_ok2() { printf '%s\n' "$_f1: fixed — again"; }

# ── P3: the one rule for lines ──────────────────────────────────────────────
_parse "$_f1: fixed — released"$'\n'"| in the EXIT trap"; _rc=$?
assert_eq "[P3] text that carries on starts with | : joined to the line above without its mark" "0|released in the EXIT trap" "$_rc|$(jq -r '.[0].text' <<< "$_ops")"
_parse "$_f1: fixed — released"$'\n'"in the EXIT trap"; _rc=$?
assert_eq "[P3] a line that is no record line, no field line and does not start with | is a problem, never folded" "1|released|yes" \
    "$_rc|$(jq -r '.[0].text' <<< "$_ops")|$(_yes grep -qF 'line 2: not in the form' <<< "$_probs")"

for _sw in "LOOP_COMPLETE." "**LOOP_COMPLETE**" "Loop complete!"; do
    _parse "$_f1: fixed — released"$'\n'"$_sw"; _rc=$?
    assert_eq "[P3] the stop word is read as the router reads it ($_sw)" "0|1" "$_rc|$(jq 'length' <<< "$_ops")"
done
_parse "$_f1: repaired — released"$'\n'"The trap runs on every exit."$'\n'"files: a.sh"; _rc=$?
assert_eq "[P4] under a record line that is wrong, every other wrong line is named on the first try" "1|yes|yes|yes" \
    "$_rc|$(_yes grep -qF 'line 1:' <<< "$_probs")|$(_yes grep -qF 'line 2: not in the form' <<< "$_probs")|$(_yes grep -qF "line 3: under an answer to a record you did not make, only why, accepted if, quote and fix" <<< "$_probs")"
_mt="$(zb_rec_message engine test "$_c1" "" "$TE" "$BU")"
zb_rec_reply_ops_v _ops _probs "$TE" "$_mt" '{"by": "test", "prefix": "TE", "creates": ["finding"]}' "$_c1: wrong — the trap is set after the lock"; _rc=$?
assert_eq "[P4] a change is answered holds only: wrong is a problem sending the stage to a finding (no verdicts, decided 2026-12-05)" "1|yes" \
    "$_rc|$(_yes grep -qF 'line 1: a change is answered holds, not wrong: raise a finding to say it is wrong' <<< "$_probs")"
_mb="$(zb_rec_message engine build "$_c1" "$_c1" "$BU")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_mb" "$ST" "$_c1: done — released in the trap"; _rc=$?
assert_eq "[P4] a change owed to its raiser is paid by a move of it" "0|move|" "$_rc|$(jq -r '.[0].op' <<< "$_ops")|$_probs"
zb_rec_reply_ops_v _ops _probs "$BU" "$_mb" "$ST" "LOOP_COMPLETE"; _rc=$?
assert_eq "[P4] and stays owed when the reply leaves it" "1|yes" "$_rc|$(_yes grep -qF "$_c1 is owed an answer and has none" <<< "$_probs")"
_parse "$_c1: bogus — x"$'\n'"stepz: 3"; _rc=$?
assert_eq "[P4] under a wrong move of one's own record, a field no kind has is named on the first try" "1|yes" "$_rc|$(_yes grep -qF 'line 2:' <<< "$_probs")"
_gone="$T/records-gone.json"; zb_rec_new_v _id "$_gone" build change BUGONE "made, then the file moved aside"
_mgone="$(zb_rec_message engine build "BUGONE-1" "" "$_gone")"
zb_rec_reply_ops_v _ops _probs "$T/records-build-new.json" "$_mgone" "$ST" "BUGONE-1: answered — mine once"; _rc=$?
assert_eq "[P4] an id of the stage's own prefix its file does not hold is never answered, its file empty or not" "1|yes|[]" \
    "$_rc|$(_yes grep -qF "line 1: BUGONE-1 is your own record and your file no longer holds it: leave it out" <<< "$_probs")|$_ops"
_parse "BUTRAP-9: open — x"$'\n'"files: a.sh"; _rc=$?
assert_eq "[P4] an unknown id of one's own prefix is not called another stage's record" "1|no" "$_rc|$(_yes grep -qF "another stage's record" <<< "$_probs")"
_parse "$_f1: fixed — released"$'\n'"LOOP_COMPLETE"$'\n'"| tail"; _rc=$?
assert_eq "[P4] the stop word ends the item: text after it joins nothing" "1|released|yes" \
    "$_rc|$(jq -r '.[0].text' <<< "$_ops")|$(_yes grep -qF 'line 3: a "| " line carries on the line just above it, and there is none. A record'"'"'s words go on its record line, with its "| " lines right after it' <<< "$_probs")"
_parse "| orphan"$'\n'"$_f1: fixed — released"$'\n'"|"$'\n'"| more"; _rc=$?
assert_eq "[P4] a | line under no item is a problem; a lone bar inside text is a blank line of it" "1|yes|released more" \
    "$_rc|$(_yes grep -qF 'line 1: a "| " line carries on the line just above it, and there is none.' <<< "$_probs")|$(jq -r '.[0].text' <<< "$_ops")"
for _ls in $'\u2028' $'\u2029' $'\u0085' $'\f' $'\v'; do
    _parse "$_f1: fixed — a${_ls}$_f2: fixed — b"; _rc=$?
    assert_eq "[P3] every line break ends a line ($(printf '%s' "$_ls" | od -An -tx1 | tr -d ' '))" "0|2" "$_rc|$(jq 'length' <<< "$_ops")"
done
_m0="$(zb_rec_message engine build "$_f1" "" "$TE" "$BU")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_m0" "$ST" $'  \n'; _rc=$?
assert_eq "[P4] an empty reply is a problem, said what to write" "1|yes" "$_rc|$(_yes grep -qF 'the reply is empty: write your records and answers, or LOOP_COMPLETE alone when there is nothing to raise' <<< "$_probs")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_m0" "$ST" "LOOP_COMPLETE"; _rc=$?
assert_eq "[P4] the stop word alone is nothing to raise" "0|0" "$_rc|$(jq 'length' <<< "$_ops")"

# ── P14: a refusal says what is wrong (#2773) ──────────────────────────────
_parse "$_f1: fixed — x"$'\n\n'"BUTRAPS1: open — release the lock"$'\n'"step: S1"$'\n'"files: a.sh"; _rc=$?
assert_eq "[P14] a code that is no code is named, with what a code is and that the number is added" "1|yes" \
    "$_rc|$(_yes grep -qF 'line 3: BUTRAPS1 is not a code: a code is BU and 3 or 4 more capital letters or digits, a letter first (BULOCK). Leave the number off: it is added for you' <<< "$_probs")"
assert_eq "[P14] the lines under it are not refused one by one" "no|no" "$(_yes grep -qF 'line 4:' <<< "$_probs")|$(_yes grep -qF 'line 5:' <<< "$_probs")"
_parse "$_f1: fixed — x"$'\n\n'"BUQUES: open — a question"$'\n'"kind: finding"$'\n'"type: unmet"$'\n'"| the words of it"; _rc=$?
assert_eq "[P14] a carried-on line under type: says where a record's words go" "1|yes" \
    "$_rc|$(_yes grep -qF 'line 6: a "| " line carries on the line just above it, here type:, which takes one word. A record'"'"'s words go on its record line, with its "| " lines right after it' <<< "$_probs")"
_parse "$_f1: fixed — x"$'\n\n'"BUQUES: open — a question"$'\n'"kind: finding"$'\n'"| the words of it"; _rc=$?
assert_eq "[P14] and under kind:" "1|yes" "$_rc|$(_yes grep -qF 'line 5: a "| " line carries on the line just above it, here kind:, which takes one word.' <<< "$_probs")"
_parse "$_f1: wrong — no"$'\n'"WHY: because - the trap runs"; _rc=$?
assert_eq "[P14] a field in capitals whose value has a dash is still a field, never called a code" "0|because - the trap runs" "$_rc|$(jq -r '.[0].note.why // empty' <<< "$_ops")"
_ED="$(jq -c '. + {edits: true}' <<< "$ST")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_msg" "$_ED" "$_f1: fixed — x"$'\n\n'"$_c1: open — new words"$'\n'"type: unmet"$'\n'"| the words of it"; _rc=$?
assert_eq "[P14] and under type: given again on the stage's own record" "1|yes" "$_rc|$(_yes grep -qF 'line 5: a "| " line carries on the line just above it, here type:, which takes one word.' <<< "$_probs")"

# ── P1 ───────────────────────────────────────────────────────────────────────
_parse "$_f1: fixed — released in the trap
BUSTEP: open — guard the second lock
step: S2
files: a.sh, b.sh"; _rc=$?
assert_eq "[P1] a new record's line, with its fields, is one change" '0|{"op":"new","kind":"change","code":"BUSTEP","text":"guard the second lock","fields":{"step":"S2","files":["a.sh","b.sh"]}}' \
    "$_rc|$(jq -c '.[] | select(.op == "new") | del(.line)' <<< "$_ops")"
_parse "$_f1: fixed — x
BUQUES: open — is the lock the test's or the code's?
kind: finding
severity: low"
assert_eq "[P1] its kind: line names another kind the stage creates" "finding|low" "$(jq -r '.[] | select(.op == "new") | "\(.kind)|\(.fields.severity)"' <<< "$_ops")"
_parse "$_f1: fixed — x
BUQUES: open — a kind build does not create
kind: requirement"; _rc=$?
assert_eq "[P1] a kind the stage does not create is a problem" "1|yes" "$_rc|$(_yes grep -q 'line 3: you make change or finding, and this is no kind you make' <<< "$_probs")"
_parse "$_f1: fixed — x
BUQUES: open — a kind line holding a token
kind: ghp_AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA $(printf '\033]0;x\007')"
assert_eq "[P1] the kind: line's own words are never echoed into a problem (#2678: a control character is one, named by its line)" "line 3:|no|no" \
    "${_probs:0:7}|$([[ "$_probs" == *ghp_* ]] && echo yes || echo no)|$([[ "$_probs" == *$'\033'* ]] && echo yes || echo no)"

# ── P2 ───────────────────────────────────────────────────────────────────────
_parse "$_f1: fixed — released in the EXIT trap
why: the trap runs on every exit
accepted if: no lock is held after a failed write
quote: scripts/lib/x.sh | trap release EXIT
$_c1: done — the trap is in"; _rc=$?
assert_eq "[P2] a line on another stage's record is an answer, with the state shown" \
    '0|{"op":"answer","id":"TELOCK-1","kind":"finding","state":"fixed","seen":"open","text":"released in the EXIT trap","note":{"why":"the trap runs on every exit","accepted_if":"no lock is held after a failed write","quote":"scripts/lib/x.sh | trap release EXIT"}}' \
    "$_rc|$(jq -c '.[0] | del(.line, .of, .after)' <<< "$_ops")"
assert_eq "[P2] a line on the stage's own record moves it" '{"op":"move","id":"BUTRAP-1","at":"open","to":"done","note":{"text":"the trap is in"}}' "$(jq -c '.[1] | del(.line)' <<< "$_ops")"
_parse "$_f1: fixed — x
$_c1: open — still working on it"
assert_eq "[P2] naming its state now rewords it (audit A2: no notes)" '{"op":"reword","id":"BUTRAP-1","at":"open","note":{"text":"still working on it"}}' "$(jq -c '.[1] | del(.line)' <<< "$_ops")"
_ask_ok() { printf '%s\n' "$_f1: fixed — released in the trap" "$_c1: done — the trap is in"; }
_out="$(zb_rec_reply_take "$BU" "$_msg" "$ST" _ask_ok "the prompt")"; _rc=$?
assert_eq "[P2] a take writes the answer in the stage's own file and moves its own record" "0|fixed|open|done" \
    "$_rc|$(jq -r '.answers[-1].state' "$BU")|$(jq -r '.answers[-1].seen' "$BU")|$(jq -r '.records[0].state' "$BU")"
assert_eq "[P2] the answered record is untouched in its raiser's file" "open" "$(jq -r '.records[0].state' "$TE")"
IQ="$T/records-intake.json"; QA="$T/records-qa.json"
zb_rec_new_v _rq1 "$IQ" intake requirement RQLOCK "a requirement"; zb_rec_move "$IQ" intake "$_rq1" rejudge
_ask_met() { printf '%s\n' "$_rq1: holds — the test proves it"; }
zb_rec_reply_take "$QA" "$(zb_rec_message engine issue-acceptance "$_rq1" "$_rq1" "$IQ")" '{"by": "issue-acceptance", "prefix": "QA", "creates": ["finding"]}' _ask_met "p" > /dev/null 2>&1; _rc=$?
assert_eq "[P2] an answer from a reply to a moved record keeps its moves: its status counts" "0|holds" \
    "$_rc|$(zb_rec_view "$IQ" "$QA" | jq -r '.[0].statuses[0].state')"

# ── P3 ───────────────────────────────────────────────────────────────────────
_parse "$_f1: fixed — released in the trap
| because the trap
| runs on every exit
| FIXME: this line carries on too

BUSTEP: open — a new step
LOOP_COMPLETE"; _rc=$?
assert_eq "[P3] lines starting | , and a FIXME: one, carry on the text above" "0|released in the trap because the trap runs on every exit FIXME: this line carries on too" \
    "$_rc|$(jq -r '.[0].text' <<< "$_ops")"
assert_eq "[P3] a blank line ends the item; the stop word is no line of the form" "2|a new step" "$(jq -r 'length' <<< "$_ops")|$(jq -r '.[1].text' <<< "$_ops")"

_parse "$_f1: fixed — released in the trap
| BUG: the trap was missing
| BUGFIXES: one"; _rc=$?
assert_eq "[P3] a | line starting with the stage's prefix but no code (BUG:, BUGFIXES:) carries on" "0|released in the trap BUG: the trap was missing BUGFIXES: one" "$_rc|$(jq -r '.[0].text' <<< "$_ops")"
zb_rec_new_v _c3 "$BU" build change BUWRAP "a change whose files wrap"
_msg4="$(zb_rec_message engine build "$_c3" "" "$BU")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_msg4" "$ST" "$_c3: open — noted
files: a.sh,
| b.sh"; _rc=$?
assert_eq "[P3] a list field carried on with | under a move of one's own record carries on, as under a new record" '0|["a.sh","b.sh"]' "$_rc|$(jq -c '.[] | select(.op == "field") | .value' <<< "$_ops")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_msg4" "$ST" "$_c3: done
$_c3: done — a
$_c3: open — b"
assert_eq "[P4] a move of one's own record with no text, and one moved twice, say so as moves" "yes|yes" \
    "$(_yes grep -qF 'line 1: a move needs its text' <<< "$_probs")|$(_yes grep -qF "line 3: $_c3 is moved once a reply" <<< "$_probs")"

_parse "$_f1: fixed — still ok
- $_f2: fixed — a bulleted record line
2. BUSTEP: open — a numbered new record
> $_c1: done — a quoted move"; _rc=$?
assert_eq "[P4] a record line behind a bullet, a number or > is a problem, never folded into the item above" "1|yes|yes|yes|still ok" \
    "$_rc|$(_yes grep -qF 'line 2: not in the form: a record line is <id or code>: <state> — <text>; a field, <field>: <value>; a "| " line carries on the one above; leave out any sentence of your own' <<< "$_probs")|$(_yes grep -qF 'line 3: not in the form: a record line is <id or code>: <state> — <text>; a field, <field>: <value>; a "| " line carries on the one above; leave out any sentence of your own' <<< "$_probs")|$(_yes grep -qF 'line 4: not in the form: a record line is <id or code>: <state> — <text>; a field, <field>: <value>; a "| " line carries on the one above; leave out any sentence of your own' <<< "$_probs")|$(jq -r '.[0].text' <<< "$_ops")"
_nb=$'\u00a0'
for _mk in "$_f2 not-met — x" "$_f2 passing | x" "${_f2:0:2}$(printf '\u200b')${_f2:2}: answered — x" "${_f2%-*}$(printf '\u2212')${_f2##*-}: answered — x" "$_f2 answered | x |" "$(printf '\u3164')$_f2: fixed — x" "$(printf '\u115f')$_f2: fixed — x" "A) $_f2: fixed — x" "B. $_f2: fixed — x" "IV. $_f2: fixed — x" "1.1. $_f2: fixed — x" "1a. $_f2: fixed — x" "1) [x] $_f2: fixed — x" "|$_f2: fixed — x" "$_f2 — answered — x" "$_f2 answered — x" "● $_f2: fixed — x" "→ $_f2: fixed — x" "(1) $_f2: fixed — x" "a) $_f2: fixed — x" "i. $_f2: fixed — x" "$(printf '\u200b')$_f2: fixed — x" "$_f2$(printf '\u200b'): answered — x" "${_f2%-*}$(printf '\uff0d')${_f2##*-}: answered — x" "${_f2%-*}$(printf '\u2011')${_f2##*-}: answered — x" "◦ $_f2: fixed — x" "* $_f2: fixed — x" "+ $_f2: fixed — x" "• $_f2: fixed — x" "**$_f2**: answered — x" "\`$_f2\`: answered — x" "### $_f2: fixed — x" ">$_f2: fixed — x" "-$_f2: fixed — x" "1)$_f2: fixed — x" "- [ ] $_f2: fixed — x" "${_nb}$_f2: fixed — x" "$_f2 : answered — x" "$_f2：answered — x" "**BUNEWW**: open — a new one" "– BUNEWW: open — a new one"; do
    _parse "$_f1: fixed — first"$'\n'"$_mk"; _rc=$?
    assert_eq "[P4] a record line in markup is a problem, never folded into the item above (${_mk:0:16})" "1|yes|first" \
        "$_rc|$(_yes grep -qF 'line 2: not in the form: a record line is <id or code>: <state> — <text>; a field, <field>: <value>; a "| " line carries on the one above; leave out any sentence of your own' <<< "$_probs")|$(jq -r '.[0].text' <<< "$_ops")"
done
_parse "$_f1: fixed — released"$'\r\n'"why: the trap runs"$'\r\n'"BUSTEP: open — guard"$'\r\n'"step: S2"$'\r\n'; _rc=$?
assert_eq "[P3] CRLF line endings: one line break each, fields stay under their item" '0|the trap runs|{"step":"S2"}' \
    "$_rc|$(jq -r '.[0].note.why' <<< "$_ops")|$(jq -c '.[1].fields' <<< "$_ops")"
_parse "$_f1: fixed — released in the trap, which
($_f2: the slower suite) is not touched"; _rc=$?
for _pr in "this keeps $_f2 re-checked on retry" "the fix for $_f2 (follow-up) is small" "re $_f2: well-tested now" "as $_f2 says — the lock leaks" "$_f2 was - reworded" "the BUILD step - is done" "BUILD passed - all green"; do
    _parse "$_f1: fixed — first"$'\n'"| $_pr"; _rc=$?
    assert_eq "[P3] prose naming a record carries on after | , whatever it says (${_pr:0:20})" "0|first $_pr" "$_rc|$(jq -r '.[0].text' <<< "$_ops")"
done
_parse "$_f1: fixed — released
quote: tests/unit/x-test.sh | _parse \"BUSTEP: open — guard the second lock\""; _rc=$?
assert_eq "[P3] a field line is a field, whatever it quotes" "0|tests/unit/x-test.sh | _parse \"BUSTEP: open — guard the second lock\"" \
    "$_rc|$(jq -r '.[0].note.quote' <<< "$_ops")"
_parse "$_f1: fixed — first"$'\n'"| \"$_f2: still slow\" before"; _rc=$?
assert_eq "[P3] quoted prose naming a record carries on after | , whole" "0|first \"$_f2: still slow\" before" "$_rc|$(jq -r '.[0].text' <<< "$_ops")"
_parse "$_f1: fixed — released in the trap, which
| ($_f2: the slower suite) is not touched"; _rc=$?
assert_eq "[P3] bracketed prose naming a record carries on after | , whole" "0|released in the trap, which ($_f2: the slower suite) is not touched" \
    "$_rc|$(jq -r '.[0].text' <<< "$_ops")"
_parse "$_f1: fixed — first"$'\r'"$_f2: fixed — a second line after a bare carriage return"; _rc=$?
assert_eq "[P3] a bare carriage return ends a line" "0|2" "$_rc|$(jq 'length' <<< "$_ops")"
_parse "$_f1: fixed — see the note
| see $_f2: it failed before"; _rc=$?
assert_eq "[P3] an id inside prose after | carries on" "0|see the note see $_f2: it failed before" "$_rc|$(jq -r '.[0].text' <<< "$_ops")"
_parse "$_f1: fixed — one

$_f1: wrong — two"
assert_eq "[P4] another stage's record answered twice in one reply" "yes" "$(_yes grep -qF "line 3: $_f1 is answered once a reply" <<< "$_probs")"
_parse "$_f1: fixed — the list:
| - a.sh is fine
| - FIXME: b.sh too"; _rc=$?
assert_eq "[P4] a bulleted line after | carries on" "0|the list: - a.sh is fine - FIXME: b.sh too" "$_rc|$(jq -r '.[0].text' <<< "$_ops")"

# ── P4 ───────────────────────────────────────────────────────────────────────
_parse "TENOPE-9: answered — not in the message

$_c1: shut — no such state

$_c1: done — and again

TEFAST-1: closed — not a word a finding is answered with

BUSTEP: shut — not its first state

BUSTEP: open

this is not the form

BUSTEP: open — fine
colour: red
step: S1
step: S2

BUXYZ: open the lock, no dash

$_f1: shut — a word findings are not answered with

TELOCK: open — a code of another stage's prefix is text"; _rc=$?
_p4="$_probs"
_w() { _yes grep -qF "$1" <<< "$_probs"; }
_w4() { _yes grep -qF "$1" <<< "$_p4"; }
assert_eq "[P4] a reply with problems is rc 1" "1" "$_rc"
assert_eq "[P4] an id not in the message" "yes" "$(_w 'line 1: TENOPE-9 is not in this message')"
# P2's take moved BUTRAP-1 to done.
assert_eq "[P4] a state the kind lacks, naming the moves there are" "yes" "$(_w 'line 3: no move for BUTRAP-1 from done to shut; moves from done: wrong, not-mine, open')"
assert_eq "[P4] one's own record moved twice" "yes" "$(_w 'line 5: BUTRAP-1 is moved once a reply')"
assert_eq "[P4] a word another stage's record is not answered with" "yes" "$(_w "line 22: a finding is answered fixed, wrong or not-mine, not shut")"
assert_eq "[P4] a new record not in its first state" "yes" "$(_w 'line 9: a new change starts open, not shut')"
assert_eq "[P4] a new record with no text" "yes" "$(_w 'line 11: a new record needs its text')"
assert_eq "[P4] a line of no form" "yes" "$(_w 'line 13: not in the form')"
assert_eq "[P4] a lower-case word naming no field of the kind" "yes" "$(_w 'line 16: a change has no field colour')"
assert_eq "[P4] a field given twice" "yes" "$(_w 'line 18: step of BUSTEP is given twice')"
assert_eq "[P4] a malformed record line" "yes" "$(_w 'line 20: a record line is <id or code>: <state> — <text>')"
_parse "$_f1: fixed — $(printf '\u3164\u200b\u115f')

BUFILL: open — $(printf '\u3164\uffa0\u1160')"
assert_eq "[P4] text of blank fillers and format marks is no text: an answer's, a new record's" "yes|yes" "$(_w 'line 1: an answer needs its text')|$(_w 'line 3: a new record needs its text')"
assert_eq "[P4] a word another stage's record is not answered with, on a record carried but not owed" "yes" "$(_w4 "line 7: a finding is answered fixed, wrong or not-mine, not closed")"
_parse "$_f2: fixed — carried, not owed"; _rc=$?
assert_eq "[P4] a record shown but not owed may be answered (decided with the user); the owed one missing is a problem" "1|answer|yes" \
    "$_rc|$(jq -r '.[0].op' <<< "$_ops")|$(_w 'TELOCK-1 is owed an answer and has none')"
assert_eq "[P4] a code of another stage's prefix is not a record line" "yes" "$(_w4 "line 24: TELOCK is not your code: a new record's code starts with BU; an answer names its record's id, with its number (TELOCK-<its number>)")"
_parse "$_f1: fixed — x
severity: high"; _rc=$?
assert_eq "[P4] a field other than why, accepted if or quote under another stage's record" "1|yes" "$_rc|$(_w "line 2: under an answer to a record you did not make, only why, accepted if, quote and fix")"
_many=""; for _i in $(seq 1 30); do _many+="nonsense $_i"$'\n'; done
_parse "$_f1: fixed — x"$'\n\n'"$_many$(printf 'x%.0s' $(seq 1 300)):"; _rc=$?
assert_eq "[P4] the problems are capped at 20, the rest counted" "yes" "$(_w '… and 11 more')"
_many=""; for _i in $(seq 1 20); do _many+="nonsense $_i"$'\n'; done
_parse "$_f1: fixed — x"$'\n\n'"$_many"; _rc=$?
assert_eq "[P4] 20 problems: all named, none counted" "1|no|yes" "$_rc|$(_w 'more')|$(_w 'line 22:')"
_many=""; for _i in $(seq 1 21); do _many+="nonsense $_i"$'\n'; done
_parse "$_f1: fixed — x"$'\n\n'"$_many"; _rc=$?
assert_eq "[P4] 21 problems: 20 named, one counted" "1|yes|yes|no" "$_rc|$(_w '… and 1 more')|$(_w 'line 22:')|$(_w 'line 23:')"
_parse "$(printf 'y%.0s' $(seq 1 300))"
assert_eq "[P4] each cut to 200 characters" "yes" "$(awk 'length > 201 { bad = 1 } END { print bad ? "no" : "yes" }' <<< "$_probs")"
_parse "$_c1: open — x"$'\n'"$(printf 'z%.0s' $(seq 1 170)): v"; _rc=$?
assert_eq "[P4] a problem of exactly 200 characters is left whole" "1|yes" \
    "$_rc|$(jq -Rr 'select(startswith("line 2:")) | if length == 200 and (endswith("…") | not) then "yes" else "no" end' <<< "$_probs")"
_parse "$_c1: open — x"$'\n'"$(printf 'z%.0s' $(seq 1 171)): v"; _rc=$?
assert_eq "[P4] each cut to 200 characters: a long field name's problem ends cut" "1|yes" \
    "$_rc|$(jq -Rr 'select(startswith("line 2:")) | if length == 200 and endswith("…") then "yes" else "no" end' <<< "$_probs")"
_parse "$_f1: fixed — released"$'\n'"LOOP_COMPLETE 2"; _rc=$?
assert_eq "[P3] the stop word with a digit after it is no stop word, as for the router" "1|yes" "$_rc|$(_yes grep -qF 'line 2: not in the form' <<< "$_probs")"
_parse "$_f1: fixed — released"$'\n'"| loop complete"; _rc=$?
assert_eq "[P3] a carried-on line that is the stop word is the stop word, as the router reads it: not joined" "0|released" "$_rc|$(jq -r '.[0].text' <<< "$_ops")"
_parse "$_f1: fixed — released"$'\n'"LOOP_COMPLETE is not reached yet"; _rc=$?
assert_eq "[P3] the stop word inside prose is no stop word: the line is not in the form" "1|yes" "$_rc|$(_yes grep -qF 'line 2: not in the form' <<< "$_probs")"
_parse "$_f1: fixed — x"$'\n'"BUTRAP-1: Shut — y"$'\n'"files: a.sh"; _rc=$?
assert_eq "[P4] after a wrong record line, a field is not read as under the answer above it" "1|yes|no" \
    "$_rc|$(_yes grep -qF 'line 2:' <<< "$_probs")|$(_yes grep -qF 'line 3:' <<< "$_probs")"

_parse "$_f1: fixed — x
BUCASE: open — field names in any case
Kind: finding
Proven: false
Confirm By: the lens"; _rc=$?
assert_eq "[P4] a field's name is read whatever its case, _ or spaces; false is set" '0|finding|{"proven":false,"confirm_by":"the lens"}' \
    "$_rc|$(jq -r '.[] | select(.op == "new") | .kind' <<< "$_ops")|$(jq -c '.[] | select(.op == "new") | .fields | del(.raised)' <<< "$_ops")"

# ── P5 ───────────────────────────────────────────────────────────────────────
: > "$T/asks"
_ask_fix() { printf 'ask\n' >> "$T/asks"; if [[ "$(wc -l < "$T/asks")" -eq 1 ]]; then printf '%s\n' "$_f1: nope — wrong word"; else printf '%s\n' "$_f1: wrong — the test may be wrong"; fi; }
_before="$(cat "$BU")"
_out="$(zb_rec_reply_take "$BU" "$_msg" "$ST" _ask_fix "the prompt" 2> "$T/p5.err")"; _rc=$?
assert_eq "[P5] asked again once, the corrected reply written" "0|2|wrong" "$_rc|$(wc -l < "$T/asks" | tr -d ' ')|$(jq -r '.answers[-1].state' "$BU")"
: > "$T/asks"; _seen_prompt=""
_ask_bad() { printf 'ask\n' >> "$T/asks"; printf '%s\n' "$1" > "$T/last-prompt"; printf '%s\n' "$_f1: nope — wrong word"; }
_before="$(cat "$BU")"
_out="$(zb_rec_reply_take "$BU" "$_msg" "$ST" _ask_bad "the prompt" 2> "$T/p5b.err")"; _rc=$?
assert_eq "[P5] still wrong: rc 2, nothing written, asked twice" "2|yes|2" "$_rc|$(_yes test "$(cat "$BU")" == "$_before")|$(wc -l < "$T/asks" | tr -d ' ')"
assert_contains "[P5] the second ask names each wrong line" "$(cat "$T/last-prompt")" "line 1: a finding is answered fixed, wrong or not-mine, not nope"
assert_contains "[P5] unusable, saying why" "$(cat "$T/p5b.err")" "unusable: line 1: a finding is answered fixed, wrong or not-mine, not nope"
zb_rec_reply_take "$BU" "$_msg" "$ST" _ask_bad "the prompt" > /dev/null 2>&1
_lb="$_ZB_REC_LIB_RC"; zb_rec_reply_take "$BU" "$_msg" "$ST" _ask_fix "the prompt" > /dev/null 2>&1
assert_eq "[P5] a reply wrong twice, and one that lands, leave the library's rc 0" "0|0" "$_lb|$_ZB_REC_LIB_RC"
_BF="$T/records-full.json"; zb_rec_new_v _id "$_BF" build change BUFULL "first"
jq -c '.next.BUFULL = 1000000000000000' "$_BF" > "$_BF.x" && mv "$_BF.x" "$_BF"
_ask_full() { printf '%s\n' "$_f1: fixed — x" "BUFULL: open — one too many"; }
zb_rec_reply_take "$_BF" "$_msg" "$ST" _ask_full "p" > /dev/null 2> "$T/p5f.err"; _rc=$?
assert_eq "[P5] a write the file refuses is the reply's line's problem, the library's rc 0: that record is left out with a note, the rest written (#2798)" "0|0|yes|fixed" \
    "$_rc|$_ZB_REC_LIB_RC|$(_yes grep -qF 'line 2: BUFULL ids are used up (15 digits)' <<< "$_ZB_REC_TAKE_NOTES")|$(jq -r '.answers[-1].state' "$_BF")"

# ── P6 ───────────────────────────────────────────────────────────────────────
: > "$T/asks"
_ask_n() { printf 'ask\n' >> "$T/asks"; printf '%s\n' "$_f1: fixed — x"; }
_bad="$T/records-bad.json"; printf '{not json' > "$_bad"
zb_rec_reply_take "$_bad" "$_msg" "$ST" _ask_n "p" > /dev/null 2> "$T/p6.err"; _rc=$?
assert_eq "[P6] a file that cannot be used: rc 3, the model not asked, the library's rc 2 kept for the status line" "3|0|2" "$_rc|$(wc -l < "$T/asks" | tr -d ' ')|$_ZB_REC_LIB_RC"
assert_contains "[P6] saying what to do" "$(cat "$T/p6.err")" "zb_rec_check $_bad names why"
for _s in '{"by": "build", "prefix": "BU", "creates": ["nokind"]}' '{"by": "build", "prefix": "BU", "creates": [1]}' '{"by": "build", "prefix": "BU\n", "creates": ["change"]}' '{"by": "raiser", "prefix": "BU", "creates": ["change"]}' '{"by": "build", "prefix": "B", "creates": ["change"]}' '{"by": "build", "prefix": "BU", "creates": []}' 'not json'; do
    _nf="$T/p6-none-$RANDOM.json"
    zb_rec_reply_take "$_nf" "$_msg" "$_s" _ask_n "p" > /dev/null 2> "$T/p6b.err"; _rc=$?
    assert_eq "[P6] a stage spec ${_s@Q} is the caller's: rc 3, not asked, the library's rc 0, named, nothing written" "3|0|0|yes|no" \
        "$_rc|$(wc -l < "$T/asks" | tr -d ' ')|$_ZB_REC_LIB_RC|$(_yes grep -q 'the maker given is not' "$T/p6b.err")|$([[ -e "$_nf" ]] && echo yes || echo no)"
done
# The file put back from a copy older than the message: the record shown is gone from it.
_G="$T/records-gate.json"; zb_rec_new_v _id "$_G" test finding TEGATE "first"; zb_rec_new_v _id "$_G" test finding TEGATE "second"
_mg="$(zb_rec_message engine test "TEGATE-2" "" "$_G")"; jq -c 'del(.records[1])' "$_G" > "$_G.x" && mv "$_G.x" "$_G"
_ask_gate() { printf '%s\n' "TEGATE-2: answered — fine"; }
zb_rec_reply_take "$_G" "$_mg" '{"by": "test", "prefix": "TE", "creates": ["finding"]}' _ask_gate "p" > /dev/null 2> "$T/p6g.err"; _rc=$?
assert_eq "[P5] a record shown but gone from the stage's own file is never answered: named to the model, then rc 2, nothing written" "2|yes|0" \
    "$_rc|$(_yes grep -q "TEGATE-2 is your own record and your file no longer holds it" "$T/p6g.err")|$(jq '.answers | length' "$_G")"
zb_rec_reply_take "$BU" "$_msg" '{"by": "build", "prefix": "BX", "creates": ["change"]}' _ask_n "p" > /dev/null 2> "$T/p6p.err"; _rc=$?
assert_eq "[P6] a stage whose prefix is not its file's: the caller's, rc 3, not asked, the library's rc 0" "3|0|0|yes" "$_rc|$(wc -l < "$T/asks" | tr -d ' ')|$_ZB_REC_LIB_RC|$(_yes grep -q "its records start with BU, not BX" "$T/p6p.err")"
zb_rec_reply_take "$BU" '{"carries": ["TELOCK-1"]}' "$ST" _ask_n "p" > /dev/null 2> "$T/p6c.err"; _rc=$?
assert_eq "[P6] a message zb_rec_message did not make: rc 3, naming it, the library's rc 0" "3|yes|0" "$_rc|$(_yes grep -q 'make it with zb_rec_message' "$T/p6c.err")|$_ZB_REC_LIB_RC"
# The rules changed after the message was made: the setup's, named, never the message or the model.
_nr="$T/rules-nofinding"; mkdir -p "$_nr"; zb_test_record_rules "$_nr"; mv "$_nr/finding.json" "$T/finding.json.aside"
ZBUILD_RECORD_RULES="$_nr" bash -c 'source "$1"; _ask() { echo asked >> "$5"; printf "%s\n" "x"; }; zb_rec_reply_take "$2" "$3" "$4" _ask p > /dev/null 2> "$6"; echo "$?|$_ZB_REC_LIB_RC"' _ \
    "$REPO_ROOT/scripts/lib/record-reply.sh" "$BU" "$_msg" '{"by": "build", "prefix": "BU", "creates": ["change"]}' "$T/asks-nr" "$T/p6k.err" > "$T/p6k.out"
assert_eq "[P6] a carried record of a kind the rules no longer have: rc 3, not asked, the library's rc 3, the rules named" "3|3|no|yes" \
    "$(cat "$T/p6k.out")|$([[ -s "$T/asks-nr" ]] && echo yes || echo no)|$(_yes grep -q 'the rules have no kind finding' "$T/p6k.err")"
_ask_g() { printf 'ask\n' >> "$T/asks-g"; printf '%s\n' "x"; }
_gs="$T/records-gonestate.json"; zb_rec_new_v _id "$_gs" build change BUGONE "x"
jq -c '.records[0].state = "gone"' "$_gs" > "$_gs.x" && mv "$_gs.x" "$_gs"
zb_rec_reply_take "$_gs" "$(jq -c '.seen["BUGONE-1"] = "open"' <<< "$(zb_rec_message engine build "" "" "$BU")" | jq -c '.carries = ["BUGONE-1"] | .kinds = {"BUGONE-1": "change"} | .of = {"BUGONE-1": "x"} | .after = {"BUGONE-1": "x"}')" "$ST" _ask_g "p" > /dev/null 2> "$T/p6g2.err"; _rc=$?
assert_eq "[P6] one's own record in a state the rules lack: rc 3, not asked, the library's rc 3, the rules named" "3|3|yes" \
    "$_rc|$_ZB_REC_LIB_RC|$(_yes grep -q 'the rules have no state gone for a change' "$T/p6g2.err")"
ln -s "$BU" "$T/records-link.json"
zb_rec_reply_take "$T/records-link.json" "$_msg" "$ST" _ask_n "p" > /dev/null 2> "$T/p6l.err"; _rc=$?
assert_eq "[P6] a link at the file's path: rc 3, the model not asked, the library's rc 2" "3|0|2" "$_rc|$(wc -l < "$T/asks" | tr -d ' ')|$_ZB_REC_LIB_RC"
mkdir -p "$T/records-dir.json"
zb_rec_reply_take "$T/records-dir.json" "$_msg" "$ST" _ask_n "p" > /dev/null 2>&1; _rc=$?
assert_eq "[P6] a folder at the file's path: the library's rc 2" "3|2" "$_rc|$_ZB_REC_LIB_RC"
ZBUILD_RECORD_RULES="$T/no-rules" bash -c 'source "$1/scripts/lib/record-reply.sh"; _a() { echo "x"; }; zb_rec_reply_take "$2" "$3" "$4" _a p > /dev/null 2>&1; echo "$?|$_ZB_REC_LIB_RC"' _ "$REPO_ROOT" "$BU" "$_msg" "$ST" > "$T/p6r.out"
assert_eq "[P6] no rules to read: rc 3, the library's rc 3" "3|3" "$(cat "$T/p6r.out")"
cp "$BU" "$T/records-ro.json"; mkdir -p "$T/rodir"; cp "$BU" "$T/rodir/records-build.json"; chmod 555 "$T/rodir"
if [[ -w "$T/rodir" ]]; then echo "  (P6: running as a user who writes any folder; the read-only folder is not tried)"
else
    zb_rec_reply_take "$T/rodir/records-build.json" "$_msg" "$ST" _ask_ok2 "p" > /dev/null 2>&1; _rc=$?
    assert_eq "[P6] a clean reply whose write the disk refuses: rc 3, the library's rc 3" "3|3" "$_rc|$_ZB_REC_LIB_RC"
fi
chmod 755 "$T/rodir"
zb_rec_reply_take "$TE" "$_msg" "$ST" _ask_n "p" > /dev/null 2> "$T/p6d.err"; _rc=$?
assert_eq "[P6] another stage's file: rc 3, the caller's, the library's rc 0" "3|yes|0" "$_rc|$(_yes grep -q "holds test's records, not build's" "$T/p6d.err")|$_ZB_REC_LIB_RC"
_ask_fail() { printf 'ask\n' >> "$T/asks"; return 7; }
zb_rec_reply_take "$BU" "$_msg" "$ST" _ask_fail "p" > /dev/null 2> "$T/p6e.err"; _rc=$?
assert_eq "[P6] a failed call is rc 4, asked once" "4|1" "$_rc|$(wc -l < "$T/asks" | tr -d ' ')"

# ── P7 ───────────────────────────────────────────────────────────────────────
zb_rec_new_v _c2 "$BU" build change BUSTEP "a step with its step set" '{"step": "S1"}'
_msg2="$(zb_rec_message engine build "$_c2" "" "$TE" "$BU")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_msg2" "$ST" "$_c2: open — noted
files: c.sh
step: S9"; _rc=$?
assert_eq "[P7] an empty field is filled; one set already is a problem" "1|yes|c.sh" \
    "$_rc|$(_yes grep -qF 'line 3: step of BUSTEP-1 is set already' <<< "$_probs")|$(jq -r '.[] | select(.op == "field") | .value[0]' <<< "$_ops")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_msg2" "$ST" "$_c2: open — noted
step: S1"; _rc=$?
assert_eq "[P7] a field given again with the value it holds is no change: no problem, no field op" "0||0" \
    "$_rc|$_probs|$(jq '[.[] | select(.op == "field")] | length' <<< "$_ops")"
zb_rec_new_v _q1 "$BU" build finding BUQUOT "a finding of build's own"
_msg3="$(zb_rec_message engine build "$_q1" "" "$BU")"
# A finding's fields are its check's (#2678): the check fills it.
zb_rec_reply_ops_v _ops _probs "$BU" "$_msg3" '{"by": "build", "prefix": "BU", "creates": ["change", "finding"], "closes": true}' "$_q1: confirmed — seen it
quote: a.sh | x=1
why: the trap is missing"; _rc=$?
assert_eq "[P7] under a move of one's own record, quote fills the kind's empty quote field; why stays with the move" \
    '0|{"op":"field","id":"BUQUOT-1","field":"quote","value":"a.sh | x=1","fresh":true}|{"text":"seen it","why":"the trap is missing"}' \
    "$_rc|$(jq -c '.[] | select(.op == "field") | del(.line, .after)' <<< "$_ops")|$(jq -c '.[0].note' <<< "$_ops")"
_shim="$T/shim"; mkdir -p "$_shim"; : > "$T/execs.log"
for _b in jq mv mkdir; do
    _wb="$(command -v "$_b")"; printf '#!/bin/bash\nprintf "%%s\\n" %s >> "%s"\nexec "%s" "$@"\n' "$_b" "$T/execs.log" "$_wb" > "$_shim/$_b"; chmod +x "$_shim/$_b"
done

: > "$T/execs.log"
# Only the counted programs are on PATH: any other would fail the take, which
# must go through and say nothing.
_out="$(PATH="$_shim"; zb_rec_reply_take "$BU" "$_msg" "$ST" _ask_ok2 "p" 2> "$T/p7.err")"; _rc=$?
assert_eq "[P7] a take is four programs: the check before the ask, the parse, the write's jq and mv" "0|jq jq jq mv |" "$_rc|$(tr '\n' ' ' < "$T/execs.log")|$(cat "$T/p7.err")"
assert_eq "[P7] the ids alone reach stdout" "TELOCK-1" "$_out"

# ── P8 ───────────────────────────────────────────────────────────────────────
_bf=""; zb_rec_new_v _bf "$BU" build finding BUFIND "build's own finding" '{"about": "DSSTEP-1", "fix": "change", "check": "change-check"}'
_m8="$(zb_rec_message engine build "$_bf" "" "$BU")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_m8" "$ST" "$_bf: closed — no longer found"; _rc=$?
assert_eq "[P8] the step that raised a check's finding may close it (one rule, #2863)" "0||closed" \
    "$_rc|$_probs|$(jq -r '.[0].to' <<< "$_ops")"
_V8="$(jq -c '. + {closes: true}' <<< "$ST")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_m8" "$_V8" "$_bf: closed — the check passes now"; _rc=$?
assert_eq "[P8] the validator closes it" "0|closed" "$_rc|$(jq -r '.[0].to' <<< "$_ops")"

# P15 [change] a line not in the form is told so with the form, and that a
#             sentence of one's own is left out (#2778): whatever the line holds
#             (plain words, an acronym, a fence, a record in markup), one message
for _ln in "I found nothing else in this change." "No findings; LGTM." "I checked the JSON and SPEC-3." '```' "- $_f2: fixed — in markup"; do
    _parse "$_f1: fixed — released in the trap"$'\n\n'"$_ln"; _rc=$?
    assert_eq "[P15] a line not in the form names the form and says to leave out a sentence of one's own (${_ln:0:16})" "1|yes|released in the trap" \
        "$_rc|$(_yes grep -qF 'line 3: not in the form: a record line is <id or code>: <state> — <text>; a field, <field>: <value>; a "| " line carries on the one above; leave out any sentence of your own' <<< "$_probs")|$(jq -r '.[0].text' <<< "$_ops")"
done
_parse "$_f1: fixed — released in the trap"$'\n\n'"LOOP_COMPLETE"; _rc=$?
assert_eq "[P15] ...and LOOP_COMPLETE after the records is taken (alone: line 120 above)" "0|" "$_rc|$_probs"

# (P9–P13 — the one take every stage uses: its hook, a field a line, edits, the
#  kinds a not-mine names, a record made in a later state — are in
#  record-reply-take-test.sh, split to keep each file under 500 lines, ADR-065.)

print_test_results
