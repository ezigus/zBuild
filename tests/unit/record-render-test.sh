#!/usr/bin/env bash
# tests/unit/record-render-test.sh — records drawn for a prompt and for people
# (#2676 R2, R3, R5–R7, ADR-077 §9).
#
# Why: each stage drew its prompt and its part of the status comment with code
# of its own. A record's text and fields are stored as written — newlines,
# markdown and control characters included — so every place they go needs
# them escaped for it, and an id must not reach people before the persisted
# copy of the store holds it.
#
# D1 [change] a prompt shows the records a message carries, open ones only, in
#             the reply form: id, state and text, then one line per field
#             (lists by commas, objects as JSON, code quotes plain), in the
#             message's order
# D2 [change] in a prompt, text that runs to more lines carries on with "| ",
#             so no line of it reads as a record or a field; control
#             characters are replaced
# D3 [change] for a comment or PR body, records are markdown with their text
#             escaped: HTML, markdown marks, @mentions and #links are made
#             inert, newlines become " <br> "
# D4 [change] for a terminal, control characters (escape sequences too) are
#             replaced and newlines shown as ⏎
# D5 [change] an id reaches people only once the persisted copy of the store
#             holds it; until then the record is shown as new, without its id
# D6 [change] the status line says when a stage's write was not taken (rc 1) or
#             its store is broken (rc 2, naming zb_rec_check and zb_rec_restore)
# D7 [change] a store that cannot be read is said so, rc 2, nothing drawn
# D8 [change] a record's fields are escaped in every place, as its text is
# D9 [change] every control character but tab and newline is replaced (C0,
#             DEL, C1, direction and line-separator controls); a tab stays
# D10 [change] in markdown every mark is escaped, and GitHub links nothing: no
#             GH-n, no URL, no www., no commit hash
# D11 [change] for people, only the records named are drawn
# D12 [change] a store empty or gone beside its copy cannot be read: rc 2
# D13 [change] a prompt draws what the message shows: each record's state and
#             set fields as the message holds them, an owed record even if
#             closed, a record carried twice once
# D14 [change] each draw runs one jq (round 1 on #2676 C)
# D15 [change] a secret in a record is masked in every place, before escaping
# D16 [change] no run of seven hex digits is left whole; the Arabic letter mark
#             is replaced too
# D17 [change] the status line says what the store said: a broken store's
#             write (rc 1 from a write) is not called refused, and zb_rec_restore
#             is named only when a copy is kept
# D18 [change] what cannot be drawn is said, never drawn short: a carried
#             record the store lacks (rc 2), a store gone with its copy while the
#             persisted copy holds records (rc 2), an unknown place (rc 2); a
#             persisted copy that exists but cannot be read is named
# D19 [change] a gone or empty store says what to do as the store does
# D20 [change] a long text is drawn whole in markdown (round 1, batch 2)
# D21 [change] a broken store with no copy kept: the status line names what to
#             move aside, never zb_rec_restore (round 2)
# D22 [change] the edges of every replaced range are replaced: U+0008, U+001F,
#             DEL, U+009F, U+200E, U+2028, U+202E, U+2066, U+2069 (round 2)
# D23 [change] GitHub links nothing whatever the case: gh-n, WWW., upper-case
#             hex (round 2)
# D24 [change] a secret inside an object field is masked before the object is
#             written out (round 2, batch 2)
# D25 [change] the status line masks the store's message
# D26 [change] a store that cannot be opened: the status line says make it
#             readable, never move it aside or restore it
# D27 [change] for people, an id asked for that the store does not hold: rc 2,
#             named
# D28 [change] a persisted copy that cannot be used (unreadable, not a store,
#             a folder, empty): rc 3, the records drawn without ids, said why;
#             no persisted copy yet: rc 0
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

print_test_header "records drawn for a prompt and for people (#2676 R2, R3, R5–R7, ADR-077 §9)"
setup_test_env "record-render"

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

