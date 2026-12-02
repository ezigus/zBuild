#!/usr/bin/env bash
# tests/unit/record-render-secrets-test.sh — secrets and ids that a record
# drawn for a prompt or for people must not let through (#2676 R5, R7,
# ADR-077 §9); split from record-render-test.sh to keep each under 500 lines
# (ADR-076).
#
# Why: a secret split by a character that draws as nothing, or written where
# the patterns do not look, reaches people whole; an id hidden in one place
# but not another is shown before the persisted copy holds it.
#
# D29 [change] a secret split across a field's strings is masked whole: a key
#             as a list of lines or as an object's values, a credential in an
#             object's key (round 3)
# D30 [change] for people, an id the persisted copy does not hold is not shown
#             anywhere: not in another record's field, not in a text; a
#             persisted one stays named where they name it (round 3)
# D31 [change] a secret is masked before ids are hidden: a credential that
#             starts with an unpersisted id is masked whole (round 3, batch 2)
# D32 [change] the status line masks a private key whole, not only its header
# D33 [change] a broken store's draw says what to do as the store does; an empty
#             persisted-copy path is the caller's mistake: rc 2
# D34 [change] an unpersisted id is hidden whatever touches it: a CJK or
#             accented letter, "_", brackets (round 4)
# D35 [change] an invisible character inside a secret does not hide it
# D36 [change] a run's first draw (no store, no persisted copy) is rc 0,
#             nothing drawn; a store that is a folder is to be moved aside
# D37 [change] a draw from a store there but not openable says make it
#             readable; a message that is not a JSON object is rc 2, naming
#             zb_rec_message (round 4, batch 2)
# D38 [change] every invisible character (each default-ignorable range) and
#             every control or direction mark inside a secret does not hide it;
#             an id split by one is still hidden; a field with an invisible
#             character and no secret is drawn, not masked (round 5)
# D39 [change] the status line keeps printable ASCII only: an invisible
#             character inside a secret cannot hide it, no escape sequence
#             passes (round 5, batch 2)
# D40 [change] a JSON object that is not a message (no carries list, or a
#             field of the wrong type) is rc 2, naming zb_rec_message
# D41 [change] a control character inside a secret in an object field does not
#             hide it; a text holding a secret is drawn with its marks taken out;
#             an id with a 3-character code is hidden; the status line gives
#             back nocasematch when the caller had it on, and does not fork
#             (round 6)
# D43 [change] a drawing never holds text the secret scan flags: a control
#             character first in a credential's value cannot slip one past
#             (round 7)
# D44 [change] markdown escaping cannot make a value the secret scan flags
#             (round 7, batch 2)
# D50 [change] a keyword at a line end and a short value on the next line
#             make no drawn line the secret scan flags (round 8, batch 2)
# D52 [change] markdown escaping cannot make a flagged value whatever the one
#             keyword on a line, whatever its case (round 9)
# D53 [change] an unpersisted id numbered 10 or more, or with a digit in its
#             code, is hidden; hiding an id cannot spell a secret with the text
#             after it; an upper-case F is a hex digit
# D45 [change] a store gone, empty or broken while the persisted copy holds
#             records says to copy it back, never to start a new store (which
#             would mint its ids again); so does the status line given the
#             persisted copy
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

print_test_header "record secrets and ids not let through (#2676 R5, R7, ADR-077 §9)"
setup_test_env "record-render-secrets"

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

# ── D29 ──────────────────────────────────────────────────────────────────────
_hdr="-----BEGIN RSA PRIVATE"" KEY-----"; _end="-----END RSA PRIVATE KEY-----"
_SP="$T/split.json"
zb_rec_new_v _id "$_SP" FNSPLT lens "a key as lines" "$(jq -cn --arg h "$_hdr" --arg e "$_end" '{about: [$h, "FAKEBODYLINEONEfake", "FAKEBODYLINETWOfake", $e]}')"
zb_rec_new_v _id "$_SP" RQSPLT intake "a key as an object" "$(jq -cn --arg h "$_hdr" --arg e "$_end" '{source: {l1: $h, l2: "FAKEBODYOBJECTfake", l3: $e}}')"
zb_rec_new_v _id "$_SP" RQKEYS intake "a credential in a key" '{"source":{"x":{"password=\"hunter2hunter2\"":1}}}'
for _w in markdown terminal; do
    _o="$(zb_rec_render_people "$_SP" "$_SP" "$_w")"
    assert_eq "[D29] a secret split across a field's strings is masked whole ($_w)" "no|no|no|no" \
        "$([[ "$_o" == *FAKEBODYLINE* ]] && echo yes || echo no)|$([[ "$_o" == *FAKEBODYOBJECT* ]] && echo yes || echo no)|$([[ "$_o" == *"END RSA"* ]] && echo yes || echo no)|$([[ "$_o" == *hunter2* ]] && echo yes || echo no)"
