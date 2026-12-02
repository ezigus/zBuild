#!/usr/bin/env bash
# tests/unit/record-reply-test.sh — one plain-line reply form for every stage,
# turned into records by one parser (#2676 R1, ADR-077 §8).
#
# Why: each stage read its model's reply with a parser of its own, about ten
# line forms; an unknown id or a missing owed answer was dropped by some and
# re-asked by others. A model never writes JSON (ADR-060): it writes plain
# lines, and one parser turns them into one batch of record changes.
#
# The form (decided with the user for #2676):
#   <CODE>: <first state> — <text>     a new record (FNLOCK: open — …); the
#                                      store gives the number
#   <ID>: <state> — <text>             an answer: the record moves to <state>
#   <field>: <value>                   under either: a field of the record's
#                                      kind, or why / accepted if / quote on an
#                                      answer, kept with the move
# A line under a header or field that is neither carries on its text.
#
# P1 [change] a new record's line makes it, its fields from the lines below
# P2 [change] an answer's line moves the record; its text, why, accepted if
#             and quote are kept in the move's history
# P3 [change] a line that wraps carries on the text above it; blank lines and
#             the stop word are not part of the form
# P4 [change] a reply that names an unknown id, misses an owed answer, breaks
#             the form or names a field its kind lacks gets one problem per
#             wrong line, naming it, and nothing is written
# P5 [change] the reply is asked again once, saying which lines were wrong,
#             and the corrected reply is applied in one write
# P6 [change] still wrong, the stage is unusable: rc 2, saying why, nothing
#             written
# P7 [change] a value that cannot be its field's type is a problem and loses
#             nothing else; a field line is a field of the record's kind or a
#             note key, whatever its case or `_`; any other line with a colon
#             carries on the text; a kind's own field (a design part's why)
#             is set as a field (review round 1 on #2676)
# P8 [change] a broken store or a write the store refuses for its own reasons
#             is not the model's fault: rc 3, saying so, the model not asked
#             again (review round 1 on #2676)
# P9 [change] an answer needs its text; typed values reach the store as their
#             type; a wrapped line carries on whatever it is under; a blank
#             line ends an item; a field under an answer is its own change; a
#             refused change is named by its line, not its change number; the
#             problems are capped; the changes' ids are printed (review round 1)
# P10 [change] an answer naming the record's current state keeps it there:
#              its text joins the history and its field lines set fields (an
#              issue text's verdict); a lost store or a caller's bad <by> is
#              rc 3 before any ask; NaN is a problem on its own line; a take
#              starts five programs (review round 1, batch 2)
# P11 [change] only a stage a record's rules name may note it, on the state it
#              read, and the note is marked; an answer names a record the
#              message carries, once; a field already set is kept, what an
#              answer says of it going into the history; text needs a letter or
#              digit; a word like FIXME: carries on; a dash with no spaces ends
#              the state; the ids alone reach stdout; a write the store refuses
#              for its own reasons is rc 3; the parser names a broken store;
#              a failed call is asked once (review round 2)
# P12 [change] an answer is read against the state the model was shown: a
#              record another stage moved during the call is not moved back,
#              the model asked again naming its state now; a lost store names
#              zb_rec_restore and a message that is not one is the caller's,
#              both before any ask (review round 2, batch 2)
# P13 [change] a stage that may move a record from its state may note it, but
#              not from a state it has no move from; a hyphenated state is read
#              whole; a take into a store not made yet makes it; a move during
#              the call is told to the model even when its reply fails for
#              another reason; an unreadable store is named as the
#              store; a field already set is never overwritten from a reply,
#              not even in a race; a letter that shows as blank is no text
#              (review round 3)
# P14 [change] every record moved during the call is named and the second ask
#              told of each; one moved during the second call is the store's
#              change, rc 3, never the reply's (review round 3, batch 2)
# P15 [change] before the second ask every carried record that moved and
#              every field set since is named, answered or not, past the cap,
#              and the second ask is read against the store as it is then;
#              lines under a stale answer are not problems; on the last try a
#              store change alone is rc 3, with a real problem rc 2; a new
#              record's text needs a letter that shows (review round 4); store
#              changes are never capped; a store lost between the asks names
#              zb_rec_restore (review round 4, batch 2)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"

print_test_header "one reply form, one parser (#2676 R1, ADR-077 §8)"
setup_test_env "record-reply"

T="$(cd "$TEST_TEMP_DIR" && pwd)"
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
S="$T/records.json"; _id=""; _ops=""; _probs=""
zb_rec_new_v _id "$S" FNLOCK review_lenses "the lock is not released on error"
zb_rec_new_v _id "$S" RQTIME intake "the run stops at 345 minutes"
_msg="$(zb_rec_message "$S" engine build "FNLOCK-1 RQTIME-1" "FNLOCK-1")"

# ── P1 ───────────────────────────────────────────────────────────────────────
_reply='FNCODE: open — the code path is not tested
quote: scripts/lib/x.sh | flock 9 || return 1
severity: high
FNLOCK-1: answered — released in the trap'
zb_rec_reply_ops_v _ops _probs "$S" "$_msg" build "$_reply"; _rc=$?
assert_eq "[P1] a well-formed reply has no problems" "0|" "$_rc|$_probs"
assert_eq "[P1] a new record's line is a new change with its code, text and fields" \
    '{"op":"new","code":"FNCODE","by":"build","text":"the code path is not tested","fields":{"quote":"scripts/lib/x.sh | flock 9 || return 1","severity":"high"},"line":1}' \
    "$(jq -c '.[0]' <<< "$_ops")"

# ── P2 ───────────────────────────────────────────────────────────────────────
assert_eq "[P2] an answer's line is a move, naming the state it was read against, its text kept as its note" \
    '{"op":"move","id":"FNLOCK-1","at":"open","to":"answered","by":"build","note":{"text":"released in the trap"},"line":4}' \
    "$(jq -c '.[1]' <<< "$_ops")"
_reply2='FNLOCK-1: answered — released in the trap
why: the trap runs on every exit
accepted if: the lock file is gone after a failed write
quote: scripts/lib/x.sh | trap '"'"'flock -u 9'"'"' EXIT'
zb_rec_reply_ops_v _ops _probs "$S" "$_msg" build "$_reply2"
assert_eq "[P2] why, accepted if and quote under an answer go with the move" \
    '{"text":"released in the trap","why":"the trap runs on every exit","accepted_if":"the lock file is gone after a failed write","quote":"scripts/lib/x.sh | trap '"'"'flock -u 9'"'"' EXIT"}' \
    "$(jq -c '.[0].note' <<< "$_ops")"
