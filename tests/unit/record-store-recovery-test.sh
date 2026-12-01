#!/usr/bin/env bash
# tests/unit/record-store-recovery-test.sh — the shared record when its store
# is broken, restored or locked (#2675, ADR-077 §4–§5). Split from
# record-store-test.sh to keep each file under 500 lines (ADR-076).
#
# Why: the store carries every statement of an issue across runs. A store cut
# short, rewritten by hand or written by two writers must never be started
# again, mint an id twice or lose a write; and a change a single call would
# refuse must not get through a batch.
#
# R14 [change] a change's names (kind, by, text, id, to, field) are text, or
#              it is refused, never read as a broken store; a store file that
#              is null or holds two values is broken; restore refuses a sound
#              store and moves each counter past every id the broken file
#              still shows (review round 2 on #2675)
# R15 [change] restore and writes wait for the lock another writer holds
#              (ZBUILD_RECORD_LOCK_WAIT seconds, 30 by default)
# R16 [change] a store gone while its .bak is there is refused, never started
#              again; .bak is kept before the store is replaced, and a write
#              whose .bak cannot be kept writes nothing; a read of a broken
#              store names zb_rec_restore, and one it cannot read says so; .bad
#              is the broken file byte for byte, and an earlier one is kept
#              (review round 2 on #2675)
# R17 [change] a reader during the first write never sees the store as lost;
#              a write whose move fails leaves .bak as the store; ids the
#              library cannot have minted (fractions, 16+ digits) never steer
#              the counters; an empty .bak with no store says to move it
#              aside; stage names may hold `_` (review round 3 on #2675)
# R18 [change] a link, a folder or a second name of the store at <store>.tmp
#              or <store>.bak is refused, never written through; counters
#              past 15 digits or ids written twice make a store broken
#              (review round 4 on #2675)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-store.sh
source "$REPO_ROOT/scripts/lib/record-store.sh"

print_test_header "the shared record: broken stores, restore, the lock (#2675, ADR-077)"
setup_test_env "record-store-recovery"

T="$(cd "$TEST_TEMP_DIR" && pwd)"
S="$T/records.json"
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
_get() { zb_rec_get "$S" "$1" | jq -r "$2"; }   # <id> <jq filter>

_id=""
# ── R14 ──────────────────────────────────────────────────────────────────────
_Q="$T/r14.json"; zb_rec_new_v _id "$_Q" finding lens-a "raised by lens-a"
zb_rec_new_v _id "$_Q" requirement intake "a requirement" '{"source":{"issue_text":"ISS-1","part":"Goal"}}'
_before="$(cat "$_Q")"
for _op in '{"op":"move","id":"FND-1","to":"closed","by":["raiser"]}' \
           '{"op":"field","id":"REQ-1","field":"source","value":{"part":"Z"},"by":["raiser"]}' \
           '{"op":"new","kind":"finding","by":"test","text":["not","text"]}' \
           '{"op":"new","kind":["finding"],"by":"test","text":"x"}' \
           '{"op":"field","id":"REQ-1","field":["source"],"value":1,"by":"intake"}' \
           '{"op":"move","id":["FND-1"],"to":"closed","by":"lens-a"}'; do
    zb_rec_apply "$_Q" "[$_op]" > /dev/null 2> "$T/r14.err"; _rc=$?
    assert_eq "[R14] a change whose names are not text is refused: $_op" "1" "$_rc"
    assert_contains "[R14] …said as a refused change, not a broken store" "$(cat "$T/r14.err")" "change 1:"
done
assert_eq "[R14] and none of them landed" "$_before" "$(cat "$_Q")"
_N="$T/r14n.json"; zb_rec_new_v _id "$_N" finding test "one"; zb_rec_new_v _id "$_N" finding test "two"
printf 'null\n' > "$_N"
zb_rec_new_v _id "$_N" finding test "onto null" 2> "$T/r14n.err"; _rc=$?
assert_eq "[R14] a store file holding null is broken, never started again" "1|" "$_rc|$_id"
assert_contains "[R14] said so" "$(cat "$T/r14n.err")" "is not a record store"
_D="$T/r14d.json"; zb_rec_new_v _id "$_D" finding test "one"
_one="$(cat "$_D")"; printf '%s\n%s\n' "$_one" "$_one" > "$_D"
zb_rec_check "$_D" > /dev/null 2>&1; _rc=$?
assert_eq "[R14] a store holding two values fails the check" "1" "$_rc"
zb_rec_new_v _id "$_D" finding test "onto two values" 2> /dev/null; _rc=$?
assert_eq "[R14] and is not written to" "1" "$_rc"
zb_rec_list "$_D" > /dev/null 2>&1; _rc=$?
assert_eq "[R14] and lists as broken" "2" "$_rc"
_H="$T/r14h.json"; zb_rec_new_v _id "$_H" finding test "one"; zb_rec_new_v _id "$_H" finding test "two"
_sound="$(cat "$_H")"
zb_rec_restore "$_H" 2> "$T/r14h.err"; _rc=$?
assert_eq "[R14] restore refuses a sound store" "1|$_sound" "$_rc|$(cat "$_H")"
assert_contains "[R14] saying there is nothing to restore" "$(cat "$T/r14h.err")" "is sound: nothing to put back"
printf '%s' "${_sound:0:${#_sound}-20}" > "$_H"
zb_rec_restore "$_H"; _rc=$?
zb_rec_new_v _id "$_H" finding test "after the restore"
assert_eq "[R14] after a restore no id the broken file shows is minted again" "0|FND-3" "$_rc|$_id"
printf '1 {"schema":1,"next":{},"records":[]}' > "$_H.bak"; printf 'broken' > "$_H"
zb_rec_restore "$_H" 2> /dev/null; _rc=$?
assert_eq "[R14] a kept store holding two values is not put back" "1|broken" "$_rc|$(cat "$_H")"

