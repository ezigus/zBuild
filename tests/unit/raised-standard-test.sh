#!/usr/bin/env bash
# tests/unit/raised-standard-test.sh — every finding names its raiser in
# raised, set by the records library; the raiser alone closes it (ADR-077 §5).
#
# Why: on #1762 build's handed finding from an earlier run had no mark of who
# raised it, so it read as its check's: build could answer it, never close it,
# and no check closes a handed finding. Build answered it on every try and
# failed. The raiser is a field set the standard way, read the same way for a
# record written before it existed.
#
# RS1 [change] a new finding written by code names its raiser: the stage, or
#              the check it names (check:), or the check for a question or note
# RS2 [change] a finding a check call raises names that check; one a writing
#              call raises names the stage
# RS3 [change] a finding written before raised existed (none, or the earlier
#              release's raised: reply) is read the same way: build closes its
#              own handed finding, and never answers it
# RS4 [guard]  one that names a check is answered by its stage, never closed by
#              its writing call
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"

print_test_header "a finding names its raiser in raised; the raiser alone closes it (ADR-077 §5)"
setup_test_env "raised-standard"

T="$(cd "$TEST_TEMP_DIR" && pwd)"
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
BU="$T/build-output.json"
W='{"by": "build", "prefix": "BU", "creates": ["change", "finding"]}'
C='{"by": "build", "prefix": "BU", "creates": ["finding", "change"], "closes": true}'
_raised() { jq -r --arg i "$1" '.records[] | select(.id == $i) | .fields.raised // "none"' "$2"; }
_ops="" _probs=""

# ── RS1 ──────────────────────────────────────────────────────────────────────
_h="" _c=""
zb_rec_new_v _h "$BU" build finding BUFIND "the step needs a flag design never named" '{"type": "handed", "about": "DSSTEP-1", "fix": "design-part"}' > /dev/null
zb_rec_new_v _c "$BU" build finding BUSTEP "the change traces to no design step" '{"type": "own-check", "check": "change-check", "about": "BUCHG-1", "fix": "change"}' > /dev/null
DS="$T/design-output.json" _q=""
zb_rec_new_v _q "$DS" design finding DSASKQ "the issue reads two ways" '{"type": "question", "about": "HYTEXT-1", "fix": "design-part", "quote": "the issue | one path"}' > /dev/null
LC="$T/lens-correctness-output.json" _n=""
zb_rec_new_v _n "$LC" lens-correctness finding LCNOTE "the loop was slow before" '{"type": "note", "severity": "low", "introduced": false, "about": "BUCHG-1", "fix": "change", "outcome": "no case of it happens", "reason": "already there"}' > /dev/null
assert_eq "[RS1] code's findings name their raiser: the stage, the check it names, the check for a question or a note" \
    "build|change-check|check|check" "$(_raised "$_h" "$BU")|$(_raised "$_c" "$BU")|$(_raised "$_q" "$DS")|$(_raised "$_n" "$LC")"

# ── RS2 ──────────────────────────────────────────────────────────────────────
_m="$(zb_rec_message engine build "" "" "$BU")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_m" "$W" $'BUNEWW: open — the trap is missing\nkind: finding\ntype: handed\nabout: DSSTEP-1\nfix: design-part'
_w="$(zb_rec_apply "$BU" build "$_ops")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_m" "$C" $'BUNEWC: open — the step is not done\nkind: finding\nabout: DSSTEP-1\nfix: change'
_k="$(zb_rec_apply "$BU" build "$_ops")"
assert_eq "[RS2] a writing call's finding names the stage; a check call's names the check" \
    "build|check" "$(_raised "$_w" "$BU")|$(_raised "$_k" "$BU")"

# ── RS3 ──────────────────────────────────────────────────────────────────────
# A file written before raised existed: build's handed finding without it.
jq --arg i "$_h" '(.records[] | select(.id == $i) | .fields) |= del(.raised)' "$BU" > "$T/bu.old" && mv "$T/bu.old" "$BU"
_m="$(zb_rec_message engine build "$_h" "" "$BU")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_m" "$W" "$_h: wrong — not reproduced"
assert_eq "[RS3] its own handed finding from before: an answer closes it, no check reads one" "|move|closed" "$_probs|$(jq -r '.[0] | "\(.op)|\(.to)"' <<< "$_ops")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_m" "$W" "$_h: closed — design named the flag"
zb_rec_apply "$BU" build "$_ops" > /dev/null
assert_eq "[RS3] ...build closes it" "closed" "$(jq -r --arg i "$_h" '.records[] | select(.id == $i) | .state' "$BU")"

