#!/usr/bin/env bash
# tests/unit/design-unclear-judged-test.sh — design's check judges every
# question the design carries; design's form check holds each to the one form
# (#2571, ADR-069 §12, ADR-073 §5).
#
# Why: on #1764 design's `UNCLEAR: RQADR-2 | "the holder is in the run-status
# comment" — which comment is this? | …` rode along for days through every
# design: design refines its previous design, so the line was carried forward,
# and design's check left UNCLEAR lines out of the parts it judged. The issue's
# Terms answer it: "Run-status comment: the comment ADR-064 already posts and
# edits for every run (`scripts/lib/run-status-comment.sh`). Not a new comment."
#
# DU1 [change] the check (design's validator) is shown each question the
#              design carries, the forms it answers in, and the issue's words
# DU2 [change] #1764's case: the issue answers it — a finding of the validator
#              about the question (check: answered), quoting the issue
# DU3 [change] a question still open: the validator notes it holds; no finding
# DU4 [change] a question with no answer, or whose answer quotes words not in
#              the issue, is asked again, naming it; still unjudged after that,
#              it stays open and the check is not made unusable
# DU5 [change] a status is kept like the other parts: the same design asks
#              nothing again, and the finding still stands
# DU6 [change] design's form rule: a question with no assumption, or whose quote
#              is not in the issue, is left out and noted; a good one is kept
# DU7 [change] design's writer is told the one form and the rule
# DU8 [change] a question is not one of the design's decisions
# (#2678: design's questions are its records, judged by its validator)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "design's check judges the questions it carries (#2571)"
setup_test_env "design-unclear-judged"

# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="design-unclear-judged" ZBUILD_STAGE_TRY=1
# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh"
set +e

_P_FILE="$TEST_TEMP_DIR/prompt.txt"; _CN="$TEST_TEMP_DIR/calls"
route_to_model() { printf 'x\n' >> "$_CN"; printf '%s\n\x1e\n' "$2" >> "$_P_FILE"; printf '%s' "$_REPLY"; return 0; }
XR="$TEST_TEMP_DIR/repo"; mkdir -p "$XR"
ISSUE='## Terms
- **Run-status comment:** the comment ADR-064 already posts and edits for every run (`scripts/lib/run-status-comment.sh`). Not a new comment.

## Required behavior
- **R2.** The holder is in the run-status comment.'
export ZB_TEST_ISSUE="$ISSUE"
RF="$(zb_test_requirements "$TEST_TEMP_DIR/req" '{"requirements":[{"id":"RQHOLD-1","text":"The holder is in the run-status comment."}]}')"
DESIGN='DSHOLD: proposed — the holder is shown in the run-status comment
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
OK=$'RQHOLD-1: holds — covered by DSHOLD-1\n\nDSHOLD-1: proposed — holds'
ANSWERED=$'DSCHCK: open — the Terms say which comment it is — ACCEPTED IF: the question is closed, and the work follows the issue\ncheck: answered\nabout: DSASKQ-1\nquote: the comment ADR-064 already posts and edits for every run'
N=0
_fresh() { N=$((N + 1)); REC="$(zb_test_design "$TEST_TEMP_DIR/d$N" "$DESIGN")"; }
_run() { : > "$_P_FILE"; : > "$_CN"; _REPLY="$1"; ZBUILD_REPO_ROOT="$XR" _design_validate "$REC" "$RF" "$ISSUE" "" "" T2
    FX="$(jq -r '[.records[] | select(.kind == "finding" and .fields.check == "validator:answered" and .state == "open") | "\(.fields.about[0])|\(.text)"] | join("\n")' "$REC" 2>/dev/null)"; }
_calls() { grep -c x "$_CN"; }

print_test_section "DU1/DU2: #1764's carried question"
_fresh; _run "$OK"$'\n\n'"$ANSWERED"
_P="$(tr -s '[:space:]' ' ' < "$_P_FILE")"
assert_contains "[DU1] the check is shown the carried question" "$_P" "DSASKQ-1: open — a new comment, or the ADR-064 one?; ASSUMED: the ADR-064 one"
assert_contains "[DU1] ...and the answer forms" "$_P" "check: <answered, or not-needed>"
assert_contains "[DU1] ...and the issue's words to judge it against" "$_P" "the comment ADR-064 already posts and edits for every run"
assert_eq "[DU2] the answer is taken" "" "$_DESIGN_VAL_OUTCOME"
assert_contains "[DU2] a finding about the question, for design" "$FX" "DSASKQ-1|the Terms say which comment it is — ACCEPTED IF: the question is closed"