# ── R15 ──────────────────────────────────────────────────────────────────────
_L="$T/r15.json"; zb_rec_new_v _id "$_L" finding test "one"
mkfifo "$T/held" "$T/release"
( exec 9>> "$_L.lock"; flock 9; printf 'held\n' > "$T/held"; read -r _ < "$T/release" ) &
_holder=$!
read -r -t 10 _ <> "$T/held"
_sound="$(cat "$_L")"; printf 'broken' > "$_L"
ZBUILD_RECORD_LOCK_WAIT=0 zb_rec_restore "$_L" 2> "$T/r15a.err"; _rc=$?
assert_eq "[R15] restore waits for the lock another writer holds" "1|broken" "$_rc|$(cat "$_L")"
assert_contains "[R15] saying so" "$(cat "$T/r15a.err")" "could not lock"
ZBUILD_RECORD_LOCK_WAIT=0 zb_rec_new_v _id "$T/r15.json" finding test "two" 2> /dev/null; _rc=$?
assert_eq "[R15] and so does a write" "1|broken" "$_rc|$(cat "$_L")"
printf 'go\n' 1<> "$T/release"; wait "$_holder"
zb_rec_restore "$_L"; _rc=$?
assert_eq "[R15] once it is free, restore runs" "0|$_sound" "$_rc|$(cat "$_L")"

# ── R16 ──────────────────────────────────────────────────────────────────────
_G="$T/r16.json"; zb_rec_new_v _id "$_G" finding test "one"; zb_rec_new_v _id "$_G" finding test "two"
_kept="$(cat "$_G.bak")"; mv "$_G" "$T/r16.moved"
zb_rec_new_v _id "$_G" finding test "after the store is gone" 2> "$T/r16a.err"; _rc=$?
assert_eq "[R16] a store gone while its .bak is there is refused" "1|no|$_kept" "$_rc|$([[ -e "$_G" ]] && echo yes || echo no)|$(cat "$_G.bak")"
assert_contains "[R16] naming restore" "$(cat "$T/r16a.err")" "zb_rec_restore $_G"
zb_rec_list "$_G" > "$T/r16g.out" 2> "$T/r16g.err"; _rc=$?
assert_eq "[R16] a read of it is rc 2, never an empty list" "2|" "$_rc|$(cat "$T/r16g.out")"
assert_contains "[R16] naming restore too" "$(cat "$T/r16g.err")" "zb_rec_restore $_G"
zb_rec_restore "$_G"; zb_rec_new_v _id "$_G" finding test "three"
assert_eq "[R16] restore brings it back, and ids go on" "FND-3" "$_id"
_P="$T/r16p.json"; zb_rec_new_v _id "$_P" finding test "one"
_before="$(cat "$_P")"; chmod 000 "$_P.bak"
zb_rec_new_v _id "$_P" finding test "two" 2> "$T/r16b.err"; _rc=$?
chmod 600 "$_P.bak"
assert_eq "[R16] a write whose .bak cannot be kept writes nothing" "1||$_before" "$_rc|$_id|$(cat "$_P")"
assert_contains "[R16] saying so" "$(cat "$T/r16b.err")" "$_P.bak is not writable"
printf 'broken' > "$_P"
zb_rec_list "$_P" > /dev/null 2> "$T/r16c.err"; _rc=$?
assert_eq "[R16] a read of a broken store is rc 2" "2" "$_rc"
assert_contains "[R16] naming restore" "$(cat "$T/r16c.err")" "zb_rec_restore $_P"
zb_rec_restore "$_P"; chmod 000 "$_P"
zb_rec_list "$_P" > /dev/null 2> "$T/r16d.err"; _rc=$?
chmod 600 "$_P"
assert_eq "[R16] a store it cannot read is rc 2" "2" "$_rc"
assert_contains "[R16] saying it cannot be read, not that it is broken" "$(cat "$T/r16d.err")" "cannot read $_P"
_Z="$T/r16z.json"; zb_rec_new_v _id "$_Z" finding test "one"
printf '{"schema":1\0\0\0FND-7 tail' > "$_Z"; cp "$_Z" "$T/r16z.first"
zb_rec_restore "$_Z"
assert_eq "[R16] .bad is the broken file byte for byte" "same" "$(cmp -s "$_Z.bad" "$T/r16z.first" && echo same || echo differs)"
printf 'broken again' > "$_Z"; zb_rec_restore "$_Z"
assert_eq "[R16] and a later restore keeps the earlier one" "same|broken again" \
    "$(cmp -s "$_Z.bad" "$T/r16z.first" && echo same || echo differs)|$(cat "$_Z.bad.2")"