# ── D1 ───────────────────────────────────────────────────────────────────────
_m="$(zb_rec_message "$S" engine build "RQOPEN-1 FNLOCK-1 FNDONE-1 RQTIME-1" "FNLOCK-1")"
_p="$(zb_rec_render_prompt "$S" "$_m")"; _rc=$?
_want=$'RQOPEN-1: open — a requirement with a source\nsource: {"part":"Goal","line":3}\nlimit: false\n\nFNLOCK-1: open — the lock is not released\n| on error\nseverity: high\nabout: RQTIME-1, RQOPEN-1\nquote: scripts/a.sh | trap "flock -u 9" EXIT\nscore: 3\nproven: true'
assert_eq "[D1] the open records it carries, in the reply form, in the message's order" "0|$_want" "$_rc|$_p"
assert_eq "[D1] closed records are not shown (a closed finding, a met requirement)" "no|no" \
    "$([[ "$_p" == *FNDONE-1* ]] && echo yes || echo no)|$([[ "$_p" == *RQTIME-1:* ]] && echo yes || echo no)"
_m2="$(zb_rec_message "$S" engine build "FNLOCK-1" "")"
assert_eq "[D1] a record the message does not carry is not shown" "no" "$([[ "$(zb_rec_render_prompt "$S" "$_m2")" == *"RQOPEN-1: "* ]] && echo yes || echo no)"

# ── D2 ───────────────────────────────────────────────────────────────────────
_E="$T/esc.json"
zb_rec_new_v _id "$_E" FNESCP lens $'first line\nFNFAKE: open — not a record\nseverity: low\nbell\x07 and \x1b[31mred\x1b[0m'
_pe="$(zb_rec_render_prompt "$_E" "$(zb_rec_message "$_E" engine x FNESCP-1 "")")"
assert_eq "[D2] text that runs on carries on with | , so no line reads as a record or a field" \
    $'FNESCP-1: open — first line\n| FNFAKE: open — not a record\n| severity: low\n| bell� and �[31mred�[0m' "$_pe"
zb_rec_reply_ops_v _ops _probs "$_E" "$(zb_rec_message "$_E" engine lens FNESCP-1 "")" lens "$_pe"
assert_eq "[D2] read back by the parser, the drawn lines make no new record and no field" "0|note" "$?|$(jq -r '[.[].op] | join(",")' <<< "$_ops")"

# ── D3 ───────────────────────────────────────────────────────────────────────
_M="$T/md.json"
zb_rec_new_v _id "$_M" FNMARK lens $'<b>x</b> & *bold* `code` [l](u) @alice #12\nsecond line' '{"severity":"high"}'
_md="$(zb_rec_render_people "$_M" "$_M" markdown)"; _rc=$?
assert_eq "[D3] markdown: id, state and escaped text, fields below" \
    $'0|- **FNMARK-1** (open): &lt;b&gt;x&lt;/b&gt; &amp; \\*bold\\* \\`code\\` \\[l\\](u) @​alice #​12 <br> second line\n  - severity: high' "$_rc|$_md"

# ── D4 ───────────────────────────────────────────────────────────────────────
_tm="$(zb_rec_render_people "$_E" "$_E" terminal)"
assert_eq "[D4] terminal: control characters replaced, newlines shown as ⏎" \
    $'FNESCP-1 [open] first line ⏎ FNFAKE: open — not a record ⏎ severity: low ⏎ bell� and �[31mred�[0m' "$_tm"

# ── D5 ───────────────────────────────────────────────────────────────────────
_P="$T/persisted.json"; cp "$S" "$_P"; zb_rec_new_v _id "$S" FNNEWW lens "not persisted yet"
_mp="$(zb_rec_render_people "$S" "$_P" markdown "FNLOCK-1 FNNEWW-1")"
assert_eq "[D5] an id the persisted copy holds is named; one it does not is shown as new" "yes|no|yes" \
    "$([[ "$_mp" == *'**FNLOCK-1**'* ]] && echo yes || echo no)|$([[ "$_mp" == *FNNEWW-1* ]] && echo yes || echo no)|$([[ "$_mp" == *'**new finding** (open): not persisted yet'* ]] && echo yes || echo no)"
