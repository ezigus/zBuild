#!/usr/bin/env bash
# tests/unit/record-reply-race-test.sh — the reply parser and a store another
# stage writes while the model is asked (#2676 R1, ADR-077 §3, §8). Moved out
# of record-reply-test.sh to keep each file under 500 lines (ADR-076); the
# form and P1–P11 are there.
#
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
# P16 [change] a field given twice in one reply is the reply's own problem,
#              never the store's; a field set to false is set; a field set
#              before the model was asked is the reply's, rc 2; skipping under
#              a stale answer ends at a blank line or the next record line;
#              each change is named once; fields set since it was read are
#              never capped (review round 5); a kind's own why set during the
#              call is named, not quietly kept as a note (round 5, batch 2)
# P17 [change] a line wrapping a field set since it was read is not the
#              reply's problem; a value nested past 64 levels is named on its
#              line; a problem of the reply's own is cut to 200 characters; a
#              kind's own why set before the ask is kept, the reply's in the
#              history; a store lost during the second call is rc 3 (round 6);
#              a store refusal is cut too; JSON past what jq reads is named as
#              too deep, not the wrong type (round 6, batch 2); so is a line
#              wrapping a plain field set since; a line of blanks parses in
#              its run of blanks (round 7); a message too long to be an
#              argument still works (round 7, batch 2)
# P18 [change] each move, note or field the rules refuse is named on its own
#              line, so a refused move is the reply's even when the store also
#              changed; lines under a refused record line are not problems; a
#              jq that fails in the parse is not the reply's, nor asked again,
#              and in the snapshot is named as jq's; CR, tabs and a line of
#              blanks are trimmed and end an item; a cut problem ends in …
#              (round 8)
# P19 [change] a new record the stage may not create, a record-shaped value
#              and a field the prefix fixes are named on their line, so on the
#              last ask they stay the reply's; the parser and the store refuse
#              alike, in the same words (round 8, batch 2)
# P20 [change] a move made after the message is made, before the take, is
#              named, never undone: the message holds what the prompt showed;
#              a new limit may state its own limit; notes are refused alike;
#              lines under a refused move are not problems (round 9); an
#              empty store file is broken, not empty (round 9, batch 2)
# P21 [change] a field set after the message is made, before the take, is
#              named; lines under every kind of refused record line are not
#              problems; an empty store with no copy kept says so (round 10);
#              a store gone beside an empty copy says to move the copy aside;
#              the parser names a store it cannot open (round 10, batch 2);
#              through a take too; both empty names both; a jq failure or a
#              rules file it cannot open is not the store's (round 11); a
#              carried record the store does not hold is rc 3 before any ask
#              (round 11, batch 2)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"

print_test_header "one reply form, one parser: a store that changes while the model is asked (#2676 R1, ADR-077 §8)"
setup_test_env "record-reply-race"

T="$(cd "$TEST_TEMP_DIR" && pwd)"
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
S="$T/records.json"; _id=""; _ops=""; _probs=""
zb_rec_new_v _id "$S" FNLOCK review_lenses "the lock is not released on error"
zb_rec_new_v _id "$S" RQTIME intake "the run stops at 345 minutes"
_msg="$(zb_rec_message "$S" engine build "FNLOCK-1 RQTIME-1" "FNLOCK-1")"
# The model stand-in runs in a subshell: it counts its calls in a file.
_calls() { local _c=0; [[ -f "$1" ]] && while IFS= read -r _; do _c=$((_c + 1)); done < "$1"; printf '%s' "$_c"; }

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

# ── P16 ──────────────────────────────────────────────────────────────────────
_mk16() { _S16="$T/$1.json"; zb_rec_new_v _id "$_S16" FNLOCK review_lenses "x"; zb_rec_new_v _id "$_S16" FNLOCK review_lenses "y"
    _M16="$(zb_rec_message "$_S16" engine build "FNLOCK-1 FNLOCK-2" "FNLOCK-1 FNLOCK-2")"; : > "$T/asks-$1"; }
_take16() { zb_rec_reply_take "$_S16" "$_M16" build "$1" "## T" > /dev/null 2> "$T/$2.err"; }
_mk16 a16; _ask16a() { printf 'x\n' >> "$T/asks-a16"; printf '%s\n' "$1" > "$T/pa16-$(_calls "$T/asks-a16").txt"
    printf 'FNLOCK-1: answered — fixed\nanswer: in a trap\nanswer: and again\nFNLOCK-2: answered — ok\n'; }