_a=""; _b=""; _c=""
_E="$T/r16e.json"; zb_rec_new_v _id "$_E" issue-text engine "see REQ-9007199254740993 and FND-12"
_s="$(cat "$_E")"; printf '%s' "${_s:0:${#_s}-5}" > "$_E"
zb_rec_restore "$_E"
zb_rec_new_v _a "$_E" requirement intake "a"; zb_rec_new_v _b "$_E" requirement intake "b"
assert_eq "[R16] restore takes ids only where ids are, never a number in a record's text" "REQ-1|REQ-2|FND-1" \
    "$_a|$_b|$(zb_rec_new_v _c "$_E" finding test c; printf '%s' "$_c")"
_W="$T/r16w.json"; zb_rec_new_v _id "$_W" finding test "one"
_s="$(cat "$_W")"; _s="${_s//FND-1/FND-1234567890123456}"; printf '%s' "${_s:0:${#_s}-5}" > "$_W"
zb_rec_restore "$_W"; zb_rec_new_v _id "$_W" finding test "two"
assert_eq "[R16] restore takes no id past 15 digits, even in an id's place" "FND-2" "$_id"
zb_rec_new_v _id "$_E" finding $'by\nOK FND-5' "an author that is not a stage name" 2> "$T/r16f.err"; _rc=$?
assert_eq "[R16] who writes must be a stage name" "1" "$_rc"
assert_contains "[R16] saying so" "$(cat "$T/r16f.err")" "is not a stage name"

# ── R17 ──────────────────────────────────────────────────────────────────────
_rs="$REPO_ROOT/scripts/lib/record-store.sh"; _ms="$T/mvshim"; mkdir -p "$_ms"
printf '#!/bin/bash\nbash -c '"'"'source "$1"; zb_rec_list "$2" > /dev/null 2>&1; printf "%%s\\n" "$?" >> "$3"'"'"' _ "%s" "%s" "%s"\nexec "%s" "$@"\n' \
    "$_rs" "$T/r17.json" "$T/r17.reads" "$(command -v mv)" > "$_ms/mv"; chmod +x "$_ms/mv"
