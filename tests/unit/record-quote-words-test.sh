#!/usr/bin/env bash
# tests/unit/record-quote-words-test.sh — a quote belongs to the words it was
# given with (ADR-077 §9).
#
# Why: a record's words changed (a reword, a move with new words) and its quote
# stayed, so every reader judged the new words by the old quote: build's step
# check refused a correct "not needed" answer for a line it had removed, and the
# loop ran out of tries.
#
# QW1 [change] a record given new words without a quote has no quote, for every
#              reader: the shared reading, claim identity, the file list, the
#              renderer, the PR body, the questions section and acceptance
#              matching
# QW2 [change] new words given with a quote have that quote; the old one is gone
# QW3 [change] a quote under a move or a rewording in a reply goes with the
#              words it is under, never into a field; no field change carries a
#              quote
# QW4 [change] records saved before this rule still read: a quote kept in the
#              field is the quote of the words it was saved with
# QW5 [change] a record made with a quote keeps it on its making note, never in
#              its fields; the shared reading returns it; a type that needs a
#              quote is held to the making note's
# QW5 [change] a record made with a quote keeps it on its making note, never in
#              its fields; the shared reading returns it; a type that needs a
#              quote is held to the making note's
set -uo pipefail
# shellcheck disable=SC2016  # quotes hold literal $ on purpose

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"
# shellcheck source=../../scripts/lib/record-view.sh
source "$REPO_ROOT/scripts/lib/record-view.sh"
# shellcheck source=../../scripts/lib/record-render.sh
source "$REPO_ROOT/scripts/lib/record-render.sh"
# shellcheck source=../../scripts/lib/unclear.sh
source "$REPO_ROOT/scripts/lib/unclear.sh"
# shellcheck source=../../plugins/agent/build/lib/reader.sh
source "$REPO_ROOT/plugins/agent/build/lib/reader.sh"
# shellcheck source=../../plugins/tool/pr-delivery/lib/body.sh
source "$REPO_ROOT/plugins/tool/pr-delivery/lib/body.sh"
# shellcheck source=../../plugins/agent/issue-acceptance/lib/records.sh
source "$REPO_ROOT/plugins/agent/issue-acceptance/lib/records.sh"

print_test_header "a quote belongs to the words it was given with"
setup_test_env "record-quote-words"
export ZBUILD_RUN_ID="quote-words" ZBUILD_STAGE_TRY=1

BU="$TEST_TEMP_DIR/build-output.json"
_a="" _b="" _c=""
zb_rec_new_v _a "$BU" build change BUSTEP "adds the flag" '{"type":"step-work","step":"DSSTEP-1","quote":"src/old.sh | flag=1"}'
zb_rec_new_v _b "$BU" build change BUSTEP "reads the flag" '{"type":"step-work","step":"DSSTEP-2","quote":"src/old.sh | read_flag"}'
zb_rec_new_v _c "$BU" build change BUSTEP "prints the flag" '{"type":"step-work","step":"DSSTEP-3","quote":"src/old.sh | echo"}'
zb_rec_apply "$BU" build '[{"op":"reword","id":"'"$_a"'","at":"open","note":{"text":"adds the flag elsewhere"}},
    {"op":"move","id":"'"$_b"'","to":"done","note":{"text":"not needed: the old code reads it"}},
    {"op":"reword","id":"'"$_c"'","at":"open","note":{"text":"prints it in main","quote":"src/new.sh | echo \"$flag\""}}]' > /dev/null
_q() { jq "${ZB_REC_RULES_ARGS[@]}" -r --arg i "$1" "$ZB_REC_JQ"'.records[] | select(.id == $i) | rec_quote' "${2:-$BU}" 2>/dev/null || echo "no reading"; }
_lacks() { if [[ "$2" != *"$3"* ]]; then assert_pass "$1"; else assert_fail "$1" "holds: $3"; fi; }