: > "$T/asks-a16"; _take16 _ask16a a16; _rc=$?
assert_contains "[P16] a field given twice under an answer is named as the reply's" "$(cat "$T/pa16-2.txt")" "line 3: answer of FNLOCK-1 is given twice"
assert_eq "[P16] …and still there, the stage is unusable: rc 2" "2|yes" "$_rc|$(grep -q unusable "$T/a16.err" && echo yes || echo no)"
zb_rec_reply_ops_v _ops _probs "$_S16" '{"from":"engine","to":"lens","carries":[],"owes":[]}' lens $'FNNEW: open — x\nseverity: high\nseverity: low'
assert_contains "[P16] a field given twice on a new record is named" "$_probs" "line 3: severity of FNNEW is given twice"
_mk16 b16; zb_rec_field "$_S16" FNLOCK-1 proven false review_lenses > /dev/null
zb_rec_apply "$_S16" '[{"op":"field","id":"FNLOCK-1","field":"proven","value":true,"by":"review_lenses","fresh":true}]' 2> /dev/null; _rc=$?
assert_eq "[P16] a field set to false is set: a reply's field does not overwrite it" "1|false" "$_rc|$(zb_rec_get "$_S16" FNLOCK-1 | jq -c .fields.proven)"
_mk16 c16; zb_rec_field "$_S16" FNLOCK-1 answer '"theirs"' review > /dev/null
_ask16c() { printf 'FNLOCK-1: answered — done\nanswer: mine\nFNLOCK-2: answered — ok\n'; }
_take16 _ask16c c16; _rc=$?
assert_eq "[P16] a field set before the model was asked is the reply's: rc 2, is set already" "2|yes" "$_rc|$(grep -q 'answer of FNLOCK-1 is set already' "$T/c16.err" && echo yes || echo no)"
_mk16 d16; : > "$T/asks-d16"
_ask16d() { printf 'x\n' >> "$T/asks-d16"; printf '%s\n' "$1" > "$T/pd16-$(_calls "$T/asks-d16").txt"
    case "$(_calls "$T/asks-d16")" in
        1) zb_rec_move "$_S16" FNLOCK-1 answered review > /dev/null; printf 'FNLOCK-1: open — stays\nwhy: held\nFNLOCK-2: answered — ok\nscore: high\n' ;;
        *) zb_rec_move "$_S16" FNLOCK-2 assumed review > /dev/null; printf 'FNLOCK-1: answered — fine\nFNLOCK-2: answered — ok\n\njunk\n' ;; esac; }
_take16 _ask16d d16; _rc=$?
assert_contains "[P16] skipping under a stale answer ends at the next record line" "$(cat "$T/pd16-2.txt")" "line 4: score takes a number"
assert_eq "[P16] …and at a blank line: a line after it is the reply's, rc 2" "2|yes" "$_rc|$(grep -q 'line 4: not in the form' "$T/d16.err" && echo yes || echo no)"
_n16=0; while IFS= read -r _l; do [[ "$_l" == *"FNLOCK-1 is answered now, not open"* ]] && _n16=$((_n16 + 1)); done < "$T/pd16-2.txt"
assert_eq "[P16] each change is named once" "1" "$_n16"
_C2="$T/cap16.json"; _ids2=""; for _i in $(seq 1 21); do zb_rec_new_v _id "$_C2" FNLOCK review_lenses "x$_i"; _ids2+="$_id "; done
_m16="$(zb_rec_message "$_C2" engine build "$_ids2" "$_ids2")"; : > "$T/asksC16"
_askC16() { printf 'x\n' >> "$T/asksC16"; local _x
    if [[ "$(_calls "$T/asksC16")" == 1 ]]; then printf 'junk\n'; for _x in $_ids2; do printf '%s: answered — ok\n' "$_x"; done; return; fi
    for _x in $_ids2; do zb_rec_field "$_C2" "$_x" answer '"theirs"' review > /dev/null; printf '%s: answered — ok\nanswer: mine\n' "$_x"; done; }
zb_rec_reply_take "$_C2" "$_m16" build _askC16 "## T" > /dev/null 2>&1; _rc=$?
assert_eq "[P16] fields set since it was read are never capped: 21 on the last ask is rc 3" "3" "$_rc"

_DW="$T/dsw16.json"; zb_rec_new_v _id "$_DW" DSLOCK design "a part"; : > "$T/asksDW"
_askDW() { printf 'x\n' >> "$T/asksDW"; printf '%s\n' "$1" > "$T/pDW-$(_calls "$T/asksDW").txt"
    [[ "$(_calls "$T/asksDW")" == 1 ]] && zb_rec_field "$_DW" DSLOCK-1 why '"test-author reason"' test-author > /dev/null
    printf 'DSLOCK-1: done — built\nwhy: build reason\n'; }