( PATH="$_ms:$PATH"; zb_rec_new_v _x "$T/r17.json" finding test "the first write" ); _rc=$?
assert_eq "[R17] a reader during the first write sees a sound store (rc 0), never a lost one" "0|0" "$_rc|$(cat "$T/r17.reads")"
_F="$T/r17f.json"; zb_rec_new_v _id "$_F" finding test "one"
printf '#!/bin/bash\nexit 1\n' > "$_ms/mv"
( PATH="$_ms:$PATH"; zb_rec_new_v _x "$_F" finding test "a write whose move fails" ) 2> /dev/null; _rc=$?
assert_eq "[R17] a write whose move fails is refused, leaving .bak as the store" "1|$(cat "$_F")" "$_rc|$(cat "$_F.bak")"
( PATH="$_ms:$PATH"; zb_rec_new_v _x "$_F" finding test "a second failed move" ) 2> /dev/null
_tmps=0; for _f in "$_F".*tmp; do [[ -e "$_f" ]] && _tmps=$((_tmps + 1)); done
assert_eq "[R17] failed writes leave at most one temporary file, never one each" "1" "$_tmps"
_O="$T/r17o.json"; zb_rec_new_v _id "$_O" requirement intake "one"
_s="$(cat "$_O")"; printf '%s' "${_s//\"REQ-1\"/\"REQ-9007199254740993\"}" > "$_O"
zb_rec_new_v _a "$_O" requirement intake "a"; zb_rec_new_v _b "$_O" requirement intake "b"
assert_eq "[R17] an id of 16 digits never steers the counter" "REQ-2|REQ-3" "$_a|$_b"
_s="$(cat "$_O")"; printf '%s' "${_s//\"REQ-2\"/\"REQ-1.5\"}" > "$_O"
zb_rec_new_v _a "$_O" requirement intake "c"
assert_eq "[R17] nor a fraction" "REQ-4" "$_a"
_V="$T/r17v.json"; zb_rec_new_v _id "$_V" requirement intake "one"
_s="$(cat "$_V")"; printf '%s' "${_s//\"REQ-1\"/\"REQ-2.5\"}" > "$_V"
zb_rec_new_v _a "$_V" requirement intake "a"
assert_eq "[R17] a fraction above every id never steers the counter" "REQ-2" "$_a"
_s="$(cat "$_V")"; printf '%s' "${_s//\"REQ-2\"/\"REQ-1e5\"}" > "$_V"
zb_rec_new_v _a "$_V" requirement intake "b"
assert_eq "[R17] nor an exponent (REQ-1e5)" "REQ-3" "$_a"
_R="$T/r17r.json"; zb_rec_new_v _id "$_R" finding test "one"
_s="$(cat "$_R")"; _s="${_s//\"FND-1\"/\"FND-5\"}"; printf '%s' "${_s:0:${#_s}-5}" > "$_R"
zb_rec_restore "$_R"; zb_rec_new_v _a "$_R" finding test "after"
assert_eq "[R17] restore moves the counter past an id only the broken file shows" "FND-6" "$_a"
_N2="$T/r17n.json"; zb_rec_new_v _id "$_N2" requirement intake "x" '{"source":{"id":"REQ-999999999999999","issue_text":"ISS-1","part":"Goal"}}'
_s="$(cat "$_N2")"; printf '%s' "${_s:0:${#_s}-5}" > "$_N2"
zb_rec_restore "$_N2"; zb_rec_new_v _a "$_N2" requirement intake "y"
assert_eq "[R17] restore takes no id from inside a record's fields" "REQ-2" "$_a"
_Y="$T/r17y.json"; zb_rec_new_v _id "$_Y" finding test "one"; printf 'garbage' > "$_Y"
ln -s "$T/r17-outside" "$_Y.bad"
zb_rec_restore "$_Y"; _rc=$?
assert_eq "[R17] restore never writes through a link at .bad" "0|no|garbage" \
    "$_rc|$([[ -e "$T/r17-outside" ]] && echo yes || echo no)|$(cat "$_Y.bad.2")"
_K="$T/r17k.json"; : > "$_K.bak"
zb_rec_new_v _id "$_K" finding test "x" 2> "$T/r17k.err"; _rc=$?
assert_eq "[R17] an empty .bak with no store is refused" "1" "$_rc"
assert_contains "[R17] saying to move it aside to start a new store" "$(cat "$T/r17k.err")" "move $_K.bak aside"
zb_rec_new_v _id "$T/r17l.json" finding review_lenses "a lens finding"; _rc=$?
assert_eq "[R17] a stage name may hold _ (review_lenses)" "0|FND-1" "$_rc|$_id"
zb_rec_new_v _id "$T/r17l.json" finding $'raiser\n' "a name with a newline at its end" 2> /dev/null; _rc=$?
assert_eq "[R17] a stage name with a newline at its end is refused" "1" "$_rc"
for _n in Build 'build!' '1build' 'build lens'; do
    zb_rec_new_v _id "$T/r17l.json" finding "$_n" "x" 2> /dev/null; _rc=$?
    assert_eq "[R17] '$_n' is not a stage name" "1" "$_rc"
done

_U="$T/r17u.json"; zb_rec_new_v _id "$_U" finding test "one"
_s="$(cat "$_U")"; printf '%s' "${_s%]\}},\"x\"]}" > "$_U"
zb_rec_list "$_U" > /dev/null 2>&1; _rl=$?
zb_rec_restore "$_U" 2> /dev/null; _rc=$?
assert_eq "[R17] a store with a record that is not an object reads as broken, and restore puts it back" "2|0" "$_rl|$_rc"
printf '{"schema":1,"next":"x","records":[]}' > "$_U"
zb_rec_new_v _id "$_U" finding test "two" 2> "$T/r17u.err"; _rc=$?
assert_contains "[R17] a store whose next is not an object is refused as broken, naming restore" "$(cat "$T/r17u.err")" "zb_rec_restore $_U"
_H2="$T/r17h.json"; zb_rec_new_v _id "$_H2" finding test "one"; printf 'broken' > "$_H2"; chmod 000 "$_H2"
zb_rec_restore "$_H2" 2> "$T/r17h.err"; chmod 600 "$_H2"
assert_contains "[R17] restore says which file it cannot read" "$(cat "$T/r17h.err")" "cannot read $_H2"