_A="$T/applied.json"; cp "$S" "$_A"
zb_rec_apply "$_A" "$_ops" > /dev/null; _rc=$?
assert_eq "[P2] applied, the move's history keeps them all" "0|answered|released in the trap|the trap runs on every exit|the lock file is gone after a failed write|yes" \
    "$_rc|$(zb_rec_get "$_A" FNLOCK-1 | jq -r '"\(.state)|\(.history[-1].text)|\(.history[-1].why)|\(.history[-1].accepted_if)|\(if .history[-1].quote | startswith("scripts/lib/x.sh") then "yes" else "no" end)"')"

# ── P3 ───────────────────────────────────────────────────────────────────────
_reply3='FNLOCK-1: answered — released in the trap,
  which runs on every exit

LOOP_COMPLETE'
zb_rec_reply_ops_v _ops _probs "$S" "$_msg" build "$_reply3"; _rc=$?
assert_eq "[P3] a wrapped line carries on the text; blank lines and the stop word are not the form" \
    "0||released in the trap, which runs on every exit" "$_rc|$_probs|$(jq -r '.[0].note.text' <<< "$_ops")"

# ── P4 ───────────────────────────────────────────────────────────────────────
_before="$(cat "$S")"
_bad='Here is my answer.
RQTIME-1: covered — tested
size: big
FNNOPE-7: closed — gone
FNCODE: closed — a new one cannot start closed
RQTIME-1: met — a second answer'
zb_rec_reply_ops_v _ops _probs "$S" "$_msg" build "$_bad"; _rc=$?
assert_eq "[P4] a wrong reply is rc 1" "1" "$_rc"
assert_contains "[P4] a line outside the form is named" "$_probs" "line 1: not in the form"
assert_contains "[P4] an unknown id is named" "$_probs" "line 4: no record FNNOPE-7"
assert_contains "[P4] a new record not in its kind's first state is named" "$_probs" "line 5: a new finding starts open, not closed"
assert_contains "[P4] a field the record's kind has not is named" "$_probs" "line 3: a requirement has no field size"
assert_contains "[P4] a second answer to one record is named" "$_probs" "line 6: RQTIME-1 is answered once a reply"
assert_contains "[P4] a missed owed answer is named" "$_probs" "FNLOCK-1 is owed an answer and has none"
assert_eq "[P4] and nothing is written" "$_before" "$(cat "$S")"

# ── P5 ───────────────────────────────────────────────────────────────────────
_calls() { local _c=0; [[ -f "$1" ]] && while IFS= read -r _; do _c=$((_c + 1)); done < "$1"; printf '%s' "$_c"; }
_ask() {   # the model, as a stage would call it (in a subshell): its replies by try, counted in a file
    printf 'x\n' >> "$T/asks5"; local _n; _n="$(_calls "$T/asks5")"; printf '%s\n' "$1" > "$T/prompt-$_n.txt"
    case "$_n" in
        1) printf 'FNLOCK-1: answered — released\nRQTIME-1: met — by the wrong stage\n' ;;
        *) printf 'FNLOCK-1: answered — released in the trap\n' ;;
    esac
}
zb_rec_reply_take "$S" "$_msg" build _ask "## Your task" > /dev/null 2> "$T/p5.err"; _rc=$?
assert_eq "[P5] a reply the rules refuse is asked again once, and the second is applied" "0|answered" \
    "$_rc|$(zb_rec_get "$S" FNLOCK-1 | jq -r .state)"
assert_contains "[P5] the second ask names the wrong line and why" "$(cat "$T/prompt-2.txt")" "line 2: no move for RQTIME-1 from open to met"
assert_contains "[P5] …and shows the reply it could not use" "$(cat "$T/prompt-2.txt")" "RQTIME-1: met — by the wrong stage"
assert_eq "[P5] the first reply wrote nothing, not even its good change: one batch, all or nothing" "open|1|released in the trap" \
    "$(zb_rec_get "$S" RQTIME-1 | jq -r .state)|$(zb_rec_get "$S" FNLOCK-1 | jq '[.history[] | select(.state == "answered")] | length')|$(zb_rec_get "$S" FNLOCK-1 | jq -r '.history[-1].text')"
assert_eq "[P5] the model was asked twice" "2" "$(_calls "$T/asks5")"

# ── P6 ───────────────────────────────────────────────────────────────────────
_ask_bad() { printf 'x\n' >> "$T/asks6"; printf 'not the form at all\n'; }
_msg2="$(zb_rec_message "$S" engine build "RQTIME-1" "RQTIME-1")"
_before="$(cat "$S")"
zb_rec_reply_take "$S" "$_msg2" build _ask_bad "## Your task" > /dev/null 2> "$T/p6.err"; _rc=$?
assert_eq "[P6] still wrong after the second ask, the stage is unusable: rc 2" "2|2" "$_rc|$(_calls "$T/asks6")"
assert_contains "[P6] saying why" "$(cat "$T/p6.err")" "unusable: line 1: not in the form"
assert_contains "[P6] …and the owed answer it still lacks" "$(cat "$T/p6.err")" "RQTIME-1 is owed an answer and has none"
assert_eq "[P6] nothing written" "$_before" "$(cat "$S")"

# ── P7 ───────────────────────────────────────────────────────────────────────
_r7=$'Here is junk\nFNLOCK-1: answered — y\nFNNEW: open — t\nscore: high\nFNTWO: open — kept'
zb_rec_reply_ops_v _ops _probs "$S" "$_msg" build "$_r7"; _rc=$?
assert_eq "[P7] a value that cannot be its type is a problem, and loses nothing before it" \
    "1|3" "$_rc|$(jq 'length' <<< "$_ops")"
