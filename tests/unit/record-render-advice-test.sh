#!/usr/bin/env bash
# tests/unit/record-render-advice-test.sh — what a draw or the status line
# says when the store, or its persisted copy, cannot be used (#2676 R6, R7,
# ADR-077 §9); split from record-render-test.sh to keep each under 500 lines
# (ADR-076).
#
# Why: advice an operator follows must work, and must never start a new store
# while the persisted copy holds records — that would mint their ids again.
#
# D42 [change] rc 1 from a read is not called a write; a store gone with no
#             copy while the persisted copy holds records says to copy it back;
#             a message whose seen or seenset entries are of the wrong type is
#             rc 2, naming zb_rec_message (round 6, batch 2)
# D46 [change] the copy-back advice works for a caller under set -e: the line
#             is printed, the draw says why and returns 2 (round 8)
# D47 [change] markdown masks each line on its own: a short value at the end
#             of a line does not swallow the next line
# D51 [change] a folder store with no persisted copy: move it aside, no
#             copy-back, and a caller under set -e goes on (round 9)
# D55 [change] a prompt draw given a sound persisted copy draws as without it;
#             given one that cannot be used (a folder, empty, not a store) it is
#             rc 3 with the records drawn and the copy named, before any missing
#             record is (round 11)
# D61 [change] the status line says a record the persisted copy does not hold
#             as "a new <kind>", shows one it holds, and with no copy given hides
#             every record the store holds; the prompt draw beside an unreadable
#             copy is rc 3 with the record drawn (round 14)
# D62 [change] the status line hides only an id the store holds as a record
#             and the persisted copy does not, as "a new <kind>"; an id in no
#             store is named; an "id" inside a field of the copy is not a record
#             (round 14, batch 2)
# D63 [change] the status line keeps the store's words to 2,000 characters,
#             masked whole before the cut, and last on the line after what to
#             do, so no part of a secret reaches it and the advice survives
# D64 [change] the status line masks again after hiding ids, hides an id behind
#             a capital, with a 5-character code or a digit in its code, and is
#             never cut inside an id (round 15)
# D65 [change] a record the message carries that the store lacks says to make
#             the message from this store (round 15)
# D66 [change] a refusal that quotes "not a record store" stays a refusal in
#             the store's words; an id asked for that the store lacks says to ask
#             only for ids it holds; a caller's nocasematch changes no hiding
#             (round 16)
# D67 [change] simplified (round 16–17): with a persisted copy there, whatever
#             is wrong with the store, every place gives one advice — zb_rec_check
#             the store first and carry on if it is sound; if not, restore it, and
#             if that refuses, copy the persisted copy over once zb_rec_check
#             finds it sound, never starting a new store; a folder
#             is moved aside and an unreadable file made readable first; with no
#             copy, the store's own advice; a gone store beside a copy that holds
#             records or cannot be read is rc 2 in both draws, beside a sound empty
#             copy rc 0; a sound store beside an unusable copy is rc 3; a write's
#             rc 1 on a store it could not use says so with the advice, not the
#             store's words; the caller's nocasematch is given back on every path
# D68 [change] a draw whose jq fails (here the rules file is missing) is rc 2
#             and says the records could not be drawn — never rc 0 with nothing
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-render.sh
source "$REPO_ROOT/scripts/lib/record-render.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"

print_test_header "what a draw says when a store cannot be used (#2676 R6, R7, ADR-077 §9)"
setup_test_env "record-render-advice"

T="$(cd "$TEST_TEMP_DIR" && pwd)"; _ops=""; _probs=""
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
S="$T/records.json"; _id=""
zb_rec_new_v _id "$S" FNLOCK review_lenses $'the lock is not released\non error' \
    '{"severity":"high","about":["RQTIME-1","RQOPEN-1"],"quote":"scripts/a.sh | trap \"flock -u 9\" EXIT","score":3,"proven":true}'
zb_rec_new_v _id "$S" FNDONE review_lenses "an old finding"
zb_rec_move "$S" FNDONE-1 closed review_lenses > /dev/null
zb_rec_new_v _id "$S" RQTIME intake "the run stops at 345 minutes"
zb_rec_move "$S" RQTIME-1 covered test-author > /dev/null; zb_rec_move "$S" RQTIME-1 met issue-acceptance > /dev/null
zb_rec_new_v _id "$S" RQOPEN intake "a requirement with a source" '{"source":{"part":"Goal","line":3}}'