# ── R18 ──────────────────────────────────────────────────────────────────────
mkdir -p "$T/r18a" "$T/r18b"
_A="$T/r18a/store.json"; _Bs="$T/r18b/store.json"
zb_rec_new_v _id "$_A" finding test "a-one"; zb_rec_new_v _id "$_Bs" finding test "b-one"
_bwas="$(cat "$_Bs")"; ln -s "$_Bs" "$_A.tmp"
zb_rec_new_v _id "$_A" finding test "a-two" 2> "$T/r18a.err"; _rc=$?
assert_eq "[R18] a link at .tmp is refused, the other store untouched, the store not a link" "1|$_bwas|no" \
    "$_rc|$(cat "$_Bs")|$([[ -L "$_A" ]] && echo yes || echo no)"
assert_contains "[R18] naming .tmp" "$(cat "$T/r18a.err")" "$_A.tmp"
_C="$T/r18c.json"; zb_rec_new_v _id "$_C" finding test "one"; ln "$_C" "$_C.tmp"
zb_rec_new_v _id "$_C" finding test "two" 2> /dev/null; _rc=$?
assert_eq "[R18] a second name of the store at .tmp is refused" "1" "$_rc"
_D2="$T/r18d.json"; zb_rec_new_v _id "$_D2" finding test "one"; _dwas="$(cat "$_Bs")"
mv "$_D2.bak" "$T/r18d.oldbak"; ln -s "$_Bs" "$_D2.bak"
zb_rec_new_v _id "$_D2" finding test "two" 2> /dev/null; _rc=$?
assert_eq "[R18] a link at .bak is refused, never written through" "1|$_dwas" "$_rc|$(cat "$_Bs")"
_Gx="$T/r18g.json"; zb_rec_new_v _id "$_Gx" finding test "one"; printf 'broken' > "$_Gx"
ln -s "$_Bs" "$_Gx.tmp"; _gwas="$(cat "$_Bs")"
zb_rec_restore "$_Gx" 2> /dev/null; _rc=$?
assert_eq "[R18] restore refuses a link at .tmp too" "1|$_gwas" "$_rc|$(cat "$_Bs")"
printf '{"schema":1,"next":{"FND":9007199254740994},"records":[]}' > "$T/r18n.json"
zb_rec_new_v _id "$T/r18n.json" finding test "x" 2> "$T/r18n.err"; _rc=$?
assert_eq "[R18] a counter past 15 digits makes a store broken" "1" "$_rc"
assert_contains "[R18] said so" "$(cat "$T/r18n.err")" "is not a record store"
_Dp="$T/r18p.json"; zb_rec_new_v _id "$_Dp" finding test "one"
_s="$(cat "$_Dp")"; _r="${_s#*\"records\":[}"; _r="${_r%]\}}"; printf '%s' "${_s%]\}},$_r]}" > "$_Dp"
zb_rec_new_v _id "$_Dp" finding test "two" 2> /dev/null; _rc=$?
zb_rec_list "$_Dp" > /dev/null 2>&1; _rl=$?
assert_eq "[R18] a store holding an id twice is broken, not written, read as broken" "1|2" "$_rc|$_rl"

_I="$T/r18i.json"; zb_rec_new_v _id "$_I" finding test "one"; zb_rec_new_v _id "$_I" finding test "two"
_s="$(cat "$_I")"; printf '%s' "${_s/\"id\":\"FND-2\",/}" > "$_I"
zb_rec_list "$_I" > /dev/null 2>&1; _rl=$?
zb_rec_restore "$_I" 2> /dev/null; _rc=$?
assert_eq "[R18] a record without a text id reads as broken, and restore puts the store back" "2|0" "$_rl|$_rc"
_J="$T/r18j.json"; zb_rec_new_v _id "$_J" finding test "one"; printf 'broken' > "$_J"
printf '#!/bin/bash\nexit 1\n' > "$_ms/cp"; chmod +x "$_ms/cp"
( PATH="$_ms:$PATH"; zb_rec_restore "$_J" ) 2> /dev/null; ( PATH="$_ms:$PATH"; zb_rec_restore "$_J" ) 2> /dev/null
_tmps=0; for _f in "$_J".*tmp; do [[ -e "$_f" ]] && _tmps=$((_tmps + 1)); done
assert_eq "[R18] failed restores leave at most one temporary file" "1|broken" "$_tmps|$(cat "$_J")"

