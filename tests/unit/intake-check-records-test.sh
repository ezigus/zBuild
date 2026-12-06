#!/usr/bin/env bash
# tests/unit/intake-check-records-test.sh — intake's two calls work from the
# issue's numbered parts, and its check answers in the record form (#2678 R1,
# ADR-077 §8, ADR-070 §1; decided with the user 2026-12-06).
#
# Why: each requirement now names the parts of the issue it came from, so an
# edit re-judges only what it touched; and a stage's own steps talk in the
# record form — intake's check changes intake's records itself (a missing
# requirement made, one that is no requirement removed with its why), held to
# the same rules as before (the issue's words; a limit kept).
#
# IC1 [change] the writing call is shown the issue's parts numbered, never its
#              comments (no stage reads them), and asked to end each line with
#              the parts it came from
# IC2 [change] a line that names no part, or a part the issue does not have,
#              is asked again, naming it
# IC3 [change] each requirement record's source is the parts its line named
# IC4 [change] the check is shown the list in the record form — each record
#              with its state, its words and its source as numbered parts — and
#              the stop word for nothing to change
# IC5 [change] the check's new requirement line makes a record under the next
#              number, its source the parts it names; its removed line moves a
#              record to removed with its why, its words kept
# IC6 [change] the check's answer is held to intake's rules: a limit is never
#              removed, a new requirement names its parts and is the issue's
#              own words — asked again once, naming each; still not the
#              issue's words, it is kept and intake's result says so
# IC7 [change] the stop word alone changes nothing
# IC9 [change] a limit the check adds starts "Do not" or "Never", as the
#              writer's must; one that does not is asked again
# IC8 [change] intake's questions are findings (type question) in its records,
#              about the issue text that holds their words; one already open
#              with the same words is not raised again; the check is shown
#              each open one and closes it, saying answered (quoting the
#              issue's words that answer it) or not needed, and
#              may make no other move on it; the result's questions are the
#              open ones, and those the check closed this try are its dropped
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../lib/test-helpers.sh
source "$SCRIPT_DIR/../lib/test-helpers.sh"
setup_test_env "intake-check-records"
export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR" ZBUILD_RUN_ID="intake-check-records" ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/ev"; mkdir -p "$ZBUILD_EVENTS_DIR"; export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/e.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
# shellcheck source=../../plugins/agent/intake/plugin.sh
source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
set +e

P="$TEST_TEMP_DIR/prompts"; W="" C="" C2=""
# The model, at our innermost wrapper (ADR-012): the writing call answers W;
# the check C, then C2 when it is asked again.
_route_call_claude() {
    printf '%s\n\x1e\n' "$2" >> "$P"
    if [[ "$2" == *"Your job: check the list"* ]]; then
        if [[ -n "$C2" && "$(grep -c 'Your job: check the list' "$P")" -ge 2 ]]; then _ROUTE_RESPONSE="$C2"; else _ROUTE_RESPONSE="$C"; fi
    else _ROUTE_RESPONSE="$W"; fi
    return 0
}
ISSUE="$(jq -nc '{title: "Add a flag", body: "Add a --flag option.\n\nPrint its value when set.\n\n- Do not change the exit code\n\nAlso print it in hex.", comments: [
    {id: "C1", author: {login: "ann"}, authorAssociation: "OWNER", body: "Also print it in hex."}]}')"
_go() {   # <dir> — intake's requirements written for ISSUE; rc and outcome
    : > "$P"; mkdir -p "$1"
    _intake_write_requirements "$1" "$ISSUE"; printf '%s|%s' "$?" "${_INTAKE_REQ_OUTCOME:-}"
    printf '%s' "${_INTAKE_REQ_NOTES:-}" > "$TEST_TEMP_DIR/notes"
}
_prompt() { awk -v n="$1" 'BEGIN{RS="\x1e\n"} NR==n' "$P"; }   # <n>: the n-th prompt
_rec() { jq -r "$1" "$2/intake-records.json" 2>/dev/null; }
assert_not_contains() { if grep -qF -- "$3" <<< "$2"; then assert_fail "$1" "found: $3"; else assert_pass "$1"; fi; }