_mn="$(zb_rec_render_people "$S" "$T/no-persisted-copy.json" terminal "FNLOCK-1")"
assert_eq "[D5] with no persisted copy, no id is named" "no|yes" \
    "$([[ "$_mn" == *FNLOCK-1* ]] && echo yes || echo no)|$([[ "$_mn" == "new finding [open]"* ]] && echo yes || echo no)"

# ── D6 ───────────────────────────────────────────────────────────────────────
assert_eq "[D6] rc 0 says nothing" "" "$(zb_rec_status_line 0 "$S" build)"
assert_eq "[D6] rc 1: the call was not carried out" "build: the record store did not carry out the call (record-store rc 1)" "$(zb_rec_status_line 1 "$S" build)"
assert_eq "[D6] rc 2: the store is broken, naming zb_rec_check and zb_rec_restore" \
    "build: the record store $S is broken (record-store rc 2): zb_rec_check $S names why; zb_rec_restore $S puts its copy back" "$(zb_rec_status_line 2 "$S" build)"

# ── D7 ───────────────────────────────────────────────────────────────────────
printf '{"broken":' > "$T/broken.json"
_o="$(zb_rec_render_prompt "$T/broken.json" "$_m2" 2> "$T/d7.err")"; _rc=$?
assert_eq "[D7] a store that cannot be read: rc 2, said so, nothing drawn" "2||yes" "$_rc|$_o|$(grep -q 'zb_rec_check' "$T/d7.err" && echo yes || echo no)"
_o="$(zb_rec_render_people "$T/broken.json" "$T/broken.json" markdown 2> /dev/null)"; _rc=$?
assert_eq "[D7] …for people too" "2|" "$_rc|$_o"

# ── D8 ───────────────────────────────────────────────────────────────────────
_Q="$T/q.json"
zb_rec_new_v _id "$_Q" FNQUOT lens "x" '{"quote":"a.sh | <b>@bob</b>\nFNFAKE: open — injected\u001b[1m"}'
_qp="$(zb_rec_render_prompt "$_Q" "$(zb_rec_message "$_Q" engine x FNQUOT-1 "")")"
assert_eq "[D8] a field runs on with | in a prompt" $'FNQUOT-1: open — x\nquote: a.sh | <b>@bob</b>\n| FNFAKE: open — injected�[1m' "$_qp"
_qm="$(zb_rec_render_people "$_Q" "$_Q" markdown)"
_z=$'\u200b'; _want8="  - quote: a.sh \\| &lt;b&gt;@${_z}bob&lt;/b&gt; <br> FNFAKE:${_z} open"
assert_eq "[D8] a field is escaped in markdown" "yes|no|no" "$([[ "$_qm" == *"$_want8"* ]] && echo yes || echo no)|$([[ "$_qm" == *"<b>"* ]] && echo yes || echo no)|$([[ "$_qm" == *$'\x1b'* ]] && echo yes || echo no)"
_qt="$(zb_rec_render_people "$_Q" "$_Q" terminal)"
assert_eq "[D8] a field is escaped for a terminal" $'FNQUOT-1 [open] x\n    quote: a.sh | <b>@bob</b> ⏎ FNFAKE: open — injected�[1m' "$_qt"

# ── D9 ───────────────────────────────────────────────────────────────────────
_C="$T/c.json"
zb_rec_new_v _id "$_C" FNCTRL lens $'a\x7fb\u009bc\x0bd\x1ce\x1ff\rg\th‮i⁦j k l‏m'
assert_eq "[D9] every control but tab and newline is replaced; a tab stays" \
    $'FNCTRL-1 [open] a�b�c�d�e�f�g\th�i�j�k�l�m' "$(zb_rec_render_people "$_C" "$_C" terminal)"