_T2="$T/r18t.json"; printf '{"schema":1,"next":{"REQ":999999999999999},"records":[]}' > "$_T2"
zb_rec_new_v _a "$_T2" requirement intake "the last id"; _rc=$?
zb_rec_new_v _b "$_T2" requirement intake "one past it" 2> "$T/r18t.err"; _rb=$?
zb_rec_list "$_T2" > /dev/null 2>&1; _rl=$?
assert_eq "[R18] the last 15-digit id is minted, the next refused, the store still sound" "0|REQ-999999999999999|1|0" "$_rc|$_a|$_rb|$_rl"
assert_contains "[R18] saying the kind's ids are used up" "$(cat "$T/r18t.err")" "REQ ids are used up"
assert_contains "[R18] a broken store's message points to zb_rec_check" "$(cat "$T/r18n.err")" "zb_rec_check $T/r18n.json"

_Hs="$T/r18h.json"; zb_rec_new_v _id "$_Hs" finding test "one"
_s="$(cat "$_Hs")"; printf '%s' "${_s/\"history\":\[*\]\}\]/\"history\":\"SECRET-sk-ABCDEFGHIJ\"\}\]}" > "$_Hs"
zb_rec_move "$_Hs" FND-1 closed test 2> "$T/r18h.err"; _rc=$?
zb_rec_list "$_Hs" > /dev/null 2>&1; _rl=$?
assert_eq "[R18] a record whose history is not a list makes the store broken" "1|2" "$_rc|$_rl"
assert_eq "[R18] and no stored value reaches the message" "no" "$(grep -q SECRET "$T/r18h.err" && echo yes || echo no)"

_Fs="$T/r18fs.json"; zb_rec_new_v _id "$_Fs" requirement intake "one"
jq -c '.records[0].history = false' "$_Fs" > "$T/r18fs.a"; cp "$T/r18fs.a" "$_Fs"
zb_rec_list "$_Fs" > /dev/null 2>&1; _rl=$?
assert_eq "[R18] a history of false makes the store broken" "2" "$_rl"
jq -c '.records[0].fields = false' "$T/r18fs.a" | jq -c '.records[0].history = []' > "$T/r18fs.b" # sigpipe-ok: jq reads all its input
zb_rec_list "$T/r18fs.b" > /dev/null 2>&1; _rl=$?
assert_eq "[R18] fields of false alone make the store broken" "2" "$_rl"
zb_rec_check "$T/r18fs.b" > "$T/r18fs.out" 2>&1
assert_contains "[R18] zb_rec_check names a record whose fields or history has the wrong shape" "$(cat "$T/r18fs.out")" "REQ-1: its fields must be an object and its history a list"

_Dd="$T/r18dd.json"; zb_rec_new_v _id "$_Dd" finding test "one"
_deep="$(jq -cn '[range(100)] | reduce .[] as $i ("x"; [.])')"
zb_rec_new_v _id "$_Dd" finding test "deep" "{\"about\":$_deep}" 2> "$T/r18dd.err"; _rc=$?
zb_rec_list "$_Dd" > /dev/null 2>&1; _rl=$?
assert_eq "[R18] a value nested past 64 levels is refused, the store still sound" "1|0" "$_rc|$_rl"
assert_contains "[R18] saying so" "$(cat "$T/r18dd.err")" "nested more than 64 levels"
zb_rec_new_v _id "$_Dd" design-part design "a part"
zb_rec_field "$_Dd" "$_id" requirements "$_deep" design 2> /dev/null; _rc=$?
assert_eq "[R18] a field set nested past 64 levels too" "1" "$_rc"
jq '(.kinds.requirement.moves[] | select(.to == "rejudge") | .by) = ["intake"]' "$REPO_ROOT/config/records.json" > "$T/r18rules.json"
_Rj="$T/r18rj.json"
_out="$(ZBUILD_RECORD_RULES="$T/r18rules.json" bash -c '
    source "$1"; S="$2"
    zb_rec_new_v a "$S" issue-text engine "## Scope\nA"; zb_rec_new_v b "$S" issue-text engine "## Scope\nB"
    zb_rec_new_v r "$S" requirement intake "x" "{\"source\":{\"issue_text\":\"$a\",\"part\":\"Scope\"}}"
    zb_rec_issue_changed "$S" "$a" "$b" Scope > /dev/null 2>&1
    zb_rec_get "$S" "$r" | jq -r .state' _ "$REPO_ROOT/scripts/lib/record-store.sh" "$_Rj" 2>/dev/null)"
assert_eq "[R18] rejudge on an issue change follows who the rules let make the move" "open" "$_out"

for _c in 1.5 -5; do
    printf '{"schema":1,"next":{"FND":%s},"records":[]}' "$_c" > "$T/r18c.json"
    zb_rec_new_v _id "$T/r18c.json" finding test "x" 2> /dev/null; _rc=$?
    zb_rec_list "$T/r18c.json" > /dev/null 2> "$T/r18c.err"; _rl=$?
    assert_eq "[R18] a counter of $_c makes the store broken: nothing minted, read as broken" "1||2" "$_rc|$_id|$_rl"
    zb_rec_check "$T/r18c.json" > "$T/r18c.out" 2>&1
    assert_contains "[R18] zb_rec_check names a counter of $_c" "$(cat "$T/r18c.out")" "counter FND is not a whole number of at most 10^15"
