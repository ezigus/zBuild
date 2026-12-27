#!/usr/bin/env bash
# tests/unit/record-render-test.sh — records drawn for a prompt and for people
# (#2676, #2677, ADR-067 §4).
#
# Why: each stage drew its prompt and its part of the status comment with code
# of its own. A record's text and fields are stored as written — newlines,
# markdown and control characters included — so every place they go needs
# them escaped for it, and an id must not reach people before the saved copy
# of its stage's file holds it. Each stage keeps its own file (#2677): a draw
# reads the files it is given, each record with every answer to it.
#
# D1  [change] a prompt shows the open records a message carries, in its order
#              and state, in the reply form: id, state and text, one line per
#              field (lists by commas, objects as JSON, quotes plain), then
#              each answer to it
# D2  [change] in a prompt, text that runs on carries on with "| ", so the
#              parser reads the drawn lines as no new record and no field
# D3  [change] markdown: HTML, marks, @ and # made inert, newlines " <br> ",
#              fields and answers below
# D4  [change] terminal: control characters replaced, newlines shown as ⏎
# D5  [change] a field is escaped in every place, as a text is
# D6  [change] every control but tab and newline is replaced, the edges of each
#              range too
# D7  [change] GitHub links nothing: no GH-n, URL, www. or commit, any case
# D8  [change] a prompt draws an owed closed record, and a record carried twice
#              once; one the message does not carry is not drawn
# D9  [change] a file that cannot be used, a carried record no file holds, a
#              message zb_rec_message did not make, or an unknown place: rc 2,
#              said so, nothing drawn
# D10 [change] each draw runs one jq
# D11 [change] a long text is drawn whole in markdown
# D12 [change] an id reaches people only once a saved copy in the saved folder
#              holds it, whichever stage's file: every other id, whatever its
#              dash, is shown as new, wherever it is written
# D13 [change] no saved copy yet: rc 0, no id; a saved copy that cannot be
#              used: rc 3, no id, said why; no saved folder named: rc 3
# D14 [change] the status line: nothing for rc 0; rc 1 in the library's own
#              words, masked, an id no saved copy holds said as new
# D15 [change] the status line for rc 2: the file cannot be used, what to do
#              first, the library's words last
# D16 [change] the status line starts no process
# D20 [change] (D-3, decided with the user 2026-12-15) a finding that names
#             several kinds (a failing test: test and change) tells the stage
#             shown it that a stage of each kind is shown it: it looks for a
#             change of its own kind only, and makes none that is not the right fix
# D17 [change] no answer takes a record out of a prompt (there are no
#              verdicts, decided 2026-12-05); for people each stage's status
#              since the latest change is drawn beside the state
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "records drawn for a prompt and for people (#2676, #2677, ADR-067 §4)"
setup_test_env "record-render"
# The test stages it writes as, declared as a manifest declares a stage (audit F6).
zb_test_record_stages clocker:CL:finding dasher:DA:finding fiver:FV:finding hcer:HC:finding proser:PR:finding review_lenses:RL:finding,requirement
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"; zb_test_rules_object_source   # a field of every JSON type
# shellcheck source=../../scripts/lib/record-render.sh
source "$REPO_ROOT/scripts/lib/record-render.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"

T="$(cd "$TEST_TEMP_DIR" && pwd)"; _ops=""; _probs=""
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
# Ids the writers set by name (zb_rec_new_v), declared here for shellcheck.
_ct="" _ida="" _idb="" _idn="" _ta1="" _ta2="" _dp="" _rq="" _hp="" _dq="" _r3=""
_yes() { "$@" && echo yes || echo no; }
_has() { [[ "$1" == *"$2"* ]] && echo yes || echo no; }
SV="$T/saved"; mkdir -p "$SV"
LN="$T/records-lens.json"; IN="$T/records-intake.json"; BU="$T/records-build.json"
zb_rec_new_v _id "$LN" review_lenses finding RLLOCK $'the lock is not released\non error' \
    '{"severity":"high","about":"RQTIME-1","fix":"change","quote":"scripts/a.sh | trap \"flock -u 9\" EXIT","proven":true}'
zb_rec_new_v _id "$LN" review_lenses finding RLDONE "an old finding"
zb_rec_move "$LN" review_lenses RLDONE-1 closed
zb_rec_new_v _id "$IN" intake requirement RQTIME "the run stops at 345 minutes"
zb_rec_move "$IN" intake RQTIME-1 removed
zb_rec_new_v _id "$IN" intake requirement RQOPEN "a requirement with a source" '{"source":{"part":"Goal","line":3}}'
_ans() { local _f="$1" _b="$2" _i="$3" _w="$4" _t="$5"; shift 5
    zb_rec_answer "$_f" "$_b" "$(zb_rec_message engine "$_b" "$_i" "$_i" "$@")" "$_i" "$_w" "$_t"; }   # <file> <by> <id> <word> <text> <raiser files…>
_ans "$BU" build RLLOCK-1 fixed $'released in the trap\nsee a.sh' "$LN"
cp "$LN" "$IN" "$BU" "$SV/"