assert_eq "[D9] …in markdown too" "no|yes" \
    "$([[ "$(zb_rec_render_people "$_C" "$_C" markdown)" == *$'\u009b'* ]] && echo yes || echo no)|$([[ "$(zb_rec_render_people "$_C" "$_C" markdown)" == *$'�'* ]] && echo yes || echo no)"

# ── D10 ──────────────────────────────────────────────────────────────────────
_K="$T/k.json"
zb_rec_new_v _id "$_K" FNMRKS lens 'a\b _c_ |d| ~e~ !f $g$ GH-12 https://x.io/a www.y.io 7498141a9e1b'
assert_eq "[D10] every mark escaped; no GH-n, URL, www. or hash links" \
    '- **FNMRKS-1** (open): a\\b \_c\_ \|d\| \~e\~ \!f \$g\$ GH'$'​''-12 https:'$'​''//x.io/a www'$'​''.y.io 749814'$'​''1a9e1b' \
    "$(zb_rec_render_people "$_K" "$_K" markdown)"

# ── D11 ──────────────────────────────────────────────────────────────────────
assert_eq "[D11] for people, only the records named are drawn" "FNLOCK-1 RQOPEN-1" \
    "$(zb_rec_render_people "$S" "$S" terminal "RQOPEN-1 FNLOCK-1" | grep -oE '^[A-Z]{2}[A-Z0-9]{3,4}-[0-9]+' | tr '\n' ' ' | sed 's/ $//')"

# ── D12 ──────────────────────────────────────────────────────────────────────
: > "$T/empty.json"; cp "$S" "$T/gone.json.bak"
for _bad in "$T/empty.json" "$T/gone.json"; do
    zb_rec_render_prompt "$_bad" "$_m2" > /dev/null 2> "$T/d12.err"; _r1=$?
    zb_rec_render_people "$_bad" "$S" terminal > /dev/null 2>&1; _r2=$?
    assert_eq "[D12] a store empty or gone beside its copy cannot be read: rc 2 ($_bad)" "2|2|yes" "$_r1|$_r2|$(grep -q 'the record store .* is \(empty\|gone\)' "$T/d12.err" && echo yes || echo no)"
done

# ── D13 ──────────────────────────────────────────────────────────────────────
_W="$T/w.json"; zb_rec_new_v _id "$_W" FNWASO review_lenses "was open"; zb_rec_new_v _id "$_W" FNSHUT review_lenses "shut, still owed"
zb_rec_move "$_W" FNSHUT-1 closed review_lenses > /dev/null
_mw="$(zb_rec_message "$_W" engine build "FNWASO-1 FNSHUT-1 FNWASO-1" "FNSHUT-1")"
zb_rec_move "$_W" FNWASO-1 answered build > /dev/null; zb_rec_field "$_W" FNWASO-1 severity '"high"' review_lenses > /dev/null
assert_eq "[D13] a prompt draws what the message shows: its state, its set fields, an owed closed record, each record once" \
    $'FNWASO-1: open — was open\n\nFNSHUT-1: closed — shut, still owed' "$(zb_rec_render_prompt "$_W" "$_mw")"

# ── D14 ──────────────────────────────────────────────────────────────────────
_sh="$T/shim"; mkdir -p "$_sh"; : > "$T/execs"
for _b in jq cat sed awk; do _w="$(command -v "$_b")" && printf '#!/bin/bash\nprintf "%%s\\n" %s >> "%s"\nexec "%s" "$@"\n' "$_b" "$T/execs" "$_w" > "$_sh/$_b" && chmod +x "$_sh/$_b"; done
# shellcheck disable=SC2123  # only the counted programs on PATH, on purpose
( PATH="$_sh"; zb_rec_render_prompt "$S" "$_m" > /dev/null; zb_rec_render_people "$S" "$S" markdown > /dev/null ) 2> /dev/null
assert_eq "[D14] each draw runs one jq" $'jq\njq' "$(cat "$T/execs")"