done
assert_contains "[R18] a read's broken-store message names zb_rec_check too" "$(cat "$T/r18c.err")" "zb_rec_check $T/r18c.json names why"

_Nn="$T/r18nn.json"; zb_rec_new_v _id "$_Nn" finding test "one"
zb_rec_new_v _id "$_Nn" finding test "nan" '{"score":nan}' 2> "$T/r18nn.err"; _rc=$?
zb_rec_field "$_Nn" FND-1 score 'NaN' test 2> /dev/null; _rf=$?
zb_rec_field "$_Nn" FND-1 about '[1, nan]' test 2> /dev/null; _ra=$?
assert_eq "[R18] a value holding NaN is refused, never stored as null" "1|1|1|{}" "$_rc|$_rf|$_ra|$(zb_rec_get "$_Nn" FND-1 | jq -c .fields)"
assert_contains "[R18] saying so" "$(cat "$T/r18nn.err")" "holds a number JSON cannot keep"

_Ks="$T/r18ks.json"; zb_rec_new_v _id "$_Ks" finding test "one"
zb_rec_field "$_Ks" FND-1 about '[{"id":"FND-999999999999999","kind":"x"}]' test 2> "$T/r18ks.err"; _rc=$?
assert_eq "[R18] a field holding an object shaped like a record (id and kind) is refused" "1" "$_rc"
assert_contains "[R18] saying so" "$(cat "$T/r18ks.err")" "holds an object with an id and a kind"
printf garbage >> "$_Ks"; zb_rec_restore "$_Ks"; zb_rec_new_v _a "$_Ks" finding test "after"
assert_eq "[R18] so restore never runs a kind out of ids" "FND-2" "$_a"
printf '{"schema":1,"next":[],"records":[]}' > "$T/r18nx.json"
zb_rec_check "$T/r18nx.json" > "$T/r18nx.out" 2>&1; _rc=$?
assert_eq "[R18] zb_rec_check fails a store whose counters are not an object" "1" "$_rc"
assert_contains "[R18] naming it" "$(cat "$T/r18nx.out")" "the counters (next) must be an object"

_Ck="$T/r18ck.json"; zb_rec_new_v _id "$_Ck" requirement intake "one"
for _bad in '.next = 5' '.records[0].id = 7' '.records += ["x"]' 'del(.records[0].id)'; do
    jq -c "$_bad" "$_Ck" > "$T/r18ck.b"
    zb_rec_check "$T/r18ck.b" > "$T/r18ck.out" 2>&1; _rc=$?
    _o="$(cat "$T/r18ck.out")"
    assert_eq "[R18] zb_rec_check names the fault, never a jq error ($_bad)" "1|no" "$_rc|$([[ "$_o" == *"jq: error"* || "$_o" == *"cannot be matched"* ]] && echo yes || echo no)"
    if [[ "$_bad" == .next* ]]; then
        assert_contains "[R18] …naming the counters ($_bad)" "$_o" "the counters (next) must be an object"
    else
        assert_contains "[R18] …naming the record's shape ($_bad)" "$_o" "its fields must be an object and its history a list, with a text id"
    fi
done

zb_rec_field "$_Nn" FND-1 score 1e1000 test 2> /dev/null; _ri=$?
zb_rec_field "$_Nn" FND-1 about '[-1e1000]' test 2> /dev/null; _rj=$?
assert_eq "[R18] an infinite number is refused too" "1|1" "$_ri|$_rj"
_d64="$(jq -cn '[range(64)] | reduce .[] as $i ("x"; [.])')"; _d65="$(jq -cn '[range(65)] | reduce .[] as $i ("x"; [.])')"
zb_rec_field "$_Nn" FND-1 about "$_d64" test 2> /dev/null; _r64=$?
zb_rec_field "$_Nn" FND-1 about "$_d65" test 2> /dev/null; _r65=$?
assert_eq "[R18] a value 64 levels deep is kept, one of 65 refused" "0|1" "$_r64|$_r65"

