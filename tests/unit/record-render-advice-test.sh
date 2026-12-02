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
# D48 [change] a persisted copy with no records gets the store's own advice,
#             not copy-back
# D49 [change] a store that is a folder while the persisted copy holds
#             records: move it aside, then copy the persisted copy back
#             (round 8, batch 2)
# D51 [change] a folder store with no persisted copy: move it aside, no
#             copy-back, and a caller under set -e goes on (round 9)
# D54 [change] a prompt draw given the persisted copy gives the same advice as
#             a people draw; a persisted copy that may not be sound is never
#             copied back unchecked (round 9, batch 2; rounds 10–11)
# D55 [change] a prompt draw given a sound persisted copy draws as without it;
#             given one that cannot be used (a folder, empty, not a store) it is
#             rc 3 with the records drawn and the copy named, before any missing
#             record is (round 11)
# D56 [change] a persisted copy there but not readable: make it readable
#             first, never start a new store; a gone store beside one says so
#             (round 11, batch 2)
# D57 [change] the people draw too: a gone store beside a persisted copy not
#             readable is rc 2 saying so; a folder store beside one: move it
#             aside, then make the copy readable (round 12)
# D58 [change] a store gone beside a persisted copy there but not a store is
#             rc 2 in both draws, naming zb_rec_check, never drawn as a new store;
#             a sound store beside a copy not a store, or not readable, is rc 3
#             saying what to do (round 12, batch 2)
# D59 [change] what each message says to do: a gone store beside a copy cut
#             after an id: copy it back once checked, never a new store; a sound
#             store beside an unusable copy, in both draws: move a folder aside,
#             make a file readable, zb_rec_check names why (round 13)
# D60 [change] a store gone beside a persisted copy that is empty or a folder
#             is rc 2 in both draws, saying the store is gone and that a new store
#             would mint its ids again; an empty copy beside a sound store names
#             zb_rec_check (round 13, batch 2)
# D61 [change] round 14: the status line hides an id the persisted copy does
#             not hold (every id the store holds, when none is given); a persisted copy empty or a
#             folder never leaves "start a new store" as the advice; the prompt
#             draw: rc 3 beside an unreadable copy, zb_rec_check for an empty
#             one; a folder store with a good copy kept: move it aside only; a
#             gone store names its copy's kind
# D62 [change] the status line hides only an id the store holds as a record
#             and the persisted copy does not, as "a new <kind>"; an id in no
#             store is named; an "id" inside a field of the copy is not a record
#             (round 14, batch 2)
# D63 [change] the status line keeps the store's words to 2,000 characters,
#             one status line, however long the message (round 14, perf)
# D64 [change] round 15: the status line masks again after hiding ids, hides
#             an id behind a capital, with a 5-character code or a digit in its
#             code, and is never cut inside an id; a folder store beside an empty
#             copy is told to find the last good copy; the prompt draw names a
#             gone store's copy as a folder
# D65 [change] round 15, batch 2: a write's rc 1 on a store that cannot be
#             used, with the persisted copy given, gets the persisted-copy advice,
#             never "start a new store"; a backup kept beside it is restored, and
#             if that is refused the persisted copy is next; a record the message
#             carries that the store lacks says to make the message from this
#             store
# D66 [change] round 16: a refusal that quotes "not a record store" from a
#             model is a refusal, said in the store's words; a write's rc 1 on a
#             store it could not use keeps the store's reason, without its "start
#             a new store"; an id asked for that the store lacks says to ask only
#             for ids it holds; a caller's nocasematch does not change which ids
#             are hidden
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
_B="$T/br.json"; zb_rec_new_v _id "$_B" FNBRKS lens $'set token=abc\nthe retry loop never ends'
_o="$(zb_rec_render_people "$_B" "$_B" markdown)"
assert_eq "[D47] a short value at a line end does not swallow the next line" "yes" "$([[ "$_o" == *" <br> the retry loop never ends"* ]] && echo yes || echo no)"