# ── D15 ──────────────────────────────────────────────────────────────────────
_X="$T/x.json"; _gh="ghs_ABCDEFabcdef0123456789abcdefABCDEF1234"
zb_rec_new_v _id "$_X" FNSECR lens "the summary printed $_gh and AKIAIOSFODNN7EXAMPLE" '{"quote":"config has password: hunter2hunter2_x"}'
for _w in markdown terminal; do
    _o="$(zb_rec_render_people "$_X" "$_X" "$_w")"
    assert_eq "[D15] a secret is masked ($_w)" "no|no|no|yes" \
        "$([[ "$_o" == *ABCDEFabcdef* ]] && echo yes || echo no)|$([[ "$_o" == *IOSFODNN7* ]] && echo yes || echo no)|$([[ "$_o" == *hunter2* ]] && echo yes || echo no)|$([[ "$_o" == *secret* ]] && echo yes || echo no)"
done
_P="$T/p.json"
zb_rec_new_v _id "$_P" FNPEMK lens "$(printf -- '-----%s RSA PRIVATE KEY-----\nMIIEowIBAAKCAQEAzQ1secretbody\n-----END RSA PRIVATE KEY-----\nafter API_KEY=Zx9Qw8Er7Ty6Ui' BEGIN)"
_PC="$T/pc.json"
zb_rec_new_v _id "$_PC" FNPEMC lens "$(printf -- 'the log ends: -----%s RSA PRIVATE KEY-----\nMIIEowIBAAKCAQEAzQ1cutbody\nMIIcut' BEGIN)"
for _w in markdown terminal; do
    _o="$(zb_rec_render_people "$_PC" "$_PC" "$_w")"
    assert_eq "[D15] a private key cut before its end line is masked to the end of the text ($_w)" "no|no|yes" \
        "$([[ "$_o" == *cutbody* ]] && echo yes || echo no)|$([[ "$_o" == *MIIcut* ]] && echo yes || echo no)|$([[ "$_o" == *"the log ends"* ]] && echo yes || echo no)"
done
for _w in markdown terminal; do
    _o="$(zb_rec_render_people "$_P" "$_P" "$_w")"
    assert_eq "[D15] a private key is masked whole, its body and end too; the match ignores case ($_w)" "no|no|no|yes" \
        "$([[ "$_o" == *MIIEow* ]] && echo yes || echo no)|$([[ "$_o" == *"END RSA"* ]] && echo yes || echo no)|$([[ "$_o" == *Zx9Qw8* ]] && echo yes || echo no)|$([[ "$_o" == *after* ]] && echo yes || echo no)"
done
_o="$(zb_rec_render_prompt "$_X" "$(zb_rec_message "$_X" engine x FNSECR-1 "")")"
assert_eq "[D15] …in a prompt too" "no|no" "$([[ "$_o" == *ABCDEFabcdef* ]] && echo yes || echo no)|$([[ "$_o" == *hunter2* ]] && echo yes || echo no)"

# ── D16 ──────────────────────────────────────────────────────────────────────
_H="$T/h.json"; zb_rec_new_v _id "$_H" FNHEXS lens $'a5bbcc13fb 0123456789abcdef0123 x؜y'
_o="$(zb_rec_render_people "$_H" "$_H" markdown)"; _z=$'​'
_plain="${_o//$_z/ }"
assert_eq "[D16] no run of seven hex digits is left whole; the Arabic letter mark is replaced" "no|no|yes" \
    "$([[ "$_plain" =~ [0-9a-fA-F]{7} ]] && echo yes || echo no)|$([[ "$_o" == *$'؜'* ]] && echo yes || echo no)|$([[ "$_o" == *$'x�y'* ]] && echo yes || echo no)"

