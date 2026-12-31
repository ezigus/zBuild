#!/usr/bin/env bash
# plugins/tool/pr-delivery/tests/pr-open-body-test.sh — the PR body says what the PR
# is for (#2368 part 2, ADR-069).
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
#   B6 [change] (audit C1, decided with the user 2026-12-12) what the run left
#               for a person — the notes (problems not held against the change,
#               such as ones already there before it) and the questions — is
#               also a comment on the PR and on the issue, so a person can
#               assess it; with nothing left, no comment; with no issue, only
#               the PR's
#   B7 [change] (audit D6) the notes are grouped by the reason each carries,
#               under one heading per reason (already there before this
#               change, below the bar, …)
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
source "$REPO_ROOT/plugins/tool/pr-delivery/lib/open.sh" >/dev/null 2>&1

# shellcheck source=../../../../tests/lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
# The plan is design's records (#2678): its title is the goal, its steps the work items.
PLAN="$(ZBUILD_RUN_ID=pr-open-body ZBUILD_STAGE_TRY=1 zb_test_design "$TEST_TEMP_DIR/design" $'DSTITL: proposed — Retry uploads <b>twice</b>\ntype: title\n\nDSRTRY: proposed — it retries\ntype: spec\ntag: code\nrequirements: RQRTRY-1\nparts: When: an upload fails\nparts: Then: it is tried again\n\nDSSTEP: proposed — add the retry\ntype: step\nareas: src/upload.sh\nserves: DSRTRY-1\nwork: the change — serves DSRTRY-1\n\nDSSTEP: proposed — test the retry\ntype: step\nareas: src/upload.sh\nserves: DSRTRY-1\nwork: the change — serves DSRTRY-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none')"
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
# Audit C1: the lens makes both notes (one below the bar; one not introduced),
# each with its reason (audit D6).
B4A="$TEST_TEMP_DIR/b4/artifacts"; mkdir -p "$B4A"
L1="$B4A/lens-correctness-output.json"; L2="$B4A/lens-sre-output.json"
ZBUILD_RUN_ID=b4 ZBUILD_STAGE_TRY=1 zb_rec_new_v _i "$L1" lens-correctness finding LCNAME 'a <i>misleading</i> name — ACCEPTED IF: the name says what it holds' \
    '{"type": "finding", "severity": "low", "category": "logic", "introduced": true, "trigger": "a reader", "about": "DSSTEP-1", "fix": "change", "outcome": "no case of it happens", "quote": "core/x.sh | x=1"}' >/dev/null 2>&1
ZBUILD_RUN_ID=b4 ZBUILD_STAGE_TRY=1 zb_rec_new_v _i "$L2" lens-sre finding LEEVNT 'no event on failure — ACCEPTED IF: a failure is logged' \
    '{"type": "finding", "severity": "high", "category": "ops", "introduced": false, "trigger": "a failure", "about": "DSSTEP-1", "fix": "change", "outcome": "no case of it happens", "quote": "core/y.sh | y=2"}' >/dev/null 2>&1
# The lens's own code makes them notes, each with its reason (rl_notes, audit D6).
source "$REPO_ROOT/plugins/agent/review-lens/lib/records.sh"
for _lf in "$L1:lens-correctness" "$L2:lens-sre"; do
    _nt="$(jq "${ZB_REC_RULES_ARGS[@]}" -nrc --slurpfile d "${_lf%%:*}" --arg on " high critical " "$ZB_REC_JQ$_RL_HELD_JQ$_RL_NOTES_JQ"'($d[0] // {}) | rl_notes($on)')"
    [[ -z "$_nt" ]] || ZBUILD_RUN_ID=b4 ZBUILD_STAGE_TRY=1 zb_rec_apply "${_lf%%:*}" "${_lf#*:}" "$_nt" >/dev/null 2>&1
done
zb_test_test_run_output "$B4A" pass 1 0 >/dev/null   # an earlier output that is not a lens's
zb_test_stage_index "$TEST_TEMP_DIR/inputs.json" "$B4A"
_found="$(ZBUILD_STAGE_INPUTS="$TEST_TEMP_DIR/inputs.json" earlier_review_findings 2>/dev/null | sort | tr '\n' ' ')"
assert_eq "[B4] every lens's records are found, and nothing else" "$L1 $L2 " "$_found"
_lines="$(_pr_open_review_findings "$L1" "$L2")"
_body4="$(_pr_open_compose_body 42 "$PLAN" pass "src/upload.sh" "" false "$_lines")"
assert_contains "[B4] a section for them" "$_body4" "**Other review findings** (none of them sends the change back):"
assert_contains "[B4] a low finding, with its lens" "$_body4" "- correctness lens, low: a \\<i\\>misleading\\</i\\> name — ACCEPTED IF: the name says what it holds (core/x.sh)"
assert_contains "[B4] a finding that was already there, with its lens" "$_body4" "- sre lens, high: no event on failure — ACCEPTED IF: a failure is logged (core/y.sh)"
# Audit D6: the notes grouped by their reason, each under its reason's heading.
_under() { awk -v h="$2" '$0 == h {p=1; next} p && /^- /{print; next} p{exit}' <<< "$1"; }
assert_eq "[B7] under 'Already there before this change:' the sre note" "- sre lens, high: no event on failure — ACCEPTED IF: a failure is logged (core/y.sh)" \
    "$(_under "$_lines" "Already there before this change:")"