# ── D1 ───────────────────────────────────────────────────────────────────────
_m="$(zb_rec_message engine build "RQOPEN-1 RLLOCK-1 RLDONE-1 RQTIME-1" "RLLOCK-1" "$LN" "$IN" "$BU")"
_p="$(zb_rec_render_prompt "$_m" "$LN" "$IN" "$BU")"; _rc=$?
_want=$'RQOPEN-1: open — a requirement with a source\nsource: {"part":"Goal","line":3}\n\nRLLOCK-1: open — the lock is not released\n| on error\nseverity: high\nabout: RQTIME-1\nfix: change\nquote: scripts/a.sh | trap "flock -u 9" EXIT\nproven: true\nanswered fixed (seen open) — released in the trap\n| see a.sh'
assert_eq "[D1] the open records it carries, in the reply form, in the message's order, each answer below" "0|$_want" "$_rc|$_p"
assert_eq "[D1] closed records are not shown (a closed finding, a removed requirement)" "no|no" "$(_has "$_p" RLDONE-1)|$(_has "$_p" "RQTIME-1:")"

# ── D2 ───────────────────────────────────────────────────────────────────────
E="$T/records-esc.json"
zb_rec_new_v _id "$E" review_lenses finding RLESCP $'first line\nRLFAKE: open — not a record\nseverity: low\nbell\x07 and \x1b[31mred\x1b[0m'
_me="$(zb_rec_message engine review_lenses RLESCP-1 "" "$E")"
_pe="$(zb_rec_render_prompt "$_me" "$E")"
assert_eq "[D2] text that runs on carries on with | , so no line reads as a record or a field" \
    $'RLESCP-1: open — first line\n| RLFAKE: open — not a record\n| severity: low\n| bell� and �[31mred�[0m' "$_pe"
zb_rec_reply_ops_v _ops _probs "$E" "$_me" '{"by": "review_lenses", "prefix": "RL", "creates": ["finding"]}' "$_pe"
assert_eq "[D2] read back by the parser, the drawn lines make no new record and no field" "0|reword" "$?|$(jq -r '[.[].op] | join(",")' <<< "$_ops")"

# ── D3 ───────────────────────────────────────────────────────────────────────
M="$T/records-md.json"
zb_rec_new_v _id "$M" review_lenses finding RLMARK $'<b>x</b> & *bold* `code` [l](u) @alice #12\nsecond line' '{"severity":"high"}'
cp "$M" "$SV/"
_md="$(zb_rec_render_people "$SV" markdown "$M")"; _rc=$?
assert_eq "[D3] markdown: id, state and escaped text, fields below" \
    $'0|- **RLMARK-1** (open): &lt;b&gt;x&lt;/b&gt; &amp; \\*bold\\* \\`code\\` \\[l\\](u) @​alice #​12 <br> second line\n  - severity: high' "$_rc|$_md"
_mb="$(zb_rec_render_people "$SV" markdown "$LN" "$BU")"
assert_eq "[D3] an answer is drawn below its record, naming its stage" "yes" "$(_has "$_mb" $'\n  - answer from build (fixed, seen open): released in the trap <br> see a.sh')"

# ── D4 ───────────────────────────────────────────────────────────────────────
cp "$E" "$SV/"
assert_eq "[D4] terminal: control characters replaced, newlines shown as ⏎" \
    $'RLESCP-1 [open] first line ⏎ RLFAKE: open — not a record ⏎ severity: low ⏎ bell� and �[31mred�[0m' "$(zb_rec_render_people "$SV" terminal "$E")"
assert_eq "[D4] an answer in a terminal" "yes" "$(_has "$(zb_rec_render_people "$SV" terminal "$LN" "$BU")" $'\n    answer from build [fixed, seen open]: released in the trap ⏎ see a.sh')"

# ── D5 ───────────────────────────────────────────────────────────────────────
Q="$T/records-q.json"
zb_rec_new_v _id "$Q" review_lenses finding RLQUOT "x" '{"quote":"a.sh | <b>@bob</b>\nRLFAKE: open — injected\u001b[1m"}'
cp "$Q" "$SV/"
assert_eq "[D5] a field runs on with | in a prompt" $'RLQUOT-1: open — x\nquote: a.sh | <b>@bob</b>\n| RLFAKE: open — injected�[1m' \
    "$(zb_rec_render_prompt "$(zb_rec_message engine x RLQUOT-1 "" "$Q")" "$Q")"
_qm="$(zb_rec_render_people "$SV" markdown "$Q")"; _z=$'​'
assert_eq "[D5] a field is escaped in markdown" "yes|no|no" "$(_has "$_qm" "  - quote: a.sh \\| &lt;b&gt;@${_z}bob&lt;/b&gt; <br> RLFAKE:${_z} open")|$(_has "$_qm" "<b>")|$(_has "$_qm" $'\x1b')"
assert_eq "[D5] a field is escaped for a terminal" $'RLQUOT-1 [open] x\n    quote: a.sh | <b>@bob</b> ⏎ RLFAKE: open — injected�[1m' "$(zb_rec_render_people "$SV" terminal "$Q")"
# A finding whose quote is its text: its words once, in the stage's own section too.
QO="$T/records-qo.json"
zb_rec_new_v _id "$QO" review_lenses finding RLONCE "the plan names no test" '{"quote":"the plan names no test","severity":"low"}'
assert_eq "[#2834/PW8] a finding whose quote is its text shows its words once in a prompt" $'RLONCE-1: open — the plan names no test\nseverity: low' \
    "$(zb_rec_render_prompt "$(zb_rec_message engine x RLONCE-1 "" "$QO")" "$QO")"