# ── D17 ──────────────────────────────────────────────────────────────────────
# A write returns rc 1 both for a refused change and for a store it could not
# use: the line says it did not take the write, in the store's own words.
: > "$T/e17.json"; _msg17="$(zb_rec_move "$T/e17.json" FNX-1 answered build 2>&1)"; _r17=$?
_l17="$(zb_rec_status_line "$_r17" "$T/e17.json" build "$_msg17")"
assert_eq "[D17] a write to a broken store is not called refused; it says what the store said" "1|no|yes|yes" \
    "$_r17|$([[ "$_l17" == *refused* ]] && echo yes || echo no)|$([[ "$_l17" == "build: the record store did not carry out the call: "* ]] && echo yes || echo no)|$([[ "$_l17" == *"not a record store"* ]] && echo yes || echo no)"
_msg17b="$(zb_rec_move "$S" FNLOCK-1 met build 2>&1)"; _r17b=$?
_l17b="$(zb_rec_status_line "$_r17b" "$S" build "$_msg17b")"
assert_eq "[D17] a refused change is said, with its reason" "1|yes|yes" \
    "$_r17b|$([[ "$_l17b" == "build: the record store did not carry out the call: "* ]] && echo yes || echo no)|$([[ "$_l17b" == *"has no state met"* ]] && echo yes || echo no)"

# ── D18 ──────────────────────────────────────────────────────────────────────
# The message is made by its writer, against a copy that holds one record more.
_idm=""; cp "$S" "$T/more.json"; zb_rec_new_v _idm "$T/more.json" FNMORE lens "only in the copy"
_m18="$(zb_rec_message "$T/more.json" engine x "FNLOCK-1 $_idm" "$_idm")"
zb_rec_render_prompt "$S" "$_m18" > "$T/d18.out" 2> "$T/d18.err"; _rc=$?
assert_eq "[D18] a carried record the store lacks: rc 2, named, nothing drawn" "2|yes|" "$_rc|$(grep -q "$_idm" "$T/d18.err" && echo yes || echo no)|$(cat "$T/d18.out")"
_G="$T/g18.json"; cp "$S" "$T/g18.keep"
zb_rec_render_people "$_G" "$T/g18.keep" markdown > /dev/null 2> "$T/g18.err"; _rc=$?
assert_eq "[D18] a store gone with its copy while the persisted copy holds records: rc 2" "2|yes" "$_rc|$(grep -q 'gone' "$T/g18.err" && echo yes || echo no)"
zb_rec_render_people "$S" "$S" markdwn > /dev/null 2>&1; _rc=$?
assert_eq "[D18] an unknown place: rc 2" "2" "$_rc"
printf '{broken' > "$T/badkeep.json"
_o="$(zb_rec_render_people "$S" "$T/badkeep.json" terminal FNLOCK-1 2> "$T/bk.err")"; _rc=$?
assert_eq "[D18] a persisted copy that cannot be read is named, no id shown" "3|yes|no" \
    "$_rc|$(grep -q 'badkeep.json' "$T/bk.err" && echo yes || echo no)|$([[ "$_o" == *FNLOCK-1* ]] && echo yes || echo no)"
cp "$S" "$T/nokeep.json"; chmod 000 "$T/nokeep.json"
if [[ -r "$T/nokeep.json" ]]; then
    echo "  (D18: running as a user who reads any file; the unreadable copy is not tried)"
else
    _o="$(zb_rec_render_people "$S" "$T/nokeep.json" terminal FNLOCK-1 2> "$T/nk.err")"; _rc=$?
    assert_eq "[D18] a persisted copy with no read permission is named; the records are drawn, no id shown" "3|yes|yes|no" \
        "$_rc|$(grep -q 'nokeep.json' "$T/nk.err" && echo yes || echo no)|$([[ "$_o" == "new finding"* ]] && echo yes || echo no)|$([[ "$_o" == *FNLOCK-1* ]] && echo yes || echo no)"
fi
chmod 600 "$T/nokeep.json"

