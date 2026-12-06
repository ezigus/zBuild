#!/usr/bin/env bash
# tests/unit/record-render-secrets-test.sh — secrets and ids that a record
# drawn for a prompt or for people must not let through (#2676, #2677,
# ADR-077 §9); split from record-render-test.sh to keep each under 500 lines
# (ADR-076).
#
# Why: a secret split by a character that draws as nothing, or written where
# the patterns do not look, reaches people whole; an id hidden in one place
# but not another is shown before the saved copy of its file holds it. Each
# file here is one stage's (review_lenses, prefix RL), holding several kinds.
#
# D29 [change] a secret split across a field's strings is masked whole: a key
#             as a list of lines or as an object's values, a credential in an
#             object's key (round 3)
# D30 [change] for people, an id the saved copy does not hold is not shown
#             anywhere: not in another record's field, not in a text; a
#             persisted one stays named where they name it (round 3)
# D31 [change] a secret is masked before ids are hidden: a credential that
#             starts with an unpersisted id is masked whole (round 3, batch 2)
# D32 [change] the status line masks a private key whole, not only its header
# D33 [change] a broken file's draw says what to do: zb_rec_check, then put
#             back its saved copy; an empty saved-folder name is rc 2
# D34 [change] an unpersisted id is hidden whatever touches it: a CJK or
#             accented letter, "_", brackets (round 4)
# D35 [change] an invisible character inside a secret does not hide it
# D36 [change] a run's first draw (no file, no saved copy) is rc 0, nothing
#             drawn; a file that is a folder is to be moved aside
# D37 [change] a draw from a file there but not openable says make it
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
# D45 [change] an empty or broken file says to put back its saved copy, never
#             to start it again (which would give its ids again); so does the
#             status line
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "record secrets and ids not let through (#2676, #2677, ADR-077 §9)"
setup_test_env "record-render-secrets"
# The draws are tried on a field of every JSON type: since #2678 no kind's
# field is an object, so these tests read the kinds from a copy of the rules
# whose requirement source is one (ZBUILD_RECORD_RULES, the library's own way
# to name another rules folder).
mkdir -p "$TEST_TEMP_DIR/rules"; cp "$REPO_ROOT"/config/records/*.json "$TEST_TEMP_DIR/rules/"
jq '.fields.source.type = "object"' "$REPO_ROOT/config/records/requirement.json" > "$TEST_TEMP_DIR/rules/requirement.json"
export ZBUILD_RECORD_RULES="$TEST_TEMP_DIR/rules"
# shellcheck source=../../scripts/lib/record-render.sh
source "$REPO_ROOT/scripts/lib/record-render.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"
T="$(cd "$TEST_TEMP_DIR" && pwd)"; _ops=""; _probs=""
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
S="$T/records.json"; _id=""; _svn=0
zb_rec_new_v _id "$S" review_lenses finding RLLOCK $'the lock is not released\non error' \
    '{"severity":"high","about":["RLTIME-1","RLOPEN-1"],"quote":"scripts/a.sh | trap \"flock -u 9\" EXIT","score":3,"proven":true}'
zb_rec_new_v _id "$S" review_lenses finding RLDONE "an old finding"
zb_rec_move "$S" review_lenses RLDONE-1 closed
zb_rec_new_v _id "$S" review_lenses requirement RLOPEN "a requirement with a source" '{"source":{"part":"Goal","line":3}}'
# _ppl <file> <kept copy or ""> <place> — draw a file for people, its saved copy
# (when given) in a saved folder of its own.
_ppl() {
    local _d="$T/saved-$((++_svn))"; mkdir -p "$_d"
    [[ -n "$2" && -e "$2" ]] && cp "$2" "$_d/${1##*/}"
    zb_rec_render_people "$_d" "$3" "$1"
}
_new() { zb_rec_new_v _id "$1" review_lenses "$2" "$3" "${@:4}"; }   # <file> <kind> <code> <text> [fields]
_prm() { local _f="$1"; shift; zb_rec_render_prompt "$(zb_rec_message engine x "$*" "" "$_f")" "$_f"; }   # <file> <ids…>

# ── D29 ──────────────────────────────────────────────────────────────────────
_hdr="-----BEGIN RSA PRIVATE"" KEY-----"; _end="-----END RSA PRIVATE KEY-----"
_SP="$T/split.json"
_new "$_SP" finding RLSPLT "a key as lines" "$(jq -cn --arg h "$_hdr" --arg e "$_end" '{about: [$h, "FAKEBODYLINEONEfake", "FAKEBODYLINETWOfake", $e]}')"
_new "$_SP" requirement RLSPLO "a key as an object" "$(jq -cn --arg h "$_hdr" --arg e "$_end" '{source: {l1: $h, l2: "FAKEBODYOBJECTfake", l3: $e}}')"
_new "$_SP" requirement RLKEYS "a credential in a key" '{"source":{"x":{"password=\"hunter2hunter2\"":1}}}'
for _w in markdown terminal; do
    _o="$(_ppl "$_SP" "$_SP" "$_w")"; _rc=$?
    assert_eq "[D29] a secret split across a field's strings is masked whole, the records drawn ($_w)" "0|yes|no|no|no|no" \
        "$_rc|$([[ "$_o" == *"a key as lines"*"a key as an object"*"a credential in a key"* ]] && echo yes || echo no)|$([[ "$_o" == *FAKEBODYLINE* ]] && echo yes || echo no)|$([[ "$_o" == *FAKEBODYOBJECT* ]] && echo yes || echo no)|$([[ "$_o" == *"END RSA"* ]] && echo yes || echo no)|$([[ "$_o" == *hunter2* ]] && echo yes || echo no)"
done
_o="$(_prm "$_SP" RLSPLT-1 RLSPLO-1 RLKEYS-1)"
assert_eq "[D29] …in a prompt too" "no|no|no" \
    "$([[ "$_o" == *FAKEBODY* ]] && echo yes || echo no)|$([[ "$_o" == *"END RSA"* ]] && echo yes || echo no)|$([[ "$_o" == *hunter2* ]] && echo yes || echo no)"