assert_contains "[P7] …named" "$_probs" "line 4: score takes a number"
assert_contains "[P7] …with the line before it still named" "$_probs" "line 1: not in the form"
_r7b=$'RQNEW: open — a req\nsource: not json'
zb_rec_reply_ops_v _ops _probs "$S" '{"from":"engine","to":"intake","carries":[],"owes":[]}' intake "$_r7b"
assert_contains "[P7] so does an object field" "$_probs" "line 2: source takes a object"
_r7c=$'FNNEW: open — new one\nConfirm_By: test-author\nFNLOCK-1: answered — x\nAccepted If: a\nWhy: because\nthen it fails: always'
zb_rec_reply_ops_v _ops _probs "$S" "$_msg" build "$_r7c"; _rc=$?
assert_eq "[P7] a field line is read whatever its case or _" "0|test-author|a|because then it fails: always" \
    "$_rc|$(jq -r '.[0].fields.confirm_by' <<< "$_ops")|$(jq -r '.[1].note.accepted_if' <<< "$_ops")|$(jq -r '.[1].note.why' <<< "$_ops")"
assert_eq "[P7] a line with a colon whose words name no field carries on the line above" "x" \
    "$(jq -r '.[1].note.text' <<< "$_ops")"
zb_rec_new_v _id "$S" DSPART design "release the lock in a trap"
_r7d=$'DSPART-1: wrong — the test must change\nwhy: it reads a file the step removes'
zb_rec_reply_ops_v _ops _probs "$S" '{"from":"engine","to":"build","carries":["DSPART-1"],"owes":["DSPART-1"]}' build "$_r7d"
assert_eq "[P7] a kind's own why is set as its field" '{"op":"field","id":"DSPART-1","field":"why","value":"it reads a file the step removes","by":"build","fresh":true,"line":2}' \
    "$(jq -c '.[1]' <<< "$_ops")"

# ── P8 ───────────────────────────────────────────────────────────────────────
_B="$T/broken.json"; printf '{"schema":1,"next":{},"records":[' > "$_B"
: > "$T/asks8"
_ask8() { printf 'x\n' >> "$T/asks8"; printf 'FNLOCK-1: answered — y\n'; }
zb_rec_reply_take "$_B" "$_msg" build _ask8 "## Your task" > /dev/null 2> "$T/p8.err"; _rc=$?
assert_eq "[P8] a broken store is rc 3, the model not asked (again)" "3|0" "$_rc|$(_calls "$T/asks8")"
assert_contains "[P8] saying the store is the problem, naming zb_rec_check" "$(cat "$T/p8.err")" "zb_rec_check"
_bad8="$(grep -c 'only its form was wrong' "$T/p8.err")"
assert_eq "[P8] …never that the reply's form was wrong" "0" "$_bad8"

# ── P9 ───────────────────────────────────────────────────────────────────────
zb_rec_reply_ops_v _ops _probs "$S" "$_msg" build 'FNLOCK-1: assumed'; _rc=$?
assert_contains "[P9] an answer with no text is a problem" "$_probs" "line 1: an answer needs its text"
_t9=$'FNTYP: open — typed\nscore: 3\nproven: true\nabout: RQTIME-1, FNLOCK-1\nFNLOCK-1: answered — ok'
zb_rec_reply_ops_v _ops _probs "$S" "$_msg" lens "$_t9"
assert_eq "[P9] typed values reach the change as their type" '{"score":3,"proven":true,"about":["RQTIME-1","FNLOCK-1"]}' "$(jq -c '.[0].fields' <<< "$_ops")"
_w9=$'FNWRP: open — a new record\n  wrapped on\nquote: scripts/a.sh | x\n  and on\nseverity: high\n  higher\nFNLOCK-1: answered — done\nwhy: because\n  of this\n\nsome prose after a blank line'
zb_rec_reply_ops_v _ops _probs "$S" "$_msg" lens "$_w9"
assert_eq "[P9] a wrapped line carries on whatever it is under" \
    "a new record wrapped on|scripts/a.sh | x and on|high higher|because of this" \
    "$(jq -r '"\(.[0].text)|\(.[0].fields.quote)|\(.[0].fields.severity)|\(.[1].note.why)"' <<< "$_ops")"
assert_contains "[P9] a blank line ends the item: prose after it is not in the form" "$_probs" "line 11: not in the form"
zb_rec_reply_ops_v _ops _probs "$S" "$_msg" build $'FNLOCK-1: answered — done\nseverity: low'
assert_eq "[P9] a field under an answer is its own change" '{"op":"field","id":"FNLOCK-1","field":"severity","value":"low","by":"build","fresh":true,"line":2}' "$(jq -c '.[1]' <<< "$_ops")"
_s9="$T/s9.json"; zb_rec_new_v _id "$_s9" FNLOCK review_lenses "x"; zb_rec_new_v _id "$_s9" RQTIME intake "y"
_m9="$(zb_rec_message "$_s9" engine build "FNLOCK-1 RQTIME-1" "FNLOCK-1")"
: > "$T/asks9"
_ask9() { printf 'x\n' >> "$T/asks9"; case "$(_calls "$T/asks9")" in
    1) printf 'FNLOCK-1: answered — done\nwhy: because\nRQTIME-1: covered — not mine to cover\n' ;;
    *) printf 'FNLOCK-1: answered — done\n' ;; esac; printf '%s\n' "$1" > "$T/p9-$(_calls "$T/asks9").txt"; }