# ── D48 ──────────────────────────────────────────────────────────────────────
zb_rec_apply "$T/none48.keep" '[]' engine > /dev/null
printf '{"bad":1}' > "$T/b48.json"
_l48="$(zb_rec_status_line 2 "$T/b48.json" build "" "$T/none48.keep")"
zb_rec_render_people "$T/b48.json" "$T/none48.keep" terminal > /dev/null 2> "$T/b48.err"
assert_eq "[D48] a persisted copy with no records: the store's own advice, not copy-back" "no|no|yes" \
    "$([[ "$_l48" == *"copy "* ]] && echo yes || echo no)|$(grep -q 'copy ' "$T/b48.err" && echo yes || echo no)|$(grep -q "move $T/b48.json aside" "$T/b48.err" && echo yes || echo no)"

# ── D49 ──────────────────────────────────────────────────────────────────────
mkdir "$T/f49.json"; _K49="$T/k49.keep"; cp "$S" "$_K49"
zb_rec_render_people "$T/f49.json" "$_K49" terminal > /dev/null 2> "$T/f49.err"; _rc=$?
_l49="$(zb_rec_status_line 2 "$T/f49.json" build "" "$_K49")"
assert_eq "[D49] a folder store while the persisted copy holds records: move it aside, then copy it back" "2|yes|yes" \
    "$_rc|$(grep -q "move it aside, then copy $_K49 to $T/f49.json" "$T/f49.err" && echo yes || echo no)|$([[ "$_l49" == *"move it aside, then copy $_K49 to $T/f49.json"* ]] && echo yes || echo no)"

# ── D51 ──────────────────────────────────────────────────────────────────────
mkdir "$T/f51.json"
( set -euo pipefail; zb_rec_status_line 2 "$T/f51.json" build > "$T/d51.out"; echo after >> "$T/d51.out" )
assert_eq "[D51] a folder store with no persisted copy: move it aside, no copy-back, the set -e caller goes on" "yes|no|yes" \
    "$(grep -q "$T/f51.json is a folder: move it aside" "$T/d51.out" && echo yes || echo no)|$(grep -q 'copy ' "$T/d51.out" && echo yes || echo no)|$(grep -q '^after$' "$T/d51.out" && echo yes || echo no)"

# ── D54 ──────────────────────────────────────────────────────────────────────
_K54="$T/k54.keep"; cp "$S" "$_K54"
printf 'garbage' > "$T/b54.json"
_m54="$(zb_rec_message "$S" engine build "" "")"
zb_rec_render_prompt "$T/b54.json" "$_m54" "$_K54" > /dev/null 2> "$T/b54.err"; _rc=$?
assert_eq "[D54] a prompt draw given the persisted copy: copy it back once checked, never start a new store" "2|yes|no" \
    "$_rc|$(grep -q "copy $_K54 to $T/b54.json once zb_rec_check $_K54 finds it sound" "$T/b54.err" && echo yes || echo no)|$(grep -q 'start a new store' "$T/b54.err" && echo yes || echo no)"
# A copy cut just after an id, and one cut where a record closes (it ends in
# "}" yet does not parse), and one that parses but is not a store: no advice
# ever sends anyone to copy one back unchecked.
_full="$(< "$S")"; _pre="${_full%%\"id\"*}"; printf '%s' "${_full:0:${#_pre}+20}" > "$T/cut54.keep"
_rec1="${_full#*\"records\":[}"; _rec1="${_rec1%%\},\{\"id\"*}"; printf '%s' "${_full%%\"records\":\[*}\"records\":[$_rec1}" > "$T/cutb54.keep"
printf '{"records":[{"id":"x"}]}' > "$T/odd54b.keep"
assert_eq "[D54] the cut copies name an id; the second ends in } and does not parse" "yes|yes|no" \
    "$(grep -q '"id"' "$T/cut54.keep" && echo yes || echo no)|$([[ "$(< "$T/cutb54.keep")" == *'}' ]] && echo yes || echo no)|$(jq -e . "$T/cutb54.keep" > /dev/null 2>&1 && echo yes || echo no)"
