#!/usr/bin/env bash
# tests/unit/record-reply-test.sh — one plain-line reply form for every stage,
# turned into records by one parser (#2676 R1, ADR-077 §8).
#
# Why: each stage read its model's reply with a parser of its own, about ten
# line forms; an unknown id or a missing owed answer was dropped by some and
# re-asked by others. A model never writes JSON (ADR-060): it writes plain
# lines, and one parser turns them into one batch of record changes.
#
# The form (decided with the user for #2676):
#   <CODE>: <first state> — <text>     a new record (FNLOCK: open — …); the
#                                      store gives the number
#   <ID>: <state> — <text>             an answer: the record moves to <state>
#   <field>: <value>                   under either: a field of the record's
#                                      kind, or why / accepted if / quote on an
#                                      answer, kept with the move
# A line under a header or field that is neither carries on its text.
#
# P1 [change] a new record's line makes it, its fields from the lines below
# P2 [change] an answer's line moves the record; its text, why, accepted if
#             and quote are kept in the move's history
# P3 [change] a line that wraps carries on the text above it; blank lines and
#             the stop word are not part of the form
# P4 [change] a reply that names an unknown id, misses an owed answer, breaks
#             the form or asks a change the rules refuse gets one problem per
#             wrong line, naming it, and nothing is written
# P5 [change] the reply is asked again once, saying which lines were wrong,
#             and the corrected reply is applied in one write
# P6 [change] still wrong, the stage is unusable: rc 2, saying why, nothing
#             written
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"

print_test_header "one reply form, one parser (#2676 R1, ADR-077 §8)"
setup_test_env "record-reply"

T="$(cd "$TEST_TEMP_DIR" && pwd)"
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
S="$T/records.json"; _id=""; _ops=""; _probs=""
zb_rec_new_v _id "$S" FNLOCK review_lenses "the lock is not released on error"
zb_rec_new_v _id "$S" RQTIME intake "the run stops at 345 minutes"
_msg="$(zb_rec_message "$S" engine build "FNLOCK-1 RQTIME-1" "FNLOCK-1")"

# ── P1 ───────────────────────────────────────────────────────────────────────
_reply='FNCODE: open — the code path is not tested
quote: scripts/lib/x.sh | flock 9 || return 1
severity: high
FNLOCK-1: answered — released in the trap'
zb_rec_reply_ops_v _ops _probs "$S" "$_msg" build "$_reply"; _rc=$?
assert_eq "[P1] a well-formed reply has no problems" "0|" "$_rc|$_probs"
assert_eq "[P1] a new record's line is a new change with its code, text and fields" \
    '{"op":"new","code":"FNCODE","by":"build","text":"the code path is not tested","fields":{"quote":"scripts/lib/x.sh | flock 9 || return 1","severity":"high"},"line":1}' \
    "$(jq -c '.[0]' <<< "$_ops")"

# ── P2 ───────────────────────────────────────────────────────────────────────
assert_eq "[P2] an answer's line is a move, its text kept as its note" \
    '{"op":"move","id":"FNLOCK-1","to":"answered","by":"build","note":{"text":"released in the trap"},"line":4}' \
    "$(jq -c '.[1]' <<< "$_ops")"
_reply2='FNLOCK-1: answered — released in the trap
why: the trap runs on every exit
accepted if: the lock file is gone after a failed write
quote: scripts/lib/x.sh | trap '"'"'flock -u 9'"'"' EXIT'
zb_rec_reply_ops_v _ops _probs "$S" "$_msg" build "$_reply2"
assert_eq "[P2] why, accepted if and quote under an answer go with the move" \
    '{"text":"released in the trap","why":"the trap runs on every exit","accepted_if":"the lock file is gone after a failed write","quote":"scripts/lib/x.sh | trap '"'"'flock -u 9'"'"' EXIT"}' \
    "$(jq -c '.[0].note' <<< "$_ops")"
_A="$T/applied.json"; cp "$S" "$_A"
zb_rec_apply "$_A" "$_ops" > /dev/null; _rc=$?
assert_eq "[P2] applied, the move's history keeps them" "0|answered|the trap runs on every exit" \
    "$_rc|$(zb_rec_get "$_A" FNLOCK-1 | jq -r '"\(.state)|\(.history[-1].why)"')"