zb_rec_reply_take "$_s9" "$_m9" build _ask9 "## T" > "$T/p9.out" 2>&1; _rc=$?
assert_contains "[P9] a refused change is named by its line (3), not its change number (2)" "$(cat "$T/p9-2.txt")" "line 3: build may not move RQTIME-1"
assert_eq "[P9] the changes' ids are printed" "0|FNLOCK-1" "$_rc|$(cat "$T/p9.out")"
_many=""; for _i in $(seq 1 60); do _many+="junk line $_i"$'\n'; done
zb_rec_reply_ops_v _ops _probs "$S" "$_msg" build "$_many"
_np=0; while IFS= read -r _; do _np=$((_np + 1)); done <<< "$_probs"
assert_eq "[P9] the problems are capped, the rest counted" "21|yes" "$_np|$([[ "$_probs" == *"and 41 more"* ]] && echo yes || echo no)"
_ask_fail() { return 7; }
zb_rec_reply_take "$S" '{"from":"engine","to":"build","carries":[],"owes":[]}' build _ask_fail "## T" > /dev/null 2> "$T/p9f.err"; _rc=$?
assert_eq "[P9] a model call that fails is the call's disposition (rc 4), not an unusable reply" "4" "$_rc"
assert_contains "[P9] …saying so" "$(cat "$T/p9f.err")" "the model call failed (rc 7)"
zb_rec_reply_ops_v _ops _probs "$T/no-store-yet.json" "$_msg" build 'FNLOCK-1: answered — x'
assert_contains "[P9] a store not made yet is empty: an id in it is unknown, named" "$_probs" "line 1: no record FNLOCK-1"
for _b in $'ZZABC: open — x' $'FNABC: open' $'severity: high' $'FNABC:' $'FNLOCK-1: answered – en dash' $'FNLOCK-1: answered -- two dashes'; do
    zb_rec_reply_ops_v _ops _probs "$S" '{"from":"engine","to":"lens","carries":["FNLOCK-1"],"owes":[]}' lens "$_b"; _rc=$?
    case "$_b" in
        ZZ*) assert_contains "[P9] a code of no kind is named" "$_probs" "no kind has the prefix ZZ" ;;
        'FNABC: open') assert_contains "[P9] a new record with no text is named" "$_probs" "a new record needs its text" ;;
        severity*) assert_contains "[P9] a field under no record is named" "$_probs" "a field line under no record" ;;
        'FNABC:') assert_contains "[P9] a header with no state is named" "$_probs" "a record line is" ;;
        *) assert_eq "[P9] other dashes separate the text too ($_b)" "0" "$_rc" ;;
    esac
done
_A9="$T/notes.json"; zb_rec_new_v _id "$_A9" FNLOCK lens "x"
zb_rec_apply "$_A9" '[{"op":"move","id":"FNLOCK-1","to":"answered","by":"build","note":{"state":"closed"}}]' 2> "$T/n9.err"; _rc=$?
assert_eq "[P9] a move note keeps only text, why, accepted_if and quote: anything else is refused" "1|open" "$_rc|$(zb_rec_get "$_A9" FNLOCK-1 | jq -r .state)"
zb_rec_apply "$_A9" '[{"op":"move","id":"FNLOCK-1","to":"answered","by":"build","note":{"text":5}}]' 2> /dev/null; _rc=$?
assert_eq "[P9] …as text" "1" "$_rc"

# ── P10 ──────────────────────────────────────────────────────────────────────
_V="$T/verdict.json"; zb_rec_new_v _id "$_V" ISBODY engine "## Goal\nA"
zb_rec_reply_ops_v _ops _probs "$_V" '{"from":"engine","to":"issue-check","carries":["ISBODY-1"],"owes":["ISBODY-1"]}' issue-check \
    $'ISBODY-1: current — reads clearly\nverdict: clear'; _rc=$?
assert_eq "[P10] an answer naming the current state is a note, not a move" '0|note' "$_rc|$(jq -r '.[0].op' <<< "$_ops")"
zb_rec_apply "$_V" "$_ops" > /dev/null; _rc=$?
assert_eq "[P10] applied: the state stays, the text joins the history, the verdict is set" "0|current|reads clearly|clear" \
    "$_rc|$(zb_rec_get "$_V" ISBODY-1 | jq -r '"\(.state)|\(.history[-1].text)|\(.fields.verdict)"')"
_L="$T/lost.json"; zb_rec_new_v _id "$_L" FNLOCK lens "x"; zb_rec_new_v _id "$_L" FNLOCK lens "y"; mv "$_L" "$T/lost.moved"
: > "$T/asks10"; _ask10() { printf 'x\n' >> "$T/asks10"; printf 'FNLOCK-1: answered — y\n'; }
zb_rec_reply_take "$_L" "$_msg" build _ask10 "## T" > /dev/null 2> "$T/p10.err"; _rc=$?
assert_eq "[P10] a lost store (gone beside its .bak) is rc 3, the model not asked" "3|0" "$_rc|$(_calls "$T/asks10")"
for _badby in raiser Build; do
    : > "$T/asks10"
    zb_rec_reply_take "$S" "$_msg" "$_badby" _ask10 "## T" > /dev/null 2> "$T/p10b.err"; _rc=$?
    assert_eq "[P10] a caller's bad <by> ($_badby) is rc 3, the model not asked" "3|0" "$_rc|$(_calls "$T/asks10")"
done
zb_rec_reply_ops_v _ops _probs "$S" '{"from":"engine","to":"lens","carries":[],"owes":[]}' lens $'FNNAN: open — x\nscore: nan'
assert_contains "[P10] NaN is a problem on its own line" "$_probs" "line 2: score takes a number"
_shim10="$T/shim10"; mkdir -p "$_shim10"; : > "$T/execs10"
for _b in jq flock mv mkdir; do _w="$(command -v "$_b")" && printf '#!/bin/bash\nprintf "%%s\\n" %s >> "%s"\nexec "%s" "$@"\n' "$_b" "$T/execs10" "$_w" > "$_shim10/$_b" && chmod +x "$_shim10/$_b"; done
_P="$T/progs.json"; zb_rec_new_v _id "$_P" FNLOCK lens "x"
_m10="$(zb_rec_message "$_P" engine build FNLOCK-1 FNLOCK-1)"
_askp() { printf 'FNLOCK-1: answered — done\n'; }
# shellcheck disable=SC2123  # only the counted programs on PATH, on purpose
( PATH="$_shim10"; zb_rec_reply_take "$_P" "$_m10" build _askp "## T" ) > /dev/null 2>&1; _rc=$?
assert_eq "[P10] a take starts five programs: a soundness check, the parse, and the write's jq, flock and mv" "0|5" "$_rc|$(_calls "$T/execs10")"