# ── D6 ───────────────────────────────────────────────────────────────────────
C="$T/records-c.json"
zb_rec_new_v _id "$C" review_lenses finding RLCTRL $'a\x7fb\u009bc\x0bd\x1ce\x1ff\rg\th\u202ei\u2066j\u2028k\u2029l\u200fm'
zb_rec_new_v _id "$C" review_lenses finding RLEDGE $'a\x08b\x1fc\x7fd\u009fe\u200ef\u2028g\u202eh\u2066i\u2069j k'
cp "$C" "$SV/"
assert_eq "[D6] every control but tab and newline is replaced, the edges of each range too; a tab stays" \
    $'RLCTRL-1 [open] a�b�c�d�e�f�g\th�i�j�k�l�m\nRLEDGE-1 [open] a�b�c�d�e�f�g�h�i�j k' "$(zb_rec_render_people "$SV" terminal "$C")"
assert_eq "[D6] …in markdown too" "no|yes" "$(_has "$(zb_rec_render_people "$SV" markdown "$C")" $'\u009b')|$(_has "$(zb_rec_render_people "$SV" markdown "$C")" '�')"

# ── D7 ───────────────────────────────────────────────────────────────────────
K="$T/records-k.json"
zb_rec_new_v _id "$K" review_lenses finding RLMRKS 'a\b _c_ |d| ~e~ !f $g$ GH-12 https://x.io/a www.y.io 7498141a9e1b gh-12 WWW.y.io DEADBEEF12'
cp "$K" "$SV/"
assert_eq "[D7] every mark escaped; no GH-n, URL, www. or hash links, whatever the case" \
    '- **RLMRKS-1** (open): a\\b \_c\_ \|d\| \~e\~ \!f \$g\$ GH'$'​''-12 https:'$'​''//x.io/a www'$'​''.y.io 749814'$'​''1a9e1b gh'$'​''-12 WWW'$'​''.y.io DEADBE'$'​''EF12' \
    "$(zb_rec_render_people "$SV" markdown "$K")"

# ── D8 ───────────────────────────────────────────────────────────────────────
_m8="$(zb_rec_message engine build "RLLOCK-1 RLDONE-1 RLLOCK-1" "RLDONE-1" "$LN")"
_p8="$(zb_rec_render_prompt "$_m8" "$LN")"
assert_eq "[D8] an owed closed record is drawn; a record carried twice, once" "1|yes" "$(grep -c '^RLLOCK-1:' <<< "$_p8")|$(_has "$_p8" 'RLDONE-1: closed — an old finding')"
assert_eq "[D8] a record the message does not carry is not drawn" "no" "$(_has "$(zb_rec_render_prompt "$(zb_rec_message engine build RLLOCK-1 "" "$LN" "$IN")" "$LN" "$IN")" "RQOPEN-1:")"

# ── D9 ───────────────────────────────────────────────────────────────────────
printf '{"broken":' > "$T/records-broken.json"
_o="$(zb_rec_render_prompt "$_m8" "$LN" "$T/records-broken.json" 2> "$T/d9.err")"; _rc=$?
assert_eq "[D9] a file that cannot be used: rc 2, said so, nothing drawn" "2||yes" "$_rc|$_o|$(_yes grep -q 'zb_rec_check' "$T/d9.err")"
_o="$(zb_rec_render_people "$SV" markdown "$T/records-broken.json" 2> /dev/null)"; _rc=$?
assert_eq "[D9] …for people too" "2|" "$_rc|$_o"
zb_rec_render_prompt "$_m" "$LN" > "$T/d9b.out" 2> "$T/d9b.err"; _rc=$?
assert_eq "[D9] a carried record no file given holds: the caller's setup, rc 3, named, nothing drawn" "3|yes|" "$_rc|$(_yes grep -q 'RQOPEN-1' "$T/d9b.err")|$(cat "$T/d9b.out")"
for _bad in '{"carries": ["RLLOCK-1"]}' '[]' 'not json' '{"carries": "RLLOCK-1", "seen": {}, "kinds": {}}'; do
    _o="$(zb_rec_render_prompt "$_bad" "$LN" 2> "$T/d9c.err")"; _rc=$?
    assert_eq "[D9] a message zb_rec_message did not make (${_bad:0:20}): the caller's, rc 3, naming it" "3||yes" "$_rc|$_o|$(_yes grep -q zb_rec_message "$T/d9c.err")"
done
zb_rec_render_people "$SV" markdwn "$LN" > /dev/null 2>&1; _rc=$?
assert_eq "[D9] an unknown place: the caller's, rc 3" "3" "$_rc"
ZBUILD_RECORD_RULES="$T/no-rules" bash -c 'source "$1/scripts/lib/record-render.sh"; zb_rec_render_prompt "$2" "$3" > /dev/null 2>&1; a=$?; zb_rec_render_people "$4" terminal "$3" > /dev/null 2>&1; echo "$a|$?"' _ "$REPO_ROOT" "$_m8" "$LN" "$SV" > "$T/d9r.out"
assert_eq "[D9] a jq or setup failure under a draw stays rc 3, never a file that cannot be used" "3|3" "$(cat "$T/d9r.out")"