done
_o="$(zb_rec_render_prompt "$_SP" "$(zb_rec_message "$_SP" engine x "FNSPLT-1 RQSPLT-1 RQKEYS-1" "")")"
assert_eq "[D29] …in a prompt too" "no|no|no" \
    "$([[ "$_o" == *FAKEBODY* ]] && echo yes || echo no)|$([[ "$_o" == *"END RSA"* ]] && echo yes || echo no)|$([[ "$_o" == *hunter2* ]] && echo yes || echo no)"

# ── D30 ──────────────────────────────────────────────────────────────────────
_N="$T/n.json"; _NK="$T/n.keep"; _idold=""; _idnew=""
zb_rec_new_v _idold "$_N" FNOLDD lens "an old finding"
cp "$_N" "$_NK"
zb_rec_new_v _idnew "$_N" RQNEWW intake "a new requirement"
zb_rec_new_v _idf "$_N" FNNEWW lens "about $_idnew and $_idold" "{\"about\":[\"$_idnew\",\"$_idold\"]}"
for _w in markdown terminal; do
    _o="$(zb_rec_render_people "$_N" "$_NK" "$_w")"
    assert_eq "[D30] an id the persisted copy does not hold is shown nowhere; a persisted one is ($_w)" "no|yes|yes" \
        "$([[ "$_o" == *RQNEWW* ]] && echo yes || echo no)|$([[ "$_o" == *"and FNOLDD-1"*"about: new requirement, FNOLDD-1"* ]] && echo yes || echo no)|$([[ "$_o" == *"new requirement"*"new requirement"*"new requirement"* ]] && echo yes || echo no)"
done