for _k in cut54 cutb54 odd54b; do
    zb_rec_render_people "$T/b54.json" "$T/$_k.keep" terminal > /dev/null 2> "$T/c54.err"
    _l54="$(zb_rec_status_line 2 "$T/b54.json" build "" "$T/$_k.keep")"
    _bad=""
    for _said in "$(cat "$T/c54.err")" "$_l54"; do
        [[ "$_said" == *"copy $T/$_k.keep"* && "$_said" != *"once zb_rec_check $T/$_k.keep finds it sound"* ]] && _bad=yes
    done
    assert_eq "[D54] a persisted copy that may not be sound ($_k): never copied back unchecked" "" "$_bad"
done
_m54g="$(zb_rec_message "$S" engine build "" "")"
zb_rec_render_prompt "$T/gone54.json" "$_m54g" "$T/cutb54.keep" > /dev/null 2>&1; _rp=$?
zb_rec_render_people "$T/gone54.json" "$T/cutb54.keep" terminal > /dev/null 2>&1; _rq=$?
assert_eq "[D54] a gone store beside a copy that does not parse: the prompt and people draws agree" "$_rq" "$_rp"

# ── D54 (every kind of store, and a copy that is not a store) ────────────────
: > "$T/e54.json"; mkdir "$T/f54.json"
for _c in e54 g54 f54; do
    zb_rec_render_prompt "$T/$_c.json" "$_m54" "$_K54" > /dev/null 2> "$T/p$_c.err"; _rc=$?
    assert_eq "[D54] a prompt draw, $_c store, persisted copy with records: rc 2, copy it back" "2|yes|no" \
        "$_rc|$(grep -q "copy $_K54 to $T/$_c.json" "$T/p$_c.err" && echo yes || echo no)|$(grep -q 'start a new store' "$T/p$_c.err" && echo yes || echo no)"
done
printf '{"records":[1]}' > "$T/odd54.keep"
_l54b="$(zb_rec_status_line 2 "$T/b54.json" build "" "$T/odd54.keep")"
zb_rec_render_people "$T/b54.json" "$T/odd54.keep" terminal > /dev/null 2> "$T/o54.err"
assert_eq "[D54] a persisted copy that is not a store is not taken as holding records" "no|no" \
    "$([[ "$_l54b" == *"copy $T/odd54.keep"* ]] && echo yes || echo no)|$(grep -q "copy $T/odd54.keep" "$T/o54.err" && echo yes || echo no)"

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
_m55b="$(zb_rec_message "$S" engine build FNLOCK-1 "")"
zb_rec_render_prompt "$T/gone55.json" "$_m55b" "$T/n55.keep" > /dev/null 2> "$T/g55.err"; _rc=$?
assert_eq "[D55] a gone store, a persisted copy not a store, a carried record: rc 2, the gone store and the copy said (as amended in round 12)" "2|yes|yes" \
    "$_rc|$(grep -q "persisted copy $T/n55.keep is not a record store" "$T/g55.err" && echo yes || echo no)|$(grep -q "$T/gone55.json is gone" "$T/g55.err" && echo yes || echo no)"

# ── D56 ──────────────────────────────────────────────────────────────────────
cp "$S" "$T/u56.keep"; chmod 000 "$T/u56.keep"; : > "$T/e56.json"
if [[ -r "$T/u56.keep" ]]; then
    echo "  (D56: running as a user who reads any file; the unreadable copy is not tried)"
