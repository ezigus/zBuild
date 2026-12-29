#!/usr/bin/env bash
# tests/unit/design-unclear-review-test.sh — design's side of the questions it
# carries holds (#2571 review, ADR-069 §3, ADR-069 §3, ADR-067 §7; #2678:
# design's questions are its records, judged by its validator).
#
# Why: review of #2571 found that design's check kept an `open` answer after
# the issue's text changed; that a carried question the check left unjudged
# failed the whole try; and that design could drop a question with no check
# retiring it.
#
# DR1 [change] the check's kept verdict on a question is judged again when the
#              issue's text changes, and kept while it does not
# DR2 [change] a carried question the check leaves unjudged after the one re-ask
#              stays open: no unusable outcome, the other items' verdicts kept,
#              and the next try judges it
# DR4 [change] only design's check retires a question: design cannot close one
#              (a finding is closed by its stage's validator, ADR-077); the check
#              closes it, quoting the issue's words that answer it
# DR6 [change] (ADR-077 §9) no hold reads a retirement's words to decide about
#              its quote: one said not needed quoting words not in the issue is
#              left out as any other; one whose words are not the issue's, its
#              quote under it the issue's, retires it
# DR5 [change] (audit E, F14) a retirement quoting words not in the issue, still
#              so after the one re-ask, is left out with a note: the question
#              stays open, the check is not unusable, and the note reaches
#              design's result (data.notes)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
print_test_header "design's questions hold (#2571 review)"
setup_test_env "design-unclear-review"
export ZBUILD_RUN_ID="design-unclear-review" ZBUILD_STAGE_TRY=1
# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh"
set +e

_P_FILE="$TEST_TEMP_DIR/prompt.txt"; _C_FILE="$TEST_TEMP_DIR/calls"; _REPLIES=()
# Each call takes the next reply; the last one repeats. The call runs in a
# command substitution, so it is counted in a file.
route_to_model() {
    local n=0; [[ -s "$_C_FILE" ]] && n="$(wc -l < "$_C_FILE")"; n=$(( n + 0 ))
    printf 'x\n' >> "$_C_FILE"; printf '%s' "$2" >> "$_P_FILE"
    printf '%s' "${_REPLIES[$n]:-${_REPLIES[-1]}}"; return 0
}
XR="$TEST_TEMP_DIR/repo"; mkdir -p "$XR"
ISSUE='The holder is in the run-status comment.'
export ZB_TEST_ISSUE="$ISSUE"
_req() { zb_test_requirements "$TEST_TEMP_DIR/req/artifacts" "{\"requirements\":[{\"id\":\"RQHOLD-1\",\"text\":\"$1\"}]}"; }
RF="$(_req "$ISSUE")"
export ZB_TEST_INTAKE_RECORDS="$RF"
# The issue's texts, hydrate's, as run.sh finds them (audit D2/D3).
_DESIGN_TEXTSF="$TEST_TEMP_DIR/req/artifacts/hydrate-output.json"
_DTXT='DSHOLD: proposed — the holder is shown in the run-status comment
type: spec
tag: code
requirements: RQHOLD-1
parts: When: a run claims the issue
parts: Then: the run-status comment names the holder

DSWIRE: proposed — none
type: wiring
files: none

DSASKQ: open — a new comment, or the ADR-064 one?; ASSUMED: the ADR-064 one
kind: finding
quote: The holder is in the run-status comment.'
REC="$(zb_test_design "$TEST_TEMP_DIR/d" "$_DTXT")"
OK=$'RQHOLD-1: holds — covered by DSHOLD-1\n\nDSHOLD-1: holds — it holds'
_run() {
    : > "$_P_FILE"; : > "$_C_FILE"; _REPLIES=("$@")
    zb_test_design_blocks "$REC" "$RF"; ZBUILD_REPO_ROOT="$XR" _design_validate "$REC" "$RF" "$ISSUE" "" "" T2
    _CALLS=0; [[ -s "$_C_FILE" ]] && _CALLS="$(wc -l < "$_C_FILE")"; _CALLS=$(( _CALLS + 0 ))
}

print_test_section "DR2: a question left unjudged"
_run "$OK" "$OK"
assert_eq "[DR2] no answer for the question after the re-ask: the check is not unusable" "" "$_DESIGN_VAL_OUTCOME"
assert_eq "[DR2] ...asked once again, then left" "2" "$_CALLS"
_run "DSASKQ-1: confirmed — the issue still leaves it open"
assert_eq "[DR2] the next try judges only the question: the others' verdicts were kept" "1|" "$_CALLS|$_DESIGN_VAL_OUTCOME"
assert_eq "[DR2] ...the question alone is to judge: the one record marked answer this" "DSASKQ-1" "$(zb_test_marked "$(cat "$_P_FILE")")"