# ── D42 ──────────────────────────────────────────────────────────────────────
_m42="$(zb_rec_get "$S" FNZZZZ-9 2>&1)"; _r42=$?
_l42="$(zb_rec_status_line "$_r42" "$S" review "$_m42")"
assert_eq "[D42] rc 1 from a read is not called a write (an id in no store is named as written, round 14)" "1|no|yes" \
    "$_r42|$([[ "$_l42" == *write* ]] && echo yes || echo no)|$([[ "$_l42" == "review: the record store did not carry out the call: "*"FNZZZZ-9"* ]] && echo yes || echo no)"
cp "$S" "$T/g42.keep"
zb_rec_render_people "$T/g42.json" "$T/g42.keep" terminal > /dev/null 2> "$T/g42.err"; _rc=$?
assert_eq "[D42] a store gone with no copy while the persisted copy holds records: copy it back" "2|yes" \
    "$_rc|$(grep -q "copy $T/g42.keep to $T/g42.json" "$T/g42.err" && echo yes || echo no)"
for _bad in '{"carries":["FNLOCK-1"],"seen":{"FNLOCK-1":"open"},"seenset":{"FNLOCK-1":"quoteseverity"}}' '{"carries":["FNLOCK-1"],"seenset":{"FNLOCK-1":5}}' '{"carries":["FNLOCK-1"],"seen":{"FNLOCK-1":3}}'; do
    _o="$(zb_rec_render_prompt "$S" "$_bad" 2> "$T/d42.err")"; _rc=$?
    assert_eq "[D42] a message with an entry of the wrong type ($_bad): rc 2, zb_rec_message named" "2||yes" \
        "$_rc|$_o|$(grep -q zb_rec_message "$T/d42.err" && echo yes || echo no)"
done

# ── D46 ──────────────────────────────────────────────────────────────────────
_K46="$T/k46.keep"; cp "$S" "$_K46"
( set -euo pipefail; zb_rec_status_line 2 "$T/g46.json" build "gone" "$_K46" > "$T/d46.out"; echo after >> "$T/d46.out" )
assert_eq "[D46] the status line under set -e: printed, the caller goes on" "yes|yes" \
    "$(grep -q "copy $_K46 to $T/g46.json" "$T/d46.out" && echo yes || echo no)|$(grep -q '^after$' "$T/d46.out" && echo yes || echo no)"
( set -euo pipefail; zb_rec_render_people "$T/g46.json" "$_K46" terminal > /dev/null 2> "$T/d46.err" ); _rc=$?
assert_eq "[D46] a draw under set -e: rc 2, the copy-back advice said" "2|yes" "$_rc|$(grep -q "copy $_K46 to $T/g46.json" "$T/d46.err" && echo yes || echo no)"
printf '{"bad":1}' > "$T/b46.json"
( set -euo pipefail; zb_rec_render_prompt "$T/b46.json" "$(zb_rec_message "$S" engine x FNLOCK-1 "")" > /dev/null 2> "$T/d46m.err" ); _rc=$?
assert_eq "[D46] a prompt draw under set -e: rc 2, said why" "2|yes" "$_rc|$(grep -q 'cannot be read' "$T/d46m.err" && echo yes || echo no)"

# ── D47 ──────────────────────────────────────────────────────────────────────
_B="$T/br.json"; zb_rec_new_v _id "$_B" FNBRKS lens $'set token=\n**** the retry loop never ends'
_o="$(zb_rec_render_people "$_B" "$_B" markdown)"
assert_eq "[D47] a short value at a line end does not swallow the next line" "yes" "$([[ "$_o" == *'token= <br> \*\*\*\* the retry loop never ends'* ]] && echo yes || echo no)"

