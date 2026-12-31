#!/usr/bin/env bash
# tests/integration/release-report-failure-test.sh — a failed release job is reported
# on the release's issue (ADR-048, #2535). release.yml's own report steps run against
# a FAKE gh that keeps what our code writes.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../tests/lib/release-gh-fake.sh
source "$REPO_ROOT/tests/lib/release-gh-fake.sh"
# shellcheck source=../../tests/lib/release-run.sh
source "$REPO_ROOT/tests/lib/release-run.sh"

print_test_header "release — a failed job is reported on the release's issue (#2535)"
setup_test_env "release-report-failure"
rr_init
OPEN_JOB='open-release-pr|Open Release PR'
PUB_JOB='Publish Release|(^|[^A-Za-z-])publish([^A-Za-z-]|$)'
opened() { rr_new "$1"; rr_seed_window; rr_prepare; rr_open_pr; num="$(rr_num)"; }
# report_step <job> — "<has one>:<runs when nothing failed>"
report_step() {
    local id step found=0 early=0
    id="$(rr_checkout_id "$1")"
    while IFS= read -r step; do
        [[ -n "$step" ]] || continue
        found=1
        [[ "$(rr_runs "$(jq -r '.if // "" | tostring' <<< "$step")" success false success "$id")" == skipped ]] || early=1
    done <<< "$(_rr_steps "$1" release-report-failure.sh)"
    echo "$found:$early"
}

# ─── [#2535/DSFAIL-1] a failed preparing job is reported ──────────────────────
# Given: a release that has its issue
opened fail
assert_eq "[#2535/DSFAIL-1] before any failure the issue has no comment" "" "$(rr_comments "$num")"
# When
rr_fail open-release-pr
# Then
assert_contains_regex "[#2535/DSFAIL-1] the issue's comment names the failed job" "$(rr_comments "$num")" "$OPEN_JOB"
assert_contains "[#2535/DSFAIL-1] and links its run" "$(rr_comments "$num")" "$RR_LINK"
assert_eq "[#2535/DSFAIL-1] open-release-pr: has a report step, skipped while nothing failed" "1:0" "$(report_step open-release-pr)"

# ─── [#2535/DSPFAL-1] a failed publish job is reported on the PR's issue ──────
# Given: a merged Release PR naming the issue; the publish job is its own run
opened pfal; rr_retitle "$num"; rr_merge; rr_new_run
# When
rr_fail publish
# Then
assert_eq "[#2535/DSPFAL-1] the merged Release PR's description names the retitled issue" "1" "$(rr_names_issue "$num")"
assert_eq "[#2535/DSPFAL-1] publish has a report step, skipped while nothing failed" "1:0" "$(report_step publish)"
assert_contains_regex "[#2535/DSPFAL-1] that issue's comment names the failed job" "$(rr_comments "$num")" "$PUB_JOB"
assert_contains "[#2535/DSPFAL-1] and links its run" "$(rr_comments "$num")" "$RR_LINK"
assert_eq "[#2535/DSPFAL-1] no other issue is opened" "1" "$(rr_creates)"