else
    _m56="$(zb_rec_message "$S" engine build FNLOCK-1 "")"
    zb_rec_render_prompt "$T/e56.json" "$_m56" "$T/u56.keep" > /dev/null 2> "$T/p56.err"
    zb_rec_render_people "$T/e56.json" "$T/u56.keep" terminal > /dev/null 2> "$T/q56.err"
    _l56="$(zb_rec_status_line 2 "$T/e56.json" build "" "$T/u56.keep")"
    for _said in "$(cat "$T/p56.err")" "$(cat "$T/q56.err")" "$_l56"; do
        assert_eq "[D56] a persisted copy not readable: make it readable first, never a new store" "yes|no" \
            "$([[ "$_said" == *"make $T/u56.keep readable"* ]] && echo yes || echo no)|$([[ "$_said" == *"start a new store"* ]] && echo yes || echo no)"
    done
    zb_rec_render_prompt "$T/gone56.json" "$_m56" "$T/u56.keep" > /dev/null 2> "$T/g56.err"; _rc=$?
    assert_eq "[D56] a gone store beside a persisted copy not readable: rc 2, gone said, make it readable" "2|yes|yes" \
        "$_rc|$(grep -q "$T/gone56.json is gone" "$T/g56.err" && echo yes || echo no)|$(grep -q "make $T/u56.keep readable" "$T/g56.err" && echo yes || echo no)"
fi
zb_rec_render_people "$T/gone57.json" "$T/u56.keep" terminal > /dev/null 2> "$T/g57.err"; _rc=$?
if [[ ! -r "$T/u56.keep" ]]; then
    assert_eq "[D57] the people draw: a gone store beside a persisted copy not readable, rc 2, gone said, make it readable" "2|yes|yes" \
        "$_rc|$(grep -q "$T/gone57.json is gone" "$T/g57.err" && echo yes || echo no)|$(grep -q "make $T/u56.keep readable" "$T/g57.err" && echo yes || echo no)"
    mkdir "$T/f57.json"
    zb_rec_render_people "$T/f57.json" "$T/u56.keep" terminal > /dev/null 2> "$T/f57.err"
    _l57="$(zb_rec_status_line 2 "$T/f57.json" build "" "$T/u56.keep")"
    assert_eq "[D57] a folder store beside a persisted copy not readable: move it aside, then make the copy readable" "yes|yes" \
        "$(grep -q "move it aside, then make $T/u56.keep readable" "$T/f57.err" && echo yes || echo no)|$([[ "$_l57" == *"move it aside, then make $T/u56.keep readable"* ]] && echo yes || echo no)"
fi
chmod 600 "$T/u56.keep"

# ── D58 ──────────────────────────────────────────────────────────────────────
_full58="$(< "$S")"; printf '%s' "${_full58:0:60}" > "$T/cut58.keep"
_m58="$(zb_rec_message "$S" engine build "" "")"
zb_rec_render_people "$T/gone58.json" "$T/cut58.keep" terminal > "$T/p58.out" 2> "$T/p58.err"; _r1=$?
zb_rec_render_prompt "$T/gone58.json" "$_m58" "$T/cut58.keep" > "$T/m58.out" 2> "$T/m58.err"; _r2=$?
assert_eq "[D58] a gone store beside a copy not a store: rc 2 in both draws, nothing drawn, zb_rec_check named" "2|2|||yes|yes" \
    "$_r1|$_r2|$(cat "$T/p58.out")|$(cat "$T/m58.out")|$(grep -q "zb_rec_check $T/cut58.keep" "$T/p58.err" && echo yes || echo no)|$(grep -q "zb_rec_check $T/cut58.keep" "$T/m58.err" && echo yes || echo no)"
zb_rec_render_people "$S" "$T/cut58.keep" terminal > /dev/null 2> "$T/s58.err"; _rc=$?
assert_eq "[D58] a sound store beside a copy not a store: rc 3, zb_rec_check named" "3|yes" "$_rc|$(grep -q "zb_rec_check $T/cut58.keep" "$T/s58.err" && echo yes || echo no)"
cp "$S" "$T/u58.keep"; chmod 000 "$T/u58.keep"
if [[ ! -r "$T/u58.keep" ]]; then
    zb_rec_render_people "$S" "$T/u58.keep" terminal > /dev/null 2> "$T/u58.err"; _rc=$?
    assert_eq "[D58] a sound store beside a copy not readable: rc 3, make it readable" "3|yes" "$_rc|$(grep -q "make $T/u58.keep readable" "$T/u58.err" && echo yes || echo no)"