# ── D51 ──────────────────────────────────────────────────────────────────────
mkdir "$T/f51.json"
( set -euo pipefail; zb_rec_status_line 2 "$T/f51.json" build > "$T/d51.out"; echo after >> "$T/d51.out" )
assert_eq "[D51] a folder store with no persisted copy: move it aside, no copy-back, the set -e caller goes on" "yes|no|yes" \
    "$(grep -q "$T/f51.json is a folder: move it aside" "$T/d51.out" && echo yes || echo no)|$(grep -q 'copy ' "$T/d51.out" && echo yes || echo no)|$(grep -q '^after$' "$T/d51.out" && echo yes || echo no)"

# ── D55 ──────────────────────────────────────────────────────────────────────
_m55="$(zb_rec_message "$S" engine build FNLOCK-1 "")"
_o="$(zb_rec_render_prompt "$S" "$_m55" "$S" 2> "$T/d55.err")"; _rc=$?
assert_eq "[D55] a sound store and a sound persisted copy: rc 0, drawn, nothing said" "0|yes|" \
    "$_rc|$([[ "$_o" == "FNLOCK-1: open — the lock"* ]] && echo yes || echo no)|$(cat "$T/d55.err")"
mkdir "$T/f55.keep"; : > "$T/e55.keep"; printf '{"records":[1]}' > "$T/n55.keep"
for _k in f55 e55 n55; do
    _o="$(zb_rec_render_prompt "$S" "$_m55" "$T/$_k.keep" 2> "$T/d55$_k.err")"; _rc=$?
    assert_eq "[D55] a persisted copy that cannot be used ($_k): rc 3, the record drawn, the copy named" "3|yes|yes" \
        "$_rc|$([[ "$_o" == "FNLOCK-1: open"* ]] && echo yes || echo no)|$(grep -q "$T/$_k.keep" "$T/d55$_k.err" && echo yes || echo no)"
done

# ── D61 ──────────────────────────────────────────────────────────────────────
_S61="$T/s61.json"; _K61="$T/k61.keep"
zb_rec_new_v _id "$_S61" CHOLDX build "an old change"; cp "$_S61" "$_K61"
zb_rec_new_v _id "$_S61" CHNEWX build "a change made this run"
_msg61="$(zb_rec_move "$_S61" CHNEWX-1 wrong test 2>&1)"; _r61=$?
_msg61b="$(zb_rec_move "$_S61" CHOLDX-1 wrong test 2>&1)"
_l61="$(zb_rec_status_line "$_r61" "$_S61" test "$_msg61" "$_K61")"
_l61b="$(zb_rec_status_line 1 "$_S61" test "$_msg61b" "$_K61")"
_l61c="$(zb_rec_status_line 1 "$_S61" test "$_msg61b")"
assert_eq "[D61] the status line hides an id the persisted copy does not hold; shows one it holds; hides all with no copy given" "1|no|yes|yes|no" \
    "$_r61|$([[ "$_l61" == *CHNEWX* ]] && echo yes || echo no)|$([[ "$_l61" == *"a new change"* ]] && echo yes || echo no)|$([[ "$_l61b" == *CHOLDX-1* ]] && echo yes || echo no)|$([[ "$_l61c" == *CHOLDX* ]] && echo yes || echo no)"
_m61="$(zb_rec_message "$S" engine build FNLOCK-1 "")"
cp "$S" "$T/u61.keep"; chmod 000 "$T/u61.keep"
if [[ ! -r "$T/u61.keep" ]]; then
    _o="$(zb_rec_render_prompt "$S" "$_m61" "$T/u61.keep" 2> /dev/null)"; _rc=$?
    assert_eq "[D61] the prompt draw beside an unreadable copy: rc 3, the record drawn" "3|yes" "$_rc|$([[ "$_o" == "FNLOCK-1: open"* ]] && echo yes || echo no)"
fi
chmod 600 "$T/u61.keep"