# ── QW1 ──────────────────────────────────────────────────────────────────────
print_test_section "QW1: new words without a quote have none"
assert_eq "[QW1] reworded without a quote: no quote" "" "$(_q "$_a")"
assert_eq "[QW1] moved with new words and no quote: no quote" "" "$(_q "$_b")"
assert_eq "[QW1] claim identity reads no quote" '""' \
    "$(jq "${ZB_REC_RULES_ARGS[@]}" -c --arg i "$_a" "$ZB_REC_JQ"'.records[] | select(.id == $i) | f_claim[3]' "$BU")"
assert_eq "[QW1] the file list names no file of the old quote" "[]" \
    "$(jq "${ZB_REC_RULES_ARGS[@]}" -c --arg i "$_b" "$ZB_REC_JQ$ZB_CHANGE_JQ"'.records[] | select(.id == $i) | ch_files' "$BU")"
_o=""; zb_rec_render_lines_v _o "change" "change:build @BU:build" "$BU"
_lacks "[QW1] the renderer shows no old quote" "$_o" "src/old.sh"
LN="$TEST_TEMP_DIR/lens-red-team-output.json"; _l=""
zb_rec_new_v _l "$LN" lens-red-team finding LRWORK "the lock is never released" \
    '{"type":"finding","severity":"low","about":"'"$_a"'","fix":"change","quote":"src/old.sh | lock","introduced":true,"outcome":"a lock is always released"}' > /dev/null
assert_eq "[QW1] the lens finding is made" "yes" "$([[ -n "$_l" ]] && echo yes || echo no)"
zb_rec_apply "$LN" lens-red-team '[{"op":"reword","id":"'"$_l"'","at":"open","note":{"text":"the lock is kept on error"}}]' > /dev/null
_pb="$(_pr_open_review_findings "$LN")"
assert_contains "[QW1] the PR body shows the finding's new words" "$_pb" "the lock is kept on error"
_lacks "[QW1] the PR body names no file of the old quote" "$_pb" "src/old.sh"
IN="$TEST_TEMP_DIR/intake-output.json"; _u=""
zb_rec_new_v _u "$IN" intake finding RQUNCL "the flag may be a name or a number; ASSUMED: a number" \
    '{"type":"question","fix":"issue-text","about":"RQFLAG-1","quote":"the old words"}'
zb_rec_apply "$IN" intake '[{"op":"reword","id":"'"$_u"'","at":"open","note":{"text":"the flag may be one or many; ASSUMED: one"}}]' > /dev/null
_uq="" _ud=""; zb_unclear_from_records_v _uq _ud "$IN"
_lacks "[QW1] the questions section shows no old quote" "$_uq" "the old words"
assert_contains "[QW1] ...and shows the new words" "$_uq" "the flag may be one or many"
IA="$TEST_TEMP_DIR/issue-acceptance-output.json"; _x=""
zb_rec_new_v _x "$IA" issue-acceptance finding IAUNAS "the change adds a flag no one asked for" \
    '{"type":"unasked","fix":"change","about":"'"$_a"'","quote":"src/old.sh | flag=1"}'
zb_rec_apply "$IA" issue-acceptance '[{"op":"reword","id":"'"$_x"'","at":"open","note":{"text":"the change adds a mode no one asked for"}}]' > /dev/null
_ia_records_close "$IA" /dev/null '{"held":[],"about":[],"unasked":["src/old.sh | flag=1"],"questions":[],"claims":[]}'
assert_eq "[QW1] acceptance matching: the old quote said again is not this record's claim; it is closed" "closed" \
    "$(jq -r --arg i "$_x" '.records[] | select(.id == $i) | .state' "$IA")"

# ── QW2 ──────────────────────────────────────────────────────────────────────
print_test_section "QW2: new words with a quote have that quote"
assert_eq "[QW2] reworded with a quote: that quote" 'src/new.sh | echo "$flag"' "$(_q "$_c")"
assert_eq "[QW2] claim identity reads it" '"src/new.sh | echo \"$flag\""' \
    "$(jq "${ZB_REC_RULES_ARGS[@]}" -c --arg i "$_c" "$ZB_REC_JQ"'.records[] | select(.id == $i) | f_claim[3]' "$BU")"