zb_rec_reply_take "$_DW" "$(zb_rec_message "$_DW" engine build DSLOCK-1 DSLOCK-1)" build _askDW "## T" > /dev/null 2>&1; _rc=$?
assert_eq "[P16] a kind's own why set during the call is named and asked again, not quietly a note" "2|yes" \
    "$(_calls "$T/asksDW")|$(grep -q 'why of DSLOCK-1 was set since it was read' "$T/pDW-2.txt" 2>/dev/null && echo yes || echo no)"

# ── P17 ──────────────────────────────────────────────────────────────────────
_E="$T/e17.json"; zb_rec_new_v _id "$_E" DSPRT design "a part"; zb_rec_field "$_E" DSPRT-1 why '"theirs"' build > /dev/null
zb_rec_reply_ops_v _ops _probs "$_E" '{"from":"engine","to":"build","carries":["DSPRT-1"],"owes":[],"seen":{"DSPRT-1":"proposed"},"seenset":{"DSPRT-1":[]}}' build $'DSPRT-1: proposed — keep\nwhy: because\n  and more'
assert_eq "[P17] a line wrapping a field set since it was read is not the reply's problem" "line 2: why of DSPRT-1 was set since it was read" "$_probs"
_deep="1"; for _i in $(seq 1 252); do _deep="[$_deep]"; done
zb_rec_reply_ops_v _ops _probs "$_E" '{"from":"engine","to":"intake","carries":[],"owes":[]}' intake "RQDEP: open — deep"$'\n'"source: {\"a\":$_deep}"
assert_contains "[P17] a value nested past 64 levels is named on its line" "$_probs" "line 2: source is nested more than 64 levels"
zb_rec_reply_ops_v _ops _probs "$_E" '{"from":"engine","to":"lens","carries":[],"owes":[]}' lens "FNLNG: open — x"$'\n'"$(printf 'a%.0s' $(seq 1 3000)): x"
assert_eq "[P17] a problem of the reply's own is cut to 200 characters" "200" "${#_probs}"
_K="$T/k17.json"; zb_rec_new_v _id "$_K" DSKEP design "a part"; zb_rec_field "$_K" DSKEP-1 why '"theirs"' build > /dev/null
_askK() { printf 'DSKEP-1: done — built\nwhy: build reason\n'; }
zb_rec_reply_take "$_K" "$(zb_rec_message "$_K" engine build DSKEP-1 DSKEP-1)" build _askK "## T" > /dev/null 2>&1; _rc=$?
assert_eq "[P17] a kind's own why set before the ask is kept, the reply's in the history" "0|done|theirs|build reason" \
    "$_rc|$(zb_rec_get "$_K" DSKEP-1 | jq -r '"\(.state)|\(.fields.why)|\(.history[-1].why)"')"
_G2="$T/gone17.json"; zb_rec_new_v _id "$_G2" FNLOCK build "x"; zb_rec_new_v _id "$_G2" FNLOCK build "y"; : > "$T/asksG2"
_askG2() { printf 'x\n' >> "$T/asksG2"; [[ "$(_calls "$T/asksG2")" == 2 ]] && mv "$_G2" "$T/gone17.moved"; printf 'FNLOCK-1: answered — ok\n\njunk\n'; }
zb_rec_reply_take "$_G2" "$(zb_rec_message "$_G2" engine build FNLOCK-1 FNLOCK-1)" build _askG2 "## T" > /dev/null 2> "$T/g17.err"; _rc=$?
assert_eq "[P17] a store lost during the second call is rc 3, naming zb_rec_restore" "3|yes" "$_rc|$(grep -q zb_rec_restore "$T/g17.err" && echo yes || echo no)"

_deep2="1"; for _i in $(seq 1 300); do _deep2="[$_deep2]"; done
zb_rec_reply_ops_v _ops _probs "$_E" '{"from":"engine","to":"intake","carries":[],"owes":[]}' intake "RQDEQ: open — deep"$'\n'"source: {\"a\":$_deep2}"
assert_contains "[P17] JSON past what jq reads is named as too deep, not the wrong type" "$_probs" "line 2: source is not JSON, or is nested more than 64 levels"
_X="$T/x17.json"; zb_rec_new_v _id "$_X" FNLOCK build "x"
_askX() { printf 'FNLOCK-1: %s — x\n' "$(printf 'a%.0s' $(seq 1 3000))"; }
zb_rec_reply_take "$_X" "$(zb_rec_message "$_X" engine build FNLOCK-1 FNLOCK-1)" build _askX "## T" > /dev/null 2> "$T/x17.err"; _rc=$?
_x17="$(cat "$T/x17.err")"; _x17="${_x17#record-store: unusable: }"
assert_eq "[P17] a store refusal is cut to 200 characters too, its line number with it" "2|200" "$_rc|${#_x17}"