# ── D62 ──────────────────────────────────────────────────────────────────────
_S62="$T/s62.json"; _K62="$T/k62.keep"
zb_rec_new_v _id "$_S62" RQFSTG intake "first" '{"source":{"id":"RQFSTG-2"}}'; cp "$_S62" "$_K62"
zb_rec_new_v _id "$_S62" RQFSTG intake "second"
zb_rec_new_v _id "$_S62" RQFSTG intake "third"
_w62a="$(zb_rec_move "$_S62" RQFSTG-2 met build 2>&1)"
_w62b="$(zb_rec_move "$_S62" RQFSTG-3 met build 2>&1)"
_w62c="$(zb_rec_get "$_S62" RQTYPO-9 2>&1)"
_l62="$(zb_rec_status_line 1 "$_S62" build "$_w62a; $_w62b; $_w62c" "$_K62")"
assert_eq "[D62] only ids the store holds and the copy does not are hidden, by kind; an id in no store is named; a field's id is not a record" "no|no|yes|yes" \
    "$([[ "$_l62" == *RQFSTG-2* ]] && echo yes || echo no)|$([[ "$_l62" == *RQFSTG-3* ]] && echo yes || echo no)|$([[ "$_l62" == *"a new requirement"* ]] && echo yes || echo no)|$([[ "$_l62" == *RQTYPO-9* ]] && echo yes || echo no)"

