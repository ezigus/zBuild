#!/usr/bin/env bash
# tests/unit/record-reply-test.sh — one plain-line reply form for every stage,
# turned into changes to the stage's own records by one parser (#2676, #2677,
# ADR-067 §5).
#
# Why: each stage read its model's reply with a parser of its own; an unknown
# id or a missing owed answer was dropped by some and re-asked by others. A
# model never writes JSON (ADR-077): it writes plain lines. Each stage keeps its
# own records (#2677): a line on its own record moves or notes it, a line on
# another stage's record is an answer kept in its own file.
#
# P1 [change] a new record's line makes it in the stage's file, its kind from
#             its kind: line or the stage's first kind, its fields below
# P2 [change] a line on the stage's own record moves it, or notes it in its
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
# P8 [change] a reply closes none of its stage's own findings unless it is the
#             stage's validator (its spec's closes: true; #2677 step 8): the
#             step that raises a finding never closes it; any other move of its
#             own records stands
# P10 [change] a field its kind marks lines is written one item a line, in
#             order, never split at a comma; drawn back one line an item
# P11 [change] a stage whose spec says edits: true changes a set field of its
#             own record under a move or a note (a change); any other only
#             fills an empty one
# P12 [change] under a not-mine answer, fix: names the kinds that must
#             change (a kind of the rules), kept with the answer: it re-points
#             it; a list with commas between is a list; the kinds: list line
#             is gone (audit A2)
# P13 [change] a new record may name a state its kind's first state moves to:
#             made in its first state and moved, in one write
# P14 [change] (audit A2, 2026-12-11) a finding is written with an about:
#              line, the id of the one record it is about, and a fix: line,
#              the one kind that must change; two ids, or a kind the rules
#              lack, is a problem on its line (each record is its own finding)
# P15 [change] a finding with no about: line is kept as written: the stage's
#              hook fills it (the lens and issue-acceptance, from the quoted
#              file) before the write, which refuses a type missing it
# P18 [change] (#2887) a record the reply made new, left out, is asked about
#              once, the re-ask naming it
# P19 [change] a refusal names the line as it stands in the reply, after a
#              record above it was left out and with blank lines between, and
#              the re-ask quotes that line
# P17 [change] a problem on a line leaves out only the record it is on, with a
#              note, and alone is never asked again (#2887); a status still
#              owed is unusable, but what read is held and written first; the
#              hook's own hard problem writes nothing
# P20 [change] a hold may end the take: what it keeps is written, nothing
#    asked again, whatever problem it or the reader found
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
setup_test_env "record-reply-take"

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

# ── P9: one take for every stage, its own rules as a hook ───────────────────
# The hold hook is given the reply's changes; it may change them (_ZB_REC_HOLD_OPS)
# and name problems: hard ones are asked again once and then make the reply
# unusable; soft ones are asked again once and then kept, each in
# _ZB_REC_TAKE_NOTES.
_B9="$T/records-b9.json"; cp "$BU" "$_B9"; : > "$T/asks9"
_m9="$(zb_rec_message engine build "$_f1" "" "$TE" "$_B9")"
_ask9() { printf 'ask\n' >> "$T/asks9"; printf '%s\n' "$1" > "$T/p9-prompt"
    if [[ "$(wc -l < "$T/asks9")" -eq 1 ]]; then printf '%s\n' "BUNEWS: open — a change too short"; else printf '%s\n' "BUNEWS: open — a change long enough"; fi; }
_hold9() { _ZB_REC_HOLD_OPS="$1"; _ZB_REC_HOLD_SOFT=""
    if grep -q 'too short' <<< "$1"; then _ZB_REC_HOLD_HARD="BUNEWS is too short: say more"; else _ZB_REC_HOLD_HARD=""; fi; }