_Q2="$T/r18q2.json"; zb_rec_new_v _id "$_Q2" finding test "one"
_big2=""; printf -v _big2 '%*s' 3000 ''; _big2="${_big2// /x}"
( trap '' XFSZ; ulimit -f 2; zb_rec_new_v _x "$_Q2" finding test "$_big2" ) 2> "$T/r18q2.err"; _rc=$?
zb_rec_check "$_Q2.bak" > /dev/null 2>&1; _rb=$?
assert_eq "[R18] a copy cut short by a full disk is put back whole from the store" "1|0|$(cat "$_Q2")" "$_rc|$_rb|$(cat "$_Q2.bak")"
mkdir -p "$T/nojq"
# shellcheck disable=SC2123  # a PATH with no jq on purpose
( PATH="$T/nojq"; zb_rec_list "$_Q2" ) > /dev/null 2> "$T/r18nj.err"; _rc=$?
_o="$(cat "$T/r18nj.err")"
assert_eq "[R18] a read whose jq fails says so, never that the store is broken" "1|no" "$_rc|$([[ "$_o" == *"not a record store"* ]] && echo yes || echo no)"
assert_contains "[R18] naming jq" "$_o" "jq"

_Kd="$T/r18kd.json"; zb_rec_new_v _id "$_Kd" requirement intake "one"
for _bad in 'del(.records[0].kind)' '.records[0].kind = 5'; do
    jq -c "$_bad" "$_Kd" > "$T/r18kd.b"
    zb_rec_list "$T/r18kd.b" > /dev/null 2>&1; _rl=$?
    zb_rec_check "$T/r18kd.b" > "$T/r18kd.out" 2>&1
    assert_eq "[R18] a record whose kind is not text makes the store broken, named ($_bad)" "2|no" \
        "$_rl|$([[ "$(cat "$T/r18kd.out")" == *"jq: error"* ]] && echo yes || echo no)"
done
_Ro="$T/r18ro.json"; zb_rec_new_v _id "$_Ro" finding test "one"; chmod 444 "$_Ro.bak"
zb_rec_new_v _id "$_Ro" finding test "two" 2> "$T/r18ro.err"; _rc=$?; chmod 644 "$_Ro.bak"
assert_eq "[R18] a copy that cannot be opened stays as it was" "1|$(cat "$_Ro")" "$_rc|$(cat "$_Ro.bak")"
assert_eq "[R18] …and is not said to be cut short" "no" "$(grep -q 'is cut short' "$T/r18ro.err" && echo yes || echo no)"

_Rb="$T/r18rb.json"; zb_rec_new_v _id "$_Rb" finding test "$_big2"
( trap '' XFSZ; ulimit -f 2; zb_rec_new_v _x "$_Rb" finding test "two" ) 2> "$T/r18rb.err"; _rc=$?
assert_eq "[R18] when even the rebuild of the copy fails, the write is refused" "1" "$_rc"
assert_contains "[R18] …saying the copy may hold no good store until the next write" "$(cat "$T/r18rb.err")" "it holds no good copy until the next write"

_Ms="$T/r18ms.json"; zb_rec_new_v _id "$_Ms" finding test "one"
chmod 000 "$_Ms"; zb_rec_check "$_Ms" > "$T/r18ms.out" 2>&1; chmod 644 "$_Ms"
assert_contains "[R18] zb_rec_check says it cannot read a store, never that it is broken" "$(cat "$T/r18ms.out")" "cannot read $_Ms"
# shellcheck disable=SC2123  # a PATH with no jq on purpose
( PATH="$T/nojq"; zb_rec_check "$_Ms" ) > "$T/r18ms2.out" 2>&1
_o="$(cat "$T/r18ms2.out")"
assert_eq "[R18] zb_rec_check with no jq says so, never that the store is broken" "yes|no" \
    "$([[ "$_o" == *jq* ]] && echo yes || echo no)|$([[ "$_o" == *"not a record store"* ]] && echo yes || echo no)"
printf 'broken' > "$_Ms"
# shellcheck disable=SC2123  # a PATH with no jq on purpose
mkdir -p "$T/onlyjqgone"; for _b in flock mv cp; do ln -sf "$(command -v "$_b")" "$T/onlyjqgone/$_b"; done
( PATH="$T/onlyjqgone"; zb_rec_restore "$_Ms" ) 2> "$T/r18ms3.err"
assert_eq "[R18] restore with no jq blames jq, not the copy" "no|yes" \
    "$(grep -q 'bak could not be read' "$T/r18ms3.err" && echo yes || echo no)|$(grep -q 'jq' "$T/r18ms3.err" && echo yes || echo no)"
zb_rec_restore "$_Ms"
chmod 444 "$_Ms.bak"
zb_rec_new_v _id "$_Ms" finding test "two" 2> "$T/r18ms4.err"; _rc=$?; chmod 644 "$_Ms.bak"
assert_contains "[R18] a copy that cannot be written is said to be not writable" "$(cat "$T/r18ms4.err")" "$_Ms.bak is not writable"
assert_eq "[R18] …and no recovery is promised that will not come" "1|no" "$_rc|$(grep -q 'until the next write' "$T/r18ms4.err" && echo yes || echo no)"

print_test_results