# ── IC1 / IC3 / IC4 / IC7 ────────────────────────────────────────────────────
W=$'REQUIREMENT: RQFLAG-1 Add a --flag option (from P2)\nREQUIREMENT: RQHEXP-1 Print it in hex (from P5)\nLIMIT: RQCODE-1 Do not change the exit code (from P4)'
C='LOOP_COMPLETE'
A1="$TEST_TEMP_DIR/a1"; _r="$(_go "$A1")"
assert_eq "[IC7] the list is written; the stop word alone changes nothing" "0|" "$_r"
_p1="$(_prompt 1)"
assert_contains "[IC1] the writing call sees the parts numbered: the title first" "$_p1" "[P1] TITLE: Add a flag"
assert_contains "[IC1] ...the body's parts" "$_p1" "[P3] Print its value when set."
assert_contains "[IC1] ...each of them" "$_p1" "[P5] Also print it in hex."
assert_not_contains "[IC1] ...and no comment: no stage reads the issue's comments (decided 2026-12-06)" "$_p1" "COMMENT 1"
assert_not_contains "[IC1] ...nor does it tell the model of any" "$_p1" "each comment"
assert_contains "[IC1] ...asked to end each line with its parts" "$_p1" "(from P<n>)"
assert_eq "[IC3] each requirement's source is the parts it named" \
    "RQFLAG-1 RQTEXT-1:2|RQHEXP-1 RQTEXT-1:5|RQCODE-1 RQTEXT-1:4" \
    "$(_rec '[.records[] | select(.kind == "requirement") | "\(.id) \(.fields.source | join(","))"] | join("|")' "$A1")"
_p2="$(_prompt 2)"
assert_contains "[IC4] the check sees each record in the record form" "$_p2" "RQFLAG-1: open — Add a --flag option"
assert_contains "[IC4] ...its source as numbered parts" "$_p2" "source: P2"
assert_contains "[IC4] ...a limit marked, in its own block" "$_p2" $'RQCODE-1: open — Do not change the exit code\nsource: P4\nlimit: true'
assert_contains "[IC4] ...and the stop word for nothing to change" "$_p2" "LOOP_COMPLETE"

# ── IC2 ──────────────────────────────────────────────────────────────────────
W=$'REQUIREMENT: RQFLAG-1 Add a --flag option\nREQUIREMENT: RQHEXP-1 Print it in hex (from P9)'
A2="$TEST_TEMP_DIR/a2"; _r="$(_go "$A2")"
_p2="$(_prompt 2)"
assert_contains "[IC2] a line naming no part is asked again, naming it" "$_p2" "RQFLAG-1 does not say which part of the issue it came from"
assert_contains "[IC2] ...a part the issue does not have too" "$_p2" "RQHEXP-1 names P9, which the issue does not have"
assert_eq "[IC2] still wrong: unusable" "1|unusable" "$_r"

# ── IC5 ──────────────────────────────────────────────────────────────────────
W=$'REQUIREMENT: RQFLAG-1 Add a --flag option (from P2)\nREQUIREMENT: RQHEXP-1 Print it in hex (from P5)\nLIMIT: RQCODE-1 Do not change the exit code (from P4)'
C=$'RQFLAG: open — Print its value when set.\nsource: P3\n\nRQHEXP-1: removed — the comment only adds to RQFLAG-2'
A5="$TEST_TEMP_DIR/a5"; _r="$(_go "$A5")"
assert_eq "[IC5] the check's answer is taken" "0|" "$_r"
assert_eq "[IC5] its new requirement: a record under the next number, its source the part it names" \
    "RQFLAG-2 open Print its value when set. RQTEXT-1:3" \
    "$(_rec '.records[] | select(.id == "RQFLAG-2") | "\(.id) \(.state) \(.text) \(.fields.source | join(","))"' "$A5")"