# ── D10 ──────────────────────────────────────────────────────────────────────
_sh="$T/shim"; mkdir -p "$_sh"; : > "$T/execs"
for _b in jq cat sed awk; do _w="$(command -v "$_b")" && printf '#!/bin/bash\nprintf "%%s\\n" %s >> "%s"\nexec "%s" "$@"\n' "$_b" "$T/execs" "$_w" > "$_sh/$_b" && chmod +x "$_sh/$_b"; done
# shellcheck disable=SC2123  # only the counted programs on PATH, on purpose
( PATH="$_sh"; zb_rec_render_prompt "$_m" "$LN" "$IN" "$BU" > "$T/d10a.out"; echo "$?" > "$T/d10.rc"; zb_rec_render_people "$SV" markdown "$LN" "$IN" "$BU" > "$T/d10b.out"; echo "$?" >> "$T/d10.rc" ) 2> "$T/d10.err"
# Only the counted programs are on PATH: any other fails the draw, which must
# draw and say nothing.
assert_eq "[D10] each draw runs one jq, draws, and says nothing" $'jq\njq|0 0|yes|yes|' \
    "$(cat "$T/execs")|$(tr '\n' ' ' < "$T/d10.rc" | sed 's/ $//')|$(_yes test -s "$T/d10a.out")|$(_yes test -s "$T/d10b.out")|$(cat "$T/d10.err")"

: > "$T/d10.pids"
( _main=$BASHPID; set -T; trap 'printf "%s\n" "$BASHPID" >> "$T/d10.pids"' DEBUG
  zb_rec_render_people "$SV" markdown "$LN" > /dev/null; trap - DEBUG; set +T
  sort -u "$T/d10.pids" | grep -cv "^$_main\$" > "$T/d10.forks" )
assert_eq "[D10] a draw starts one subshell, jq's" "1" "$(tr -d ' ' < "$T/d10.forks")"

# ── D11 ──────────────────────────────────────────────────────────────────────
L="$T/records-l.json"; zb_rec_new_v _id "$L" review_lenses finding RLLONG "$(printf 'a*b_%.0s' $(seq 1 12000))"
assert_eq "[D11] a long text is drawn whole in markdown (48,000 characters, every mark escaped)" "yes" "$( (( $(zb_rec_render_people "$SV" markdown "$L" | wc -c) > 72000 )) && echo yes || echo no)"

# ── D12 ──────────────────────────────────────────────────────────────────────
zb_rec_new_v _idn "$LN" review_lenses finding RLNEWW "not saved yet, about RQOPEN-1 and RLLOCK-1"
zb_rec_new_v _idq "$LN" review_lenses finding RLQUOT "points at $_idn" "{\"about\":\"$_idn\",\"fix\":\"change\"}"
_mp="$(zb_rec_render_people "$SV" markdown "$LN" "$IN")"
assert_eq "[D12] a saved id is named; an unsaved one is shown as new, wherever it is written" "yes|no|yes|yes" \
    "$(_has "$_mp" '**RLLOCK-1**')|$(_has "$_mp" "$_idn")|$(_has "$_mp" '**new finding** (open): not saved yet, about RQOPEN-1 and RLLOCK-1')|$(_has "$_mp" 'points at new finding')"
zb_rec_new_v _ida "$IN" intake requirement RQANSW "a requirement build answers"
_ans "$BU" build "$_ida" holds "covered by $_ida's test" "$IN"
_ma="$(zb_rec_render_people "$SV" terminal "$IN" "$BU")"
assert_eq "[D12] an unsaved id is hidden in an answer too" "no|yes" "$(_has "$_ma" "$_ida")|$(_has "$_ma" "covered by new requirement's test")"