# A file the earlier release wrote: its writing call's finding marked raised: reply.
_r3=""; zb_rec_new_v _r3 "$BU" build finding BUOLDR "the step needs a lock design never named" '{"type": "handed", "about": "DSSTEP-1", "fix": "design-part"}' > /dev/null
jq --arg i "$_r3" '(.records[] | select(.id == $i) | .fields.raised) = "reply"' "$BU" > "$T/bu.old" && mv "$T/bu.old" "$BU"
_m="$(zb_rec_message engine build "$_r3" "" "$BU")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_m" "$W" "$_r3: closed — design named the lock"
zb_rec_apply "$BU" build "$_ops" > /dev/null
assert_eq "[RS3] ...and one the earlier release marked raised: reply, build closes too" "closed" "$(jq -r --arg i "$_r3" '.records[] | select(.id == $i) | .state' "$BU")"

# A question the earlier release marked raised: reply, and a finding later made a note: still its check's.
_oq=""; zb_rec_new_v _oq "$DS" design finding DSOLDQ "the issue reads two ways here" '{"type": "question", "about": "HYTEXT-1", "fix": "design-part", "quote": "the issue | two ways"}' > /dev/null
jq --arg i "$_oq" '(.records[] | select(.id == $i) | .fields.raised) = "reply"' "$DS" > "$T/ds.old" && mv "$T/ds.old" "$DS"
zb_rec_reply_ops_v _ops _probs "$DS" "$(zb_rec_message engine design "$_oq" "" "$DS")" '{"by": "design", "prefix": "DS", "creates": ["design-part", "finding"]}' "$_oq: closed — not needed"
assert_eq "[RS3] ...and a question it marked raised: reply its writing call may close too (one rule, #2863)" "|closed" "$_probs|$(jq -r '.[0].to' <<< "$_ops")"
_ln=""; zb_rec_new_v _ln "$LC" lens-correctness finding LCSLOW "the loop is slow" '{"type": "finding", "severity": "low", "introduced": true, "about": "BUCHG-1", "fix": "change", "outcome": "no case of it happens"}' > /dev/null
zb_rec_field "$LC" lens-correctness "$_ln" type '"note"' > /dev/null
zb_rec_reply_ops_v _ops _probs "$LC" "$(zb_rec_message engine lens-correctness "$_ln" "" "$LC")" '{"by": "lens-correctness", "prefix": "LC", "creates": ["finding"]}' "$_ln: closed — fine"
assert_eq "[RS1] ...and a finding made a note later: its writing call may close it (one rule, #2863)" "|closed" "$_probs|$(jq -r '.[0].to' <<< "$_ops")"

# ── RS4 ──────────────────────────────────────────────────────────────────────
_m="$(zb_rec_message engine build "$_k" "" "$BU")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_m" "$W" "$_k: closed — done now"
assert_eq "[RS4] a check's finding its writing call may close (one rule, #2863)" "|closed" "$_probs|$(jq -r '.[0].to' <<< "$_ops")"
zb_rec_reply_ops_v _ops _probs "$BU" "$_m" "$W" "$_k: wrong — the step is done"
assert_eq "[RS4] ...its stage answers it" "|answer" "$_probs|$(jq -r '.[0].op' <<< "$_ops")"

# Design's validator finding: answered by design, or closed by its writing call (one rule).
_v=""; zb_rec_new_v _v "$DS" design finding DSCHCK "DSCLAM-1 covers nothing" '{"type": "own-check", "check": "validator:cover", "about": "DSCLAM-1", "fix": "design-part"}' > /dev/null
zb_rec_reply_ops_v _ops _probs "$DS" "$(zb_rec_message engine design "$_v" "" "$DS")" '{"by": "design", "prefix": "DS", "creates": ["design-part", "finding"]}' "$_v: closed — it covers RQ-1 now"
assert_eq "[RS4] ...and design's validator finding design's writing call may close" "|closed" "$_probs|$(jq -r '.[0].to' <<< "$_ops")"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