_A17="$T/a17.json"; zb_rec_new_v _id "$_A17" FNLOCK review_lenses "x"; zb_rec_field "$_A17" FNLOCK-1 answer '"theirs"' review > /dev/null
zb_rec_reply_ops_v _ops _probs "$_A17" '{"from":"engine","to":"build","carries":["FNLOCK-1"],"owes":[],"seen":{"FNLOCK-1":"open"},"seenset":{"FNLOCK-1":[]}}' build $'FNLOCK-1: answered — x\nanswer: mine\n  and it wraps'
assert_eq "[P17] a line wrapping a plain field set since it was read is not the reply's problem" "line 2: answer of FNLOCK-1 was set since it was read" "$_probs"
_blank="a$(printf ' %.0s' $(seq 1 10000))b"
zb_rec_reply_ops_v _ops _probs "$_A17" '{"from":"engine","to":"build","carries":["FNLOCK-1"],"owes":[]}' build "FNLOCK-1: answered — start"$'\n'"$_blank"$'\n'"more"
assert_eq "[P17] a line with a run of blanks inside keeps it, its wrapped line after it" "0|start ${_blank} more" "$?|$(jq -r '.[0].note.text' <<< "$_ops")"

_BM="$T/bigmsg.json"; zb_rec_new_v _id "$_BM" FNLOCK build "x"
_pad="$(printf 'p%.0s' $(seq 1 1200000))"
_askBM() { printf 'FNLOCK-1: answered — ok\n'; }
zb_rec_reply_take "$_BM" "{\"from\":\"engine\",\"to\":\"build\",\"carries\":[\"FNLOCK-1\"],\"owes\":[\"FNLOCK-1\"],\"pad\":\"$_pad\"}" build _askBM "## T" > /dev/null 2> "$T/bm.err"; _rc=$?
assert_eq "[P17] a message too long to be an argument still works" "0|answered" "$_rc|$(zb_rec_get "$_BM" FNLOCK-1 | jq -r .state)"

# ── P18 ──────────────────────────────────────────────────────────────────────
_mk18() { _S18="$T/$1.json"; zb_rec_new_v _id "$_S18" FNLOCK review_lenses "x"; zb_rec_new_v _id "$_S18" FNTWO review_lenses "y"
    _M18="$(zb_rec_message "$_S18" engine build "FNLOCK-1 FNTWO-1" "FNLOCK-1 FNTWO-1")"; : > "$T/asks-$1"; }
_mk18 r1; zb_rec_reply_ops_v _ops _probs "$_S18" "$_M18" build $'FNLOCK-1: confirmed — a\nFNTWO-1: confirmed — b'
assert_eq "[P18] each move the rules refuse is named on its own line" "yes|yes" \
    "$([[ "$_probs" == *"line 1: no move for FNLOCK-1 from open to confirmed"* ]] && echo yes || echo no)|$([[ "$_probs" == *"line 2: no move for FNTWO-1 from open to confirmed"* ]] && echo yes || echo no)"
zb_rec_reply_ops_v _ops _probs "$_S18" "$_M18" build $'FNLOCK-1: answered — a\nscore: 3\nFNTWO-1: closed — b'
assert_contains "[P18] a field the stage may not set is named on its line" "$_probs" "line 2: build may not set score on a finding"
assert_contains "[P18] …and a move by a stage the rules do not name" "$_probs" "line 3: build may not move FNTWO-1 from open to closed"
_mk18 r2; _ask18() { printf 'x\n' >> "$T/asks-r2"
    case "$(_calls "$T/asks-r2")" in
        1) printf 'garbage here\n' ;;
        *) zb_rec_move "$_S18" FNTWO-1 answered review > /dev/null; printf 'FNLOCK-1: confirmed — mine\nFNTWO-1: closed — x\n' ;; esac; }