_out="$(zb_rec_reply_take "$_B9" "$_m9" "$ST" _ask9 "p9" _hold9 2> "$T/p9.err")"; _rc=$?
assert_eq "[P9] a hard problem the hook names is asked again once, naming it; the corrected reply is written" "0|2|yes|a change long enough" \
    "$_rc|$(wc -l < "$T/asks9" | tr -d ' ')|$(_yes grep -qF 'BUNEWS is too short: say more' "$T/p9-prompt")|$(jq -r '[.records[] | select(.id | startswith("BUNEWS"))][0].text' "$_B9")"
_ask9b() { printf 'ask\n' >> "$T/asks9"; printf '%s\n' "BUNEWS: open — a change too short"; }
cp "$BU" "$_B9"; _before="$(cat "$_B9")"
zb_rec_reply_take "$_B9" "$_m9" "$ST" _ask9b "p9" _hold9 > /dev/null 2>&1; _rc=$?
assert_eq "[P9] still hard after the one re-ask: rc 2, nothing written" "2|same" "$_rc|$([[ "$(cat "$_B9")" == "$_before" ]] && echo same || echo changed)"
_hold9s() { _ZB_REC_HOLD_OPS="$(jq -c 'map(if .op == "new" then .fields = {files: ["a.sh"]} else . end)' <<< "$1")"; _ZB_REC_HOLD_HARD=""; _ZB_REC_HOLD_SOFT="BUNEWS is not in the issue's words"; }
cp "$BU" "$_B9"; : > "$T/asks9"
zb_rec_reply_take "$_B9" "$_m9" "$ST" _ask9b "p9" _hold9s > /dev/null 2>&1; _rc=$?
assert_eq "[P9] a soft problem: asked again once, then kept and noted; the hook's changes are what is written" "0|2|BUNEWS is not in the issue's words|a.sh" \
    "$_rc|$(wc -l < "$T/asks9" 2>/dev/null | tr -d ' ')|${_ZB_REC_TAKE_NOTES%$'\n'}|$(jq -r '[.records[] | select(.id | startswith("BUNEWS"))][0].fields.files[0]' "$_B9")"
_ask9f() { return 9; }
zb_rec_reply_take "$_B9" "$_m9" "$ST" _ask9f "p9" _hold9 > /dev/null 2>&1; _rc=$?
assert_eq "[P9] a failed call: rc 4, and the call's own rc kept for the stage to read" "4|9" "$_rc|$_ZB_REC_TAKE_ASK_RC"
_hold9x() { return 2; }
zb_rec_reply_take "$_B9" "$_m9" "$ST" _ask9b "p9" _hold9x > /dev/null 2>&1; _rc=$?
assert_eq "[P9] a hook that cannot read the stage's own records: rc 3, not asked again" "3" "$_rc"
cp "$BU" "$_B9"
zb_rec_reply_take "$_B9" "$_m9" "$ST" _ask_ok2 "p9" > /dev/null 2>&1
assert_eq "[P9] _ZB_REC_TAKE_OPS holds what was written, _ZB_REC_TAKE_REPLY the reply it came from" "answer|$_f1: fixed — again" \
    "$(jq -r '.[0].op' <<< "$_ZB_REC_TAKE_OPS")|$_ZB_REC_TAKE_REPLY"

# ── P10: a field written one item a line ────────────────────────────────────
# design-part's parts are marked lines (#2678): each line one item, in order,
# never split at a comma; drawn back one line an item.
DS="$T/records-design.json"; SD='{"by": "design", "prefix": "DS", "creates": ["design-part"]}'
_md="$(zb_rec_message engine design "" "" "$DS")"
zb_rec_reply_ops_v _ops _probs "$DS" "$_md" "$SD" $'DSFLAG: proposed — the flag is kept\ntype: spec\nparts: Given: the CLI is run with --flag 7, in a shell\nparts: When: the run starts\nparts: Then: the value 7 is kept'; _rc=$?
assert_eq "[P10] a lines field: each line one item, in order, a comma kept" '0|["Given: the CLI is run with --flag 7, in a shell","When: the run starts","Then: the value 7 is kept"]' \
    "$_rc|$(jq -c '.[0].fields.parts' <<< "$_ops")"