print_test_section "DU3: an open question"
_fresh; _run "$OK"$'\n\nDSASKQ-1: open — holds'
assert_eq "[DU3] taken, no finding" ":" "$_DESIGN_VAL_OUTCOME:$FX"

print_test_section "DU4: asked again"
_fresh; _run "$OK"
assert_eq "[DU4] no answer for the question: it stays open, the check not unusable" "::2" "$_DESIGN_VAL_OUTCOME:$FX:$(_calls)"
assert_contains "[DU4] ...asked again, naming it" "$(awk 'BEGIN{RS="\x1e\n"} NR==2' "$_P_FILE")" "DSASKQ-1"
_fresh; _run "$OK"$'\n\nDSCHCK: open — w — ACCEPTED IF: x\ncheck: answered\nabout: DSASKQ-1\nquote: a label holds it'
assert_eq "[DU4] an answer quoting words not in the issue: not used, the question stays open" "::2" "$_DESIGN_VAL_OUTCOME:$FX:$(_calls)"
assert_contains "[DU4] ...the re-ask says so" "$(awk 'BEGIN{RS="\x1e\n"} NR==2' "$_P_FILE")" "not in the issue"

print_test_section "DU5: kept like the other parts"
_fresh; _run "$OK"$'\n\n'"$ANSWERED"
_run "should not be asked"
assert_eq "[DU5] the same design: no call" "0" "$(_calls)"
assert_contains "[DU5] ...the finding stands" "$FX" "DSASKQ-1|the Terms say which comment it is"

print_test_section "DU6: design's form rule"
_q() { printf 'DSASKQ: open — %s\nkind: finding\nquote: %s' "$1" "$2"; }
R6="$(zb_test_design "$TEST_TEMP_DIR/q1" "$(_q "a new one, or the ADR-064 one; ASSUMED: the ADR-064 one" "The holder is in the run-status comment.")")"
assert_eq "[DU6] a question with its assumption, quoting the issue, is kept" "1" "$(jq '[.records[] | select(.fields.type == "question")] | length' "$R6")"
R6="$(zb_test_design "$TEST_TEMP_DIR/q2" "$(_q "a new one, or the ADR-064 one" "The holder is in the run-status comment.")"$'\n\n'"$DESIGN")"
assert_eq "[DU6] no assumption: left out" "1" "$(jq '[.records[] | select(.fields.type == "question")] | length' "$R6")"
R6="$(zb_test_design "$TEST_TEMP_DIR/q3" "$(_q "a or b; ASSUMED: a" "the holder lives in a label")")"
assert_eq "[DU6] a quote not in the issue: left out" "0" "$(jq '[.records[]? | select(.fields.type == "question")] | length' "$R6" 2>/dev/null || echo 0)"

print_test_section "DU7: design's writer is told the one form"
_wq=""; zb_question_record_rules_v _wq DS
PROMPT="$(tr -s '[:space:]' ' ' <<< "$_wq")"
assert_contains "[DU7] the one form" "$PROMPT" "DSASKQ: open — <the readings you see>; ASSUMED: <the reading you act on>"
assert_contains "[DU7] quote the issue's words; they are checked" "$PROMPT" "The quote is the issue's own words: it is checked against the issue."
assert_contains "[DU7] pick one reading and act on it" "$PROMPT" "Pick one reading and act on it"
assert_contains "[DU7] about what the issue means, never how to build it" "$PROMPT" "about what the issue means, never about how to build it"
assert_contains "[DU7] never instead of deciding" "$PROMPT" "never takes the place of a decision you can make yourself"

print_test_section "DU8: a question is no decision"
R8="$(zb_test_design "$TEST_TEMP_DIR/q8" "$DESIGN"$'\n\nDSDECI: proposed — The holder is shown in the comment.\ntype: decision')"
zb_design_load "$R8"
assert_contains "[DU8] the decision is read" "$_ZBD_DECISIONS" "The holder is shown in the comment."
assert_eq "[DU8] ...the question is not" "0" "$(grep -c -e 'ASSUMED' <<< "$_ZBD_DECISIONS" || true)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