zb_rec_reply_take "$_S18" "$_M18" build _ask18 "## T" > /dev/null 2> "$T/r2.err"; _rc=$?
assert_eq "[P18] a refused move is the reply's even when the store also changed: rc 2" "2|yes" "$_rc|$(grep -q unusable "$T/r2.err" && echo yes || echo no)"
zb_rec_reply_ops_v _ops _probs "$_S18" '{"from":"engine","to":"test-author","carries":["FNLOCK-1"],"owes":[]}' build $'FNNOPE-9: open — a\n  wrapped one\nwhy: and a field\nFNLOCK-1: answered — b'
assert_eq "[P18] lines under a refused record line are not problems" "line 1: no record FNNOPE-9" "$_probs"
_shim18="$T/shim18"; mkdir -p "$_shim18"; _realjq="$(command -v jq)"
printf '#!/bin/bash\nfor a in "$@"; do [[ "$a" == "$JQ_FAIL_ON" ]] && { echo "jq: killed" >&2; exit 137; }; done\nexec "%s" "$@"\n' "$_realjq" > "$_shim18/jq"; chmod +x "$_shim18/jq"
_mk18 r3; _askOne() { printf 'x\n' >> "$T/asks-r3"; printf 'FNLOCK-1: answered — a\nFNTWO-1: answered — b\n'; }
( PATH="$_shim18:$PATH" JQ_FAIL_ON=zbreply zb_rec_reply_take "$_S18" "$_M18" build _askOne "## T" ) > /dev/null 2> "$T/r3.err"; _rc=$?
assert_eq "[P18] a jq that fails in the parse is not the reply's: rc 3, not asked again, named as jq's" "3|1|yes|no" \
    "$_rc|$(_calls "$T/asks-r3")|$(grep -q 'not asked again' "$T/r3.err" && echo yes || echo no)|$(grep -q 'cannot be read' "$T/r3.err" && echo yes || echo no)"
_mk18 r4; ( PATH="$_shim18:$PATH" JQ_FAIL_ON=mraw zb_rec_reply_take "$_S18" "$_M18" build _askOne "## T" ) > /dev/null 2> "$T/r4.err"; _rc=$?
assert_eq "[P18] a jq that fails in the snapshot is named as jq's, not the store's" "3|yes|no" \
    "$_rc|$(grep -q 'jq could not run' "$T/r4.err" && echo yes || echo no)|$(grep -q 'cannot be read' "$T/r4.err" && echo yes || echo no)"
_mk18 r5; zb_rec_reply_ops_v _ops _probs "$_S18" "$_M18" build $'FNLOCK-1: answered — done\t\r\nwhy: because\r\n \t \nFNTWO-1: answered — ok\r'; _rc=$?
assert_eq "[P18] CR and tabs are trimmed, and a line of blanks ends an item" "0|done|because|ok" "$_rc|$(jq -r '"\(.[0].note.text)|\(.[0].note.why)|\(.[1].note.text)"' <<< "$_ops")"
_m18one='{"from":"engine","to":"build","carries":["FNLOCK-1"],"owes":[]}'
zb_rec_reply_ops_v _ops _probs "$_S18" "$_m18one" build "FNLOCK-1: answered — a"$'\n'"$(printf 'b%.0s' $(seq 1 169)): x"
assert_eq "[P18] a problem of exactly 200 characters is kept whole" "no|200" "$([[ "$_probs" == *"…"* ]] && echo yes || echo no)|${#_probs}"
zb_rec_reply_ops_v _ops _probs "$_S18" "$_m18one" build "FNLOCK-1: answered — a"$'\n'"$(printf 'b%.0s' $(seq 1 300)): x"
assert_eq "[P18] a cut problem ends in …" "yes" "$([[ "$_probs" == *"…" ]] && echo yes || echo no)"

# ── P19 ──────────────────────────────────────────────────────────────────────
_mk18 c1; zb_rec_reply_ops_v _ops _probs "$_S18" '{"from":"engine","to":"build","carries":[],"owes":[]}' build 'RQNEWW: open — not this stage'
assert_eq "[P19] a new record the stage may not create is named on its line" "line 1: build may not create a requirement" "$_probs"
_mk18 c2; _ask19() { printf 'x\n' >> "$T/asks-c2"
    case "$(_calls "$T/asks-c2")" in
        1) printf 'garbage\n' ;;
        *) zb_rec_move "$_S18" FNTWO-1 answered review > /dev/null; printf 'FNLOCK-1: answered — a\nFNTWO-1: answered — b\n\nRQNEWW: open — not this stage\n' ;; esac; }