zb_rec_reply_ops_v _ops _probs "$DS" "$_md" "$SD" $'DSFLAG: proposed — the flag is kept\ntype: spec\ntype: step'; _rc=$?
assert_eq "[P10] ...any other field given twice is still a problem" "1|yes" "$_rc|$(_yes grep -qF 'type of DSFLAG is given twice' <<< "$_probs")"
# A field is a lines field by its own record's kind: another kind's lines field of the same name is not.
_mf="$(zb_rec_message engine design "" "" "$T/records-design-f.json")"
zb_rec_reply_ops_v _ops _probs "$T/records-design-f.json" "$_mf" '{"by": "design", "prefix": "DS", "creates": ["finding", "design-part"], "edits": true, "closes": true}' $'DSSTAT: open — the status is unclear — ACCEPTED IF: it is settled\ntype: status\nwork: no\nwork: yes'; _rc=$?
assert_eq "[#2918] [P10] ...a finding's work given twice is a problem, though another kind's work is a lines field" "1|yes" "$_rc|$(_yes grep -qF 'work of DSSTAT is given twice' <<< "$_probs")"
_ask10() { printf '%s\n' $'DSFLAG: proposed — the flag is kept\ntype: spec\ntag: code\nrequirements: RQFLAG-1\nparts: Given: a shell\nparts: Then: the value is kept'; }
zb_rec_reply_take "$DS" "$_md" "$SD" _ask10 p > /dev/null 2>&1
_md2="$(zb_rec_message engine design "DSFLAG-1" "" "$DS")"
assert_contains "[P10] drawn back one line an item, in the reply form" "$(zb_rec_render_prompt "$_md2" "$DS")" $'parts: Given: a shell\nparts: Then: the value is kept'

# ── P11: a stage that edits its own records ──────────────────────────────────
# A stage whose spec says edits: true (design) changes a set field of its own
# record under a move or a note — a change, which voids the statuses given to
# it; a lines field given again is the whole new list. Any other stage may only
# fill an empty one.
zb_rec_reply_ops_v _ops _probs "$DS" "$_md2" "$SD" $'DSFLAG-1: proposed — the flag is kept\nparts: Given: a terminal'; _rc=$?
assert_eq "[P11] without edits, a set field is still a problem" "1|yes" "$_rc|$(_yes grep -qF 'parts of DSFLAG-1 is set already' <<< "$_probs")"
SDE='{"by": "design", "prefix": "DS", "creates": ["design-part"], "edits": true}'
_ask11() { printf '%s\n' $'DSFLAG-1: proposed — the flag is kept and printed\nparts: Given: a terminal\nparts: When: it starts\nparts: Then: 7 is printed'; }
zb_rec_reply_take "$DS" "$_md2" "$SDE" _ask11 p > /dev/null 2>&1; _rc=$?
assert_eq "[P11] with edits, the set field takes the reply's whole new list; the words change with the note" \
    '0|["Given: a terminal","When: it starts","Then: 7 is printed"]|the flag is kept and printed' \
    "$_rc|$(jq -c '.records[] | select(.id == "DSFLAG-1") | .fields.parts' "$DS")|$(jq -r '.records[] | select(.id == "DSFLAG-1") | ([.history[] | .text // empty] | last)' "$DS")"

# ── P12: a not-mine answer names the kind that must change ──────────────────
_m12="$(zb_rec_message engine build "$_f2" "" "$TE" "$BU")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_m12" "$ST" "$_f2: not-mine — the test must change: it pins the old output
fix: test"; _rc=$?
assert_eq "[P12] under a not-mine answer, fix: names what must change, kept with the answer" '0|"test"' "$_rc|$(jq -c '.[0].note.fix' <<< "$_ops")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_m12" "$ST" "$_f2: not-mine — elsewhere
fix: nonsense"; _rc=$?
assert_eq "[P12] ...a kind the rules lack is a problem" "1|yes" "$_rc|$(_yes grep -qF "line 2: each word of an answer's fix is one of the run's kinds" <<< "$_probs")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_m12" "$ST" "$_f2: not-mine — elsewhere
fix: test, change"; _rc=$?
assert_eq "[P12] ...kinds set apart by commas are a list, kept as words" '0|"test change"' "$_rc|$(jq -c '.[0].note.fix' <<< "$_ops")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_m12" "$ST" "$_f2: not-mine — elsewhere
kinds: test"; _rc=$?
assert_eq "[P12] ...and the kinds: list line is gone" "1|yes" "$_rc|$(_yes grep -qF "line 2: under an answer to a record you did not make, only why, accepted if, quote and fix" <<< "$_probs")"