print_test_section "DR1: the issue's text changes"
_run "should not be asked"
assert_eq "[DR1] the same issue: the question's kept verdict stands, no call" "0" "$_CALLS"
# hydrate reads the issue again, edited: its writer supersedes the text that
# changed and keeps the new one (as hydrate does on a rerun, audit D2/D3).
ISSUE='The holder is in the run-status comment, edited in place.'
zb_test_issue_texts "$TEST_TEMP_DIR/req/artifacts" "$(jq -nc --arg b "$ISSUE" '{title: "the issue", body: $b}')" > /dev/null \
    || echo "fixture: the texts could not be written" >&2
_run "DSASKQ-1: confirmed — the issue still leaves it open" "$OK"$'\n\nDSASKQ-1: confirmed — the issue still leaves it open'
assert_contains "[DR1] the issue's text changed: the question is judged again: marked answer this" "$(zb_test_marked "$(cat "$_P_FILE")")" "DSASKQ-1"
assert_contains "[DR1] ...against its new words" "$(cat "$_P_FILE")" "edited in place"

print_test_section "DR5: a retirement whose quote is not in the issue"
# A fresh design: its question has no verdict yet, so it is carried (DR2).
_REC0="$REC"; REC="$(zb_test_design "$TEST_TEMP_DIR/d5" "$_DTXT")"
_BADQ=$'DSASKQ-1: closed — answered: the moon posts it\nquote: the comment the moon posts'
_run "$OK"$'\n\n'"$_BADQ" "$OK"$'\n\n'"$_BADQ"
assert_eq "[DR5] left out after the re-ask: the check is not unusable, the question stays open" "|yes" \
    "$_DESIGN_VAL_OUTCOME|$([[ "$(jq -r '.records[] | select(.id == "DSASKQ-1") | .state' "$REC")" != closed ]] && echo yes || echo no)"
( source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1; _design_write_outcome "$TEST_TEMP_DIR/dr5" pass design_produced ) 2>/dev/null
assert_contains "[DR5] ...and the note reaches design's result" "$(jq -r '.data.notes // [] | join("\n")' "$TEST_TEMP_DIR/dr5/design-output.json" 2>/dev/null)" \
    "DSASKQ-1 is retired quoting words that are not in the issue"
REC="$_REC0"

print_test_section "DR4: design may close its own question (one rule, #2863)"
_st4="$(jq -r '.records[] | select(.id == "DSASKQ-1") | .state' "$REC")"
_c="$( ( source "$REPO_ROOT/scripts/lib/record-file.sh"; source "$REPO_ROOT/plugins/agent/design/lib/records.sh"
    _DESIGN_RECF="$REC" _DESIGN_ISSUE="$ISSUE"; _m="$(zb_rec_message engine design DSASKQ-1 "" "$REC")"
    _zt() { printf 'DSASKQ-1: closed — the issue answers it\n'; }
    zb_rec_reply_take "$REC" "$_m" "$(_design_stage_json)" _zt p _design_hold > /dev/null 2>&1 || printf '%s' "$_ZB_REC_TAKE_WHY" ) )"
assert_eq "[DR4] design may close its question" "|closed|yes" "$_c|$(jq -r '.records[] | select(.id == "DSASKQ-1") | .state' "$REC")|$([[ "$_st4" != closed ]] && echo yes || echo no)"
# The issue is edited to answer it.
ISSUE='The holder is in the run-status comment, the one ADR-064 already posts.'
zb_test_issue_texts "$TEST_TEMP_DIR/req/artifacts" "$(jq -nc --arg b "$ISSUE" '{title: "the issue", body: $b}')" > /dev/null \
    || echo "fixture: the texts could not be written" >&2
_A4=$'DSASKQ-1: closed — answered: it is the ADR-064 one\nquote: the one ADR-064 already posts'
_run "$_A4" "$OK"$'\n\n'"$_A4"
assert_eq "[DR4] the check retires it, quoting the issue" "closed" "$(jq -r '.records[] | select(.id == "DSASKQ-1") | .state' "$REC")"

print_test_section "DR6: a retirement's words are never read for its quote"
_st6() { jq -r '.records[] | select(.id == "DSASKQ-1") | .state' "$REC"; }
REC="$(zb_test_design "$TEST_TEMP_DIR/d6" "$_DTXT")"
_N6=$'DSASKQ-1: closed — not needed: the moon decides\nquote: the comment the moon posts'
_run "$OK"$'\n\n'"$_N6" "$OK"$'\n\n'"$_N6"
assert_eq "[DR6] said not needed, quoting words not in the issue: left out, the question still open" "open" "$(_st6)"
assert_eq "[DR6] ...the check is not unusable" "" "$_DESIGN_VAL_OUTCOME"
assert_contains "[DR6] ...the re-ask names its quote" "$(cat "$_P_FILE")" "DSASKQ-1 is retired quoting words that are not in the issue"
REC="$(zb_test_design "$TEST_TEMP_DIR/d6b" "$_DTXT")"
_run "$_A4" "$OK"$'\n\n'"$_A4"
assert_eq "[DR6] words that are not the issue's, its quote the issue's: retired" "closed" "$(_st6)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
