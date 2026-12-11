#!/usr/bin/env bash
# plugins/tool/pr-open/tests/pr-open-body-test.sh — the PR body says what the PR
# is for (#2368 part 2, ADR-040).
#
# Why: the body carried the merged review report — every lens finding — which
# made it a review log rather than a description. Each lens's output is a run
# artifact every later stage already sees; the body describes the change.
#
#   B1 [change] the body names the issue, the goal, each work item, the files
#               changed and the test result
#   B2 [change] it carries no review findings or advisory-review section
#   B3 [guard]  values from design's records are escaped (no raw HTML)
#   B4 [change] (#2433/R9) the review findings that did not send the change
#               back — low ones and ones already there — are listed, each with
#               its lens; with none, there is no such section
#   B5 [guard]  (#2678 review) a step whose words start with a dash is a work
#               item like any other: the goal and every item are in the body
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
source "$REPO_ROOT/scripts/lib/helpers.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "the PR body says what the PR is for (#2368)"
assert_not_contains() {
    if grep -qF -- "$3" <<< "$2"; then assert_fail "$1" "found: $3"; else assert_pass "$1"; fi
}
setup_test_env "pr-open-body"
# The test stages it writes as, declared as a manifest declares a stage (audit F6).
zb_test_record_stages review:RV:finding
# shellcheck source=../plugin.sh
source "$REPO_ROOT/plugins/tool/pr-open/plugin.sh" >/dev/null 2>&1

# shellcheck source=../../../../tests/lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
# The plan is design's records (#2678): its title is the goal, its steps the work items.
PLAN="$(ZBUILD_RUN_ID=pr-open-body ZBUILD_STAGE_TRY=1 zb_test_design "$TEST_TEMP_DIR/design" $'DSTITL: proposed — Retry uploads <b>twice</b>\ntype: title\n\nDSRTRY: proposed — it retries\ntype: spec\ntag: code\nrequirements: RQRTRY-1\nparts: When: an upload fails\nparts: Then: it is tried again\n\nDSSTEP: proposed — add the retry\ntype: step\nareas: src/upload.sh\nserves: DSRTRY-1\n\nDSSTEP: proposed — test the retry\ntype: step\nareas: src/upload.sh\nserves: DSRTRY-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none')"
_body="$(_pr_open_compose_body 42 "$PLAN" pass $'src/upload.sh\ntests/upload-test.sh' "" false)"

print_test_section "B1: what the PR is for"
assert_contains "[B1] closes the issue" "$_body" "Closes #42"
assert_contains "[B1] the goal" "$_body" "Retry uploads"
assert_contains "[B1] each work item" "$_body" "- add the retry"
assert_contains "[B1] ...every one" "$_body" "- test the retry"
assert_contains "[B1] the files changed" "$_body" "- src/upload.sh"
assert_contains "[B1] the test result" "$_body" "**Tests:** pass"

print_test_section "B2: no review findings"
assert_not_contains "[B2] no advisory-review section" "$_body" "Advisory review"
assert_not_contains "[B2] no review verdict" "$_body" "Review verdict"

print_test_section "B3: escaped"
assert_not_contains "[B3] no raw HTML from the plan" "$_body" "<b>"

print_test_section "B4: findings that did not send the change back (#2433/R9)"
# #2679: each lens's findings are its records, made by the record writer.
source "$REPO_ROOT/scripts/lib/record-file.sh"
L1="$TEST_TEMP_DIR/lens-correctness-records.json"; L2="$TEST_TEMP_DIR/lens-sre-records.json"; NOT="$TEST_TEMP_DIR/other.json"
ZBUILD_RUN_ID=b4 ZBUILD_STAGE_TRY=1 zb_rec_new_v _i "$L1" review-lens-correctness finding LCNAME 'a <i>misleading</i> name — ACCEPTED IF: the name says what it holds' \
    '{"type": "finding", "severity": "low", "category": "logic", "introduced": true, "trigger": "a reader", "kinds": [{"kind": "change", "about": ["DSSTEP-1"], "text": "fix it"}], "quote": "core/x.sh | x=1"}' >/dev/null 2>&1
ZBUILD_RUN_ID=b4 ZBUILD_STAGE_TRY=1 zb_rec_new_v _i "$L2" review-lens-sre finding LEEVNT 'no event on failure — ACCEPTED IF: a failure is logged' \
    '{"type": "finding", "severity": "high", "category": "ops", "introduced": false, "trigger": "a failure", "kinds": [{"kind": "change", "about": ["DSSTEP-1"], "text": "fix it"}], "quote": "core/y.sh | y=2"}' >/dev/null 2>&1
jq -n '{steps:[]}' > "$NOT"
jq -n --arg a "$L1" --arg b "$L2" --arg c "$NOT" '{inputs:{x:$a,y:$b,z:$c}}' > "$TEST_TEMP_DIR/inputs.json"
_found="$(ZBUILD_STAGE_INPUTS="$TEST_TEMP_DIR/inputs.json" earlier_review_findings 2>/dev/null | sort | tr '\n' ' ')"
assert_eq "[B4] every lens's records are found, and nothing else" "$L1 $L2 " "$_found"
_lines="$(_pr_open_review_findings "$L1" "$L2")"
_body4="$(_pr_open_compose_body 42 "$PLAN" pass "src/upload.sh" "" false "$_lines")"
assert_contains "[B4] a section for them" "$_body4" "**Other review findings** (none of them sends the change back):"
assert_contains "[B4] a low finding, with its lens" "$_body4" "- correctness lens, low: a \\<i\\>misleading\\</i\\> name — ACCEPTED IF: the name says what it holds (core/x.sh)"
assert_contains "[B4] a finding that was already there, with its lens" "$_body4" "- sre lens, high, already there before the change: no event on failure — ACCEPTED IF: a failure is logged (core/y.sh)"
assert_not_contains "[B4] escaped" "$_body4" "<i>"
assert_not_contains "[B4] with none, no section" "$_body" "Other review findings"

print_test_section "B5: a step that starts with a dash"
PLAN5="$(ZBUILD_RUN_ID=pr-open-body5 ZBUILD_STAGE_TRY=1 zb_test_design "$TEST_TEMP_DIR/design5" $'DSTITL: proposed — Add a dry run\ntype: title\n\nDSDRY: proposed — it prints\ntype: spec\ntag: code\nrequirements: RQDRY-1\nparts: When: run with --dry-run\nparts: Then: the plan is printed\n\nDSSTEP: proposed — --dry-run prints the plan and exits 0\ntype: step\nareas: src/run.sh\nserves: DSDRY-1\n\nDSSTEP: proposed — -x: show the help text\ntype: step\nareas: src/run.sh\nserves: DSDRY-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none')"
_body5="$(_pr_open_compose_body 42 "$PLAN5" pass "src/run.sh" "" false)"
assert_contains "[B5] the goal" "$_body5" "Add a dry run"
assert_contains "[B5] a step starting with two dashes is an item" "$_body5" "- --dry-run prints the plan and exits 0"
assert_contains "[B5] ...and one starting with one dash" "$_body5" "x: show the help text"
assert_not_contains "[B5] no jq help text" "$_body5" "Usage:"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