zb_rec_reply_take "$_S18" "$_M18" build _ask19 "## T" > /dev/null 2> "$T/c2.err"; _rc=$?
assert_eq "[P19] …so on the last ask it stays the reply's: rc 2, named" "2|yes" "$_rc|$(grep -q 'line 4: build may not create a requirement' "$T/c2.err" && echo yes || echo no)"
zb_rec_reply_ops_v _ops _probs "$_S18" '{"from":"engine","to":"intake","carries":[],"owes":[]}' intake $'RQSHP: open — x\nsource: {"id":"A","kind":"b"}'
assert_eq "[P19] a value shaped like a record is named on its line" "line 2: requirement field source holds an object with an id and a kind, the shape of a record" "$_probs"
_L19="$T/lm19.json"; zb_rec_new_v _id "$_L19" LMTIME intake "a limit"
zb_rec_reply_ops_v _ops _probs "$_L19" '{"from":"engine","to":"test-author","carries":["LMTIME-1"],"owes":[]}' test-author $'LMTIME-1: covered — tested\nlimit: false'
assert_eq "[P19] a field the prefix fixes is named on its line" "line 2: limit follows the prefix of LMTIME-1: it is never set" "$_probs"
_mk18 d1; _agree=yes
while IFS='|' read -r _who _reply _op; do
    zb_rec_reply_ops_v _ops _probs "$_S18" '{"from":"engine","to":"x","carries":["FNLOCK-1"],"owes":[]}' "$_who" "${_reply//\\n/$'\n'}"
    _p=""; [[ "$_probs" =~ ^line\ [0-9]+:\ (.*)$ ]] && _p="${BASH_REMATCH[1]}"
    _s="$(zb_rec_apply "$_S18" "[$_op]" 2>&1 > /dev/null)"; _s="${_s#record-store: change 1: }"
    [[ -n "$_p" && "$_p" == "$_s" ]] || { _agree=no; printf '    parser: %s\n    store:  %s\n' "$_p" "$_s"; }
done <<'CASES'
build|FNLOCK-1: confirmed — a|{"op":"move","id":"FNLOCK-1","to":"confirmed","by":"build","at":"open"}
build|FNLOCK-1: closed — a|{"op":"move","id":"FNLOCK-1","to":"closed","by":"build","at":"open"}
build|FNLOCK-1: shut — a|{"op":"move","id":"FNLOCK-1","to":"shut","by":"build","at":"open"}
build|FNLOCK-1: answered — a\nscore: 3|{"op":"field","id":"FNLOCK-1","field":"score","value":3,"by":"build"}
build|RQNEWW: open — a|{"op":"new","code":"RQNEWW","by":"build","text":"a"}
intake|LMNEW: open — a\nlimit: false|{"op":"new","code":"LMNEW","by":"intake","text":"a","fields":{"limit":false}}
CASES
_Q20="$T/q20.json"; zb_rec_new_v _id "$_Q20" RQTIME intake "y"; zb_rec_new_v _id "$_Q20" RQMETS intake "z"
zb_rec_move "$_Q20" RQMETS-1 covered test-author > /dev/null; zb_rec_move "$_Q20" RQMETS-1 met issue-acceptance > /dev/null
while IFS='|' read -r _who _id _reply _op; do
    zb_rec_reply_ops_v _ops _probs "$_Q20" "{\"from\":\"engine\",\"to\":\"x\",\"carries\":[\"$_id\"],\"owes\":[]}" "$_who" "$_reply"
    _p=""; [[ "$_probs" =~ ^line\ [0-9]+:\ (.*)$ ]] && _p="${BASH_REMATCH[1]}"
    _s="$(zb_rec_apply "$_Q20" "[$_op]" 2>&1 > /dev/null)"; _s="${_s#record-store: change 1: }"
    [[ -n "$_p" && "$_p" == "$_s" ]] || { _agree=no; printf '    parser: %s\n    store:  %s\n' "$_p" "$_s"; }
done <<'CASES'
build|RQTIME-1|RQTIME-1: open — hi|{"op":"note","id":"RQTIME-1","at":"open","by":"build","note":{"text":"hi"}}
design|RQMETS-1|RQMETS-1: met — seen|{"op":"note","id":"RQMETS-1","at":"met","by":"design","note":{"text":"seen"}}
CASES
assert_eq "[P19] the parser and the store refuse alike, in the same words" "yes" "$_agree"

# ── P20 ──────────────────────────────────────────────────────────────────────
_R20="$T/r20.json"; zb_rec_new_v _id "$_R20" FNLOCK red-team "x"
_m20="$(zb_rec_message "$_R20" engine red-team FNLOCK-1 FNLOCK-1)"
zb_rec_move "$_R20" FNLOCK-1 answered build > /dev/null
: > "$T/asks20"; _ask20() { printf 'x\n' >> "$T/asks20"; printf '%s\n' "$1" > "$T/p20-$(_calls "$T/asks20").txt"; printf 'FNLOCK-1: open — still open\n'; }
zb_rec_reply_take "$_R20" "$_m20" red-team _ask20 "## T" > /dev/null 2>&1; _rc=$?
assert_contains "[P20] a move after the message is made, before the take, is named" "$(cat "$T/p20-2.txt" 2>/dev/null)" "FNLOCK-1 is answered now, not open"
assert_eq "[P20] …the first answer read against what the message showed: asked again, not applied unseen" "2" "$(_calls "$T/asks20")"
zb_rec_reply_ops_v _ops _probs "$T/l20.json" '{"from":"engine","to":"intake","carries":[],"owes":[]}' intake $'LMTIM: open — a limit\nlimit: true'; _rc=$?
assert_eq "[P20] a new limit may state its own limit" "0|" "$_rc|$_probs"
_mk18 s20; zb_rec_reply_ops_v _ops _probs "$_S18" "$_M18" build $'FNLOCK-1: confirmed — a\n  wrapped\nwhy: because\nFNTWO-1: answered — b'
assert_eq "[P20] lines under a refused move are not problems" "line 1: no move for FNLOCK-1 from open to confirmed; moves from open: answered (any), assumed (any), closed (raiser)" "$_probs"