# ── P3 ───────────────────────────────────────────────────────────────────────
_reply3='FNLOCK-1: answered — released in the trap,
  which runs on every exit

LOOP_COMPLETE'
zb_rec_reply_ops_v _ops _probs "$S" "$_msg" build "$_reply3"; _rc=$?
assert_eq "[P3] a wrapped line carries on the text; blank lines and the stop word are not the form" \
    "0||released in the trap, which runs on every exit" "$_rc|$_probs|$(jq -r '.[0].note.text' <<< "$_ops")"

# ── P4 ───────────────────────────────────────────────────────────────────────
_before="$(cat "$S")"
_bad='Here is my answer.
RQTIME-1: covered — tested
FNNOPE-7: closed — gone
FNCODE: closed — a new one cannot start closed
RQTIME-1: met — wrong stage
size: big'
zb_rec_reply_ops_v _ops _probs "$S" "$_msg" build "$_bad"; _rc=$?
assert_eq "[P4] a wrong reply is rc 1" "1" "$_rc"
assert_contains "[P4] a line outside the form is named" "$_probs" "line 1: not in the form"
assert_contains "[P4] an unknown id is named" "$_probs" "line 3: no record FNNOPE-7"
assert_contains "[P4] a new record not in its kind's first state is named" "$_probs" "line 4: a new finding starts open, not closed"
assert_contains "[P4] a field the record's kind has not is named" "$_probs" "line 6: a requirement has no field size"
assert_contains "[P4] a missed owed answer is named" "$_probs" "FNLOCK-1 is owed an answer and has none"
assert_eq "[P4] and nothing is written" "$_before" "$(cat "$S")"

# ── P5 ───────────────────────────────────────────────────────────────────────
_calls() { local _c=0; [[ -f "$1" ]] && while IFS= read -r _; do _c=$((_c + 1)); done < "$1"; printf '%s' "$_c"; }
_ask() {   # the model, as a stage would call it (in a subshell): its replies by try, counted in a file
    printf 'x\n' >> "$T/asks5"; local _n; _n="$(_calls "$T/asks5")"; printf '%s\n' "$1" > "$T/prompt-$_n.txt"
    case "$_n" in
        1) printf 'FNLOCK-1: answered — released\nRQTIME-1: met — by the wrong stage\n' ;;
        *) printf 'FNLOCK-1: answered — released in the trap\n' ;;
    esac
}
zb_rec_reply_take "$S" "$_msg" build _ask "## Your task" > /dev/null 2> "$T/p5.err"; _rc=$?
assert_eq "[P5] a reply the rules refuse is asked again once, and the second is applied" "0|answered" \
    "$_rc|$(zb_rec_get "$S" FNLOCK-1 | jq -r .state)"
assert_contains "[P5] the second ask names the wrong line and why" "$(cat "$T/prompt-2.txt")" "line 2: no move for RQTIME-1 from open to met"
assert_contains "[P5] …and shows the reply it could not use" "$(cat "$T/prompt-2.txt")" "RQTIME-1: met — by the wrong stage"
assert_eq "[P5] the first reply wrote nothing" "open" "$(zb_rec_get "$S" RQTIME-1 | jq -r .state)"
assert_eq "[P5] the model was asked twice" "2" "$(_calls "$T/asks5")"

# ── P6 ───────────────────────────────────────────────────────────────────────
_ask_bad() { printf 'x\n' >> "$T/asks6"; printf 'not the form at all\n'; }
_msg2="$(zb_rec_message "$S" engine build "RQTIME-1" "RQTIME-1")"
_before="$(cat "$S")"
zb_rec_reply_take "$S" "$_msg2" build _ask_bad "## Your task" > /dev/null 2> "$T/p6.err"; _rc=$?
assert_eq "[P6] still wrong after the second ask, the stage is unusable: rc 2" "2|2" "$_rc|$(_calls "$T/asks6")"
assert_contains "[P6] saying why" "$(cat "$T/p6.err")" "unusable: line 1: not in the form"
assert_contains "[P6] …and the owed answer it still lacks" "$(cat "$T/p6.err")" "RQTIME-1 is owed an answer and has none"
assert_eq "[P6] nothing written" "$_before" "$(cat "$S")"

print_test_results