# ── P13: a new record in a state its first state moves to ───────────────────
_m13="$(zb_rec_message engine build "" "" "$BU")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_m13" "$ST" $'BUDONE: done — the step is done\nkind: change'; _rc=$?
assert_eq "[P13] a new record may name a state its first state moves to: made, then moved" "0|done" "$_rc|$(jq -r '.[0].to' <<< "$_ops")"
_B13="$T/records-b13.json"; cp "$BU" "$_B13"
_a13() { printf '%s\n' $'BUDONE: done — the step is done\nkind: change'; }
zb_rec_reply_take "$_B13" "$(zb_rec_message engine build "" "" "$_B13")" "$ST" _a13 p > /dev/null 2>&1
assert_eq "[P13] ...written in one write: the record in that state, its first state in its history" "done|open done" \
    "$(jq -r '.records[] | select(.id == "BUDONE-1") | .state' "$_B13")|$(jq -r '.records[] | select(.id == "BUDONE-1") | [.history[].state] | join(" ")' "$_B13")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_m13" "$ST" $'BUDONX: shut — a state the kind lacks\nkind: finding'; _rc=$?
assert_eq "[P13] ...a state its first state does not move to is still a problem" "1|yes" "$_rc|$(_yes grep -qF 'a new finding starts open, not shut' <<< "$_probs")"

# ── P14: a finding is about one record, with the kind that must change ────
_r14=$'BUMISS: open — the message is not checked\nkind: finding\nabout: TSLOCK-2\nfix: test'
zb_rec_reply_ops_v _ops _probs "$BU" "$_m13" "$ST" "$_r14"; _rc=$?
assert_eq "[P14] about: names the record, fix: the kind that must change" '0|"TSLOCK-2"|"test"' \
    "$_rc|$(jq -c '.[0].fields.about' <<< "$_ops")|$(jq -c '.[0].fields.fix' <<< "$_ops")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_m13" "$ST" $'BUMISS: open — x\nkind: finding\nabout: TSLOCK-2, CHLOCK-3\nfix: test'; _rc=$?
assert_eq "[P14] two records on the about: line is a problem on its line: each is its own finding" "1|yes" "$_rc|$(_yes grep -qF "line 3: a finding's about is the id of one record" <<< "$_probs")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_m13" "$ST" $'BUMISS: open — x\nkind: finding\nabout: CHLOCK-3\nfix: code'; _rc=$?
assert_eq "[P14] a fix naming no kind of the rules is a problem" "1|yes" "$_rc|$(_yes grep -qF "line 4: each word of a finding's fix is one of the run's kinds" <<< "$_probs")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_m13" "$ST" $'BUMISS: open — x\nkind: finding\nkinds: test TSLOCK-2 — x'; _rc=$?
assert_eq "[P14] the kinds: list line is gone" "1|yes" "$_rc|$(_yes grep -qF "line 3: a finding has no field kinds" <<< "$_probs")"

# ── P15: a finding with no about: line is left for the hook ─────────────────
zb_rec_reply_ops_v _ops _probs "$BU" "$_m13" "$ST" $'BUMISS: open — x\nkind: finding\nfix: change'; _rc=$?
assert_eq "[P15] a finding with no about: line is kept as written, for the hook to fill" '0|{"fix":"change"}' "$_rc|$(jq -c '.[0].fields | del(.raised)' <<< "$_ops")"