_Z="$T/z20.json"; zb_rec_new_v _id "$_Z" FNLOCK build "x"; zb_rec_new_v _id "$_Z" FNLOCK build "y"
_mZ="$(zb_rec_message "$_Z" engine build FNLOCK-1 FNLOCK-1)"; : > "$_Z"; : > "$T/asksZ"
_askZ() { printf 'x\n' >> "$T/asksZ"; printf 'FNLOCK-1: answered — ok\n'; }
zb_rec_reply_take "$_Z" "$_mZ" build _askZ "## T" > /dev/null 2> "$T/z20.err"; _rc=$?
assert_eq "[P20] an empty store file is broken, not empty: rc 3, naming zb_rec_restore, the model not asked" "3|0|yes" \
    "$_rc|$(_calls "$T/asksZ")|$(grep -q zb_rec_restore "$T/z20.err" && echo yes || echo no)"
zb_rec_reply_ops_v _ops _probs "$_Z" "$_mZ" build 'FNLOCK-1: answered — ok'; _rc=$?
assert_eq "[P20] …and the parser says so too" "2|yes" "$_rc|$([[ "$_probs" == *zb_rec_restore* ]] && echo yes || echo no)"

# ── P21 ──────────────────────────────────────────────────────────────────────
_F21="$T/f21.json"; zb_rec_new_v _id "$_F21" DSLOCK design "a part"
_m21="$(zb_rec_message "$_F21" engine build DSLOCK-1 DSLOCK-1)"
zb_rec_field "$_F21" DSLOCK-1 why '"test-author reason"' test-author > /dev/null; : > "$T/asks21"
_ask21() { printf 'x\n' >> "$T/asks21"; printf '%s\n' "$1" > "$T/p21-$(_calls "$T/asks21").txt"; printf 'DSLOCK-1: done — built\nwhy: build reason\n'; }
zb_rec_reply_take "$_F21" "$_m21" build _ask21 "## T" > /dev/null 2>&1
assert_eq "[P21] a field set after the message is made, before the take, is named and asked again" "2|yes" \
    "$(_calls "$T/asks21")|$(grep -q 'why of DSLOCK-1 was set since it was read' "$T/p21-2.txt" 2>/dev/null && echo yes || echo no)"
_mk18 k21; _skipok=yes
while IFS='|' read -r _reply; do
    zb_rec_reply_ops_v _ops _probs "$_S18" '{"from":"engine","to":"build","carries":["FNLOCK-1"],"owes":[]}' build "${_reply//\\n/$'\n'}"
    _np=0; while IFS= read -r _; do _np=$((_np + 1)); done <<< "$_probs"
    [[ "$_np" == 1 && "$_probs" == "line 1:"* || ( "$_np" == 1 && "$_probs" == "line 2:"* ) ]] || { _skipok=no; printf '    %s => %s\n' "$_reply" "${_probs//$'\n'/ | }"; }
done <<'CASES'
FNTWO-1: answered — a\nwhy: w\n  wrap
FNLOCK-1: answered — a\nFNLOCK-1: answered — b\nwhy: w
FNLOCK-1: answered —\nwhy: w
ZZNEW: open — a\nwhy: w
FNNEW: closed — a\nseverity: high
FNNEW: open —\nseverity: high
FNLOCK-1: Answered — a\nwhy: w\n  wrap
CASES
assert_eq "[P21] lines under every kind of refused record line are not problems: one problem each" "yes" "$_skipok"
_E21="$T/e21.json"; : > "$_E21"
zb_rec_reply_ops_v _ops _probs "$_E21" '{"from":"engine","to":"build","carries":[],"owes":[]}' build 'FNNEW: open — x'; _rc=$?
assert_eq "[P21] an empty store with no copy kept says no earlier store is kept, and to move it aside" "2|yes|yes|no" \
    "$_rc|$([[ "$_probs" == *"no earlier store is kept"* ]] && echo yes || echo no)|$([[ "$_probs" == *"move $_E21 aside"* ]] && echo yes || echo no)|$([[ "$_probs" == *zb_rec_restore* ]] && echo yes || echo no)"