assert_eq "[IC5] its removed line: the record removed, its why kept, its words kept" \
    "removed|the comment only adds to RQFLAG-2|Print it in hex" \
    "$(_rec '.records[] | select(.id == "RQHEXP-1") | "\(.state)|\([.history[] | select(.state == "removed")] | last | .why)|\(([.history[]? | .text // empty] | last) // .text)"' "$A5")"

# ── IC6 ──────────────────────────────────────────────────────────────────────
C=$'RQCODE-1: removed — not a requirement\n\nRQSHOW: open — Show it somewhere nice\nsource: P3\n\nRQPRNT: open — Print its value when set.'
C2=$'RQSHOW: open — Show it somewhere nice\nsource: P3'
A6="$TEST_TEMP_DIR/a6"; _r="$(_go "$A6")"
_p3="$(_prompt 3)"
assert_contains "[IC6] a limit removed is asked again: it is kept" "$_p3" "RQCODE-1 is a limit"
assert_contains "[IC6] ...a new requirement naming no part" "$_p3" "RQPRNT does not say which part of the issue it came from"
assert_contains "[IC6] ...one not in the issue's words" "$_p3" "is not in the issue's words"
assert_eq "[IC6] still not the issue's words after the re-ask: kept, and intake says so" "0|open|yes" \
    "${_r%%|*}|$(_rec '.records[] | select(.id == "RQSHOW-1") | .state' "$A6")|$(grep -q "kept as the check wrote it" "$TEST_TEMP_DIR/notes" && echo yes)"
assert_eq "[IC6] the limit stands" "open" "$(_rec '.records[] | select(.id == "RQCODE-1") | .state' "$A6")"

# ── IC8 ──────────────────────────────────────────────────────────────────────
C2=""
W=$'REQUIREMENT: RQFLAG-1 Add a --flag option (from P2)\nUNCLEAR U1 | "Print its value when set." | in decimal, or in hex | ASSUMED: in decimal'
C='LOOP_COMPLETE'
A8="$TEST_TEMP_DIR/a8"; _r="$(_go "$A8")"
assert_eq "[IC8] a question is a finding of type question, open, about the text that holds its words, its words its quote" \
    "0|RQASKQ-1 open question RQTEXT-1 issue-text|Print its value when set." \
    "${_r%%|*}|$(_rec '.records[] | select(.kind == "finding") | "\(.id) \(.state) \(.fields.type) \(.fields.about | join(",")) \(.fields.kinds | join(","))|\(.fields.quote)"' "$A8")"
_uq="" _ud=""; _ireq_questions_result_v _uq _ud "$A8/intake-records.json"
assert_eq "[IC8] the result's questions: the open ones, in the one form, under their ids" \
    '["UNCLEAR RQASKQ-1 | \"Print its value when set.\" | in decimal, or in hex | ASSUMED: in decimal"]' "$_uq"
_r="$(_go "$A8")"
assert_eq "[IC8] raised again with the same words: no second finding" "1" "$(_rec '[.records[] | select(.kind == "finding")] | length' "$A8")"
assert_contains "[IC8] the check is shown each open question" "$(_prompt 2)" 'RQASKQ-1: open — "Print its value when set."'
C=$'RQASKQ-1: closed — answered: Also print it in hex.'
_r="$(_go "$A8")"
assert_eq "[IC8] the check closes it, saying why" "closed" "$(_rec '.records[] | select(.id == "RQASKQ-1") | .state' "$A8")"
_uq="" _ud=""; _ireq_questions_result_v _uq _ud "$A8/intake-records.json"
assert_eq "[IC8] ...no longer in the result's questions; in its dropped, answered, with its why" "[]|RQASKQ-1|answered|Also print it in hex." \
    "$_uq|$(jq -r '.[0] | "\(.id)|\(.verdict)|\(.why)"' <<< "$_ud")"
A9="$TEST_TEMP_DIR/a9"; C=$'RQASKQ-1: confirmed — still asked'; C2='LOOP_COMPLETE'
W=$'REQUIREMENT: RQFLAG-1 Add a --flag option (from P2)\nUNCLEAR U1 | "Print its value when set." | in decimal, or in hex | ASSUMED: in decimal'
_r="$(_go "$A9")"
assert_contains "[IC8] any other move on a question is asked again" "$(_prompt 3)" "the check makes a new requirement, moves one to removed or closes a question"

# ── IC9 ──────────────────────────────────────────────────────────────────────
W=$'REQUIREMENT: RQFLAG-1 Add a --flag option (from P2)'
C=$'RQCACH: open — The cache must be rewritten\nsource: P3\nlimit: true'; C2='LOOP_COMPLETE'
A10="$TEST_TEMP_DIR/a10"; _r="$(_go "$A10")"
assert_contains "[IC9] a limit the check adds is held to the writer's rule: it says what the change must not do" "$(_prompt 3)" "RQCACH does not say what the change must not do"
assert_eq "[IC9] ...and is not kept" "" "$(_rec '.records[] | select(.id == "RQCACH-1") | .id' "$A10")"

print_test_results
exit $((FAIL > 0))
