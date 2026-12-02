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
#             inert, newlines become <br>
# D4 [change] for a terminal, control characters (escape sequences too) are
#             replaced and newlines shown as ⏎
# D5 [change] an id reaches people only once the persisted copy of the store
#             holds it; until then the record is shown as new, without its id
# D6 [change] the status line says when a stage's write was refused (rc 1) or
#             its store is broken (rc 2, naming zb_rec_check and zb_rec_restore)
# D7 [change] a store that cannot be read is said so, rc 2, nothing drawn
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
    $'0|- **FNMARK-1** (open): &lt;b&gt;x&lt;/b&gt; &amp; \\*bold\\* \\`code\\` \\[l\\](u) @​alice #​12<br>second line\n  - severity: high' "$_rc|$_md"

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
assert_eq "[D6] rc 1: the write was refused" "build: the record store refused its write (record-store rc 1)" "$(zb_rec_status_line 1 "$S" build)"
assert_eq "[D6] rc 2: the store is broken, naming zb_rec_check and zb_rec_restore" \
    "build: the record store $S is broken (record-store rc 2): zb_rec_check $S names why; zb_rec_restore $S puts its copy back" "$(zb_rec_status_line 2 "$S" build)"

# ── D7 ───────────────────────────────────────────────────────────────────────
printf '{"broken":' > "$T/broken.json"
_o="$(zb_rec_render_prompt "$T/broken.json" "$_m2" 2> "$T/d7.err")"; _rc=$?
assert_eq "[D7] a store that cannot be read: rc 2, said so, nothing drawn" "2||yes" "$_rc|$_o|$(grep -q 'zb_rec_check' "$T/d7.err" && echo yes || echo no)"
_o="$(zb_rec_render_people "$T/broken.json" "$T/broken.json" markdown 2> /dev/null)"; _rc=$?
assert_eq "[D7] …for people too" "2|" "$_rc|$_o"

print_test_results