# ── D31 ──────────────────────────────────────────────────────────────────────
_I="$T/idsec.json"
zb_rec_new_v _id "$_I" RQABCD intake "a requirement"
zb_rec_new_v _id "$_I" FNIDSC lens "password=RQABCD-1/s3cr3tvalue99xyz" '{"quote":"password=RQABCD-1/s3cr3tvalue99xyz"}'
for _w in markdown terminal; do
    _o="$(zb_rec_render_people "$_I" "$T/none31.json" "$_w" FNIDSC-1)"
    assert_eq "[D31] a credential that starts with an unpersisted id is masked whole, in the text and a field ($_w)" "no|yes|yes" \
        "$([[ "$_o" == *s3cr3t* ]] && echo yes || echo no)|$([[ "${_o%%quote*}" == *secret* ]] && echo yes || echo no)|$([[ "${_o#*quote}" == *secret* ]] && echo yes || echo no)"
done

# ── D32 ──────────────────────────────────────────────────────────────────────
_msg32="$(zb_rec_move "$S" FNLOCK-1 "$(printf -- '-----%s RSA PRIVATE KEY-----\nMIIEfakebodybodybody\n-----END RSA PRIVATE KEY-----' BEGIN)" build 2>&1)"; _r32=$?
_l32="$(zb_rec_status_line "$_r32" "$S" build "$_msg32")"
assert_eq "[D32] the status line masks a private key whole" "1|no|no|yes" \
    "$_r32|$([[ "$_l32" == *MIIEfake* ]] && echo yes || echo no)|$([[ "$_l32" == *"END RSA"* ]] && echo yes || echo no)|$([[ "$_l32" == *secret* ]] && echo yes || echo no)"

# ── D33 ──────────────────────────────────────────────────────────────────────
cp "$S" "$T/b33.json.bak"; printf '{"x":' > "$T/b33.json"
zb_rec_render_people "$T/b33.json" "$S" terminal > /dev/null 2> "$T/b33p.err"; _r1=$?
zb_rec_render_prompt "$T/b33.json" "$(zb_rec_message "$S" engine x FNLOCK-1 "")" > /dev/null 2> "$T/b33m.err"; _r2=$?
assert_eq "[D33] a broken store's draw names zb_rec_restore when a copy is kept" "2|2|yes|yes" \
    "$_r1|$_r2|$(grep -q "zb_rec_restore $T/b33.json" "$T/b33p.err" && echo yes || echo no)|$(grep -q "zb_rec_restore $T/b33.json" "$T/b33m.err" && echo yes || echo no)"
zb_rec_render_people "$S" "" terminal > /dev/null 2> "$T/e33.err"; _rc=$?
assert_eq "[D33] an empty persisted-copy path: rc 2, said" "2|yes" "$_rc|$(grep -q 'persisted' "$T/e33.err" && echo yes || echo no)"

# ── D34 ──────────────────────────────────────────────────────────────────────
_J="$T/touch.json"; _JK="$T/touch.keep"
zb_rec_new_v _id "$_J" FNABCD lens "placeholder"
cp "$_J" "$_JK"
zb_rec_new_v _id "$_J" RQFSTG intake "a new requirement"
zb_rec_field "$_J" FNABCD-1 quote "$(jq -Rn '"a: RQFSTG-1 | b: 見るRQFSTG-1です | d: RQFSTG-1_ | e: _RQFSTG-1_ | f: RQFSTG-1é | g: (RQFSTG-1) | h: xRQFSTG-1 | i: 2RQFSTG-1 | j: ABRQFSTG-1"')" lens; _rc=$?
assert_eq "[D34] the field is written" "0" "$_rc"
for _w in markdown terminal; do
    _o="$(zb_rec_render_people "$_J" "$_JK" "$_w" FNABCD-1)"
    assert_eq "[D34] an unpersisted id is hidden whatever touches it ($_w)" "no|yes" \
        "$([[ "$_o" == *RQFSTG* ]] && echo yes || echo no)|$([[ "$_o" == *FNABCD-1* ]] && echo yes || echo no)"
done

# ── D35 ──────────────────────────────────────────────────────────────────────
_V="$T/invis.json"
zb_rec_new_v _id "$_V" FNINVS lens $'AKIA­IOSFODNN7EXAMPLE and ghp_​'"$(printf 'a%.0s' $(seq 1 40))"$' and -----BEGIN RSA PRIVATE⁠ KEY-----\nMIIEinvisbody'
zb_rec_new_v _id "$_V" FNINVT lens "ghp_QQQQQQ͏QQQQQQQQQQQQQQQQQQQQQQQQQQQQQQ and ghp_RRRRRR️RRRRRRRRRRRRRRRRRRRRRRRRRRRRRR and ghp_SSSSSSㅤSSSSSSSSSSSSSSSSSSSSSSSSSSSSSS"
for _w in markdown terminal; do
    _o="$(zb_rec_render_people "$_V" "$_V" "$_w")"
    assert_eq "[D35] an invisible character inside a secret does not hide it ($_w)" "no|no|no|no|no|no" \
        "$([[ "$_o" == *IOSFODNN7* ]] && echo yes || echo no)|$([[ "$_o" == *aaaaaaaaaaaa* ]] && echo yes || echo no)|$([[ "$_o" == *invisbody* ]] && echo yes || echo no)|$([[ "$_o" == *QQQQQQQQQQQQ* ]] && echo yes || echo no)|$([[ "$_o" == *RRRRRRRRRRRR* ]] && echo yes || echo no)|$([[ "$_o" == *SSSSSSSSSSSS* ]] && echo yes || echo no)"
done
_l35="$(zb_rec_status_line 1 "$S" build "$(zb_rec_move "$S" FNLOCK-1 "$(printf -- '-----%s RSA Private KEY-----\nMIIEcasebody' BEGIN)" build 2>&1)")"
assert_eq "[D35] the status line cuts a private key whatever its case" "no" "$([[ "$_l35" == *casebody* ]] && echo yes || echo no)"

# ── D36 ──────────────────────────────────────────────────────────────────────
zb_rec_render_people "$T/fresh.json" "$T/fresh.keep" terminal > "$T/d36.out" 2> "$T/d36.err"; _rc=$?
assert_eq "[D36] a run's first draw: rc 0, nothing drawn, nothing said" "0||" "$_rc|$(cat "$T/d36.out")|$(cat "$T/d36.err")"
mkdir "$T/dirstore.json"
_l36="$(zb_rec_status_line 2 "$T/dirstore.json" build)"
assert_eq "[D36] a store that is a folder: move it aside, never make it readable" "yes|no" \
    "$([[ "$_l36" == *"$T/dirstore.json is a folder: move it aside"* ]] && echo yes || echo no)|$([[ "$_l36" == *readable* ]] && echo yes || echo no)"

# ── D37 ──────────────────────────────────────────────────────────────────────
mkdir "$T/dir37.json"
zb_rec_render_people "$T/dir37.json" "$S" terminal > /dev/null 2> "$T/d37p.err"; _r1=$?
zb_rec_render_prompt "$T/dir37.json" "$(zb_rec_message "$S" engine x FNLOCK-1 "")" > /dev/null 2> "$T/d37m.err"; _r2=$?
assert_eq "[D37] a draw from a store that is a folder: rc 2, move it aside" "2|2|yes|yes" \
    "$_r1|$_r2|$(grep -q "$T/dir37.json is a folder: move it aside" "$T/d37p.err" && echo yes || echo no)|$(grep -q "$T/dir37.json is a folder: move it aside" "$T/d37m.err" && echo yes || echo no)"
for _bad in null '[]' '"x"'; do
    _o="$(zb_rec_render_prompt "$S" "$_bad" 2> "$T/d37b.err")"; _rc=$?
    assert_eq "[D37] a message that is not a JSON object ($_bad): rc 2, nothing drawn, zb_rec_message named" "2||yes" \
        "$_rc|$_o|$(grep -q zb_rec_message "$T/d37b.err" && echo yes || echo no)"
done

# ── D38 ──────────────────────────────────────────────────────────────────────
# One record per character, each a token split by it; then the draws.
_W="$T/allinv.json"; _n=0; _L=ABCDEFGHIJKLMNOPQRSTUVWXYZ
_codes="00AD 034F 115F 1160 17B4 17B5 180B 180F 200B 200C 200D 2060 2064 2065 206A 206F 3164 FE00 FE0F FEFF FFA0 FFF0 FFF8 1BCA0 1BCA3 1D173 1D17A E0000 E0041 E0100 E01EF E0FFF 0001 001F 007F 009F 061C 200E 2028 202E 2066 2069 0600 0605 06DD 070F 0890 0891 08E2 FFF9 FFFB 110BD 110CD 13430 13438 13439 1343F"
for _h in $_codes; do
    printf -v _ch "\\U$(printf %08X "$((16#$_h))")"
    _code="FNI${_L:_n / 26:1}${_L:_n % 26:1}"
    zb_rec_new_v _id "$_W" "$_code" lens "U+$_h ghp_QQQQQQ${_ch}QQQQQQQQQQQQQQQQQQQQQQQQQQQQQQ"
    _n=$((_n + 1))
done
for _w in markdown terminal; do
    _o="$(zb_rec_render_people "$_W" "$_W" "$_w")"
    _leak=""; while IFS= read -r _l; do [[ "$_l" == *QQQQQQ* ]] && _leak+="${_l%% ghp*} "; done <<< "$_o"
    assert_eq "[D38] no invisible or control character inside a secret hides it ($_w)" "" "$_leak"
done
_o="$(zb_rec_render_prompt "$_W" "$(zb_rec_message "$_W" engine x "FNIAE-1 FNIAZ-1 FNIBH-1 FNIBO-1" "")")"; _rc=$?
assert_eq "[D38] …in a prompt too (U+17B4, U+1D17A, U+007F, U+2069)" "0|4|no" "$_rc|$(grep -c '^FNI' <<< "$_o")|$([[ "$_o" == *QQQQQQ* ]] && echo yes || echo no)"
_Y="$T/idinv.json"; _YK="$T/idinv.keep"
zb_rec_new_v _id "$_Y" FNOLDY lens "placeholder"; cp "$_Y" "$_YK"
zb_rec_new_v _id "$_Y" FNNEWY lens "new one"
zb_rec_field "$_Y" FNOLDY-1 quote "$(jq -n '"see FNNEWY󠄀-1 and FN᠏NEWY-1"')" lens; _rc=$?
_o="$(zb_rec_render_people "$_Y" "$_YK" terminal FNOLDY-1)"
assert_eq "[D38] an id split by an invisible character is still hidden" "0|no" "$_rc|$([[ "$_o" == *NEWY* ]] && echo yes || echo no)"
_E8="$T/emoji.json"
zb_rec_new_v _id "$_E8" RQEMOJ intake "a requirement" "$(jq -n '{source: {issue_text: "⚠️ the run must stop", part: "Goal­line"}}')"
_o="$(zb_rec_render_people "$_E8" "$_E8" terminal)"
assert_eq "[D38] a field with an invisible character and no secret is drawn, not masked" "no|yes" \
    "$([[ "$_o" == *secret* ]] && echo yes || echo no)|$([[ "$_o" == *"the run must stop"* ]] && echo yes || echo no)"

# ── D37 (a store with no read permission) ────────────────────────────────────
cp "$S" "$T/shut37.json"; chmod 000 "$T/shut37.json"
if [[ -r "$T/shut37.json" ]]; then
    echo "  (D37: running as a user who reads any file; the unreadable store is not tried)"
else
    zb_rec_render_people "$T/shut37.json" "$S" terminal > /dev/null 2> "$T/s37.err"; _rc=$?
    assert_eq "[D37] a store with no read permission: rc 2, make it readable" "2|yes" "$_rc|$(grep -q "make $T/shut37.json readable" "$T/s37.err" && echo yes || echo no)"
fi
chmod 600 "$T/shut37.json"

# ── D32 (the caller's shell options) ─────────────────────────────────────────
shopt -u nocasematch
zb_rec_status_line 1 "$S" build "$(printf -- '-----%s RSA PRIVATE KEY-----' BEGIN)" > /dev/null
assert_eq "[D32] the status line gives back the caller's nocasematch" "off" "$(shopt -q nocasematch && echo on || echo off)"

# ── D39 ──────────────────────────────────────────────────────────────────────
_msg39="$(zb_rec_move "$S" FNLOCK-1 $'ghp_QQQQQQQQQQQQQQQQQQ​QQQQQQQQQQQQQQQQQQ' build 2>&1)"; _r39=$?
_l39="$(zb_rec_status_line "$_r39" "$S" build "$_msg39")"
assert_eq "[D39] an invisible character inside a secret does not hide it on the status line" "1|no|yes" \
    "$_r39|$([[ "$_l39" == *QQQQQQ* ]] && echo yes || echo no)|$([[ "$_l39" == *secret* ]] && echo yes || echo no)"
_msg39b="$(zb_rec_move "$S" FNLOCK-1 $'x\e[2J\e]8;;http://e\ay' build 2>&1)"; _r39b=$?
_l39b="$(zb_rec_status_line "$_r39b" "$S" build "$_msg39b")"
assert_eq "[D39] no escape sequence reaches the status line" "1|no|no" \
    "$_r39b|$([[ "$_l39b" == *$'\e'* ]] && echo yes || echo no)|$([[ "$_l39b" == *$'\a'* ]] && echo yes || echo no)"

# ── D40 ──────────────────────────────────────────────────────────────────────
for _bad in '{}' '{"carry":["FNLOCK-1"]}' '{"carries":"FNLOCK-1"}' '{"carries":[1]}' '{"carries":["FNLOCK-1"],"seen":"x"}' '{"carries":["FNLOCK-1"],"owes":"FNLOCK-1"}' '{"carries":["FNLOCK-1"],"seenset":[]}'; do
    _o="$(zb_rec_render_prompt "$S" "$_bad" 2> "$T/d40.err")"; _rc=$?
    assert_eq "[D40] not a message ($_bad): rc 2, nothing drawn, zb_rec_message named" "2||yes" \
        "$_rc|$_o|$(grep -q zb_rec_message "$T/d40.err" && echo yes || echo no)"
done
_o="$(zb_rec_render_prompt "$S" "$(zb_rec_message "$S" engine x "" "")" 2>&1)"; _rc=$?
assert_eq "[D40] a message carrying nothing, made by its writer: rc 0, nothing drawn" "0|" "$_rc|$_o"

# ── D41 ──────────────────────────────────────────────────────────────────────
_F="$T/objctl.json"
zb_rec_new_v _id "$_F" RQOBCT intake "a requirement" "$(jq -n '{source: {issue_text: ("token ghp_QQQQQQ\u0001" + ("Q" * 30) + " here")}}')"
_F2="$T/marks.json"
zb_rec_new_v _id "$_F2" FNMARK lens $'a\x01b ‮rt ghp_QQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQ'
for _w in markdown terminal; do
    _o="$(zb_rec_render_people "$_F" "$_F" "$_w")"
    assert_eq "[D41] a control character inside a secret in an object field does not hide it ($_w)" "no" "$([[ "$_o" == *QQQQQQ* ]] && echo yes || echo no)"
    _o="$(zb_rec_render_people "$_F2" "$_F2" "$_w")"
    assert_eq "[D41] a text holding a secret is drawn with its marks taken out ($_w)" "no|no|yes" \
        "$([[ "$_o" == *QQQQQQ* ]] && echo yes || echo no)|$([[ "$_o" == *$'\x01'* || "$_o" == *$'‮'* || "$_o" == *$'�'* ]] && echo yes || echo no)|$([[ "$_o" == *"ab rt"* ]] && echo yes || echo no)"
done
_o="$(zb_rec_render_prompt "$_F" "$(zb_rec_message "$_F" engine x RQOBCT-1 "")")"
assert_eq "[D41] …in a prompt too" "no" "$([[ "$_o" == *QQQQQQ* ]] && echo yes || echo no)"
_G3="$T/short.json"; _G3K="$T/short.keep"
zb_rec_new_v _id "$_G3" FNOLD lens "placeholder"; cp "$_G3" "$_G3K"
zb_rec_new_v _id "$_G3" RQNEW intake "new"
zb_rec_field "$_G3" FNOLD-1 quote '"see RQNEW-1"' lens; _rc=$?
_o="$(zb_rec_render_people "$_G3" "$_G3K" terminal FNOLD-1)"
assert_eq "[D41] an unpersisted id with a 3-character code is hidden" "0|no|yes" "$_rc|$([[ "$_o" == *RQNEW* ]] && echo yes || echo no)|$([[ "$_o" == *FNOLD-1* ]] && echo yes || echo no)"
shopt -s nocasematch
zb_rec_status_line 1 "$S" build "$(printf -- '-----%s RSA PRIVATE KEY-----' BEGIN)" > /dev/null
assert_eq "[D41] the status line gives back nocasematch when the caller had it on" "on" "$(shopt -q nocasematch && echo on || echo off)"
shopt -u nocasematch
printf '{x' > "$T/fork.json"; mkdir "$T/forkdir.json"; : > "$T/fork.pids"
# Every command run records its process: under set -T a subshell runs the trap
# too, so a fork shows as a second process; with PATH empty, an outside
# program called by name fails and says so on stderr.
(
    _main=$BASHPID; _sp="$PATH"; set -T
    # shellcheck disable=SC2123  # no programs on PATH, on purpose
    PATH="$T/no-programs"
    trap 'printf "%s\n" "$BASHPID" >> "$T/fork.pids"' DEBUG
    zb_rec_status_line 2 "$T/fork.json" build > "$T/fork.out" 2> "$T/fork.err"
    zb_rec_status_line 2 "$T/fork.json" build "the field token" >> "$T/fork.out" 2>> "$T/fork.err"
    zb_rec_status_line 1 "$_G3" build "change 1: RQNEW-1 and FNOLD-1 refused, token=abcdefghijk" "$_G3K" >> "$T/fork.out" 2>> "$T/fork.err"
    zb_rec_status_line 1 "$_G3" build "RQNEW-1 FNOLD-1 RQNEW-2 FNOLD-2 RQNEW-3 FNOLD-3 RQNEW-4 FNOLD-4 RQNEW-5" "$_G3K" >> "$T/fork.out" 2>> "$T/fork.err"
    zb_rec_status_line 1 "$T/forkdir.json" build "could not write" "$_G3K" >> "$T/fork.out" 2>> "$T/fork.err"
    trap - DEBUG; set +T; PATH="$_sp"
    if grep -qv "^$_main\$" "$T/fork.pids"; then echo forked; else echo same; fi > "$T/fork.res"
)
assert_eq "[D41] the status line starts no process: rc 2 with or without the store's words, rc 1 hiding ids by lookup and by index, rc 1 on a store it could not use" "same||yes|yes|2" \
    "$(cat "$T/fork.res" 2>/dev/null)|$(cat "$T/fork.err" 2>/dev/null)|$(grep -q 'move .*fork.json aside' "$T/fork.out" && echo yes || echo no)|$(grep -q 'forkdir.json could not be used' "$T/fork.out" && echo yes || echo no)|$(grep -c 'a new requirement' "$T/fork.out")"

# ── D43 ──────────────────────────────────────────────────────────────────────
_C3="$T/ctlfirst.json"
zb_rec_new_v _id "$_C3" FNCTLF lens $'a password=\x01abcdefg here' '{"quote":"token=\u0002$hunter2hunter2 there"}'
for _w in markdown terminal; do
    _o="$(zb_rec_render_people "$_C3" "$_C3" "$_w")"
    assert_eq "[D43] the drawing holds nothing the secret scan flags ($_w)" "clean" "$(zbuild_scan_secret_content "$_o" > /dev/null && echo flagged || echo clean)"
done
_o="$(zb_rec_render_prompt "$_C3" "$(zb_rec_message "$_C3" engine x FNCTLF-1 "")")"
assert_eq "[D43] …in a prompt too" "clean" "$(zbuild_scan_secret_content "$_o" > /dev/null && echo flagged || echo clean)"

# ── D44 ──────────────────────────────────────────────────────────────────────
_MD="$T/mdgrow.json"
zb_rec_new_v _id "$_MD" FNMDGR lens 'api_key=1234567 in the fixture; token:abcdefg; token=****' '{"quote":"token=&&& and password=<<<"}'
_o="$(zb_rec_render_people "$_MD" "$_MD" markdown)"
assert_eq "[D44] markdown escaping cannot make a value the secret scan flags; the mark is escaped" "clean|yes|yes|no" \
    "$(zbuild_scan_secret_content "$_o" > /dev/null && echo flagged || echo clean)|$([[ "$_o" == *"in the fixture"* ]] && echo yes || echo no)|$([[ "$_o" == *"&lt;secret&gt;"* ]] && echo yes || echo no)|$([[ "$_o" == *"<secret>"* ]] && echo yes || echo no)"

# ── D45 ──────────────────────────────────────────────────────────────────────
_K45="$T/k45.keep"; cp "$S" "$_K45"
: > "$T/g45.json.bak"
zb_rec_render_people "$T/g45.json" "$_K45" terminal > /dev/null 2> "$T/g45.err"
: > "$T/e45.json"
zb_rec_render_people "$T/e45.json" "$_K45" terminal > /dev/null 2> "$T/e45.err"
printf '{"bad":1}' > "$T/b45.json"
zb_rec_render_people "$T/b45.json" "$_K45" terminal > /dev/null 2> "$T/b45.err"
for _c in g45 e45 b45; do
    assert_eq "[D45] a $_c store while the persisted copy holds records: copy it back, never start a new store" "yes|no" \
        "$(grep -q "copy $_K45 to $T/$_c.json" "$T/$_c.err" && echo yes || echo no)|$(grep -q 'start a new store' "$T/$_c.err" && echo yes || echo no)"
done
_l45="$(zb_rec_status_line 2 "$T/b45.json" build "" "$_K45")"
assert_eq "[D45] the status line, given the persisted copy, says to copy it back" "yes|no" \
    "$([[ "$_l45" == *"copy $_K45 to $T/b45.json"* ]] && echo yes || echo no)|$([[ "$_l45" == *"start a new store"* ]] && echo yes || echo no)"

# ── D34 (each touched form alone) ────────────────────────────────────────────
_J2="$T/touch2.json"; _J2K="$T/touch2.keep"
zb_rec_new_v _id "$_J2" FNTCHA lens "placeholder"; cp "$_J2" "$_J2K"
zb_rec_new_v _id "$_J2" RQNEW intake "new five"
zb_rec_new_v _id "$_J2" RQFSTG intake "new six"
zb_rec_new_v _id "$_J2" FNTCHB lens "see 2RQNEW-1 here"
zb_rec_new_v _id "$_J2" FNTCHC lens "see ABRQFSTG-1 here"
zb_rec_new_v _id "$_J2" FNTCHD lens "see SEE-RQFSTG-1 here"
_o="$(zb_rec_render_people "$_J2" "$_J2K" terminal "FNTCHB-1 FNTCHC-1 FNTCHD-1")"
assert_eq "[D34] each touched form alone, with no bare copy beside it: hidden" "no|no|3" \
    "$([[ "$_o" == *RQNEW-1* ]] && echo yes || echo no)|$([[ "$_o" == *RQFSTG-1* ]] && echo yes || echo no)|$(grep -c 'new requirement here' <<< "$_o")"

# ── D50 ──────────────────────────────────────────────────────────────────────
_LB="$T/linebreak.json"
zb_rec_new_v _id "$_LB" FNLBRK lens $'token=\nabcd and password:\nxyz1 and secret=\n\nab'
_o="$(zb_rec_render_people "$_LB" "$_LB" markdown)"
assert_eq "[D50] a keyword at a line end and a short value on the next make no line the scan flags" "clean|yes" \
    "$(zbuild_scan_secret_content "$_o" > /dev/null && echo flagged || echo clean)|$([[ "$_o" == *"abcd and"* ]] && echo yes || echo no)"

# ── D52 ──────────────────────────────────────────────────────────────────────
_KW="$T/onekw.json"
zb_rec_new_v _id "$_KW" FNKWAA lens 'token=**** in a fixture'
zb_rec_new_v _id "$_KW" FNKWAB lens 'password=<<<< in a fixture'
zb_rec_new_v _id "$_KW" FNKWAC lens 'TOKEN=&&&& in a fixture'
zb_rec_new_v _id "$_KW" FNKWAD lens 'secret=$$$$ in a fixture'
zb_rec_new_v _id "$_KW" FNKWAE lens 'apikey=!!!! in a fixture'
zb_rec_new_v _id "$_KW" FNKWAF lens 'passwd=~~~~ in a fixture'
_o="$(zb_rec_render_people "$_KW" "$_KW" markdown)"; _fl=""
while IFS= read -r _l; do zbuild_scan_secret_content "$_l" > /dev/null && _fl+="${_l%% (*} "; done <<< "$_o"
assert_eq "[D52] one keyword per line, any case: no drawn line the scan flags" "" "$_fl"

# ── D53 ──────────────────────────────────────────────────────────────────────
_M="$T/many.json"; _MK="$T/many.keep"
zb_rec_new_v _id "$_M" FNOLDM lens "placeholder"; cp "$_M" "$_MK"
for _i in 1 2 3 4 5 6 7 8 9 10 11 12; do zb_rec_new_v _id "$_M" RQMANY intake "many $_i"; done
zb_rec_new_v _id "$_M" RQUTF8 intake "a digit in the code"
zb_rec_new_v _id "$_M" TSABC test-author "a test"
zb_rec_new_v _id "$_M" FNMNYA lens "see RQMANY-12 and RQMANY-1 and RQUTF8-1"
zb_rec_new_v _id "$_M" FNMNYB lens "see TSABC-1oken=abcdefgh12 now"
zb_rec_new_v _id "$_M" FNMNYC lens "commit 12345F1234567"
for _w in markdown terminal; do
    _o="$(zb_rec_render_people "$_M" "$_MK" "$_w" "FNMNYA-1 FNMNYB-1 FNMNYC-1")"
    _plain="${_o//$'​'/ }"
    assert_eq "[D53] ids numbered 10+ or with a digit in the code hidden, one id never cut from a longer; no secret spelt by a hidden id; F is hex ($_w)" "no|no|no|clean|no" \
        "$([[ "$_o" == *RQMANY-12* ]] && echo yes || echo no)|$([[ "$_o" == *requirement2* ]] && echo yes || echo no)|$([[ "$_o" == *RQUTF8-1* ]] && echo yes || echo no)|$(zbuild_scan_secret_content "$_o" > /dev/null && echo flagged || echo clean)|$([[ "$_w" == markdown && "$_plain" =~ [0-9a-fA-F]{7} ]] && echo yes || echo no)"
done

print_test_results