assert_contains "[B7] under 'Below the bar:' the correctness note" "$(_under "$_lines" "Below the bar:")" "- correctness lens, low: a"
assert_eq "[B7] ...and only it" "1" "$(_under "$_lines" "Below the bar:" | grep -c '^- ')"
assert_not_contains "[B4] escaped" "$_body4" "<i>"
# (C1 review) a lens's words now also reach a comment on the PR and the issue:
# an @, a # or GH- before a digit, and :// are stopped as md-text.sh stops them.
L3="$TEST_TEMP_DIR/lens-security-output.json"
ZBUILD_RUN_ID=b4 ZBUILD_STAGE_TRY=1 zb_rec_new_v _i "$L3" lens-security finding LYMENT 'cc @octocat about octo/repo#12, GH-7 and https://evil.example/a — ACCEPTED IF: x' \
    '{"type": "note", "severity": "low", "category": "ops", "introduced": false, "trigger": "a run", "about": "DSSTEP-1", "fix": "change", "outcome": "no case of it happens", "quote": "core/z.sh | z=3"}' >/dev/null 2>&1
_l4m="$(_pr_open_review_findings "$L3")"
for _raw in "@octocat" "#12" "GH-7" "https://"; do assert_not_contains "[B4] a lens's $_raw links or mentions nothing" "$_l4m" "$_raw"; done
assert_contains "[B4] ...the words still there" "$_l4m" "octocat"
assert_not_contains "[B4] with none, no section" "$_body" "Other review findings"

print_test_section "B5: a step that starts with a dash"
PLAN5="$(ZBUILD_RUN_ID=pr-open-body5 ZBUILD_STAGE_TRY=1 zb_test_design "$TEST_TEMP_DIR/design5" $'DSTITL: proposed — Add a dry run\ntype: title\n\nDSDRY: proposed — it prints\ntype: spec\ntag: code\nrequirements: RQDRY-1\nparts: When: run with --dry-run\nparts: Then: the plan is printed\n\nDSSTEP: proposed — --dry-run prints the plan and exits 0\ntype: step\nareas: src/run.sh\nserves: DSDRY-1\nwork: the change — serves DSDRY-1\n\nDSSTEP: proposed — -x: show the help text\ntype: step\nareas: src/run.sh\nserves: DSDRY-1\nwork: the change — serves DSDRY-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none')"
_body5="$(_pr_open_compose_body 42 "$PLAN5" pass "src/run.sh" "" false)"
assert_contains "[B5] the goal" "$_body5" "Add a dry run"
assert_contains "[B5] a step starting with two dashes is an item" "$_body5" "- --dry-run prints the plan and exits 0"
assert_contains "[B5] ...and one starting with one dash" "$_body5" "x: show the help text"
assert_not_contains "[B5] no jq help text" "$_body5" "Usage:"

print_test_section "B6: a comment on the PR and the issue for a person"
GH_LOG="$TEST_TEMP_DIR/gh6.log"; : > "$GH_LOG"
# gh is the outside service; the stand-in keeps each call's arguments.
gh() { printf '%s\n' "$*" >> "$GH_LOG"; return 0; }
_pr_open_person_comment "https://github.com/o/r/pull/7" 42 "$_lines" "**Questions**: is it twice?"
_log6="$(cat "$GH_LOG")"
assert_contains "[B6] a comment on the PR" "$_log6" "pr comment https://github.com/o/r/pull/7 --body"
assert_contains "[B6] ...and on the issue" "$_log6" "issue comment 42 --body"
assert_contains "[B6] ...naming what was already there before the change" "$_log6" "Already there before this change:"
assert_contains "[B6] ...and the questions" "$_log6" "is it twice?"
: > "$GH_LOG"; _pr_open_person_comment "https://github.com/o/r/pull/7" 42 "" ""
assert_eq "[B6] nothing left for a person: no comment" "" "$(cat "$GH_LOG")"
: > "$GH_LOG"; _pr_open_person_comment "https://github.com/o/r/pull/7" 0 "$_lines" ""
assert_eq "[B6] no issue: only the PR's comment" "1" "$(grep -c 'comment' "$GH_LOG")"
# (C1 review) a secret a lens repeats never reaches the comment.
_tok="ghp_$(printf 'a%.0s' {1..36})"
: > "$GH_LOG"; _pr_open_person_comment "https://github.com/o/r/pull/7" 42 "- sre lens, low: the token $_tok is hardcoded" ""
assert_not_contains "[B6] a secret in a lens's words is masked in the comment" "$(cat "$GH_LOG")" "$_tok"
assert_contains "[B6] ...the rest of its words kept" "$(cat "$GH_LOG")" "is hardcoded"
unset -f gh

cleanup_test_env
print_test_results
exit $((FAIL > 0))