# ── P16 (review on #2725): a refusal names the line of the change refused ───
# The hook drops the first change; the library refuses the second, now first:
# the note names the second's own line, not the first's.
_B16="$T/records-b16.json"; cp "$BU" "$_B16"; : > "$T/asks16"
_ask16() { printf 'ask\n' >> "$T/asks16"; printf '%s\n' "$1" > "$T/p16-prompt.$(wc -l < "$T/asks16" | tr -d ' ')"
    printf '%s\n' "BUDROP: open — dropped by the hook" "" "BUKEEP: open — kept"; }
_hold16() { _ZB_REC_HOLD_HARD="" _ZB_REC_HOLD_SOFT=""
    if [[ ! -s "$T/held16" ]]; then : > "$T/held16"; printf x > "$T/held16"
        _ZB_REC_HOLD_OPS="$(jq -c '[.[] | select(.code == "BUKEEP") | .kind = "nokind"]' <<< "$1")"
    else _ZB_REC_HOLD_OPS="$(jq -c '[.[] | select(.code == "BUKEEP")]' <<< "$1")"; fi; }
zb_rec_reply_take "$_B16" "$_m9" "$ST" _ask16 "p16" _hold16 > /dev/null 2>&1; _rc=$?
assert_eq "[P16] the re-ask names the refused change's own line (#2887: a new record refused is asked about)" "0|yes|no" \
    "$_rc|$(_yes grep -qE '^line 3: ' "$T/p16-prompt.2")|$(_yes grep -qE '^line 1: ' "$T/p16-prompt.2")"

# ── P17 (#2798): a bad line costs only its own record ──────────────────────
# The records that read are kept; the record a problem is on is left out, with
# a note. A status still owed fails the take, but what read is written first.
_B17="$T/records-b17.json"; _m17="$(zb_rec_message engine build "$_f1" "$_f1" "$TE" "$BU")"
_r17() { cp "$BU" "$_B17"; : > "$T/asks17"; }
_ask17() { printf 'ask\n' >> "$T/asks17"; printf '%s\n' "$1" > "$T/p17-prompt"; printf '%s\n' "$_f1: fixed — done" "" "${_f1}:2 holds — a line, not an id" "" "BUGOOD: open — a change that reads"; }
_r17; zb_rec_reply_take "$_B17" "$_m17" "$ST" _ask17 "p17" > /dev/null 2>&1; _rc=$?
assert_eq "[P17] a bad line, all that is owed given: rc 0, the records that read written, not asked again" "0|1|1|fixed" \
    "$_rc|$(wc -l < "$T/asks17" | tr -d ' ')|$(jq '[.records[] | select(.id | startswith("BUGOOD"))] | length' "$_B17")|$(jq -r '.answers[-1].state' "$_B17")"
assert_contains "[P17] ...the bad line is left out with a note" "$_ZB_REC_TAKE_NOTES" "line 3: a record line is <id or code>: <state> — <text>"
_ask17s() { printf 'ask\n' >> "$T/asks17"; printf '%s\n' "$_f1: fixed — done" "" "<id>: open" "" "TENOPE-9: open — a status on a record not in this message"; }
_r17; zb_rec_reply_take "$_B17" "$_m17" "$ST" _ask17s "p17" > /dev/null 2>&1; _rc=$?
assert_eq "[P17] ...stray status lines, all that is owed given: not asked again" "0|1" "$_rc|$(wc -l < "$T/asks17" | tr -d ' ')"
_ask17c() { printf 'ask\n' >> "$T/asks17"; printf '%s\n' "$_f1: fixed — done" "" "$_c1: open" "" "**$_c1**: holds — fine"; }
_r17; zb_rec_reply_take "$_B17" "$_msg" "$ST" _ask17c "p17" > /dev/null 2>&1; _rc=$?
assert_eq "[P17] ...stray lines on a record of its own the message shows: not asked again" "0|1" "$_rc|$(wc -l < "$T/asks17" | tr -d ' ')"
_ask17k() { printf 'ask\n' >> "$T/asks17"; printf '%s\n' "$_f1: fixed — done" "" "$_c1: bogus — x" "| the CLI: y"; }
_r17; zb_rec_reply_take "$_B17" "$_msg" "$ST" _ask17k "p17" > /dev/null 2>&1; _rc=$?
assert_eq "[P17] ...a capital word under a shown record's bad line: not asked again" "0|1" "$_rc|$(wc -l < "$T/asks17" | tr -d ' ')"
_ask17f() { printf '%s\n' "BUGOOD: open — a change that reads" "" "BUBAD: open — a change with a bad field" "nokey: x"; }
_r17; zb_rec_reply_take "$_B17" "$_m17" "$ST" _ask17f "p17" > /dev/null 2> "$T/p17f.err"; _rc=$?
assert_eq "[P17] a status still owed: rc 2, named; the record that read is written, the one with a bad field is not" "2|yes|1|0" \
    "$_rc|$(_yes grep -qF "$_f1 is owed an answer and has none" "$T/p17f.err")|$(jq '[.records[] | select(.id | startswith("BUGOOD"))] | length' "$_B17")|$(jq '[.records[] | select(.id | startswith("BUBAD"))] | length' "$_B17")"