fi
chmod 600 "$T/u58.keep"

# ── D59 ──────────────────────────────────────────────────────────────────────
_full59="$(< "$S")"; _pre59="${_full59%%\"id\":\"FNLOCK-1\"*}"
printf '%s' "${_full59:0:${#_pre59}}\"id\":\"FNLOCK-1\"," > "$T/cut59.keep"
_m59="$(zb_rec_message "$S" engine build "" "")"
zb_rec_render_people "$T/gone59.json" "$T/cut59.keep" terminal > /dev/null 2> "$T/p59.err"
zb_rec_render_prompt "$T/gone59.json" "$_m59" "$T/cut59.keep" > /dev/null 2> "$T/m59.err"
for _e in p59 m59; do
    assert_eq "[D59] a gone store beside a copy cut after an id ($_e): copy it back once checked, never a new store" "yes|no" \
        "$(grep -q "copy $T/cut59.keep to $T/gone59.json once zb_rec_check $T/cut59.keep finds it sound" "$T/$_e.err" && echo yes || echo no)|$(grep -q 'start a new store' "$T/$_e.err" && echo yes || echo no)"
done
_m59b="$(zb_rec_message "$S" engine build FNLOCK-1 "")"
mkdir "$T/f59.keep"; printf '{"records":[1]}' > "$T/n59.keep"
zb_rec_render_people "$S" "$T/f59.keep" terminal > /dev/null 2> "$T/pf59.err"
zb_rec_render_prompt "$S" "$_m59b" "$T/f59.keep" > /dev/null 2> "$T/mf59.err"
zb_rec_render_prompt "$S" "$_m59b" "$T/n59.keep" > /dev/null 2> "$T/mn59.err"
assert_eq "[D59] a sound store beside an unusable copy: what to do, in both draws" "yes|yes|yes" \
    "$(grep -q "$T/f59.keep is a folder: move it aside" "$T/pf59.err" && echo yes || echo no)|$(grep -q "$T/f59.keep is a folder: move it aside" "$T/mf59.err" && echo yes || echo no)|$(grep -q "zb_rec_check $T/n59.keep names why" "$T/mn59.err" && echo yes || echo no)"
cp "$S" "$T/u59.keep"; chmod 000 "$T/u59.keep"
if [[ ! -r "$T/u59.keep" ]]; then
    zb_rec_render_prompt "$S" "$_m59b" "$T/u59.keep" > /dev/null 2> "$T/mu59.err"
    assert_eq "[D59] the prompt draw beside a copy not readable: make it readable" "yes" "$(grep -q "make $T/u59.keep readable" "$T/mu59.err" && echo yes || echo no)"
fi
chmod 600 "$T/u59.keep"

# ── D60 ──────────────────────────────────────────────────────────────────────
: > "$T/e60.keep"; mkdir "$T/f60.keep"
_m60="$(zb_rec_message "$S" engine build "" "")"
for _k in e60 f60; do
    zb_rec_render_people "$T/gone60.json" "$T/$_k.keep" terminal > "$T/p$_k.out" 2> "$T/p$_k.err"; _r1=$?
    zb_rec_render_prompt "$T/gone60.json" "$_m60" "$T/$_k.keep" > "$T/m$_k.out" 2> "$T/m$_k.err"; _r2=$?
    assert_eq "[D60] a gone store beside a $_k copy: rc 2 in both draws, nothing drawn, gone said, new store warned" "2|2|||yes|yes|yes|yes" \
        "$_r1|$_r2|$(cat "$T/p$_k.out")|$(cat "$T/m$_k.out")|$(grep -q "$T/gone60.json is gone" "$T/p$_k.err" && echo yes || echo no)|$(grep -q "$T/gone60.json is gone" "$T/m$_k.err" && echo yes || echo no)|$(grep -q 'mint its ids again' "$T/p$_k.err" && echo yes || echo no)|$(grep -q 'mint its ids again' "$T/m$_k.err" && echo yes || echo no)"