# ─── [#2535/DSCKOU-1] a job whose first step fails is still reported ──────────
for job in open-release-pr publish; do
    # Given: a release with its issue, and a checkout that fails once
    opened "ckou-$job"; rr_merge; rr_new_run
    id="$(rr_checkout_id "$job")"
    again=no
    while IFS= read -r cond; do
        [[ "$cond" == *"steps.${id:-?}.outcome"* ]] || continue
        [[ "$(rr_runs "$cond" failure false failure "$id")" == runs ]] && again=yes
    done <<< "$(jq -r --arg j "$job" '.jobs[$j].steps as $s
        | ([range($s | length) | select(($s[.].run // "") | contains("release-report-failure.sh"))][0]) as $report
        | [range($s | length) | select(($s[.].uses // "") | startswith("actions/checkout"))][1:][]
        | select($report != null and . < $report) | $s[.].if // "" | tostring' "$RR_WF")"
    own="$OPEN_JOB"; [[ "$job" != publish ]] || own="$PUB_JOB"
    # When
    RR_VALIDATE="" rr_fail "$job" false failure
    # Then
    assert_eq "[#2535/DSCKOU-1] ${job}: the scripts are checked out again, before the report" "yes" "$again"
    assert_contains_regex "[#2535/DSCKOU-1] ${job}: the issue's comment names the job" "$(rr_comments "$num")" "$own"
done

# ─── [#2535/DSPRIS-1] a failure before the issue exists opens it first ────────
# Given: a release with no issue yet
rr_new pris; rr_seed_window
# When
RR_VALIDATE="" rr_fail open-release-pr
# Then
assert_eq "[#2535/DSPRIS-1] one issue titled with the release's name is opened" "1:1" "$(rgf_count "$REL_TITLE"):$(rr_creates)"
assert_contains "[#2535/DSPRIS-1] it holds the failure comment" "$(rr_comments "$(rr_num)")" "$RR_LINK"

# ─── [#2535/DSNOMF-1] with nobody to identify the failure is still reported ───
# Given: a release with an issue and no maintainer to identify
rr_new nomf; rr_seed_window
ZBUILD_RELEASE_REPO="" RGF_FAIL_REPO_VIEW=1 rr_prepare
rr_open_pr; num="$(rr_num)"
# When
ZBUILD_RELEASE_REPO="" RGF_FAIL_REPO_VIEW=1 rr_fail open-release-pr
# Then
assert_contains "[#2535/DSNOMF-1] the issue gets the failure comment" "$(rr_comments "$num")" "$RR_LINK"

# ─── [#2535/DSNOCH-1] a report that cannot be made leaves the job's result ────
# Given: a failed job and a GitHub that refuses issue writes
opened noch
# When
RGF_FAIL_ISSUE_WRITES=1 rr_fail open-release-pr
# Then
assert_eq "[#2535/DSNOCH-1] a report was tried and its step adds no failure of its own" "1:0" "$RR_REPORTED:$RR_RC"
assert_contains "[#2535/DSNOCH-1] the log says why it was not made" "$(rr_said)" "403"

# unnamed <name> — a merged Release PR naming no issue: GitHub refused to create one
# while the release was prepared; the publish job is its own run
unnamed() {
    rr_new "$1"; rr_seed_window
    RGF_FAIL_ISSUE_CREATE=1 rr_prepare
    rr_open_pr; rr_merge; rr_new_run
}

# ─── [#2535/DSKEEP-1] an issue opened after the PR is written into it ─────────
# Given: a merged Release PR that names no release issue
unnamed keep
assert_eq "[#2535/DSKEEP-1] the merged Release PR names no issue" "merged release:0" \
    "$([[ "$(rr_pr .body)" == *"Release PR for"* ]] && echo "merged release"):$(grep -c 'Release issue:' <<< "$(rr_pr .body)" || true)"
# When
rr_fail publish
# Then
assert_eq "[#2535/DSKEEP-1] its description names the issue the report opened" "1" "$(rr_names_issue "$(rr_num)")"

# ─── [#2535/DSPUBF-1] a publish failure before the issue exists ───────────────
# Given: a merged Release PR that names no release issue, and no issue
unnamed pubf
assert_eq "[#2535/DSPUBF-1] the release has no issue yet" "0" "$(rgf_count "$REL_TITLE")"
# When
rr_fail publish
# Then
assert_eq "[#2535/DSPUBF-1] one issue titled with the release's name is opened" "1" "$(rgf_count "$REL_TITLE")"
assert_contains_regex "[#2535/DSPUBF-1] its comment names the failed job" "$(rr_comments "$(rr_num)")" "$PUB_JOB"
assert_contains "[#2535/DSPUBF-1] and links its run" "$(rr_comments "$(rr_num)")" "$RR_LINK"

# Cleanup — everything lives under $TEST_TEMP_DIR.
cleanup_test_env
print_test_results
exit $((FAIL > 0))
