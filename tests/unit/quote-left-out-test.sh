#!/usr/bin/env bash
# tests/unit/quote-left-out-test.sh — one rule for a quote that is not there,
# for every stage (audit E, F14; decided with the user 2026-12-15, replacing
# the 2026-12-10 "hard everywhere"; ADR-067 §6, ADR-077).
#
# Why: a bad quote cost a whole reply in the repository check, issue-acceptance's
# questions and test-author's writing call, and only its own item in design's
# and test-author's checks. One line threw away every good answer beside it.
#
# QL1 [change] a stage's hook leaves an item out by its line, saying why: the
#              item goes from the changes, the rest stay, and the why is a soft
#              problem, never a hard one; no process when nothing is left out
# QL2 [change] through the take: asked again once, naming it; still wrong, the
#              rest of the reply is written, the item is not, and the why is a
#              note; answered well on the re-ask, the whole reply is used
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/router/route.sh
source "$REPO_ROOT/core/router/route.sh" >/dev/null 2>&1
# shellcheck source=../../scripts/lib/record-takes.sh
source "$REPO_ROOT/scripts/lib/record-takes.sh"
print_test_header "one rule for a quote that is not there (audit E, F14)"
setup_test_env "quote-left-out"
export ZBUILD_RUN_ID="quote-left-out" ZBUILD_STAGE_TRY=1
mkdir -p "$(dirname "$ZBUILD_EVENTS_JSONL")"; : > "$ZBUILD_EVENTS_JSONL"

print_test_section "QL1: the hook leaves an item out"
_ZB_REC_HOLD_OPS='[{"op":"new","code":"DSONE","line":1},{"op":"new","code":"DSTWO","line":4},{"op":"new","code":"DSTRE","line":7}]'
_ZB_REC_HOLD_SOFT="" _ZB_REC_HOLD_HARD="" _ZB_REC_HOLD_LEFT=""
zb_rec_hold_leave 4 "DSTWO's quote is not in lib/x.sh"
zb_rec_hold_leave_apply
assert_eq "[QL1] the item left out, the rest kept" "DSONE DSTRE" "$(jq -r '[.[].code] | join(" ")' <<< "$_ZB_REC_HOLD_OPS")"
assert_eq "[QL1] ...its why a soft problem" "DSTWO's quote is not in lib/x.sh" "$_ZB_REC_HOLD_SOFT"
assert_eq "[QL1] ...never a hard one" "" "$_ZB_REC_HOLD_HARD"
assert_eq "[QL1] ...and the lines left out are kept for the stage" " 4" "$_ZB_REC_HOLD_LEFT"
_ZB_REC_HOLD_LEFT="" _before="$_ZB_REC_HOLD_OPS"
PATH="" zb_rec_hold_leave_apply
assert_eq "[QL1] nothing left out: the changes as they were, no process" "$_before" "$_ZB_REC_HOLD_OPS"

print_test_section "QL2: through the take"
A="$TEST_TEMP_DIR/art"; mkdir -p "$A"; REC="$A/design-output.json"
ST='{"by":"design","prefix":"DS","creates":["design-part","finding"]}'
_R1="" _R2="" _P="$TEST_TEMP_DIR/prompts" _C="$TEST_TEMP_DIR/calls"; : > "$_C"
# The model at its wrapper; each call counted in a file (it may run in a subshell).
_route_call_claude() { printf 'x\n' >> "$_C"; printf '%s\n\x1e\n' "$2" >> "$_P"
    if [[ "$(wc -l < "$_C")" -le 1 ]]; then _ROUTE_RESPONSE="$_R1"; else _ROUTE_RESPONSE="$_R2"; fi; return 0; }
_n() { wc -l < "$_C" | tr -d ' '; }
# A stage's hook: a quote that is not "real" is not there.
_hold() {
    local l c q
    _ZB_REC_HOLD_OPS="$1"
    while IFS=$'\t' read -r l c q; do
        [[ -n "$l" && "$q" != real* ]] && zb_rec_hold_leave "$l" "$c's quote \"$q\" is not in lib/x.sh"
    done < <(jq -r '.[] | select(.op == "new") | [.line, .code, (.fields.files // [] | join(" "))] | @tsv' <<< "$1")
    zb_rec_hold_leave_apply
}
_texts() { jq -r '[.records[]? | .text] | join("|")' "$REC" 2>/dev/null; }
_R1=$'DSGOOD: proposed — a good one\nkind: design-part\ntype: wiring\nfiles: real.sh\n\nDSBADQ: proposed — a bad one\nkind: design-part\ntype: wiring\nfiles: made-up.sh'
_R2="$_R1"
zb_rec_call_take "$REC" "$(zb_rec_message engine design "" "" "$REC")" "$ST" _hold "the prompt" T1 > /dev/null 2>&1; _rc=$?
assert_eq "[QL2] asked again once" "2" "$(_n)"
assert_contains "[QL2] ...naming it" "$(awk 'BEGIN{RS="\x1e\n"} NR==2' "$_P")" "DSBADQ's quote \"made-up.sh\" is not in lib/x.sh"
assert_eq "[QL2] still wrong: the rest is written, the item is not" "0|a good one" "$_rc|$(_texts)"
assert_contains "[QL2] ...and its why is a note" "$_ZB_REC_TAKE_NOTES" "DSBADQ's quote \"made-up.sh\" is not in lib/x.sh"
REC="$A/design2-output.json"; : > "$_C"; : > "$_P"
_R2=$'DSGOOD: proposed — a good one\nkind: design-part\ntype: wiring\nfiles: real.sh\n\nDSBADQ: proposed — a bad one\nkind: design-part\ntype: wiring\nfiles: real-other.sh'
zb_rec_call_take "$REC" "$(zb_rec_message engine design "" "" "$REC")" "$ST" _hold "the prompt" T1 > /dev/null 2>&1; _rc=$?
assert_eq "[QL2] answered well on the re-ask: the whole reply is used" "0|2|a good one|a bad one" "$_rc|$(_n)|$(_texts)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