# ── P11 ──────────────────────────────────────────────────────────────────────
_N="$T/n11.json"; zb_rec_new_v _id "$_N" FNLOCK lens "x" '{"quote":"a.sh | flock 9"}'; zb_rec_new_v _id "$_N" RQTIME intake "y"
zb_rec_apply "$_N" '[{"op":"note","id":"RQTIME-1","at":"open","by":"build","note":{"text":"hi"}}]' 2> "$T/n11.err"; _rc=$?
assert_eq "[P11] a stage no rule of the record names may not note it" "1|yes" "$_rc|$(grep -q 'build may not note RQTIME-1' "$T/n11.err" && echo yes || echo no)"
zb_rec_apply "$_N" '[{"op":"note","id":"RQTIME-1","at":"covered","by":"intake","note":{"text":"hi"}}]' 2> "$T/n11.err"; _rc=$?
assert_eq "[P11] a note on a state the record has left is refused" "1|yes" "$_rc|$(grep -q 'RQTIME-1 is open now, not covered' "$T/n11.err" && echo yes || echo no)"
for _bad in '{"op":"note","id":"RQTIME-1","at":"open","by":"raiser","note":{"text":"hi"}}' \
            '{"op":"note","id":"RQTIME-1","at":"open","by":"intake","note":{"text":"hi","state":"met"}}' \
            '{"op":"note","id":"RQTIME-1","at":"open","by":"intake","note":{"why":"no text"}}' \
            '{"op":"note","id":"RQTIME-1","by":"intake","note":{"text":"no state read"}}'; do
    zb_rec_apply "$_N" "[$_bad]" 2> /dev/null; _rc=$?
    assert_eq "[P11] a note is refused: $_bad" "1" "$_rc"
done
zb_rec_apply "$_N" '[{"op":"note","id":"RQTIME-1","at":"open","by":"intake","note":{"text":"ok","why":"because","quote":"a.sh | x"}}]' > /dev/null; _rc=$?
assert_eq "[P11] a note keeps its state, is marked, and keeps why and quote" '0|{"state":"open","by":"intake","text":"ok","why":"because","quote":"a.sh | x","noted":true}' \
    "$_rc|$(zb_rec_get "$_N" RQTIME-1 | jq -c '.history[-1] | del(.run, .try)')"
_m11='{"from":"engine","to":"lens","carries":["FNLOCK-1"],"owes":[]}'
zb_rec_reply_ops_v _ops _probs "$_N" "$_m11" lens 'RQTIME-1: open — still open'
assert_contains "[P11] an answer to a record the message does not carry is a problem" "$_probs" "line 1: RQTIME-1 is not in this message"
zb_rec_reply_ops_v _ops _probs "$_N" "$_m11" lens $'FNLOCK-1: answered — a\n\nFNLOCK-1: open — b'
assert_contains "[P11] a record answered twice is a problem" "$_probs" "line 3: FNLOCK-1 is answered once a reply"
zb_rec_reply_ops_v _ops _probs "$_N" "$_m11" lens $'FNLOCK-1: closed — fixed now\nquote: b.sh | flock -u 9'; _rc=$?
zb_rec_apply "$_N" "$_ops" > /dev/null
assert_eq "[P11] a quote already set is kept; the answer's quote goes into its history" "0|a.sh | flock 9|b.sh | flock -u 9" \
    "$_rc|$(zb_rec_get "$_N" FNLOCK-1 | jq -r '"\(.fields.quote)|\(.history[-1].quote)"')"
zb_rec_reply_ops_v _ops _probs "$S" "$_msg" build $'FNLOCK-1: answered — ​'
assert_contains "[P11] text with no letter or digit is no text" "$_probs" "line 1: an answer needs its text"
zb_rec_reply_ops_v _ops _probs "$S" "$_msg" build $'FNLOCK-1: answered — done, the code was\nFIXME: unlock here\nremoved'; _rc=$?
assert_eq "[P11] a word like FIXME: carries on the text" "0|done, the code was FIXME: unlock here removed" "$_rc|$(jq -r '.[0].note.text' <<< "$_ops")"
zb_rec_reply_ops_v _ops _probs "$S" "$_msg" build 'FNLOCK-1: answered--done'; _rc=$?
assert_eq "[P11] a dash with no spaces ends the state" "0|answered|done" "$_rc|$(jq -r '"\(.[0].to // .[0].at)|\(.[0].note.text)"' <<< "$_ops")"
zb_rec_reply_ops_v _ops _probs "$S" "$_msg" build $'FNLOCK-1: answered — x\nproven: maybe\njunk'
assert_eq "[P11] with problems, the changes are still one JSON list" "yes" "$(jq -e 'type == "array"' <<< "$_ops" > /dev/null 2>&1 && echo yes || echo no)"
assert_contains "[P11] a boolean that is neither true nor false is a problem" "$_probs" "line 2: proven takes a boolean"
_I="$T/ids.json"; zb_rec_new_v _id "$_I" FNLOCK lens "x"
_askI() { printf 'FNLOCK-1: answered — done\nFNNEW: open — a new one\n'; }
zb_rec_reply_take "$_I" "$(zb_rec_message "$_I" engine build FNLOCK-1 FNLOCK-1)" build _askI "## T" > "$T/i.out" 2> "$T/i.err"; _rc=$?
assert_eq "[P11] the ids alone reach stdout, nothing on stderr" "0|FNLOCK-1 FNNEW-1|" "$_rc|$(tr '\n' ' ' < "$T/i.out" | sed 's/ $//')|$(cat "$T/i.err")"
_RO="$T/ro"; mkdir -p "$_RO"; zb_rec_new_v _id "$_RO/r.json" FNLOCK lens "x"; chmod 555 "$_RO"
: > "$T/asksro"; _askro() { printf 'x\n' >> "$T/asksro"; printf 'FNLOCK-1: answered — done\n'; }
zb_rec_reply_take "$_RO/r.json" "$(zb_rec_message "$_RO/r.json" engine build FNLOCK-1 FNLOCK-1)" build _askro "## T" > /dev/null 2> "$T/ro.err"; _rc=$?
chmod 755 "$_RO"
assert_eq "[P11] a write the store refuses for its own reasons is rc 3, not asked again" "3|1|yes" \
    "$_rc|$(_calls "$T/asksro")|$(grep -q 'refused the write for its own reasons' "$T/ro.err" && echo yes || echo no)"
printf '{"broken":' > "$T/broken11.json"
zb_rec_reply_ops_v _ops _probs "$T/broken11.json" "$_msg" build 'FNLOCK-1: answered — x'; _rc=$?
assert_eq "[P11] the parser names a broken store: rc 2" "2|yes" "$_rc|$([[ "$_probs" == *"zb_rec_check"* ]] && echo yes || echo no)"
: > "$T/asks11"; _ask11() { printf 'x\n' >> "$T/asks11"; printf 'FNLOCK-1: answered — y\n'; }
zb_rec_reply_take "$S" "$_msg" any _ask11 "## T" > /dev/null 2>&1; _rc=$?
assert_eq "[P11] a caller's bad <by> (any) is rc 3, the model not asked" "3|0" "$_rc|$(_calls "$T/asks11")"
: > "$T/asksf"; _ask_fail2() { printf 'x\n' >> "$T/asksf"; return 7; }
zb_rec_reply_take "$S" "$_msg" build _ask_fail2 "## T" > /dev/null 2>&1; _rc=$?
assert_eq "[P11] a failed model call is asked once: rc 4" "4|1" "$_rc|$(_calls "$T/asksf")"

# ── P12 ──────────────────────────────────────────────────────────────────────
_R="$T/race.json"; zb_rec_new_v _id "$_R" FNLOCK build "x"
_mR="$(zb_rec_message "$_R" engine build FNLOCK-1 FNLOCK-1)"
: > "$T/asksR"
_askR() { printf 'x\n' >> "$T/asksR"; printf '%s\n' "$1" > "$T/pR-$(_calls "$T/asksR").txt"
    case "$(_calls "$T/asksR")" in
        1) zb_rec_move "$_R" FNLOCK-1 answered review > /dev/null; printf 'FNLOCK-1: open — it stays open\n' ;;
        *) printf 'FNLOCK-1: answered — then it is answered\n' ;; esac; }