zb_rec_new_v _idb "$BU" build change BUFIXX "build's change, not saved"
zb_rec_new_v _idt "$LN" review_lenses finding RLCAUS "caused by $_idb, see also TENONE-4, $(printf 'RLLOCK\u20111') and $(printf '%s\u2011%s' "${_idn%-*}" "${_idn##*-}")"
_mo="$(zb_rec_render_people "$SV" terminal "$LN")"
assert_eq "[D12] an id only a saved copy holds is shown: another stage's unsaved id, an id no file holds and one written with a look-alike dash are hidden; a saved one is shown, its dash a dash" "no|no|no|yes|yes" \
    "$(_has "$_mo" "$_idb")|$(_has "$_mo" TENONE-4)|$(_has "$_mo" "${_idn%-*}")|$(_has "$_mo" "caused by new record, see also new record")|$(_has "$_mo" 'and RLLOCK-1')"
zb_rec_new_v _id "$LN" review_lenses finding RLDSH2 "$(printf 'see %s\u02d7%s and %s\u2043%s' "${_idn%-*}" "${_idn##*-}" "${_idn%-*}" "${_idn##*-}")"
assert_eq "[D12] a modifier minus and a hyphen bullet in an id count as dashes" "no" "$(_has "$(zb_rec_render_people "$SV" terminal "$LN")" "${_idn%-*}")"
zb_rec_new_v _id "$LN" review_lenses finding RLPROS "$(printf 'RLLOCK\u20141 is open \u2014 a prose dash, and RLLOCK\u20121 one too')"
assert_eq "[D12] a look-alike dash in an id counts; a prose dash stays" "yes" \
    "$(_has "$(zb_rec_render_people "$SV" terminal "$LN")" "RLLOCK-1 is open $(printf '\u2014') a prose dash, and RLLOCK-1 one too")"
for _dc in 02D7 2010 2011 2012 2013 2014 2015 2043 2212 FE58 FE63 FF0D 2500 05BE 3161 4E00 00B7; do
    printf -v _dch "\\u$_dc"; printf -v _dch "$_dch"
    DD="$T/records-dash-$_dc.json"; zb_rec_new_v _id "$DD" dasher finding DADASH "see ${_idn%-*}${_dch}${_idn##*-} here"
    _odd="$(zb_rec_render_people "$SV" terminal "$DD")"; _rdd=$?
    assert_eq "[D12] U+$_dc in an unsaved id: hidden for people, the record drawn" "0|no|yes" "$_rdd|$(_has "$_odd" "${_idn%-*}")|$(_has "$_odd" "see new record here")"
done

PR="$T/records-prose.json"; zb_rec_new_v _id "$PR" proser finding PRTEXT "$(printf 'a 3\u00d73 grid of 10\u00a0000 rows, 2\u21923 and 5\u00b74, step a\u20141')"
zb_rec_new_v _id "$PR" proser finding PRMIXD "$(printf 'PRNEW-9 and a 3\u00d73 grid of 10\u00a0000 rows')"
assert_eq "[D12] with an id in it, the rest of the text is still drawn as written" "yes|no" \
    "$(_has "$(zb_rec_render_people "$SV" terminal "$PR")" "$(printf 'new record and a 3\u00d73 grid of 10\u00a0000 rows')")|$(_has "$(zb_rec_render_people "$SV" terminal "$PR")" PRNEW-9)"
for _w in terminal markdown; do
    assert_eq "[D12] text with no id is drawn as written: a character between digits is no dash ($_w)" "yes" \
        "$(_has "$(zb_rec_render_people "$SV" "$_w" "$PR")" "$(printf 'a 3\u00d73 grid of 10\u00a0000 rows, 2\u21923 and 5\u00b74, step a\u20141')")"
done
assert_eq "[D14] the same on the status line: no dash made between digits" "yes" \
    "$(_has "$(LC_ALL=C zb_rec_status_line 1 "$LN" build "$(printf 'a 3\u00d73 grid')")" "a 33 grid")"
# A token is read as the longest id in it: an unsaved HCLOCK-1 is never shown
# because another stage's CLOCK-1, its last five characters, is saved.
_cl="$T/hc/records-cl.json"; _hc="$T/hc/records-hc.json"; _hsv="$T/hc-saved"; mkdir -p "$T/hc" "$_hsv"
zb_rec_new_v _id "$_cl" clocker finding CLOCK "the clock"; cp "$_cl" "$_hsv/records-cl.json"
zb_rec_new_v _id "$_hc" hcer finding HCLOCK "never saved"; zb_rec_new_v _id "$_cl" clocker finding CLMORE "see HCLOCK-1 here"
assert_eq "[D12] an unsaved id is never shown because its last five characters are a saved id: for people, on the status line" "no|no" \
    "$(_has "$(zb_rec_render_people "$_hsv" markdown "$_cl" "$_hc")" HCLOCK-1)|$(_has "$(zb_rec_status_line 1 "$_cl" clocker "no record HCLOCK-1" "$_hsv")" HCLOCK-1)"
F5C="$T/records-five.json"; zb_rec_new_v _id "$F5C" fiver finding FVABC "five" ; zb_rec_new_v _id "$F5C" fiver finding FVAB1 "five with a digit"
zb_rec_new_v _id "$F5C" fiver finding FVTXT "see FVABC-1 and $(printf 'FVAB1\u20111') and API$(printf '\u2014')and that"
_o5="$(zb_rec_render_people "$T/no-saved-five" terminal "$F5C")"
assert_eq "[D12] a five-character code is hidden, a look-alike dash after a digit too; a prose dash glued to a capital stays" "no|no|yes" \
    "$(_has "$_o5" "FVABC-1")|$(_has "$_o5" "FVAB1")|$(_has "$_o5" "API$(printf '\u2014')and")"

# ── D13 ──────────────────────────────────────────────────────────────────────
_o="$(zb_rec_render_people "$T/no-saved-folder" terminal "$LN" 2> "$T/d13.err")"; _rc=$?
assert_eq "[D13] no saved copy yet: rc 0, drawn without ids, nothing said" "0|yes|no|" "$_rc|$(_has "$_o" "new finding [open]")|$(_has "$_o" RLLOCK-1)|$(cat "$T/d13.err")"
mkdir -p "$T/bad-saved/records-lens.json"
_o="$(zb_rec_render_people "$T/bad-saved" terminal "$LN" 2> "$T/d13b.err")"; _rc=$?
assert_eq "[D13] a saved copy that is a folder: rc 3, no id, named" "3|no|yes" "$_rc|$(_has "$_o" RLLOCK-1)|$(_yes grep -q 'bad-saved/records-lens.json' "$T/d13b.err")"
mkdir -p "$T/bad2"; printf '{x' > "$T/bad2/records-lens.json"
_o="$(zb_rec_render_people "$T/bad2" terminal "$LN" 2> "$T/d13c.err")"; _rc=$?
assert_eq "[D13] a saved copy that is not a records file: rc 3, no id, named" "3|no|yes" "$_rc|$(_has "$_o" RLLOCK-1)|$(_yes grep -q 'bad2/records-lens.json' "$T/d13c.err")"
mkdir -p "$T/saved-mixed"; cp "$LN" "$T/saved-mixed/"
source "$REPO_ROOT/scripts/lib/stage-result.sh"
stage_result_write "$T/saved-mixed/test-output.json" pass "the suite passed"
_o="$(zb_rec_render_people "$T/saved-mixed" terminal "$LN" 2> "$T/d13e.err")"; _rc=$?
assert_eq "[D13] a saved file that is no records file (a stage's result) is not a saved copy: skipped, ids shown" "0|yes|" "$_rc|$(_has "$_o" "RLLOCK-1 [open]")|$(cat "$T/d13e.err")"
zb_rec_render_people "" terminal "$LN" > /dev/null 2> "$T/d13d.err"; _rc=$?
assert_eq "[D13] no saved folder named: the caller's, rc 3" "3|yes" "$_rc|$(_yes grep -q 'name the saved folder' "$T/d13d.err")"

# ── D14 ──────────────────────────────────────────────────────────────────────
assert_eq "[D14] rc 0 says nothing" "" "$(zb_rec_status_line 0 "$LN" build)"
assert_eq "[D14] rc 1 with no words" "build: the records file did not carry out the call (record-file rc 1)" "$(zb_rec_status_line 1 "$LN" build)"
_msg="$(zb_rec_move "$LN" review_lenses RLLOCK-1 met 2>&1)"; _r=$?
assert_eq "[D14] rc 1: the call was not carried out, in the library's words" "1|build: the records file did not carry out the call: a finding has no state met" \
    "$_r|$(zb_rec_status_line "$_r" "$LN" build "$_msg")"
assert_eq "[D14] a secret in the words is masked" "no" "$(_has "$(zb_rec_status_line 1 "$LN" build "token=Zq9xYw8vUt7s refused")" Zq9x)"
assert_eq "[D14] an unsaved id is said as new; a saved one, whichever stage's, is named" "build: the records file did not carry out the call: a new finding, a new record and RLLOCK-1, RQOPEN-1 refused" \
    "$(zb_rec_status_line 1 "$LN" build "$_idn, $_idb and RLLOCK-1, RQOPEN-1 refused" "$SV")"

_long="$(printf 'x%.0s' $(seq 1 1995)) RLLOCK-1 tail"
_l14="$(zb_rec_status_line 1 "$LN" build "$_long" "$SV")"
_w14="${_l14#build: the records file did not carry out the call: }"
assert_eq "[D14] the words are cut to 2,000 characters, never inside an id" "1996|no" "${#_w14}|$(_has "$_l14" RLLOC)"

assert_eq "[D14] a look-alike dash is a dash on the status line: an unsaved id hidden, a saved one named" "build: the records file did not carry out the call: a new finding and RLLOCK-1 refused" \
    "$(zb_rec_status_line 1 "$LN" build "$(printf '%s\u2011%s and RLLOCK\u20131 refused' "${_idn%-*}" "${_idn##*-}")" "$SV")"
for _dc in 02D7 2010 2012 2014 2015 2043 2212 FE58 FE63 FF0D 2500 05BE 3161 4E00; do
    printf -v _dch "\\u$_dc"; printf -v _dch "$_dch"
    _o14="$(LC_ALL=C zb_rec_status_line 1 "$LN" build "${_idn%-*}${_dch}${_idn##*-} refused" "$SV")"
    assert_eq "[D14] U+$_dc in an id on the status line, in a C locale: a dash, the id hidden" "build: the records file did not carry out the call: a new finding refused" "$_o14"
done
_long="$(printf 'é%.0s' $(seq 1 3996))RLLOCK-12 refused"
assert_eq "[D14] a long message is never cut inside an id: no unsaved id shown as a saved one" "no" \
    "$(_has "$(zb_rec_status_line 1 "$LN" build "$_long" "$SV")" RLLOCK-1)"
_long="$(printf 'é%.0s' $(seq 1 3900))$(printf 'x%.0s' $(seq 1 175)) ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 password=Hunter2SecretValue"
assert_eq "[D14] a long message is never cut before its secrets are found: no front of a token shown" "no" \
    "$(_has "$(zb_rec_status_line 1 "$LN" build "$_long")" ghp_ABCDEFGHIJ)"
assert_eq "[D14] the cut at a space keeps the words before it" "yes" \
    "$(_has "$(zb_rec_status_line 1 "$LN" build "keep these words $(printf 'x%.0s' $(seq 1 8100))")" "keep these words")"
_tf="$T/records-cutkind.json"; zb_rec_new_v _ct "$_tf" test-author test TACUTS "an unsaved test"
_long="${_ct}oken=$(printf 'A%.0s' $(seq 1 3978)) RLLOCK-12 tail"
assert_eq "[D14] no cut lands inside an id, though a mask after ids are hidden shortens the line" "no" \
    "$(_has "$(zb_rec_status_line 1 "$_tf" build "$_long" "$SV")" RLLOCK-1)"
assert_eq "[D14] words an unsaved id is said in, with the text after it, are masked again: no secret spelt" "no" \
    "$(_has "$(zb_rec_status_line 1 "$_tf" build "see ${_ct}oken=abcdefgh12 now" "$SV")" abcdefgh12)"
assert_eq "[D14] a zero-width space between a capital and a digit inside a token: the token whole for the mask, never a dash" "no" \
    "$(_has "$(LC_ALL=C zb_rec_status_line 1 "$LN" build "$(printf 'ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ\u200b1abcdefghi')")" ABCDEFGHIJKLMNOP)"
assert_eq "[D14] a zero-width space inside a token, in a C locale: dropped, the secret masked" "no" \
    "$(_has "$(LC_ALL=C zb_rec_status_line 1 "$LN" build "$(printf 'ghp_abcdefghijklmnopq\u200brstuvwxyzABCDEFGHIJ0123')")" rstuvwxyz)"
mkdir -p "$T/saved-results"; cp "$SV/records-lens.json" "$T/saved-results/"
source "$REPO_ROOT/scripts/lib/stage-result.sh"
stage_result_write "$T/saved-results/test-output.json" pass "the suite passed" "{\"records\": [{\"id\": \"$_idn\", \"kind\": \"finding\"}]}"
assert_eq "[D14] a saved result that names an id is saved output: the id is shown" "build: the records file did not carry out the call: $_idn refused" \
    "$(zb_rec_status_line 1 "$LN" build "$_idn refused" "$T/saved-results")"
_many=""; for _i in $(seq 1 250); do _many+="RLNOPE-$_i "; done
_l14b="$(zb_rec_status_line 1 "$LN" build "$_many" "$SV")"; _w14b="${_l14b#build: the records file did not carry out the call: }"
assert_eq "[D14] the cut comes after ids are hidden: the words stay within 2,000 characters" "yes" "$( (( ${#_w14b} <= 2000 )) && echo yes || echo no)"

# ── D15 ──────────────────────────────────────────────────────────────────────
D47="$T/records-d47.json"; zb_rec_new_v _id "$D47" review_lenses finding RLLINE $'set token=\n**** the retry loop never ends'
assert_eq "[D15] markdown masks each line on its own: a short value at a line end does not take the next line" "yes" \
    "$(_has "$(zb_rec_render_people "$SV" markdown "$D47")" '<br> \*\*\*\* the retry loop never ends')"
assert_eq "[D15] rc 3: the setup failed the call, why, the library's words last" \
    "build: the records file $LN could not be used as set up (record-file rc 3): fix what the library said (the disk, the folder, the rules, the files given, jq), then try again (the library said: Permission denied)" \
    "$(zb_rec_status_line 3 "$LN" build "Permission denied")"
_dg="$T/records-dg.json"; _dg2="$T/records-dg2.json"; zb_rec_new_v _id "$_dg" build change BUDISA "a"; zb_rec_new_v _id "$_dg2" build change BUDISB "b"
_m="$(zb_rec_view "$_dg" "$_dg2" 2>&1 > /dev/null)"; _rc=$?
_o="$(zb_rec_status_line "$_rc" "$_dg" build "$_m")"
assert_eq "[D15] files that disagree: the setup's fault, said so; no one told to put back or start again a file that is sound" "3|no|yes" \
    "$_rc|$([[ "$_o" == *"put back"* || "$_o" == *"start it again"* ]] && echo yes || echo no)|$([[ "$_o" == *"both hold build's records"* ]] && echo yes || echo no)"
_b2="$T/records-broken.json"
assert_eq "[D15] rc 2: what to do first, the library's words last" \
    "build: the records file $_b2 cannot be used (record-file rc 2): zb_rec_check $_b2 names why; put back its saved copy (the run's state branch) once zb_rec_check finds it sound: never start it again, which would give its ids again (with no saved copy yet, no id of it has reached people: move it aside to start it again) (the library said: it is broken)" \
    "$(zb_rec_status_line 2 "$_b2" build "it is broken")"
mkdir -p "$T/records-dir.json"
assert_eq "[D15] a folder: move it aside first" "yes" "$(_has "$(zb_rec_status_line 2 "$T/records-dir.json" build)" "$T/records-dir.json is a folder: move it aside, then")"

# ── D16 ──────────────────────────────────────────────────────────────────────
_np="$T/no-programs"; mkdir -p "$_np"
_o="$(PATH="$_np"; zb_rec_status_line 1 "$LN" build "$_idn refused" "$SV"; zb_rec_status_line 2 "$_b2" build "x" 2>&1)"
assert_eq "[D16] the status line starts no process" "yes|yes" "$(_has "$_o" "a new finding refused")|$(_has "$_o" "(the library said: x)")"

# ── D17 ──────────────────────────────────────────────────────────────────────
TA="$T/records-ta.json"; TS="$T/records-ts.json"
zb_rec_new_v _ta1 "$TA" test-author test TAFILE "the lock test"
zb_rec_new_v _ta2 "$TA" test-author test TASLOW "the slow test"
_ans "$TS" test "$_ta1" holds "looked at it" "$TA"
cp "$TA" "$TS" "$SV/"
_m17="$(zb_rec_message engine test-author "$_ta1 $_ta2" "" "$TA" "$TS")"
_p17="$(zb_rec_render_prompt "$_m17" "$TA" "$TS")"
assert_eq "[D17] a record another stage stated holds is still drawn in a prompt, as one with no status is: there are no verdicts" "yes|yes" \
    "$(_has "$_p17" "$_ta1: written")|$(_has "$_p17" "$_ta2: written")"
assert_eq "[D17] for people, each stage's status beside the state" "yes|yes" \
    "$(_has "$(zb_rec_render_people "$SV" markdown "$TA" "$TS")" "**$_ta1** (written; status holds by test)")|$(_has "$(zb_rec_render_people "$SV" terminal "$TA" "$TS")" "$_ta2 [written]")"

# An answer given before the raiser's latest move is marked so in a prompt.
RQ3="$T/records-rq3.json"; QA3="$T/records-qa3.json"
zb_rec_new_v _r3 "$RQ3" intake requirement RQOLDV "a requirement"
_ans "$QA3" issue-acceptance "$_r3" holds "checked" "$RQ3"; zb_rec_move "$RQ3" intake "$_r3" rejudge
assert_eq "[D17] an answer given before the raiser's latest move is marked so in a prompt" "yes" \
    "$(_has "$(zb_rec_render_prompt "$(zb_rec_message engine x "$_r3" "" "$RQ3" "$QA3")" "$RQ3" "$QA3")" "answered holds (seen open, before its latest move) — checked")"

# Two stages' statuses kept apart, both drawn.
DS2="$T/records-ds2.json"; BD3="$T/records-bd3.json"; TB3="$T/records-tb3.json"
zb_rec_new_v _dq "$DS2" design design-part DSBOTH "a part two stages check"
_ans "$BD3" build "$_dq" holds "built" "$DS2"; _ans "$TB3" test-author "$_dq" holds "the tests agree" "$DS2"
cp "$DS2" "$SV/"
assert_eq "[D17] for people, each stage's status, never merged" "yes" \
    "$(_has "$(zb_rec_render_people "$SV" terminal "$DS2" "$BD3" "$TB3")" "$_dq [proposed; status holds by build, holds by test-author]")"

# D18 (review on #2718; ADR-067 §7's caps): a record's answers in a prompt are
# its latest three, each at most 500 characters, the earlier ones counted.
RQ4="$T/records-rq4.json"; QA4="$T/records-qa4.json"; _r4=""
zb_rec_new_v _r4 "$RQ4" intake requirement RQMANY "a requirement answered many times"
for _i in 1 2 3 4; do _ans "$QA4" issue-acceptance "$_r4" holds "answer number $_i" "$RQ4"; done
_ans "$QA4" issue-acceptance "$_r4" holds "$(printf 'long %.0s' {1..200})" "$RQ4"
_p18="$(zb_rec_render_prompt "$(zb_rec_message engine x "$_r4" "" "$RQ4" "$QA4")" "$RQ4" "$QA4")"
assert_eq "[D18] a record's answers in a prompt: its latest three, the earlier ones counted" "0|0|1|1|yes" \
    "$(grep -c 'answer number 1' <<< "$_p18")|$(grep -c 'answer number 2' <<< "$_p18")|$(grep -c 'answer number 3' <<< "$_p18")|$(grep -c 'answer number 4' <<< "$_p18")|$(_has "$_p18" "2 earlier answers not shown")"
assert_eq "[D18] ...each at most 500 characters" "yes" \
    "$(awk '/long long/ { if (length($0) <= 620) ok = 1 } END { print ok ? "yes" : "no" }' <<< "$_p18")"

# ── D19 ──────────────────────────────────────────────────────────────────────
# D19 (audit D5/F22, A2): what a finding is about and the kind that must
# change are drawn as the reply form writes them in a prompt — an about: line
# and a fix: line — never as JSON.
E19="$T/d19/dasher-output.json"; mkdir -p "$T/d19"
_f19=""; zb_rec_new_v _f19 "$E19" dasher finding DAENTR "the name is not checked" '{"about":"BUWORK-1","fix":"change"}' > /dev/null
_p19="$(zb_rec_render_prompt "$(zb_rec_message engine build "$_f19" "" "$E19")" "$E19")"
assert_contains "[D19] in a prompt a finding names the record it is about and the kind that must change" "$_p19" $'about: BUWORK-1\nfix: change'
if [[ "$_p19" == *'"about"'* ]]; then assert_fail "[D19] ...never JSON" "$_p19"; else assert_pass "[D19] ...never JSON"; fi

# ── D20 ──────────────────────────────────────────────────────────────────────
_f20=""; zb_rec_new_v _f20 "$E19" dasher finding DAFAIL "a-test fails" '{"about":"BUWORK-1","fix":"test change"}' > /dev/null
_p20="$(zb_rec_render_prompt "$(zb_rec_message engine build "$_f20" "" "$E19")" "$E19")"
_n20="Either a test or a change may fix this. Look only for a change of the kind you keep, and make it only if it is the right fix; if it is not, change nothing and answer not-mine, saying why."
assert_contains "[D20] a finding naming several kinds: the stage is told either kind may fix it, to change only its own kind, and only if that is the right fix" "$_p20" "$_n20"
if [[ "$_p19" == *"may fix this"* ]]; then assert_fail "[D20] ...a finding naming one kind says nothing of it" "$_p19"; else assert_pass "[D20] ...a finding naming one kind says nothing of it"; fi

print_test_results