_ask17p() { printf '%s\n' "$1" > "$T/p17p-prompt"; _ask17f; }
_r17; zb_rec_reply_take "$_B17" "$_m17" "$ST" _ask17p "p17" > /dev/null 2>&1
assert_eq "[P17] ...the second ask names the bad line as well as the status owed" "yes|yes" \
    "$(_yes grep -qF "line 4: a change has no field nokey" "$T/p17p-prompt")|$(_yes grep -qF "$_f1 is owed an answer and has none" "$T/p17p-prompt")"
_hold17() { _ZB_REC_HOLD_OPS="$(jq -c 'map(if .op == "new" then .fields = {files: ["held.sh"]} else . end)' <<< "$1")"; _ZB_REC_HOLD_HARD="" _ZB_REC_HOLD_SOFT=""; }
_r17; zb_rec_reply_take "$_B17" "$_m17" "$ST" _ask17f "p17" _hold17 > /dev/null 2>&1; _rc=$?
assert_eq "[P17] ...what is written then is held to the stage's rules first" "2|held.sh" \
    "$_rc|$(jq -r '[.records[] | select(.id | startswith("BUGOOD"))][0].fields.files[0]' "$_B17")"
_ask17h() { printf '%s\n' "$_f1: fixed — done" "" "BUGOOD: open — a change too short"; }
_r17; _before="$(cat "$_B17")"; zb_rec_reply_take "$_B17" "$_m17" "$ST" _ask17h "p17" _hold9 > /dev/null 2>&1; _rc=$?
assert_eq "[P17] a problem the stage's own rules raise still writes nothing" "2|same" "$_rc|$([[ "$(cat "$_B17")" == "$_before" ]] && echo same || echo changed)"
# P18 (#2887): a left-out record the reply made new is asked about once, the
# re-ask naming its line and quoting it; the reply asked again is the one read.
_ask18() { printf 'ask\n' >> "$T/asks17"; printf '%s\n' "$1" > "$T/p18-prompt"; printf '%s\n' "$_f1: fixed — done" "" "BUGOOD: open — a change that reads" "" "$_bad18"; }
for _bad18 in $'BUBAD: open — a change with a bad field\nnokey: x|line 6: a change has no field nokey' "BULOST-1: open — a new change, numbered|line 5: BULOST-1 is not in this message" \
        "- BULIST: open — a new change behind a list mark|you wrote \"- BULIST: open" "**BULIST**: open — a new change in bold|you wrote \"**BULIST**: open" \
        "1. BULIST: open — a new change numbered as a list|you wrote \"1. BULIST: open" "BULIST: Open — a new change, its state in capitals|you wrote \"BULIST: Open" \
        "BUADRDOC: open — a new change, its code too long|line 5: BUADRDOC is not a code" "SPLOCK: open — a new change, another prefix|you wrote \"SPLOCK: open"; do
    _why18="${_bad18#*|}" _bad18="${_bad18%|*}"
    _r17; zb_rec_reply_take "$_B17" "$_m17" "$ST" _ask18 "p18" > /dev/null 2>&1; _rc=$?
    assert_eq "[P18] a new record left out (${_bad18%%:*}): asked again once, naming it" "0|2|yes|1|fixed" \
        "$_rc|$(wc -l < "$T/asks17" | tr -d ' ')|$(_yes grep -qF "$_why18" "$T/p18-prompt")|$(jq '[.records[] | select(.id | startswith("BUGOOD"))] | length' "$_B17")|$(jq -r '.answers[-1].state' "$_B17")"