zb_rec_reply_take "$_R" "$_mR" build _askR "## T" > /dev/null 2>&1; _rc=$?
assert_contains "[P12] a record moved during the call is named, not moved back" "$(cat "$T/pR-2.txt" 2>/dev/null)" "line 1: FNLOCK-1 is answered now, not open"
assert_eq "[P12] …and the second answer, read against its state now, is a note" "0|answered|true|review" \
    "$_rc|$(zb_rec_get "$_R" FNLOCK-1 | jq -r '"\(.state)|\(.history[-1].noted)|\([.history[] | select(.state == "answered" and (.noted | not))][0].by)"')"
zb_rec_apply "$_R" '[{"op":"move","id":"FNLOCK-1","at":"open","to":"closed","by":"build"}]' 2> "$T/r12.err"; _rc=$?
assert_eq "[P12] a move on a state the record has left is refused" "1|yes" "$_rc|$(grep -q 'FNLOCK-1 is answered now, not open' "$T/r12.err" && echo yes || echo no)"
_L2="$T/lost2.json"; zb_rec_new_v _id "$_L2" FNLOCK lens "x"; zb_rec_new_v _id "$_L2" FNLOCK lens "y"; mv "$_L2" "$T/lost2.moved"
: > "$T/asksL"; _askL() { printf 'x\n' >> "$T/asksL"; printf 'FNLOCK-1: answered — y\n'; }
zb_rec_reply_take "$_L2" "$_msg" build _askL "## T" > /dev/null 2> "$T/l12.err"; _rc=$?
assert_eq "[P12] a lost store names zb_rec_restore, the model not asked" "3|0|yes" "$_rc|$(_calls "$T/asksL")|$(grep -q "zb_rec_restore" "$T/l12.err" && echo yes || echo no)"
: > "$T/asksL"
zb_rec_reply_take "$S" '{carries:' build _askL "## T" > /dev/null 2> "$T/m12.err"; _rc=$?
assert_eq "[P12] a message that is not one is the caller's: rc 3, the model not asked" "3|0|yes" "$_rc|$(_calls "$T/asksL")|$(grep -q "the caller's message is not a message" "$T/m12.err" && echo yes || echo no)"

# ── P13 ──────────────────────────────────────────────────────────────────────
_Q="$T/q13.json"; zb_rec_new_v _id "$_Q" RQTIME intake "y"; zb_rec_new_v _id "$_Q" RQMETS intake "z"
zb_rec_move "$_Q" RQMETS-1 covered test-author > /dev/null; zb_rec_move "$_Q" RQMETS-1 met issue-acceptance > /dev/null
zb_rec_apply "$_Q" '[{"op":"note","id":"RQTIME-1","at":"open","by":"design","note":{"text":"seen"}}]' > /dev/null 2>&1; _rc=$?
assert_eq "[P13] a stage that may move a record from its state may note it" "0" "$_rc"
zb_rec_apply "$_Q" '[{"op":"note","id":"RQMETS-1","at":"met","by":"design","note":{"text":"seen"}}]' > /dev/null 2>&1; _rc=$?
assert_eq "[P13] …but not from a state it has no move from" "1" "$_rc"
_D="$T/d13.json"; zb_rec_new_v _id "$_D" DSPART design "a part"
zb_rec_reply_ops_v _ops _probs "$_D" '{"from":"engine","to":"build","carries":["DSPART-1"],"owes":[]}' build 'DSPART-1: not-mine — the lock belongs to another step'; _rc=$?
assert_eq "[P13] a hyphenated state is read whole" "0|not-mine|the lock belongs to another step" "$_rc|$(jq -r '"\(.[0].to)|\(.[0].note.text)"' <<< "$_ops")"
_askNew() { printf 'RQLOCK: open — the lock is released\n'; }
zb_rec_reply_take "$T/new13/s.json" '{"from":"engine","to":"intake","carries":[],"owes":[]}' intake _askNew "## T" > "$T/new13.out" 2>&1; _rc=$?
assert_eq "[P13] a take into a store not made yet makes it" "0|RQLOCK-1" "$_rc|$(cat "$T/new13.out")"
_R2="$T/race2.json"; zb_rec_new_v _id "$_R2" FNLOCK build "x"
: > "$T/asksR2"
_askR2() { printf 'x\n' >> "$T/asksR2"; printf '%s\n' "$1" > "$T/pR2-$(_calls "$T/asksR2").txt"
    case "$(_calls "$T/asksR2")" in
        1) zb_rec_move "$_R2" FNLOCK-1 answered review > /dev/null; printf 'FNLOCK-1: open — still open\n\njunk\n' ;;
        *) printf 'FNLOCK-1: open — still open\n' ;; esac; }