# ── D19 ──────────────────────────────────────────────────────────────────────
: > "$T/g19.json.bak"
zb_rec_render_people "$T/g19.json" "$T/none19.json" terminal > /dev/null 2> "$T/g19.err"
assert_eq "[D19] a store gone beside an empty copy says to move the copy aside, not to restore" "yes|no" \
    "$(grep -q 'move .*g19.json.bak aside' "$T/g19.err" && echo yes || echo no)|$(grep -q zb_rec_restore "$T/g19.err" && echo yes || echo no)"
: > "$T/e19.json"; cp "$S" "$T/e19.json.bak"
zb_rec_render_people "$T/e19.json" "$S" terminal > /dev/null 2> "$T/e19.err"
assert_eq "[D19] an empty store with its copy kept says zb_rec_restore puts it back" "yes" "$(grep -q 'zb_rec_restore .*e19.json' "$T/e19.err" && echo yes || echo no)"

# ── D20 ──────────────────────────────────────────────────────────────────────
_L="$T/l.json"; zb_rec_new_v _id "$_L" FNLONG lens "$(printf 'a*b_%.0s' $(seq 1 12000))"
_n0="$(zb_rec_render_people "$_L" "$_L" markdown | wc -c)"
assert_eq "[D20] a long text is drawn whole in markdown (48,000 characters, every mark escaped)" "yes" "$( (( _n0 > 72000 )) && echo yes || echo no)"

# ── D21 ──────────────────────────────────────────────────────────────────────
printf '{x' > "$T/nb.json"
_l21="$(zb_rec_status_line 2 "$T/nb.json" build)"
assert_eq "[D21] a broken store with no copy kept: what to move aside, never zb_rec_restore" "yes|no" \
    "$([[ "$_l21" == *"move $T/nb.json aside"* ]] && echo yes || echo no)|$([[ "$_l21" == *zb_rec_restore* ]] && echo yes || echo no)"

# ── D22 ──────────────────────────────────────────────────────────────────────
_E="$T/edges.json"
zb_rec_new_v _id "$_E" FNEDGE lens $'a\x08b\x1fc\x7fd\u009fe‎f g‮h⁦i⁩j k'
assert_eq "[D22] the edges of every replaced range are replaced (and a letter just past one is kept)" \
    $'FNEDGE-1 [open] a�b�c�d�e�f�g�h�i�j k' "$(zb_rec_render_people "$_E" "$_E" terminal)"

# ── D23 ──────────────────────────────────────────────────────────────────────
_U="$T/case.json"; zb_rec_new_v _id "$_U" FNCASE lens 'gh-12 WWW.y.io DEADBEEF12'
assert_eq "[D23] GitHub links nothing whatever the case" \
    "- **FNCASE-1** (open): gh"$'​'"-12 WWW"$'​'".y.io DEADBE"$'​'"EF12" "$(zb_rec_render_people "$_U" "$_U" markdown)"

# ── D24 ──────────────────────────────────────────────────────────────────────
_O="$T/obj.json"
zb_rec_new_v _id "$_O" RQOBJS intake "a requirement" '{"source":{"issue_text":"set password = \"Zq9xYw8vUt7s\" in the env","other":["api_key:\n  Yq9xYw8vUt7s"]}}'
for _w in markdown terminal; do
    _o="$(zb_rec_render_people "$_O" "$_O" "$_w")"
    assert_eq "[D24] a secret inside an object field is masked ($_w)" "no|no|yes" \
        "$([[ "$_o" == *Zq9x* ]] && echo yes || echo no)|$([[ "$_o" == *Yq9x* ]] && echo yes || echo no)|$([[ "$_o" == *secret* ]] && echo yes || echo no)"
done
_o="$(zb_rec_render_prompt "$_O" "$(zb_rec_message "$_O" engine x RQOBJS-1 "")")"
assert_eq "[D24] …in a prompt too" "no|no" "$([[ "$_o" == *Zq9x* ]] && echo yes || echo no)|$([[ "$_o" == *Yq9x* ]] && echo yes || echo no)"