done
# P20: a hold that ends the take ends it, a problem of its own beside: what
# it keeps is written, and nothing is asked again.
_hold20() { _ZB_REC_HOLD_OPS="$1" _ZB_REC_HOLD_HARD="line 3: a problem of the hold's" _ZB_REC_HOLD_END=1; }
_ask20() { printf 'ask\n' >> "$T/asks17"; printf '%s\n' "$_f1: fixed — done" "" "BUGOOD: open — a change that reads"; }
_r17; zb_rec_reply_take "$_B17" "$_m17" "$ST" _ask20 "p20" _hold20 > /dev/null 2>&1; _rc=$?
assert_eq "[P20] a hold that ends the take, a problem of its own beside: written, asked once" "0|1|1" \
    "$_rc|$(wc -l < "$T/asks17" | tr -d ' ')|$(jq '[.records[] | select(.id | startswith("BUGOOD"))] | length' "$_B17")"
# A left-out line never pays what it owed (red-team review): an owed answer on
# a bad line, or with a bad line under it, is still owed.
_ask17o() { printf '%s\n' "$_f1: bogus — not a state it takes" "" "BUGOOD: open — a change that reads"; }
_r17; zb_rec_reply_take "$_B17" "$_m17" "$ST" _ask17o "p17" > /dev/null 2> "$T/p17o.err"; _rc=$?
assert_eq "[P17] an owed answer on a bad line is still owed: rc 2, named" "2|yes" "$_rc|$(_yes grep -qF "$_f1 is owed an answer and has none" "$T/p17o.err")"
_ask17u() { printf '%s\n' "$_f1: fixed — done" "nokey: x" "" "BUGOOD: open — a change that reads"; }
_r17; zb_rec_reply_take "$_B17" "$_m17" "$ST" _ask17u "p17" > /dev/null 2> "$T/p17u.err"; _rc=$?
assert_eq "[P17] ...and so is one with a bad line under it" "2|yes" "$_rc|$(_yes grep -qF "$_f1 is owed an answer and has none" "$T/p17u.err")"
# A bad record line starts its own item: the record above it is not blamed.
_ask17a() { printf '%s\n' "BUGOOD: open — a change that reads" "${_f1}:2 holds — a line, not an id" "" "$_f1: fixed — done"; }
_r17; zb_rec_reply_take "$_B17" "$_m17" "$ST" _ask17a "p17" > /dev/null 2>&1; _rc=$?
assert_eq "[P17] a bad record line right under a good one leaves out only itself" "0|1" \
    "$_rc|$(jq '[.records[] | select(.id | startswith("BUGOOD"))] | length' "$_B17")"
# The whole record goes, not only the bad line's change: a move with a bad
# field under it is left out, and the take passes with the rest (correctness review).
_ask17m() { printf '%s\n' "$_f1: fixed — done" "" "$_c1: done — moved" "nokey: x" "" "BUBAD: open — a change with a bad field" "nokey: y"; }
_r17; zb_rec_reply_take "$_B17" "$_m17" "$ST" _ask17m "p17" > /dev/null 2>&1; _rc=$?
assert_eq "[P17] records with a bad line under them are left out whole, with notes; the rest passes" "0|open|0|yes" \
    "$_rc|$(jq -r --arg c "$_c1" '.records[] | select(.id == $c) | .state' "$_B17")|$(jq '[.records[] | select(.id | startswith("BUBAD"))] | length' "$_B17")|$(_yes grep -qF 'line 7: a change has no field nokey' <<< "$_ZB_REC_TAKE_NOTES")"