zb_rec_reply_take "$_R2" "$(zb_rec_message "$_R2" engine build FNLOCK-1 FNLOCK-1)" build _askR2 "## T" > /dev/null 2>&1; _rc=$?
assert_contains "[P13] a move during the call is told to the model even when its reply fails for another reason" "$(cat "$T/pR2-2.txt" 2>/dev/null)" "line 1: FNLOCK-1 is answered now, not open"
_U="$T/u13"; mkdir -p "$_U"; zb_rec_new_v _id "$_U/s.json" FNLOCK lens "x"; chmod 000 "$_U/s.json"
zb_rec_reply_take "$_U/s.json" '{"from":"engine","to":"lens","carries":[],"owes":[]}' lens _askNew "## T" > /dev/null 2> "$T/u13.err"; _rc=$?
chmod 644 "$_U/s.json"
assert_eq "[P13] an unreadable store is named as the store, not the caller's message" "3|yes|no" \
    "$_rc|$(grep -q "cannot be read" "$T/u13.err" && echo yes || echo no)|$(grep -q "caller's message" "$T/u13.err" && echo yes || echo no)"
_F="$T/f13.json"; zb_rec_new_v _id "$_F" FNLOCK review_lenses "x"
zb_rec_apply "$_F" '[{"op":"field","id":"FNLOCK-1","field":"answer","value":"released in the trap","by":"build"}]' > /dev/null
zb_rec_reply_ops_v _ops _probs "$_F" '{"from":"engine","to":"deploy","carries":["FNLOCK-1"],"owes":[]}' deploy $'FNLOCK-1: open — ok\nanswer: never fixed'
assert_contains "[P13] a field already set is never overwritten from a reply" "$_probs" "line 2: answer of FNLOCK-1 is set already"
zb_rec_apply "$_F" '[{"op":"field","id":"FNLOCK-1","field":"answer","value":"raced","by":"deploy","fresh":true}]' 2> "$T/f13.err"; _rc=$?
assert_eq "[P13] …not even in a race: a reply's field is refused once set" "1|released in the trap" "$_rc|$(zb_rec_get "$_F" FNLOCK-1 | jq -r .fields.answer)"
zb_rec_reply_ops_v _ops _probs "$S" "$_msg" build $'FNLOCK-1: answered — ㅤ'
assert_contains "[P13] a letter that shows as blank is no text" "$_probs" "line 1: an answer needs its text"

# ── P14 ──────────────────────────────────────────────────────────────────────
_W="$T/two.json"; zb_rec_new_v _id "$_W" FNLOCK build "x"; zb_rec_new_v _id "$_W" FNLOCK build "y"
: > "$T/asksW"
_askW() { printf 'x\n' >> "$T/asksW"; printf '%s\n' "$1" > "$T/pW-$(_calls "$T/asksW").txt"
    case "$(_calls "$T/asksW")" in
        1) zb_rec_move "$_W" FNLOCK-1 answered review > /dev/null; zb_rec_move "$_W" FNLOCK-2 answered review > /dev/null
           printf 'FNLOCK-1: open — stays\nFNLOCK-2: open — stays\n' ;;
        *) printf 'FNLOCK-1: answered — then fine\nFNLOCK-2: answered — then fine\n' ;; esac; }
zb_rec_reply_take "$_W" "$(zb_rec_message "$_W" engine build "FNLOCK-1 FNLOCK-2" "FNLOCK-1 FNLOCK-2")" build _askW "## T" > /dev/null 2>&1; _rc=$?
assert_contains "[P14] every record moved during the call is named" "$(cat "$T/pW-2.txt" 2>/dev/null)" "line 2: FNLOCK-2 is answered now, not open"
assert_eq "[P14] …and the second ask is read against each one's state now" "0|answered|true" "$_rc|$(zb_rec_get "$_W" FNLOCK-2 | jq -r '"\(.state)|\(.history[-1].noted)"')"
_V2="$T/second.json"; zb_rec_new_v _id "$_V2" FNLOCK build "x"
: > "$T/asksV"
_askV() { printf 'x\n' >> "$T/asksV"
    case "$(_calls "$T/asksV")" in
        1) printf 'FNLOCK-1: open — stays\n\njunk line\n' ;;
        *) zb_rec_move "$_V2" FNLOCK-1 answered review > /dev/null; printf 'FNLOCK-1: open — stays\n' ;; esac; }
zb_rec_reply_take "$_V2" "$(zb_rec_message "$_V2" engine build FNLOCK-1 FNLOCK-1)" build _askV "## T" > /dev/null 2> "$T/v14.err"; _rc=$?
assert_eq "[P14] a record moved during the second call is the store's change: rc 3, not unusable" "3|yes|no" \
    "$_rc|$(grep -q "changed under the stage" "$T/v14.err" && echo yes || echo no)|$(grep -q "unusable" "$T/v14.err" && echo yes || echo no)"

# ── P15 ──────────────────────────────────────────────────────────────────────
_mk15() { _S15="$T/$1.json"; zb_rec_new_v _id "$_S15" FNLOCK build "x"; zb_rec_new_v _id "$_S15" FNLOCK build "y"
    _M15="$(zb_rec_message "$_S15" engine build "FNLOCK-1 FNLOCK-2" "FNLOCK-1 FNLOCK-2")"; : > "$T/asks-$1"; }
_take15() { zb_rec_reply_take "$_S15" "$_M15" build "$1" "## T" > /dev/null 2> "$T/$2.err"; }
# a stale answer with a why line, moved during the second call
_mk15 a; _ask15a() { printf 'x\n' >> "$T/asks-a"; printf '%s\n' "$1" > "$T/pa-$(_calls "$T/asks-a").txt"
    case "$(_calls "$T/asks-a")" in
        1) zb_rec_move "$_S15" FNLOCK-1 answered review > /dev/null; printf 'FNLOCK-1: open — stays\nwhy: held\nFNLOCK-2: answered — ok\n\njunk\n' ;;
        *) zb_rec_move "$_S15" FNLOCK-2 answered review > /dev/null; printf 'FNLOCK-1: answered — fine\nFNLOCK-2: open — stays\nwhy: the lock is still held\n  and wraps\n' ;; esac; }
_take15 _ask15a a; _rc=$?
assert_eq "[P15] lines under a stale answer are not problems" "no" "$(grep -q 'line 2:' "$T/pa-2.txt" && echo yes || echo no)"
assert_eq "[P15] a move during the second call, its answer with a why and a wrapped line, is rc 3 and not undone" "3|answered|yes" \
    "$_rc|$(zb_rec_get "$_S15" FNLOCK-2 | jq -r .state)|$(grep -q 'changed under the stage' "$T/a.err" && echo yes || echo no)"