_G21="$T/g21.json"; : > "$_G21.bak"
zb_rec_reply_ops_v _ops _probs "$_G21" '{"from":"engine","to":"build","carries":[],"owes":[]}' build 'FNNEW: open — x'; _rc=$?
assert_eq "[P21] a store gone beside an empty copy says to move the copy aside, not to restore it" "2|yes|no" \
    "$_rc|$([[ "$_probs" == *"move $_G21.bak aside"* ]] && echo yes || echo no)|$([[ "$_probs" == *zb_rec_restore* ]] && echo yes || echo no)"
_O21="$T/o21.json"; zb_rec_new_v _id "$_O21" FNLOCK build "x"; chmod 000 "$_O21"
zb_rec_reply_ops_v _ops _probs "$_O21" '{"from":"engine","to":"build","carries":[],"owes":[]}' build 'FNNEW: open — x'; _rc=$?
chmod 644 "$_O21"
assert_eq "[P21] the parser names a store it cannot open as the store, not jq" "2|yes" "$_rc|$([[ "$_probs" == "the record store $_O21 cannot be read"* ]] && echo yes || echo no)"

_askT21() { printf 'FNNEW: open — x\n'; }
_E22="$T/e22.json"; : > "$_E22"
zb_rec_reply_take "$_E22" '{"from":"engine","to":"build","carries":[],"owes":[]}' build _askT21 "## T" > /dev/null 2> "$T/e22.err"; _rc=$?
assert_eq "[P21] through a take, an empty store with no copy says to move it aside, not to restore" "3|yes|no" \
    "$_rc|$(grep -q "move $_E22 aside" "$T/e22.err" && echo yes || echo no)|$(grep -q zb_rec_restore "$T/e22.err" && echo yes || echo no)"
_G22="$T/g22.json"; : > "$_G22.bak"
zb_rec_reply_take "$_G22" '{"from":"engine","to":"build","carries":[],"owes":[]}' build _askT21 "## T" > /dev/null 2> "$T/g22.err"; _rc=$?
assert_eq "[P21] through a take, a store gone beside an empty copy says to move the copy aside" "3|yes|no" \
    "$_rc|$(grep -q "move $_G22.bak aside" "$T/g22.err" && echo yes || echo no)|$(grep -q zb_rec_restore "$T/g22.err" && echo yes || echo no)"
_B22="$T/b22.json"; : > "$_B22"; : > "$_B22.bak"
zb_rec_reply_ops_v _ops _probs "$_B22" '{"from":"engine","to":"build","carries":[],"owes":[]}' build 'FNNEW: open — x'
assert_eq "[P21] a store and its copy both empty names both to move aside" "yes" "$([[ "$_probs" == *"move $_B22 and $_B22.bak aside"* ]] && echo yes || echo no)"
_R22="$T/r22.json"; zb_rec_new_v _id "$_R22" FNLOCK build "x"
_ZB_REC_RULES="$T/no-rules.json" zb_rec_reply_ops_v _ops _probs "$_R22" '{"from":"engine","to":"build","carries":[],"owes":[]}' build 'FNNEW: open — x'; _rc=$?
assert_eq "[P21] a rules file it cannot open is not the store's" "2|no" "$_rc|$([[ "$_probs" == *"cannot be read"* ]] && echo yes || echo no)"

_A23="$T/a23.json"; _B23="$T/b23.json"; zb_rec_new_v _id "$_A23" FNLOCK build "x"; zb_rec_new_v _id "$_B23" FNOTHR build "y"
_m23="$(zb_rec_message "$_A23" engine build FNLOCK-1 FNLOCK-1)"; : > "$T/asks23"
_ask23() { printf 'x\n' >> "$T/asks23"; printf 'FNLOCK-1: answered — ok\n'; }
zb_rec_reply_take "$_B23" "$_m23" build _ask23 "## T" > /dev/null 2> "$T/a23.err"; _rc=$?
assert_eq "[P21] a carried record the store does not hold is rc 3 before any ask, named" "3|0|yes" "$_rc|$(_calls "$T/asks23")|$(grep -q 'does not hold: FNLOCK-1' "$T/a23.err" && echo yes || echo no)"
mkdir -p "$T/cfg"; zb_rec_new_v _id "$T/cfg/rec" FNLOCK build "x"
_ZB_REC_RULES="$T/cfg/rec-rules.json" zb_rec_reply_ops_v _ops _probs "$T/cfg/rec" '{"from":"engine","to":"build","carries":[],"owes":[]}' build 'FNNEW: open — x'
assert_eq "[P21] a rules file whose path starts with the store's is still not the store's" "no" "$([[ "$_probs" == *"cannot be read"* ]] && echo yes || echo no)"

print_test_results