done
zb_rec_render_people "$S" "$T/e60.keep" terminal > /dev/null 2> "$T/se60.err"; _rc=$?
assert_eq "[D60] a sound store beside an empty copy: rc 3, zb_rec_check named" "3|yes" "$_rc|$(grep -q "zb_rec_check $T/e60.keep" "$T/se60.err" && echo yes || echo no)"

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
: > "$T/e61.json"; : > "$T/e61.keep"; mkdir "$T/f61.keep"
for _k in e61 f61; do
    zb_rec_render_people "$T/e61.json" "$T/$_k.keep" terminal > /dev/null 2> "$T/pe$_k.err"
    _l="$(zb_rec_status_line 2 "$T/e61.json" build "" "$T/$_k.keep")"
    assert_eq "[D61] an empty store beside a persisted copy $_k: never start a new store" "no|no|yes" \
        "$(grep -q 'start a new store' "$T/pe$_k.err" && echo yes || echo no)|$([[ "$_l" == *"start a new store"* ]] && echo yes || echo no)|$(grep -q 'last good copy' "$T/pe$_k.err" && echo yes || echo no)"
done
_m61="$(zb_rec_message "$S" engine build FNLOCK-1 "")"
zb_rec_render_prompt "$S" "$_m61" "$T/e61.keep" > /dev/null 2> "$T/mp61.err"
assert_eq "[D61] the prompt draw beside an empty copy names zb_rec_check" "yes" "$(grep -q "zb_rec_check $T/e61.keep names why" "$T/mp61.err" && echo yes || echo no)"
cp "$S" "$T/u61.keep"; chmod 000 "$T/u61.keep"
if [[ ! -r "$T/u61.keep" ]]; then
    _o="$(zb_rec_render_prompt "$S" "$_m61" "$T/u61.keep" 2> /dev/null)"; _rc=$?
    assert_eq "[D61] the prompt draw beside an unreadable copy: rc 3, the record drawn" "3|yes" "$_rc|$([[ "$_o" == "FNLOCK-1: open"* ]] && echo yes || echo no)"
fi
chmod 600 "$T/u61.keep"
mkdir "$T/fb61.json"; cp "$S" "$T/fb61.json.bak"; cp "$S" "$T/kb61.keep"
zb_rec_render_people "$T/fb61.json" "$T/kb61.keep" terminal > /dev/null 2> "$T/fb61.err"
_lfb="$(zb_rec_status_line 2 "$T/fb61.json" build "" "$T/kb61.keep")"
assert_eq "[D61] a folder store with a good copy kept: move it aside, never copy the persisted copy over" "yes|no|no" \
    "$(grep -q 'is a folder: move it aside' "$T/fb61.err" && echo yes || echo no)|$(grep -q "copy $T/kb61.keep" "$T/fb61.err" && echo yes || echo no)|$([[ "$_lfb" == *"copy $T/kb61.keep"* ]] && echo yes || echo no)"
for _k in e61 f61; do
    zb_rec_render_people "$T/gone61.json" "$T/$_k.keep" terminal > /dev/null 2> "$T/g$_k.err"
    _want="empty"; [[ "$_k" == f61 ]] && _want="a folder"
    assert_eq "[D61] a gone store names its persisted copy's kind ($_k)" "yes" "$(grep -q "persisted copy $T/$_k.keep is $_want:" "$T/g$_k.err" && echo yes || echo no)"
done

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
mkdir "$T/f64.json"; : > "$T/e64.keep"
zb_rec_render_people "$T/f64.json" "$T/e64.keep" terminal > /dev/null 2> "$T/f64.err"
assert_eq "[D64] a folder store beside an empty persisted copy: move it aside, then find the last good copy" "yes|no" \
    "$(grep -q 'move it aside, then find the last good copy' "$T/f64.err" && echo yes || echo no)|$(grep -q 'start a new store' "$T/f64.err" && echo yes || echo no)"