# ── D30 ──────────────────────────────────────────────────────────────────────
_N="$T/n.json"; _NK="$T/n.keep"; _idold=""; _idnew=""
zb_rec_new_v _idold "$_N" review_lenses finding RLOLDD "an old finding"
cp "$_N" "$_NK"
zb_rec_new_v _idnew "$_N" review_lenses requirement RLNEWW "a new requirement"
zb_rec_new_v _idf "$_N" review_lenses finding RLNEWF "about $_idnew and $_idold" "{\"about\":[\"$_idnew\",\"$_idold\"]}"
for _w in markdown terminal; do
    _o="$(_ppl "$_N" "$_NK" "$_w")"
    assert_eq "[D30] an id the saved copy does not hold is shown nowhere; a saved one is ($_w)" "no|yes|yes" \
        "$([[ "$_o" == *RLNEWW* ]] && echo yes || echo no)|$([[ "$_o" == *"and RLOLDD-1"*"about: new requirement, RLOLDD-1"* ]] && echo yes || echo no)|$([[ "$_o" == *"new requirement"*"new requirement"*"new requirement"* ]] && echo yes || echo no)"
done

# ── D31 ──────────────────────────────────────────────────────────────────────
_I="$T/idsec.json"
_new "$_I" requirement RLABCD "a requirement"
_new "$_I" finding RLIDSC "password=RLABCD-1/s3cr3tvalue99xyz" '{"quote":"password=RLABCD-1/s3cr3tvalue99xyz"}'
for _w in markdown terminal; do
    _o="$(_ppl "$_I" "" "$_w")"
    assert_eq "[D31] a credential that starts with an unsaved id is masked whole, in the text and a field ($_w)" "no|yes|yes" \
        "$([[ "$_o" == *s3cr3t* ]] && echo yes || echo no)|$([[ "${_o%%quote*}" == *secret* ]] && echo yes || echo no)|$([[ "${_o#*quote}" == *secret* ]] && echo yes || echo no)"
done

# ── D32 ──────────────────────────────────────────────────────────────────────
_msg32="$(zb_rec_move "$S" review_lenses RLLOCK-1 "$(printf -- '-----%s RSA PRIVATE KEY-----\nMIIEfakebodybodybody\n-----END RSA PRIVATE KEY-----' BEGIN)" 2>&1)"; _r32=$?
_l32="$(zb_rec_status_line "$_r32" "$S" build "$_msg32")"
assert_eq "[D32] the status line masks a private key whole" "1|no|no|yes" \
    "$_r32|$([[ "$_l32" == *MIIEfake* ]] && echo yes || echo no)|$([[ "$_l32" == *"END RSA"* ]] && echo yes || echo no)|$([[ "$_l32" == *secret* ]] && echo yes || echo no)"

# ── D33 ──────────────────────────────────────────────────────────────────────
printf '{"x":' > "$T/b33.json"
_ppl "$T/b33.json" "$S" terminal > /dev/null 2> "$T/b33p.err"; _r1=$?
zb_rec_render_prompt "$(zb_rec_message engine x RLLOCK-1 "" "$S")" "$S" "$T/b33.json" > /dev/null 2> "$T/b33m.err"; _r2=$?
assert_eq "[D33] a broken file's draw names zb_rec_check and the saved copy" "2|2|yes|yes" \
    "$_r1|$_r2|$(grep -q "zb_rec_check $T/b33.json names why; put back its saved copy" "$T/b33p.err" && echo yes || echo no)|$(grep -q "zb_rec_check $T/b33.json names why; put back its saved copy" "$T/b33m.err" && echo yes || echo no)"
zb_rec_render_people "" terminal "$S" > /dev/null 2> "$T/e33.err"; _rc=$?
assert_eq "[D33] an empty saved-folder name: the caller's, rc 3, said" "3|yes" "$_rc|$(grep -q 'saved folder' "$T/e33.err" && echo yes || echo no)"

# ── D34 ──────────────────────────────────────────────────────────────────────
_J="$T/touch.json"; _JK="$T/touch.keep"
_new "$_J" finding RLABCD "placeholder"
cp "$_J" "$_JK"
_new "$_J" requirement RLFSTG "a new requirement"
zb_rec_field "$_J" review_lenses RLABCD-1 quote "$(jq -Rn '"a: RLFSTG-1 | b: 見るRLFSTG-1です | d: RLFSTG-1_ | e: _RLFSTG-1_ | f: RLFSTG-1é | g: (RLFSTG-1) | h: xRLFSTG-1 | i: 2RLFSTG-1 | j: ABRLFSTG-1"')"; _rc=$?
assert_eq "[D34] the field is written" "0" "$_rc"
for _w in markdown terminal; do
    _o="$(_ppl "$_J" "$_JK" "$_w")"
    assert_eq "[D34] an unsaved id is hidden whatever touches it ($_w)" "no|yes" \
        "$([[ "$_o" == *RLFSTG* ]] && echo yes || echo no)|$([[ "$_o" == *RLABCD-1* ]] && echo yes || echo no)"
done

# ── D35 ──────────────────────────────────────────────────────────────────────
_V="$T/invis.json"
_new "$_V" finding RLINVS $'AKIA­IOSFODNN7EXAMPLE and ghp_​'"$(printf 'a%.0s' $(seq 1 40))"$' and -----BEGIN RSA PRIVATE⁠ KEY-----\nMIIEinvisbody'
_new "$_V" finding RLINVC $'ghp_TTTTTTTTTTTTTTTTTT\u0301TTTTTTTTTTTTTTTTTTTT and ghp_UUUUUUUUUUUUUUUUUU\u20d7UUUUUUUUUUUUUUUUUUUU and ghp_VVVVVVVVVVVVVVVVVV\u1ab0VVVVVVVVVVVVVVVVVVVV and ghp_WWWWWWWWWWWWWWWWWW\u1dc0WWWWWWWWWWWWWWWWWWWW and ghp_XXXXXXXXXXXXXXXXXX\ufe20XXXXXXXXXXXXXXXXXXXX and ghp_YYYYYYYYYYYYYYYYYY\u0489YYYYYYYYYYYYYYYYYYYY and ghp_ZZZZZZZZZZZZZZZZZZ\u05b0ZZZZZZZZZZZZZZZZZZZZ and ghp_SSSSSSSSSSSSSSSSSS\u0903SSSSSSSSSSSSSSSSSSSS and ghp_MMMMMMMMMMMMMMMMMM\u102bMMMMMMMMMMMMMMMMMMMM'
_new "$_V" finding RLINVT $'ghp_QQQQQQ͏QQQQQQQQQQQQQQQQQQQQQQQQQQQQQQ and ghp_RRRRRR️RRRRRRRRRRRRRRRRRRRRRRRRRRRRRR and ghp_SSSSSSㅤSSSSSSSSSSSSSSSSSSSSSSSSSSSSSS'
for _w in markdown terminal; do
    _o="$(_ppl "$_V" "$_V" "$_w")"; _rc=$?
    assert_eq "[D35] an invisible character or a combining mark inside a secret does not hide it, the records drawn ($_w)" "0|3|no|no|no|no|no|no|no" \
        "$_rc|$(grep -c '^- \*\*RLINV\|^RLINV' <<< "$_o")|$([[ "$_o" == *TTTTTTTTTTTT* || "$_o" == *UUUUUUUUUUUU* || "$_o" == *VVVVVVVVVVVV* || "$_o" == *WWWWWWWWWWWW* || "$_o" == *XXXXXXXXXXXX* || "$_o" == *YYYYYYYYYYYY* || "$_o" == *ZZZZZZZZZZZZ* || "$_o" == *SSSSSSSSSSSSSSSSSS* || "$_o" == *MMMMMMMMMMMMMMMMMM* ]] && echo yes || echo no)|$([[ "$_o" == *IOSFODNN7* ]] && echo yes || echo no)|$([[ "$_o" == *aaaaaaaaaaaa* ]] && echo yes || echo no)|$([[ "$_o" == *invisbody* ]] && echo yes || echo no)|$([[ "$_o" == *QQQQQQQQQQQQ* ]] && echo yes || echo no)|$([[ "$_o" == *RRRRRRRRRRRR* ]] && echo yes || echo no)|$([[ "$_o" == *SSSSSSSSSSSS* ]] && echo yes || echo no)"
done
_l35="$(zb_rec_status_line 1 "$S" build "$(zb_rec_move "$S" review_lenses RLLOCK-1 "$(printf -- '-----%s RSA Private KEY-----\nMIIEcasebody' BEGIN)" 2>&1)")"
assert_eq "[D35] the status line cuts a private key whatever its case" "no" "$([[ "$_l35" == *casebody* ]] && echo yes || echo no)"

# ── D36 ──────────────────────────────────────────────────────────────────────
_ppl "$T/fresh.json" "" terminal > "$T/d36.out" 2> "$T/d36.err"; _rc=$?
assert_eq "[D36] a run's first draw: rc 0, nothing drawn, nothing said" "0||" "$_rc|$(cat "$T/d36.out")|$(cat "$T/d36.err")"
mkdir "$T/dirstore.json"
_l36="$(zb_rec_status_line 2 "$T/dirstore.json" build)"
assert_eq "[D36] a file that is a folder: move it aside, never make it readable" "yes|no" \
    "$([[ "$_l36" == *"$T/dirstore.json is a folder: move it aside"* ]] && echo yes || echo no)|$([[ "$_l36" == *readable* ]] && echo yes || echo no)"

# ── D37 ──────────────────────────────────────────────────────────────────────
mkdir "$T/dir37.json"
_ppl "$T/dir37.json" "" terminal > /dev/null 2> "$T/d37p.err"; _r1=$?
zb_rec_render_prompt "$(zb_rec_message engine x RLLOCK-1 "" "$S")" "$S" "$T/dir37.json" > /dev/null 2> "$T/d37m.err"; _r2=$?
assert_eq "[D37] a draw from a file that is a folder: rc 2, move it aside" "2|2|yes|yes" \
    "$_r1|$_r2|$(grep -q "$T/dir37.json is a folder: move it aside" "$T/d37p.err" && echo yes || echo no)|$(grep -q "$T/dir37.json is a folder: move it aside" "$T/d37m.err" && echo yes || echo no)"
for _bad in null '[]' '"x"'; do
    _o="$(zb_rec_render_prompt "$_bad" "$S" 2> "$T/d37b.err")"; _rc=$?
    assert_eq "[D37] a message that is not a JSON object ($_bad): the caller's, rc 3, nothing drawn, zb_rec_message named" "3||yes" \
        "$_rc|$_o|$(grep -q zb_rec_message "$T/d37b.err" && echo yes || echo no)"
done

# ── D38 ──────────────────────────────────────────────────────────────────────
# One record per character, each a token split by it; then the draws.
_W="$T/allinv.json"; _n=0; _L=ABCDEFGHIJKLMNOPQRSTUVWXYZ
_codes="00AD 034F 115F 1160 17B4 17B5 180B 180F 200B 200C 200D 2060 2064 2065 206A 206F 3164 FE00 FE0F FEFF FFA0 FFF0 FFF8 1BCA0 1BCA3 1D173 1D17A E0000 E0041 E0100 E01EF E0FFF 0001 001F 007F 009F 061C 200E 2028 202E 2066 2069 0600 0605 06DD 070F 0890 0891 08E2 FFF9 FFFB 110BD 110CD 13430 13438 13439 1343F"
_ops38="["
for _h in $_codes; do
    printf -v _ch "\\U$(printf %08X "$((16#$_h))")"
    _ops38+="$(jq -cn --arg c "RLI${_L:_n / 26:1}${_L:_n % 26:1}" --arg t "U+$_h ghp_QQQQQQ${_ch}QQQQQQQQQQQQQQQQQQQQQQQQQQQQQQ" '{op: "new", kind: "finding", code: $c, text: $t}'),"
    _n=$((_n + 1))
done
zb_rec_apply "$_W" review_lenses "${_ops38%,}]" > /dev/null
for _w in markdown terminal; do
    _o="$(_ppl "$_W" "$_W" "$_w")"
    _leak=""; while IFS= read -r _l; do [[ "$_l" == *QQQQQQ* ]] && _leak+="${_l%% ghp*} "; done <<< "$_o"
    assert_eq "[D38] no invisible or control character inside a secret hides it ($_w)" "" "$_leak"
done
_o="$(_prm "$_W" RLIAE-1 RLIAZ-1 RLIBH-1 RLIBO-1)"; _rc=$?
assert_eq "[D38] …in a prompt too (U+17B4, U+1D17A, U+007F, U+2069)" "0|4|no" "$_rc|$(grep -c '^RLI' <<< "$_o")|$([[ "$_o" == *QQQQQQ* ]] && echo yes || echo no)"
_Y="$T/idinv.json"; _YK="$T/idinv.keep"
_new "$_Y" finding RLOLDY "placeholder"; cp "$_Y" "$_YK"
_new "$_Y" finding RLNEWY "new one"
zb_rec_field "$_Y" review_lenses RLOLDY-1 quote "$(jq -n '"see RLNEWY󠄀-1 and RL᠏NEWY-1"')"; _rc=$?
_o="$(_ppl "$_Y" "$_YK" terminal)"
assert_eq "[D38] an id split by an invisible character is still hidden" "0|no" "$_rc|$([[ "$_o" == *NEWY-1* ]] && echo yes || echo no)"
_E8="$T/emoji.json"
_new "$_E8" requirement RLEMOJ "a requirement" "$(jq -n '{source: {issue_text: "⚠️ the run must stop", part: "Goal­line"}}')"
_o="$(_ppl "$_E8" "$_E8" terminal)"
assert_eq "[D38] a field with an invisible character and no secret is drawn, not masked" "no|yes" \
    "$([[ "$_o" == *secret* ]] && echo yes || echo no)|$([[ "$_o" == *"the run must stop"* ]] && echo yes || echo no)"

# ── D37 (a file with no read permission) ─────────────────────────────────────
cp "$S" "$T/shut37.json"; chmod 000 "$T/shut37.json"
if [[ -r "$T/shut37.json" ]]; then
    echo "  (D37: running as a user who reads any file; the unreadable file is not tried)"
else
    _ppl "$T/shut37.json" "" terminal > /dev/null 2> "$T/s37.err"; _rc=$?
    assert_eq "[D37] a file with no read permission: rc 2, make it readable" "2|yes" "$_rc|$(grep -q "make $T/shut37.json readable" "$T/s37.err" && echo yes || echo no)"
fi
chmod 600 "$T/shut37.json"

# ── D32 (the caller's shell options) ─────────────────────────────────────────
shopt -u nocasematch
zb_rec_status_line 1 "$S" build "$(printf -- '-----%s RSA PRIVATE KEY-----' BEGIN)" > /dev/null
assert_eq "[D32] the status line gives back the caller's nocasematch" "off" "$(shopt -q nocasematch && echo on || echo off)"

# ── D39 ──────────────────────────────────────────────────────────────────────
_msg39="$(zb_rec_move "$S" review_lenses RLLOCK-1 $'ghp_QQQQQQQQQQQQQQQQQQ​QQQQQQQQQQQQQQQQQQ' 2>&1)"; _r39=$?
_l39="$(zb_rec_status_line "$_r39" "$S" build "$_msg39")"
assert_eq "[D39] an invisible character inside a secret does not hide it on the status line" "1|no|yes" \
    "$_r39|$([[ "$_l39" == *QQQQQQ* ]] && echo yes || echo no)|$([[ "$_l39" == *secret* ]] && echo yes || echo no)"
_msg39b="$(zb_rec_move "$S" review_lenses RLLOCK-1 $'x\e[2J\e]8;;http://e\ay' 2>&1)"; _r39b=$?
_l39b="$(zb_rec_status_line "$_r39b" "$S" build "$_msg39b")"
assert_eq "[D39] no escape sequence reaches the status line" "1|no|no" \
    "$_r39b|$([[ "$_l39b" == *$'\e'* ]] && echo yes || echo no)|$([[ "$_l39b" == *$'\a'* ]] && echo yes || echo no)"

# ── D40 ──────────────────────────────────────────────────────────────────────
for _bad in '{}' '{"carry":["RLLOCK-1"]}' '{"carries":"RLLOCK-1"}' '{"carries":[1]}' '{"carries":["RLLOCK-1"],"seen":"x"}' '{"carries":["RLLOCK-1"],"owes":"RLLOCK-1"}' '{"carries":["RLLOCK-1"],"seen":{"RLLOCK-1":"open"}}'; do
    _o="$(zb_rec_render_prompt "$_bad" "$S" 2> "$T/d40.err")"; _rc=$?
    assert_eq "[D40] not a message ($_bad): the caller's, rc 3, nothing drawn, zb_rec_message named" "3||yes" \
        "$_rc|$_o|$(grep -q zb_rec_message "$T/d40.err" && echo yes || echo no)"
done
_o="$(zb_rec_render_prompt "$(zb_rec_message engine x "" "" "$S")" "$S" 2>&1)"; _rc=$?
assert_eq "[D40] a message carrying nothing, made by its writer: rc 0, nothing drawn" "0|" "$_rc|$_o"

# ── D41 ──────────────────────────────────────────────────────────────────────
_F="$T/objctl.json"
_new "$_F" requirement RLOBCT "a requirement" "$(jq -n '{source: {issue_text: ("token ghp_QQQQQQ\u0001" + ("Q" * 30) + " here")}}')"
_F2="$T/marks.json"
_new "$_F2" finding RLMARK $'a\x01b ‮rt ghp_QQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQ'
for _w in markdown terminal; do
    _o="$(_ppl "$_F" "$_F" "$_w")"
    assert_eq "[D41] a control character inside a secret in an object field does not hide it ($_w)" "no" "$([[ "$_o" == *QQQQQQ* ]] && echo yes || echo no)"
    _o="$(_ppl "$_F2" "$_F2" "$_w")"
    assert_eq "[D41] a text holding a secret is drawn with its marks taken out ($_w)" "no|no|yes" \
        "$([[ "$_o" == *QQQQQQ* ]] && echo yes || echo no)|$([[ "$_o" == *$'\x01'* || "$_o" == *$'‮'* || "$_o" == *$'�'* ]] && echo yes || echo no)|$([[ "$_o" == *"ab rt"* ]] && echo yes || echo no)"
done
_o="$(_prm "$_F" RLOBCT-1)"
assert_eq "[D41] …in a prompt too" "no" "$([[ "$_o" == *QQQQQQ* ]] && echo yes || echo no)"
_G3="$T/short.json"; _G3K="$T/short.keep"
_new "$_G3" finding RLOLD "placeholder"; cp "$_G3" "$_G3K"
_new "$_G3" requirement RLNEW "new"
zb_rec_field "$_G3" review_lenses RLOLD-1 quote '"see RLNEW-1"'; _rc=$?
_o="$(_ppl "$_G3" "$_G3K" terminal)"
assert_eq "[D41] an unsaved id with a 3-character code is hidden" "0|no|yes" "$_rc|$([[ "$_o" == *RLNEW* ]] && echo yes || echo no)|$([[ "$_o" == *RLOLD-1* ]] && echo yes || echo no)"
shopt -s nocasematch
zb_rec_status_line 1 "$S" build "$(printf -- '-----%s RSA PRIVATE KEY-----' BEGIN)" > /dev/null
assert_eq "[D41] the status line gives back nocasematch when the caller had it on" "on" "$(shopt -q nocasematch && echo on || echo off)"
shopt -u nocasematch
printf '{x' > "$T/fork.json"; mkdir "$T/forkdir.json"; : > "$T/fork.pids"
_G3S="$T/short-saved"; mkdir -p "$_G3S"; cp "$_G3K" "$_G3S/short.json"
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
    zb_rec_status_line 1 "$_G3" build "change 1: RLNEW-1 and RLOLD-1 refused, token=abcdefghijk" "$_G3S" >> "$T/fork.out" 2>> "$T/fork.err"
    zb_rec_status_line 1 "$_G3" build "RLNEW-1 RLOLD-1 RLNEW-2 RLOLD-2 RLNEW-3 RLOLD-3 RLNEW-4 RLOLD-4 RLNEW-5" "$_G3S" >> "$T/fork.out" 2>> "$T/fork.err"
    zb_rec_status_line 2 "$T/forkdir.json" build "could not write" "$_G3S" >> "$T/fork.out" 2>> "$T/fork.err"
    trap - DEBUG; set +T; PATH="$_sp"
    if grep -qv "^$_main\$" "$T/fork.pids"; then echo forked; else echo same; fi > "$T/fork.res"
)
assert_eq "[D41] the status line starts no process: rc 2 with or without the library's words, rc 1 hiding ids by lookup and by index, rc 2 on a folder" "same||yes|yes|2" \
    "$(cat "$T/fork.res" 2>/dev/null)|$(cat "$T/fork.err" 2>/dev/null)|$(grep -q 'fork.json names why; put back its saved copy' "$T/fork.out" && echo yes || echo no)|$(grep -q 'forkdir.json is a folder: move it aside' "$T/fork.out" && echo yes || echo no)|$(grep -c 'a new requirement' "$T/fork.out")"

# ── D43 ──────────────────────────────────────────────────────────────────────
_C3="$T/ctlfirst.json"
_new "$_C3" finding RLCTLF $'a password=\x01abcdefg here' '{"quote":"token=\u0002$hunter2hunter2 there"}'
for _w in markdown terminal; do
    _o="$(_ppl "$_C3" "$_C3" "$_w")"
    assert_eq "[D43] the drawing holds nothing the secret scan flags ($_w)" "clean" "$(zbuild_scan_secret_content "$_o" > /dev/null && echo flagged || echo clean)"
done
_o="$(_prm "$_C3" RLCTLF-1)"
assert_eq "[D43] …in a prompt too" "clean" "$(zbuild_scan_secret_content "$_o" > /dev/null && echo flagged || echo clean)"

# ── D44 ──────────────────────────────────────────────────────────────────────
_MD="$T/mdgrow.json"
_new "$_MD" finding RLMDGR 'api_key=1234567 in the fixture; token:abcdefg; token=****' '{"quote":"token=&&& and password=<<<"}'
_o="$(_ppl "$_MD" "$_MD" markdown)"
assert_eq "[D44] markdown escaping cannot make a value the secret scan flags; the mark is escaped" "clean|yes|yes|no" \
    "$(zbuild_scan_secret_content "$_o" > /dev/null && echo flagged || echo clean)|$([[ "$_o" == *"in the fixture"* ]] && echo yes || echo no)|$([[ "$_o" == *"&lt;secret&gt;"* ]] && echo yes || echo no)|$([[ "$_o" == *"<secret>"* ]] && echo yes || echo no)"

# ── D45 ──────────────────────────────────────────────────────────────────────
: > "$T/e45.json"; printf '{"bad":1}' > "$T/b45.json"
for _c in e45 b45; do
    _ppl "$T/$_c.json" "$S" terminal > /dev/null 2> "$T/$_c.err"
    assert_eq "[D45] a $_c file: put back its saved copy, never start it again" "yes|no" \
        "$(grep -q "put back its saved copy (the run's state branch) once zb_rec_check finds it sound: never start it again" "$T/$_c.err" && echo yes || echo no)|$(grep -q 'start a new' "$T/$_c.err" && echo yes || echo no)"
done
_l45="$(zb_rec_status_line 2 "$T/b45.json" build "" "$T")"
assert_eq "[D45] the status line says the same" "yes|no" \
    "$([[ "$_l45" == *"put back its saved copy"* ]] && echo yes || echo no)|$([[ "$_l45" == *"start a new"* ]] && echo yes || echo no)"

# ── D34 (each touched form alone) ────────────────────────────────────────────
_J2="$T/touch2.json"; _J2K="$T/touch2.keep"
_new "$_J2" finding RLTCHA "placeholder"; cp "$_J2" "$_J2K"
_new "$_J2" requirement RLNEW "new five"
_new "$_J2" requirement RLFSTG "new six"
_new "$_J2" finding RLTCHB "see 2RLNEW-1 here"
_new "$_J2" finding RLTCHC "see ABRLFSTG-1 here"
_new "$_J2" finding RLTCHD "see SEE-RLFSTG-1 here"
_o="$(_ppl "$_J2" "$_J2K" terminal)"
assert_eq "[D34] each touched form alone, with no bare copy beside it: hidden" "no|no|3" \
    "$([[ "$_o" == *RLNEW-1* ]] && echo yes || echo no)|$([[ "$_o" == *RLFSTG-1* ]] && echo yes || echo no)|$(grep -c 'new requirement here' <<< "$_o")"

# ── D50 ──────────────────────────────────────────────────────────────────────
_LB="$T/linebreak.json"
_new "$_LB" finding RLLBRK $'token=\nabcd and password:\nxyz1 and secret=\n\nab'
_o="$(_ppl "$_LB" "$_LB" markdown)"
assert_eq "[D50] a keyword at a line end and a short value on the next make no line the scan flags" "clean|yes" \
    "$(zbuild_scan_secret_content "$_o" > /dev/null && echo flagged || echo clean)|$([[ "$_o" == *"abcd and"* ]] && echo yes || echo no)"

# ── D52 ──────────────────────────────────────────────────────────────────────
_KW="$T/onekw.json"
_new "$_KW" finding RLKWAA 'token=**** in a fixture'
_new "$_KW" finding RLKWAB 'password=<<<< in a fixture'
_new "$_KW" finding RLKWAC 'TOKEN=&&&& in a fixture'
_new "$_KW" finding RLKWAD 'secret=$$$$ in a fixture'
_new "$_KW" finding RLKWAE 'apikey=!!!! in a fixture'
_new "$_KW" finding RLKWAF 'passwd=~~~~ in a fixture'
_o="$(_ppl "$_KW" "$_KW" markdown)"; _fl=""
while IFS= read -r _l; do zbuild_scan_secret_content "$_l" > /dev/null && _fl+="${_l%% (*} "; done <<< "$_o"
assert_eq "[D52] one keyword per line, any case: no drawn line the scan flags" "" "$_fl"

# ── D53 ──────────────────────────────────────────────────────────────────────
_M="$T/many.json"; _MK="$T/many.keep"
_new "$_M" finding RLOLDM "placeholder"; cp "$_M" "$_MK"
zb_rec_apply "$_M" review_lenses "$(jq -cn '[range(1; 13) | {op: "new", kind: "requirement", code: "RLMANY", text: "many \(.)"}]')" > /dev/null
_new "$_M" requirement RLUTF8 "a digit in the code"
_new "$_M" test RLABC "a test"
_new "$_M" finding RLMNYA "see RLMANY-12 and RLMANY-1 and RLUTF8-1"
_new "$_M" finding RLMNYB "see RLABC-1oken=abcdefgh12 now"
_new "$_M" finding RLMNYC "commit 12345F1234567"
for _w in markdown terminal; do
    _o="$(_ppl "$_M" "$_MK" "$_w")"
    _plain="${_o//$'​'/ }"
    assert_eq "[D53] ids numbered 10+ or with a digit in the code hidden, one id never cut from a longer; no secret spelt by a hidden id; F is hex ($_w)" "no|no|no|clean|no" \
        "$([[ "$_o" == *RLMANY-12* ]] && echo yes || echo no)|$([[ "$_o" == *requirement2* ]] && echo yes || echo no)|$([[ "$_o" == *RLUTF8-1* ]] && echo yes || echo no)|$(zbuild_scan_secret_content "$_o" > /dev/null && echo flagged || echo clean)|$([[ "$_w" == markdown && "$_plain" =~ [0-9a-fA-F]{7} ]] && echo yes || echo no)"
done

# ── D54: an answer's own words are cleaned when drawn ────────────────────────
_ew="$T/records-words.json"; zb_rec_new_v _id "$_ew" lens finding RLWORD "words"
_ea="$T/records-wordans.json"; zb_rec_new_v _id "$_ea" test finding TEWORD "x"
zb_rec_answer "$_ea" test "$(zb_rec_message engine test "RLWORD-1" "" "$_ew")" RLWORD-1 fixed "holds" > /dev/null
jq --arg e $'open\e]52;c;Zm9v\a' --arg f $'answered\e[2J\a' '.answers[0].seen = $e | .answers[0].state = $f' "$_ea" > "$_ea.x" && mv "$_ea.x" "$_ea"
for _w in terminal markdown; do
    _o="$(zb_rec_render_people "$T/no-saved-words" "$_w" "$_ew" "$_ea")"
    assert_eq "[D54] an answer's state and seen words holding control sequences are drawn without them ($_w)" "no" "$([[ "$_o" == *$'\e'* || "$_o" == *$'\a'* ]] && echo yes || echo no)"
done
_o="$(zb_rec_render_prompt "$(zb_rec_message engine lens "RLWORD-1" "" "$_ew" "$_ea")" "$_ew" "$_ea" 5<<< "$(zb_rec_message engine lens "RLWORD-1" "" "$_ew" "$_ea")")"
assert_eq "[D54] the same in the prompt" "no" "$([[ "$_o" == *$'\e'* || "$_o" == *$'\a'* ]] && echo yes || echo no)"

# ── D55: the status line is printable ASCII to its end; a kind is a kind ─────
_sx="$T/stage-raw.json"; printf '{"id":"TEFOO-1","kind":"x\033]0;PWNED\007\nFAKE STATUS: y"' > "$_sx"
_o="$(zb_rec_status_line 1 "$_sx" test "no move for TEFOO-1 from written to x")"
assert_eq "[D55] a kind read from a broken file brings no control, no forged text: said as a new record" "no|no|yes" \
    "$([[ "$_o" =~ [^\ -~] ]] && echo yes || echo no)|$([[ "$_o" == *FAKE* || "$_o" == *PWNED* ]] && echo yes || echo no)|$([[ "$_o" == *"a new record"* ]] && echo yes || echo no)"

# ── D56: an id any saved file holds may be shown, records file or not ────────
_sd="$T/saved-other"; mkdir -p "$_sd"; printf '{"requirements":[{"id":"RQFSTG-1"}]}\n' > "$_sd/requirements.json"
printf '{\n  "issue_text": "see RQGONE-2 and \\"id\\": \\"RQGONE-2\\""\n}\n' > "$_sd/intake-result.json"
printf '{\n  "requirements": [\n    {\n      "id": "RQPRTY-3"\n    }\n  ]\n}\n' > "$_sd/pretty.json"
_rf="$T/records-cites.json"; zb_rec_new_v _id "$_rf" lens finding RLCITE "breaks RQFSTG-1, RQPRTY-3 and RQGONE-2"
_o="$(zb_rec_render_people "$_sd" terminal "$_rf")"
assert_eq "[D56] people: an id a saved file holds as an object's id is shown (pretty-printed too); one only named in a saved text is not" "yes|yes|no" \
    "$([[ "$_o" == *RQFSTG-1* ]] && echo yes || echo no)|$([[ "$_o" == *RQPRTY-3* ]] && echo yes || echo no)|$([[ "$_o" == *RQGONE-2* ]] && echo yes || echo no)"
_o="$(zb_rec_status_line 1 "$_rf" lens "no move for RQFSTG-1, RQPRTY-3 or RQGONE-2" "$_sd")"
assert_eq "[D56] the status line the same" "yes|yes|no" \
    "$([[ "$_o" == *RQFSTG-1* ]] && echo yes || echo no)|$([[ "$_o" == *RQPRTY-3* ]] && echo yes || echo no)|$([[ "$_o" == *RQGONE-2* ]] && echo yes || echo no)"

_m9="no move for RQFSTG-1, RQPRTY-3 or RQGONE-2"; for _i in 1 2 3 4 5 6 7; do _m9+=" RLNONE-$_i"; done
_o="$(zb_rec_status_line 1 "$_rf" lens "$_m9" "$_sd")"
assert_eq "[D56] the status line the same with more than eight ids (the saved files indexed once)" "yes|yes|no" \
    "$([[ "$_o" == *RQFSTG-1* ]] && echo yes || echo no)|$([[ "$_o" == *RQPRTY-3* ]] && echo yes || echo no)|$([[ "$_o" == *RQGONE-2* ]] && echo yes || echo no)"

_sq="$T/saved-strings"; mkdir -p "$_sq"; printf '{"cites":["RQGONE-4"],"note":"RQGONE-5","x\\"id": "RQGONE-6"}\n' > "$_sq/notes.json"
_rq="$T/records-strs.json"; zb_rec_new_v _id "$_rq" lens finding RLSTRS "breaks RQGONE-4, RQGONE-5 and RQGONE-6"
_o="$(zb_rec_render_people "$_sq" terminal "$_rq")"
assert_eq "[D56] people: a saved string that is exactly an id, but no object's id, is not shown" "no|no|no" \
    "$([[ "$_o" == *RQGONE-4* ]] && echo yes || echo no)|$([[ "$_o" == *RQGONE-5* ]] && echo yes || echo no)|$([[ "$_o" == *RQGONE-6* ]] && echo yes || echo no)"
_m9="no move for RQGONE-4, RQGONE-5 or RQGONE-6"
_o="$(zb_rec_status_line 1 "$_rq" lens "$_m9" "$_sq")"
for _i in 1 2 3 4 5 6 7; do _m9+=" RLNONE-$_i"; done
_o+="|$(zb_rec_status_line 1 "$_rq" lens "$_m9" "$_sq")"
assert_eq "[D56] the status line the same, a key that only ends in \"id\" too, with few ids and many" "no|no|no" \
    "$([[ "$_o" == *RQGONE-4* ]] && echo yes || echo no)|$([[ "$_o" == *RQGONE-5* ]] && echo yes || echo no)|$([[ "$_o" == *RQGONE-6* ]] && echo yes || echo no)"

# ── D57: a record's own words from a file are cleaned when drawn ─────────────
_rw="$T/records-rawwords.json"; zb_rec_new_v _id "$_rw" lens finding RLRAWW "x"
jq --arg st $'open\e[31m @octocat [a](http://e.x)' --arg k $'<img src=x> \e]0;t\a' \
    '.records[0].state = $st | .records[0].kind = $k' "$_rw" > "$_rw.x" && mv "$_rw.x" "$_rw"
for _w in terminal markdown; do
    _o="$(zb_rec_render_people "$T/no-saved-raw" "$_w" "$_rw" 2>/dev/null)"
    assert_eq "[D57] a record's state and kind holding controls are drawn without them ($_w)" "no" "$([[ "$_o" == *$'\e'* || "$_o" == *$'\a'* ]] && echo yes || echo no)"
done
_o="$(zb_rec_render_people "$T/no-saved-raw" markdown "$_rw" 2>/dev/null)"
assert_eq "[D57] and in markdown links nothing, opens no HTML" "no|no" "$([[ "$_o" == *"<img"* || "$_o" == *"<b>"* ]] && echo yes || echo no)|$([[ "$_o" == *"[a](http"* ]] && echo yes || echo no)"

# ── D58: the status line keeps a path's letters, drops its controls ──────────
_pd="$T/josé"; mkdir -p "$_pd"; zb_rec_new_v _id "$_pd/records-x.json" lens finding RLPATH "x"
_o="$(zb_rec_status_line 2 "$_pd/records-x.json" lens "")"
assert_eq "[D58] a path with a letter outside ASCII is named whole" "yes" "$([[ "$_o" == *"josé/records-x.json"* ]] && echo yes || echo no)"
_o="$(zb_rec_status_line 2 "$T/x"$'\e]0;EVIL\a'".json" lens "")"
assert_eq "[D58] a path's control characters are dropped" "no" "$([[ "$_o" == *$'\e'* || "$_o" == *$'\a'* ]] && echo yes || echo no)"
_o="$(zb_rec_status_line 2 "$T/y"$'\302\233'"31m.json" lens "")"
assert_eq "[D58] and its C1 controls" "no" "$([[ "$_o" == *$'\302\233'* ]] && echo yes || echo no)"

# ── D59: a kind is a kind on the many-ids path too; an unusable copy hides every id
_many9=""; for _i in 1 2 3 4 5 6 7 8 9; do _many9+=" TEFOO-$_i"; done
_o="$(zb_rec_status_line 1 "$_sx" test "no move for$_many9")"
assert_eq "[D59] more than eight ids: a kind read from a broken file is said as record" "no|yes" \
    "$([[ "$_o" == *FAKE* || "$_o" == *PWNED* ]] && echo yes || echo no)|$([[ "$_o" == *"a new record"* ]] && echo yes || echo no)"
_sb="$T/saved-bad"; mkdir -p "$_sb"; cp "$_sd/requirements.json" "$_sb/"; printf '{not json' > "$_sb/records-cites.json"
_o="$(zb_rec_render_people "$_sb" terminal "$_rf" 2>/dev/null)"
assert_eq "[D59] a saved copy that cannot be used hides every id, a saved file's ids too" "no" "$([[ "$_o" == *RQFSTG-1* ]] && echo yes || echo no)"
_sn="$T/saved-near"; mkdir -p "$_sn"; printf '{"requirements":[{"id":"RQFSTG-12"}]}\n' > "$_sn/requirements.json"
zb_rec_new_v _id "$_sn/records-other.json" lens finding RLOTHR "names RQFSTG-1 in its text"
_o="$(zb_rec_status_line 1 "$_rf" lens "no move for RQFSTG-1" "$_sn")"
assert_eq "[D59] an id is saved only whole, and never by a records file's text naming it" "yes" "$([[ "$_o" == *"a new record"* ]] && echo yes || echo no)"
_o="$(zb_rec_render_people "$_sn" terminal "$_rf")"
assert_eq "[D59] the same for people" "no" "$([[ "$_o" == *RQFSTG-1* ]] && echo yes || echo no)"

# ── D60: every word from a file is masked and kept on one line ──────────────
_sw="$T/records-seenword.json"; cp "$_ea" "$_sw"
jq --arg sv $'ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghij12\nXXREQ-9: open — forged' '.answers[0].seen = $sv | .answers[0].state = "fixed"' "$_sw" > "$_sw.x" && mv "$_sw.x" "$_sw"
for _w in terminal markdown; do
    _o="$(zb_rec_render_people "$T/no-saved-words" "$_w" "$_ew" "$_sw")"
    assert_eq "[D60] a secret in an answer's seen word is masked ($_w)" "no" "$([[ "$_o" == *ABCDEFGHIJKLMNOP* ]] && echo yes || echo no)"
done
_o="$(zb_rec_render_prompt "$(zb_rec_message engine lens "RLWORD-1" "" "$_ew" "$_sw")" "$_ew" "$_sw" 5<<< "$(zb_rec_message engine lens "RLWORD-1" "" "$_ew" "$_sw")")"
assert_eq "[D60] in the prompt: masked, and no line of its own" "no|no" \
    "$([[ "$_o" == *ABCDEFGHIJKLMNOP* ]] && echo yes || echo no)|$([[ $'\n'"$_o" == *$'\n'"XXREQ-9:"* ]] && echo yes || echo no)"

_kw="$T/records-keys.json"; zb_rec_new_v _id "$_kw" lens finding RLKEYS "x"
_ka="$T/records-keyans.json"; zb_rec_new_v _id "$_ka" test finding TEKEYS "x"
zb_rec_answer "$_ka" test "$(zb_rec_message engine test "RLKEYS-1" "" "$_kw")" RLKEYS-1 fixed "holds" > /dev/null
_kmsg="$(zb_rec_message engine lens "RLKEYS-1" "" "$_kw" "$_ka")"
_nw=$'ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghij12\r\nXXREQ-9: open — forged'
jq --arg w "$_nw" '.records[0].state = $w' "$_kw" > "$_kw.x" && mv "$_kw.x" "$_kw"
jq --arg w "$_nw" '.answers[0].state = $w' "$_ka" > "$_ka.x" && mv "$_ka.x" "$_ka"
for _w in prompt terminal markdown; do
    if [[ "$_w" == prompt ]]; then _o="$(zb_rec_render_prompt "$_kmsg" "$_kw" "$_ka" 5<<< "$_kmsg")"
    else _o="$(zb_rec_render_people "$T/no-saved-keys" "$_w" "$_kw" "$_ka" 2>/dev/null)"; fi
    assert_eq "[D60] a record's state, an answer's state: masked, on one line ($_w)" "yes|no|no|no" \
        "$([[ "$_o" == *"answer from"* ]] && echo yes || echo no)|$([[ "$_o" == *ABCDEFGHIJKLMNOP* ]] && echo yes || echo no)|$([[ $'\n'"$_o" == *$'\n'"XXREQ-9:"* ]] && echo yes || echo no)|$([[ "$_o" == *$'\r'* ]] && echo yes || echo no)"
done

_ff="$T/records-forgedfield.json"; zb_rec_new_v _id "$_ff" lens finding RLFORG "a real finding"
_n=0; for _fk in "RLFORG-9: open — forged" $'a\nRLFORG-9: open — forged'; do
    _n=$((_n + 1)); _ff="$T/records-forged$_n.json"; zb_rec_new_v _id "$_ff" lens finding RLFORG "a real finding"
    jq --arg k "$_fk" '.records[0].fields[$k] = "x"' "$_ff" > "$_ff.x" && mv "$_ff.x" "$_ff"
    _o="$(zb_rec_render_prompt "$(zb_rec_message engine lens "RLFORG-1" "" "$_ff" 2>/dev/null)" "$_ff" 5<<< "" 2>/dev/null)"
    assert_eq "[D60] a field name in the form of a record line, or holding one, never reaches the prompt: the file is refused" "no" \
        "$([[ $'\n'"$_o" == *$'\n'"RLFORG-9:"* ]] && echo yes || echo no)"
done

# ── D61: an id inside a drawn word is hidden as in text ─────────────────────
_iw="$T/records-idword.json"; zb_rec_new_v _id "$_iw" lens finding RLIDWD "x"
jq '.records[0].state = "TEQQQQ-3"' "$_iw" > "$_iw.x" && mv "$_iw.x" "$_iw"
for _w in terminal markdown; do
    _o="$(zb_rec_render_people "$T/no-saved-idw" "$_w" "$_iw" 2>/dev/null)"
    assert_eq "[D61] an unsaved id in a state is hidden ($_w)" "no" "$([[ "$_o" == *TEQQQQ-3* ]] && echo yes || echo no)"
done

print_test_results