# ── D63 ──────────────────────────────────────────────────────────────────────
_long63=""; _w63="$(zb_rec_move "$_S62" RQFSTG-1 met build 2>&1)"
while (( ${#_long63} < 5000 )); do _long63+="$_w63; "; done
_l63="$(zb_rec_status_line 1 "$_S62" build "$_long63" "$_K62")"
_said63="${_l63#*carry out the call: }"
assert_eq "[D63] the store's words are cut to 2,000 characters on the status line, never inside an id" "yes|yes" \
    "$( (( ${#_said63} <= 2000 && ${#_said63} >= 1980 )) && echo yes || echo no)|$([[ "$_said63" =~ [A-Z0-9-]$ && "$_said63" != *RQFSTG-1 ]] && echo no || echo yes)"

# ── D64 ──────────────────────────────────────────────────────────────────────
_S64="$T/s64.json"; _K64="$T/k64.keep"
zb_rec_new_v _id "$_S64" RQABC intake "kept"; cp "$_S64" "$_K64"
for _i in 2 3 4 5 6 7 8 9 10 11 12; do zb_rec_new_v _id "$_S64" RQABC intake "new $_i"; done
zb_rec_new_v _id "$_S64" RQUTF8 intake "a digit in the code"
zb_rec_new_v _id "$_S64" TSLOCK test-author "a test"
_l64="$(zb_rec_status_line 1 "$_S64" build "$(zb_rec_get "$_S64" TSLOCK-1oken=abcdefgh12345 2>&1); $(zb_rec_get "$_S64" XRQABC-2 2>&1); $(zb_rec_move "$_S64" RQABC-3 met build 2>&1); $(zb_rec_move "$_S64" RQUTF8-1 met build 2>&1)" "$_K64")"
assert_eq "[D64] the status line: masked again after an id is hidden; a capital before a 5-character code; a 5-character code; a digit in the code" "clean|no|no|no|yes" \
    "$(zbuild_scan_secret_content "$_l64" > /dev/null && echo flagged || echo clean)|$([[ "$_l64" == *RQABC-2* ]] && echo yes || echo no)|$([[ "$_l64" == *RQABC-3* ]] && echo yes || echo no)|$([[ "$_l64" == *RQUTF8-1* ]] && echo yes || echo no)|$([[ "$_l64" == *"Xa new requirement"* ]] && echo yes || echo no)"
_w64="$(zb_rec_move "$_S64" RQABC-1 met build 2>&1)"; _f64=""
while (( ${#_f64} < 2400 )); do _f64+="$_w64; "; done
_tail64="$(zb_rec_move "$_S64" RQABC-12 met build 2>&1)"; _bad64=""
for ((_n = 2170; _n <= 2185; _n++)); do
    _l="$(zb_rec_status_line 1 "$_S64" build "${_f64:0:$_n} $_tail64" "$_K64")"
    [[ "$_l" == *RQABC-12* || "$_l" =~ RQABC-1?$ ]] && _bad64+="$_n "
done
assert_eq "[D64] a cut never leaves part of a hidden id (RQABC-12 cut to RQABC-1)" "" "$_bad64"

# ── D65 ──────────────────────────────────────────────────────────────────────
_idm=""; cp "$S" "$T/more65.json"; zb_rec_new_v _idm "$T/more65.json" FNMORX lens "only in the copy"
zb_rec_render_prompt "$S" "$(zb_rec_message "$T/more65.json" engine x "$_idm" "")" > /dev/null 2> "$T/mi65.err"; _rc=$?
assert_eq "[D65] a carried record the store lacks: rc 2, make the message from this store" "2|yes" "$_rc|$(grep -q "zb_rec_message" "$T/mi65.err" && echo yes || echo no)"

# ── D66 ──────────────────────────────────────────────────────────────────────
_S66="$T/s66.json"; _K66="$T/k66.keep"
zb_rec_new_v _id "$_S66" RQFSTG intake "first"; cp "$_S66" "$_K66"
zb_rec_new_v _id "$_S66" RQFSTG intake "second"
_w66="$(zb_rec_field "$_S66" RQFSTG-1 "not a record store" '"x"' intake 2>&1)"; _r66=$?
_l66="$(zb_rec_status_line "$_r66" "$_S66" intake "$_w66" "$_K66")"
assert_eq "[D66] a refusal quoting 'not a record store': said as a refusal, in the store's words, no restore advice" "1|yes|no" \
    "$_r66|$([[ "$_l66" == *"did not carry out the call: a requirement has no field"* ]] && echo yes || echo no)|$([[ "$_l66" == *zb_rec_restore* ]] && echo yes || echo no)"
zb_rec_render_people "$S" "$S" terminal FNZZZZ-9 > /dev/null 2> "$T/d66.err"
assert_eq "[D66] an id asked for that the store lacks: ask only for ids it holds" "yes" "$(grep -q 'ask only for ids this store holds' "$T/d66.err" && echo yes || echo no)"
shopt -s nocasematch
_l66c="$(zb_rec_status_line 1 "$_S66" build "no move for rqfstg-2" "$_K66")"
_many66="no move for rqfstg-2"; for _i in 1 2 3 4 5 6 7 8 9; do _many66+=" RQFSTG-1"; done
_l66d="$(zb_rec_status_line 1 "$_S66" build "$_many66" "$_K66")"
shopt -u nocasematch
assert_eq "[D66] a caller's nocasematch: a lowercase look-alike is named the same on both lookup paths" "yes|yes" \
    "$([[ "$_l66c" == *rqfstg-2* ]] && echo yes || echo no)|$([[ "$_l66d" == *rqfstg-2* ]] && echo yes || echo no)"

# ── D67 ──────────────────────────────────────────────────────────────────────
# Every store state against every persisted-copy state, made with the store's
# own calls; stores: gone, gone beside a kept copy, empty, broken, a folder.
_D="$T/d67"; mkdir "$_D"; _bad67=""
cp "$S" "$_D/rec.keep"; : > "$_D/empty.keep"; mkdir "$_D/dir.keep"; printf '{"records":[1]}' > "$_D/odd.keep"
zb_rec_apply "$_D/none.keep" '[]' engine > /dev/null
_m67="$(zb_rec_message "$S" engine build "" "")"
_sts="gone goneb empty broken folder"
: > "$_D/probe"; chmod 000 "$_D/probe"; [[ -r "$_D/probe" ]] || _sts+=" unread"; chmod 600 "$_D/probe"
for _st in $_sts; do
    for _pk in rec empty dir odd absent; do
        _s="$_D/$_st.$_pk.json"; _p="$_D/$_pk.keep"
        case "$_st" in
            goneb) cp "$S" "$_s.bak" ;;
            empty) : > "$_s" ;;
            broken) printf '{bad' > "$_s" ;;
            folder) mkdir "$_s" ;;
            unread) cp "$S" "$_s"; chmod 000 "$_s" ;;
        esac
        _l2="$(zb_rec_status_line 2 "$_s" build "" "$_p")"
        zb_rec_render_people "$_s" "$_p" terminal > /dev/null 2> "$_D/pp.err"; _rp=$?
        zb_rec_render_prompt "$_s" "$_m67" "$_p" > /dev/null 2> "$_D/pm.err"; _rm=$?
        # A write after the draws: one that fails (rc 1) is said with the advice;
        # one that succeeds (a gone store with no copy kept) has no line to say.
        _l1="$_l2"; _w1="$(zb_rec_new_v _id "$_s" RQFSTG intake "x" 2>&1)" || {
            shopt -s nocasematch
            _l1="$(zb_rec_status_line 1 "$_s" build "$_w1" "$_p"; shopt -q nocasematch || echo NOCASE-LOST)"
            shopt -u nocasematch
        }
        [[ "$_l1" == *NOCASE-LOST* ]] && _bad67+="$_st/$_pk:nocase "
        if [[ "$_pk" == absent ]]; then
            [[ "$_l2" == *"never starting a new store"* ]] && _bad67+="$_st/$_pk:status2 "
        else
            for _said in "$_l2" "$_l1" "$(cat "$_D/pp.err")" "$(cat "$_D/pm.err")"; do
                [[ "$_said" == *"zb_rec_check $_s first: if it is sound, carry on; if not, zb_rec_restore $_s"* && "$_said" == *"never starting a new store"* && "$_said" == *"zb_rec_check $_p"* && "$_said" != *"to start a new store"* ]] || { _bad67+="$_st/$_pk:advice "; break; }
            done
            (( _rp == 2 && _rm == 2 )) || _bad67+="$_st/$_pk:rc$_rp/$_rm "
            [[ "$_l2" == *"is broken (record-store rc 2)"* ]] || _bad67+="$_st/$_pk:rc2-wording "
            [[ "$_st" == unread && "$_l2" != *"make $_s readable, then"* ]] && _bad67+="$_st/$_pk:readable "
        fi
    done
done
assert_eq "[D67] with a persisted copy there, one advice everywhere, never a new store; with none, the store's own" "" "$_bad67"
zb_rec_render_people "$_D/first.json" "$_D/none.keep" terminal > /dev/null 2>&1; _rp=$?
zb_rec_render_prompt "$_D/first.json" "$_m67" "$_D/none.keep" > /dev/null 2>&1; _rm=$?
assert_eq "[D67] a gone store beside a sound empty copy: a first run, rc 0 in both draws" "0|0" "$_rp|$_rm"
_bad67b=""
for _pk in empty dir odd; do
    zb_rec_render_people "$S" "$_D/$_pk.keep" terminal > /dev/null 2> "$_D/sp.err"; _rp=$?
    zb_rec_render_prompt "$S" "$_m67" "$_D/$_pk.keep" > /dev/null 2> "$_D/sm.err"; _rm=$?
    if (( _rp == 3 && _rm == 3 )) && grep -q "zb_rec_check $_D/$_pk.keep" "$_D/sp.err" && grep -q "zb_rec_check $_D/$_pk.keep" "$_D/sm.err"; then :; else _bad67b+="$_pk "; fi
done
assert_eq "[D67] a sound store beside a persisted copy that cannot be used: rc 3 in both draws, zb_rec_check named" "" "$_bad67b"
cp "$S" "$_D/unr.keep"; chmod 000 "$_D/unr.keep"
if [[ ! -r "$_D/unr.keep" ]]; then
    zb_rec_render_people "$_D/goneu.json" "$_D/unr.keep" terminal > /dev/null 2> "$_D/gu.err"; _rp=$?
    zb_rec_render_prompt "$_D/goneu.json" "$_m67" "$_D/unr.keep" > /dev/null 2> "$_D/gum.err"; _rg=$?
    zb_rec_render_prompt "$S" "$_m67" "$_D/unr.keep" > /dev/null 2>&1; _rm=$?
    assert_eq "[D67] a persisted copy not readable: a gone store is rc 2 with the advice in both draws; beside a sound store rc 3" "2|2|yes|yes|3" \
        "$_rp|$_rg|$(grep -q 'never starting a new store' "$_D/gu.err" && echo yes || echo no)|$(grep -q 'never starting a new store' "$_D/gum.err" && echo yes || echo no)|$_rm"
fi
chmod 600 "$_D/unr.keep"

# A store's words with "start a new store" in them never reach the rc 1 line
# beside a persisted copy, so no cut can join a secret or an id.
_S67="$_D/rt.json"; zb_rec_new_v _id "$_S67" RQFSTG intake "first"
zb_rec_apply "$_D/rt.keep" '[]' engine > /dev/null; : > "$_D/rtg.json.bak"
_wrt="$(zb_rec_new_v _id "$_D/rtg.json" RQFSTG intake "x" 2>&1)"
_lrt="$(zb_rec_status_line 1 "$_D/rtg.json" build "$_wrt quoted: tok: move a to start a new storeen=abcdefgh12345 RQ(move b to start a new storeFSTG-1" "$_D/rt.keep")"
assert_eq "[D67] the rc 1 line beside a persisted copy carries no store words: nothing a cut could join" "clean|no|yes" \
    "$(zbuild_scan_secret_content "$_lrt" > /dev/null && echo flagged || echo clean)|$([[ "$_lrt" == *quoted* ]] && echo yes || echo no)|$([[ "$_lrt" == *"could not be used"* ]] && echo yes || echo no)"

# A run's first write (no store yet, no copy kept) that is refused keeps the
# store's own reason: a store not there yet is new, not broken.
zb_rec_apply "$_D/fw.keep" '[]' engine > /dev/null
_wfw="$(zb_rec_new_v _id "$_D/fw.json" RQFSTG design "x" 2>&1)"; _rfw=$?
_lfw="$(zb_rec_status_line "$_rfw" "$_D/fw.json" design "$_wfw" "$_D/fw.keep")"
assert_eq "[D67] a first write refused: the store's reason, never the repair advice" "1|yes|no" \
    "$_rfw|$([[ "$_lfw" == *"did not carry out the call: design may not create a requirement"* ]] && echo yes || echo no)|$([[ "$_lfw" == *"could not be used"* ]] && echo yes || echo no)"

# A long message is masked whole before any cut: padding that is removed
# later must not leave part of a secret at the end of the line.
_pad=""; while (( ${#_pad} < 2000 )); do _pad+="no move for x; "; done; _pad="${_pad:0:1975}"
_tok="ghp_aBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789"
_lpad="$(zb_rec_status_line 1 "$_D/nopad.json" build "${_pad}text $_tok trailing")"
assert_eq "[D63] a long message never leaves part of a secret on the line (the token across the cut)" "no" "$([[ "$_lpad" == *ghp_aBcD* ]] && echo yes || echo no)"
# The rc 2 line gives its advice before the store's words: a message ending in
# a keyword must neither spell a credential with the advice nor hide it.
mkdir "$_D/kwdir.json"
_lkw="$(zb_rec_status_line 2 "$_D/kw.json" build "record-store: could not read the field token")"
_lkd="$(zb_rec_status_line 2 "$_D/kwdir.json" build "record-store: the token")"
assert_eq "[D63] an rc 2 line ending its store words in a keyword holds nothing the scan flags, and still says what to do" "clean|clean|yes|yes" \
    "$(zbuild_scan_secret_content "$_lkw" > /dev/null && echo flagged || echo clean)|$(zbuild_scan_secret_content "$_lkd" > /dev/null && echo flagged || echo clean)|$([[ "$_lkw" == *"zb_rec_check $_D/kw.json names why"* ]] && echo yes || echo no)|$([[ "$_lkd" == *"$_D/kwdir.json is a folder: move it aside"* ]] && echo yes || echo no)"
assert_eq "[D63] the rc 2 line ends with the store's words" "yes" "$([[ "$_lkw" == *": zb_rec_check "*" (the store said: could not read the field token)" ]] && echo yes || echo no)"

# ── D68 ──────────────────────────────────────────────────────────────────────
_J="$T/j68.json"; zb_rec_new_v _id "$_J" FNJQFL lens "drawn only when jq runs"
_jm="$(zb_rec_message "$_J" engine build "FNJQFL-1" "")"
_j1="$( (_ZB_REC_RULES="$T/no-rules.json"; zb_rec_render_prompt "$_J" "$_jm" 2> "$T/j68a.err"; echo "rc=$?") )"
_j2="$( (_ZB_REC_RULES="$T/no-rules.json"; zb_rec_render_people "$_J" "$_J" terminal 2> "$T/j68b.err"; echo "rc=$?") )"
assert_eq "[D68] a draw whose jq fails is rc 2 and says so, in both draws" "rc=2|yes|rc=2|yes" \
    "$_j1|$(grep -q 'could not be drawn' "$T/j68a.err" && echo yes || echo no)|$_j2|$(grep -q 'could not be drawn' "$T/j68b.err" && echo yes || echo no)"

print_test_results