mkdir "$T/fk64.keep"
zb_rec_render_prompt "$T/gone64.json" "$(zb_rec_message "$S" engine build "" "")" "$T/fk64.keep" > /dev/null 2> "$T/g64.err"
assert_eq "[D64] the prompt draw names a gone store's copy as a folder" "yes" "$(grep -q "persisted copy $T/fk64.keep is a folder:" "$T/g64.err" && echo yes || echo no)"

# ── D65 ──────────────────────────────────────────────────────────────────────
_K65="$T/k65.keep"; cp "$S" "$_K65"
: > "$T/w65.json.bak"
_w65="$(zb_rec_new_v _id "$T/w65.json" RQFSTG intake "x" 2>&1)"; _r65=$?
_l65="$(zb_rec_status_line "$_r65" "$T/w65.json" build "$_w65" "$_K65")"
assert_eq "[D65] a write to a gone store (rc 1), the persisted copy holding records: copy it back, never start a new store" "1|yes|no" \
    "$_r65|$([[ "$_l65" == *"copy $_K65 to $T/w65.json once zb_rec_check"* ]] && echo yes || echo no)|$([[ "$_l65" == *"start a new store"* ]] && echo yes || echo no)"
printf 'garbage2' > "$T/b65.json"; printf 'garbage' > "$T/b65.json.bak"
_l65b="$(zb_rec_status_line 2 "$T/b65.json" build "" "$_K65")"
zb_rec_render_people "$T/b65.json" "$_K65" terminal > /dev/null 2> "$T/b65.err"
assert_eq "[D65] a backup kept: zb_rec_restore, and if it refuses, the persisted copy" "yes|yes" \
    "$([[ "$_l65b" == *"zb_rec_restore $T/b65.json"*"if it refuses, copy $_K65 to $T/b65.json"* ]] && echo yes || echo no)|$(grep -q "if it refuses, copy $_K65 to $T/b65.json" "$T/b65.err" && echo yes || echo no)"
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
: > "$T/w66.json.bak"
_w66b="$(zb_rec_new_v _id "$T/w66.json" RQFSTG intake "x" 2>&1)"; _r66b=$?
_l66b="$(zb_rec_status_line "$_r66b" "$T/w66.json" build "$_w66b" "$_K66")"
assert_eq "[D66] a write to a store it could not use: the store's reason kept, its new-store advice dropped, the copy-back given" "yes|no|yes" \
    "$([[ "$_l66b" == *"its only copy, is empty"* ]] && echo yes || echo no)|$([[ "$_l66b" == *"start a new store"* ]] && echo yes || echo no)|$([[ "$_l66b" == *"copy $_K66 to $T/w66.json once zb_rec_check"* ]] && echo yes || echo no)"
zb_rec_render_people "$S" "$S" terminal FNZZZZ-9 > /dev/null 2> "$T/d66.err"
assert_eq "[D66] an id asked for that the store lacks: ask only for ids it holds" "yes" "$(grep -q 'ask only for ids this store holds' "$T/d66.err" && echo yes || echo no)"
shopt -s nocasematch
_l66c="$(zb_rec_status_line 1 "$_S66" build "no move for rqfstg-2" "$_K66")"
_many66="no move for rqfstg-2"; for _i in 1 2 3 4 5 6 7 8 9; do _many66+=" RQFSTG-1"; done
_l66d="$(zb_rec_status_line 1 "$_S66" build "$_many66" "$_K66")"
shopt -u nocasematch
assert_eq "[D66] a caller's nocasematch: a lowercase look-alike is named the same on both lookup paths" "yes|yes" \
    "$([[ "$_l66c" == *rqfstg-2* ]] && echo yes || echo no)|$([[ "$_l66d" == *rqfstg-2* ]] && echo yes || echo no)"

print_test_results