_o=""; zb_rec_render_lines_v _o "change" "change:build @BU:build" "$BU"
assert_contains "[QW2] the renderer shows the new quote" "$_o" "prints it in main — src/new.sh"

# ── QW3 ──────────────────────────────────────────────────────────────────────
print_test_section "QW3: a quote in a reply goes with its words"
WR='{"by":"build","prefix":"BU","creates":["change","finding"],"edits":true}'
_ops="" _probs=""
_m="$(zb_rec_message engine build "$_a" "" "$BU")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_m" "$WR" $'BUSTEP-1: done — adds the flag in main\nquote: src/main.sh | flag="$1"'
assert_eq "[QW3] a quote under a move is the move's, with its words; no field change" 'src/main.sh | flag="$1"|0' \
    "$(jq -r '[.[] | select(.op == "move")][0].note.quote // "none"' <<< "$_ops")|$(jq '[.[] | select(.op == "field" and .field == "quote")] | length' <<< "$_ops")"
_r="$(zb_rec_apply "$BU" build '[{"op":"field","id":"'"$_a"'","field":"quote","value":"src/x.sh | y"}]' 2>&1)"; _rc=$?
assert_eq "[QW3] a field change carrying a quote is refused" "1" "$_rc"
assert_contains "[QW3] ...saying a quote goes with its words" "$_r" "a quote goes with the words it is given with"

# ── QW4 ──────────────────────────────────────────────────────────────────────
print_test_section "QW4: records saved before this rule"
OLD="$TEST_TEMP_DIR/old-build-output.json"
cp "$REPO_ROOT/tests/fixtures/records/build-output-field-quote.json" "$OLD"
assert_eq "[QW4] the saved file still loads" "3" "$(zb_rec_list "$OLD" change | jq length)"
assert_eq "[QW4] moved with new words after its quote: no quote" "" "$(_q BUSTEP-1 "$OLD")"
assert_eq "[QW4] its quote set after its new words: the quote of those words" "a.sh | echo TWO" "$(_q BUSTEP-2 "$OLD")"
assert_eq "[QW4] said not needed after its quote: no quote" "" "$(_q BUSTEP-3 "$OLD")"

# ── QW5 ──────────────────────────────────────────────────────────────────────
print_test_section "QW5: a new record's quote is on its making note"
_n=""; zb_rec_new_v _n "$BU" build change BUSTEP "logs the flag" '{"type":"step-work","step":"DSSTEP-4","quote":"src/log.sh | log flag"}'
assert_eq "[QW5] the making note holds the quote; the fields hold none" "src/log.sh | log flag|false" \
    "$(jq -r --arg i "$_n" '.records[] | select(.id == $i) | "\(.history[0].quote // "none")|\(.fields | has("quote"))"' "$BU")"
assert_eq "[QW5] the shared reading returns it" "src/log.sh | log flag" "$(_q "$_n")"
IQ="$TEST_TEMP_DIR/intake-q-output.json"; _m="" _rc=0
zb_rec_new_v _m "$IQ" intake finding RQMISS "the issue asks for a log" '{"type":"missing","about":"RQSOME-1","fix":"requirement","quote":"keep a log"}' > /dev/null || _rc=$?
assert_eq "[QW5] a type that needs a quote is made with one, on its making note" "0|keep a log|false" \
    "$_rc|$(jq -r --arg i "$_m" '.records[] | select(.id == $i) | "\(.history[0].quote // "none")|\(.fields | has("quote"))"' "$IQ")"
_rc=0; zb_rec_new_v _m "$IQ" intake finding RQMISS "the issue asks for a trace" '{"type":"missing","about":"RQSOME-1","fix":"requirement"}' > /dev/null 2>&1 || _rc=$?
assert_eq "[QW5] ...and refused without one" "1" "$_rc"

print_test_results