# More than 20 problems: the reader names the first 20; the rest are found
# when what is kept is read again (red-team review).
_ask17x() { printf '%s\n' "$_f1: fixed — done"; for _i in $(seq 1 22); do printf '\nBUX%02d: open — x\nnokey: y\n' "$_i"; done; }
_r17; zb_rec_reply_take "$_B17" "$_m17" "$ST" _ask17x "p17" > /dev/null 2>&1; _rc=$?
assert_eq "[P17] a reply with more than 20 bad records keeps what reads" "0|fixed|0" \
    "$_rc|$(jq -r '.answers[-1].state' "$_B17")|$(jq '[.records[] | select(.id | startswith("BUX"))] | length' "$_B17")"
# Which record a line is in is the reader's own reading (correctness review):
# a code of another prefix, or no code, starts its own item; a sentence of
# one's own under a record is left out alone; the lines under a bad code go with it.
for _b17 in "SPLOCK: open — wrong prefix" "FOO: open — not a code" "Hope this helps."; do
    _ask17b() { printf '%s\n' "$_f1: fixed — done" "" "BUGOOD: open — a good change" "$_b17"; }
    _r17; zb_rec_reply_take "$_B17" "$_m17" "$ST" _ask17b "p17" > /dev/null 2>&1; _rc=$?
    assert_eq "[P17] a bad line ($_b17) right under a good record leaves the record in" "0|1|fixed" \
        "$_rc|$(jq '[.records[] | select(.id | startswith("BUGOOD"))] | length' "$_B17")|$(jq -r '.answers[-1].state' "$_B17")"
done
_ask17c() { printf '%s\n' "FOO: open — not a code" "why: because" "| more words" "" "$_f1: fixed — done"; }
_r17; zb_rec_reply_take "$_B17" "$_m17" "$ST" _ask17c "p17" > /dev/null 2>&1; _rc=$?
assert_eq "[P17] the lines under a bad code go with it, never named one by one" "0|yes|no|no" \
    "$_rc|$(_yes grep -qE '^line 1: ' <<< "$_ZB_REC_TAKE_NOTES")|$(_yes grep -qE '^line 2: ' <<< "$_ZB_REC_TAKE_NOTES")|$(_yes grep -qE '^line 3: ' <<< "$_ZB_REC_TAKE_NOTES")"
_ask17n() { printf '%s\n' "BUNOPE: shut — no such state"; }
_B17n="$T/records-b17n.json"; cp "$BU" "$_B17n"; _before="$(cat "$_B17n")"
zb_rec_reply_take "$_B17n" "$_m9" "$ST" _ask17n "p17" > /dev/null 2>&1; _rc=$?
assert_eq "[P17] a reply none of whose lines can be used is unusable, nothing written" "2|same" "$_rc|$([[ "$(cat "$_B17n")" == "$_before" ]] && echo same || echo changed)"


# ── P19: a refusal names the line as the reply has it ─────────────────────
# A record left out is blanked, the blank lines between records kept: the line
# the stage's hold refuses is the reply's own, and the re-ask quotes it.
_ask19() { printf 'ask\n' >> "$T/asks17"; printf '%s\n' "$1" > "$T/p19-prompt"; printf '%s\n' "$_f1: fixed — done" "" "BUADRDOC: open — its code too long" "" "BUGOOD: open — a change that reads" "" "BUHELD: open — a change the stage refuses"; }
_hold19() { _ZB_REC_HOLD_OPS="$1" _ZB_REC_HOLD_SOFT=""; _ZB_REC_HOLD_HARD="$(jq -r '.[] | select(.code == "BUHELD") | "line \(.line): BUHELD is refused"' <<< "$1")"; }
_r17; zb_rec_reply_take "$_B17" "$_m17" "$ST" _ask19 "p19" _hold19 > /dev/null 2>&1
assert_contains "[P19] the refused record's own line, quoted, after a record left out above it" "$(cat "$T/p19-prompt")" 'line 7: BUHELD is refused; you wrote "BUHELD: open — a change the stage refuses"'
print_test_results