# a move hidden past the cap, and a move with no answer at all, are named
_mk15 b; _ask15b() { printf 'x\n' >> "$T/asks-b"; printf '%s\n' "$1" > "$T/pb-$(_calls "$T/asks-b").txt"
    case "$(_calls "$T/asks-b")" in
        1) zb_rec_move "$_S15" FNLOCK-1 answered review > /dev/null; zb_rec_move "$_S15" FNLOCK-2 answered review > /dev/null
           for _j in $(seq 1 22); do printf 'junk %s\n' "$_j"; done; printf 'FNLOCK-1: open — stays\n' ;;
        *) printf 'FNLOCK-1: answered — fine\nFNLOCK-2: answered — fine\n' ;; esac; }
_take15 _ask15b b; _rc=$?
assert_contains "[P15] a record answered past the cap that moved is named" "$(cat "$T/pb-2.txt")" "FNLOCK-1 is answered now, not open"
assert_contains "[P15] a carried record not answered that moved is named" "$(cat "$T/pb-2.txt")" "FNLOCK-2 is answered now, not open"
assert_eq "[P15] …and the second ask, read against the store then, lands" "0" "$_rc"
# an answer with no text, moved during the first call
_mk15 c; _ask15c() { printf 'x\n' >> "$T/asks-c"
    case "$(_calls "$T/asks-c")" in
        1) zb_rec_move "$_S15" FNLOCK-1 answered review > /dev/null; printf 'FNLOCK-1: open —\nFNLOCK-2: answered — ok\n' ;;
        *) printf 'FNLOCK-1: answered — fine\nFNLOCK-2: answered — ok\n' ;; esac; }
_take15 _ask15c c; _rc=$?
assert_eq "[P15] a move behind an answer with no text is named, and the second ask lands" "0" "$_rc"
# a field set during the first call is named; during the second, rc 3
_mk15 d; _ask15d() { printf 'x\n' >> "$T/asks-d"; printf '%s\n' "$1" > "$T/pd-$(_calls "$T/asks-d").txt"
    case "$(_calls "$T/asks-d")" in
        1) zb_rec_field "$_S15" FNLOCK-1 answer '"fixed in a trap"' review > /dev/null; printf 'FNLOCK-1: answered — done\nFNLOCK-2: answered — ok\n\njunk\n' ;;
        *) zb_rec_field "$_S15" FNLOCK-2 answer '"theirs"' review > /dev/null; printf 'FNLOCK-1: answered — done\nFNLOCK-2: answered — ok\nanswer: mine\n' ;; esac; }
_take15 _ask15d d; _rc=$?
assert_contains "[P15] a field set during the first call is named" "$(cat "$T/pd-2.txt")" "answer of FNLOCK-1 was set since it was read"
assert_eq "[P15] a field set during the second call is the store's change: rc 3, kept" "3|theirs" "$_rc|$(zb_rec_get "$_S15" FNLOCK-2 | jq -r .fields.answer)"
# a move during the second call plus a real problem is the reply's
_mk15 e; _ask15e() { printf 'x\n' >> "$T/asks-e"
    case "$(_calls "$T/asks-e")" in
        1) printf 'FNLOCK-1: open — stays\nFNLOCK-2: answered — ok\n\njunk\n' ;;
        *) zb_rec_move "$_S15" FNLOCK-1 answered review > /dev/null; printf 'FNLOCK-1: open — stays\nFNLOCK-2: answered — ok\n\njunk\n' ;; esac; }
_take15 _ask15e e; _rc=$?
assert_eq "[P15] on the last try a store change with a real problem is unusable: rc 2" "2|yes" "$_rc|$(grep -q 'unusable' "$T/e.err" && echo yes || echo no)"
for _blank in $'ᅟ' $'ᅠ' $'ㅤ' $'ﾠ' $'​'; do
    zb_rec_reply_ops_v _ops _probs "$S" "$_msg" build "FNLOCK-1: answered — $_blank"
    assert_contains "[P15] a blank letter is no text in an answer" "$_probs" "line 1: an answer needs its text"
done
zb_rec_reply_ops_v _ops _probs "$S" '{"from":"engine","to":"lens","carries":[],"owes":[]}' lens $'FNNEW: open — ㅤ'
assert_contains "[P15] …nor in a new record" "$_probs" "line 1: a new record needs its text"

_C="$T/cap.json"; _ids=""; for _i in $(seq 1 21); do zb_rec_new_v _id "$_C" FNLOCK build "x$_i"; _ids+="$_id "; done
_mC="$(zb_rec_message "$_C" engine build "$_ids" "$_ids")"; : > "$T/asksC"
_askC() { printf 'x\n' >> "$T/asksC"; local _x
    if [[ "$(_calls "$T/asksC")" == 1 ]]; then printf 'junk\n'; for _x in $_ids; do printf '%s: answered — ok\n' "$_x"; done; return; fi
    for _x in $_ids; do zb_rec_move "$_C" "$_x" answered review > /dev/null; printf '%s: open — stays\n' "$_x"; done; }
zb_rec_reply_take "$_C" "$_mC" build _askC "## T" > /dev/null 2> "$T/c15.err"; _rc=$?
assert_eq "[P15] store changes are never capped: 21 moved during the second call is rc 3" "3" "$_rc"
_G="$T/gone.json"; zb_rec_new_v _id "$_G" FNLOCK build "x"; zb_rec_new_v _id "$_G" FNLOCK build "y"
_askG() { mv "$_G" "$T/gone.moved"; printf 'FNLOCK-1: answered — ok\n\njunk\n'; }
zb_rec_reply_take "$_G" "$(zb_rec_message "$_G" engine build FNLOCK-1 FNLOCK-1)" build _askG "## T" > /dev/null 2> "$T/g15.err"; _rc=$?
assert_eq "[P15] a store lost between the asks names zb_rec_restore, not asked again" "3|yes|yes" \
    "$_rc|$(grep -q zb_rec_restore "$T/g15.err" && echo yes || echo no)|$(grep -q 'not asked again' "$T/g15.err" && echo yes || echo no)"

print_test_results