# ── D25 ──────────────────────────────────────────────────────────────────────
_msg25="$(zb_rec_move "$S" FNLOCK-1 "token=Zq9xYw8vUt7s" build 2>&1)"; _r25=$?
assert_eq "[D25] the status line masks the store's message" "1|no" \
    "$_r25|$([[ "$(zb_rec_status_line "$_r25" "$S" build "$_msg25")" == *Zq9x* ]] && echo yes || echo no)"

# ── D26 ──────────────────────────────────────────────────────────────────────
cp "$S" "$T/shut.json"; cp "$S" "$T/shut.json.bak"; chmod 000 "$T/shut.json"
if [[ -r "$T/shut.json" ]]; then
    echo "  (D26: running as a user who reads any file; the unreadable store is not tried)"
else
    _msg26="$(zb_rec_list "$T/shut.json" 2>&1 >/dev/null)"; _r26=$?
    _l26="$(zb_rec_status_line "$_r26" "$T/shut.json" build "$_msg26")"
    assert_eq "[D26] a store that cannot be opened: make it readable, never restore or move it aside" "2|yes|no|no" \
        "$_r26|$([[ "$_l26" == *"make $T/shut.json readable"* ]] && echo yes || echo no)|$([[ "$_l26" == *zb_rec_restore* ]] && echo yes || echo no)|$([[ "$_l26" == *aside* ]] && echo yes || echo no)"
fi
chmod 600 "$T/shut.json"

# ── D27 ──────────────────────────────────────────────────────────────────────
_o="$(zb_rec_render_people "$S" "$S" terminal "FNLOCK-1 FNZZZZ-9" 2> "$T/d27.err")"; _rc=$?
assert_eq "[D27] an id asked for that the store does not hold: rc 2, named, nothing drawn" "2|yes|" \
    "$_rc|$(grep -q 'FNZZZZ-9' "$T/d27.err" && echo yes || echo no)|$_o"

# ── D28 ──────────────────────────────────────────────────────────────────────
mkdir "$T/keepdir"; : > "$T/keep0.json"
for _k in "$T/keepdir" "$T/keep0.json" "$T/badkeep.json"; do
    _o="$(zb_rec_render_people "$S" "$_k" terminal FNLOCK-1 2> "$T/d28.err")"; _rc=$?
    assert_eq "[D28] a persisted copy that cannot be used: rc 3, drawn without ids, said why (${_k##*/})" "3|yes|no|yes" \
        "$_rc|$([[ "$_o" == "new finding"* ]] && echo yes || echo no)|$([[ "$_o" == *FNLOCK-1* ]] && echo yes || echo no)|$(grep -q "${_k##*/}" "$T/d28.err" && echo yes || echo no)"
done
_o="$(zb_rec_render_people "$S" "$T/none-yet.json" terminal FNLOCK-1 2> "$T/d28n.err")"; _rc=$?
assert_eq "[D28] no persisted copy yet: rc 0, drawn without ids, nothing said" "0|yes|" "$_rc|$([[ "$_o" == "new finding"* ]] && echo yes || echo no)|$(cat "$T/d28n.err")"

# ── D42 ──────────────────────────────────────────────────────────────────────
_m42="$(zb_rec_get "$S" FNZZZZ-9 2>&1)"; _r42=$?
_l42="$(zb_rec_status_line "$_r42" "$S" review "$_m42")"
assert_eq "[D42] rc 1 from a read is not called a write" "1|no|yes" \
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
assert_eq "[D55] a gone store, a persisted copy not a store, a carried record: rc 2, both said" "2|yes|yes" \
    "$_rc|$(grep -q "persisted copy $T/n55.keep is not a record store" "$T/g55.err" && echo yes || echo no)|$(grep -q 'does not hold: FNLOCK-1' "$T/g55.err" && echo yes || echo no)"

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
chmod 600 "$T/u56.keep"

print_test_results
