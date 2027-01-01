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

# Given: the validate step planned a lower version than preparing then cut; no Release PR yet
rr_new fail-ver; rr_seed_window
RR_VALIDATE="v1.0.1.4" rr_prepare
num="$(rr_num)"
# When
RR_VALIDATE="v1.0.1.4" rr_fail open-release-pr
# Then
assert_contains "[#2535/DSFAIL-1] the prepared version's issue gets the report" "$(rr_comments "$num")" "$RR_LINK"
assert_eq "[#2535/DSFAIL-1] no issue is opened for the validated version" "1" "$(rr_creates)"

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

# ─── [#2535/DSNOLS-1] a failure is reported though nothing can be listed ──────
unlisted_says='(could not|cannot|couldn.t) (be )?list|(could not|cannot|couldn.t) list'
# Given: a release with no issue yet, and GitHub refuses to list the closed issues
rr_new nols; rr_seed_window
assert_eq "[#2535/DSNOLS-1] the release has no issue yet" "0" "$(rgf_count "$REL_TITLE")"
# When
RGF_FAIL_CLOSED_LIST=1 RR_VALIDATE="" rr_fail open-release-pr
# Then
assert_eq "[#2535/DSNOLS-1] one issue titled with the release's name is opened" "1:1" "$(rgf_count "$REL_TITLE"):$(rr_creates)"
assert_contains_regex "[#2535/DSNOLS-1] its comment names the failed job" "$(rr_comments "$(rr_num)")" "$OPEN_JOB"
assert_contains "[#2535/DSNOLS-1] and links its run" "$(rr_comments "$(rr_num)")" "$RR_LINK"
body="$(rgf_field "$REL_TITLE" '.body // ""' | tr '[:upper:]' '[:lower:]')"
assert_contains_regex "[#2535/DSNOLS-1] its body says the closed issues could not be listed" "$body" "$unlisted_says"
# Given: the same failure with a listing that works
rr_new nols-ok; rr_seed_window
# When
RR_VALIDATE="" rr_fail open-release-pr
# Then
body="$(rgf_field "$REL_TITLE" '.body // ""' | tr '[:upper:]' '[:lower:]')"
assert_eq "[#2535/DSNOLS-1] a listed release's body lists the work and does not say it could not" "1:0" \
    "$(rr_names "$body" 101):$(grep -cE "$unlisted_says" <<< "$body" || true)"

# ─── [#2535/DSFRPT-1] before any Release PR the open issue of the name is used ─
# Given: an earlier run opened the release's issue; no Release PR exists
rr_new frpt; rr_seed_window
rr_prepare
num="$(rr_num)"
rr_new_run; printf '1.0.0.0\n' > "$RR_FIX/VERSION"; printf '# Changelog\n' > "$RR_FIX/CHANGELOG.md"
assert_eq "[#2535/DSFRPT-1] the release has an open issue and no Release PR" "OPEN:0" \
    "$(rr_issue "${num:-0}" .state):$(jq 'length' "$RGF_STATE/prs.json")"
# When: the later run fails before preparing
RR_VALIDATE="" rr_fail open-release-pr
# Then
assert_contains "[#2535/DSFRPT-1] the failure comment is on that issue" "$(rr_comments "$num")" "$RR_LINK"
assert_eq "[#2535/DSFRPT-1] no second issue is opened" "1:1" "$(rr_creates):$(rgf_count "$REL_TITLE")"

# ─── [#2535/DSPRWN-1] the number in the description is the one used ────────────
# Given: the job holds the number it opened; a person changes the description to name
# another issue, and one more open issue has the release's name
opened prwn
held="$num"
rgf_seed 600 "release tracking" OPEN ""
rgf_seed 601 "$REL_TITLE" OPEN ""
body="$(rr_pr .body)"
"$TEST_TEMP_DIR/bin/gh" pr edit "$(rr_pr .url)" --body "${body/"Release issue: #${held:-none}"/Release issue: #600}"
assert_eq "[#2535/DSPRWN-1] the description names #600" "1" "$(rr_names_issue 600)"
assert_eq "[#2535/DSPRWN-1] and the job holds the other number" "1" "$(grep -c "=${held:-none}\$" "$RR_ENV" || true)"
others="$(rr_issue "${held:-0}" tojson)$(rr_issue 601 tojson)"
# When
rr_fail open-release-pr
# Then
assert_contains "[#2535/DSPRWN-1] the comment is on the issue the description names" "$(rr_comments 600)" "$RR_LINK"
assert_eq "[#2535/DSPRWN-1] the other issues are left untouched" "$others" "$(rr_issue "${held:-0}" tojson)$(rr_issue 601 tojson)"

# Given: two of this repository's Release PRs of the version, the newer naming another issue
opened prwn-two
held="$num"
rgf_seed 600 "release tracking" OPEN ""
jq -c --arg b "Release issue: #600" '. + [(.[0] | .number += 50 | .url += "-newer" | .body = $b)]' \
    "$RGF_STATE/prs.json" > "$RGF_STATE/prs.next" && mv "$RGF_STATE/prs.next" "$RGF_STATE/prs.json"
# When
rr_fail open-release-pr
# Then
assert_contains "[#2535/DSPRWN-1] the newest Release PR's issue gets the comment" "$(rr_comments 600)" "$RR_LINK"
assert_eq "[#2535/DSPRWN-1] the older one's issue gets none" "" "$(rr_comments "$held")"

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
# Given: a failed job and a GitHub that does not answer the comment in time
opened noch-late
# When
RR_STALL="issue comment" rr_fail open-release-pr
# Then
assert_eq "[#2535/DSNOCH-1] the comment was tried and hit its time limit" "yes" "$(rr_stalled)"
assert_eq "[#2535/DSNOCH-1] unanswered: the report step adds no failure of its own" "1:0" "$RR_REPORTED:$RR_RC"
assert_contains_regex "[#2535/DSNOCH-1] the log says GitHub did not answer in time" "$(rr_said)" "$RR_LATE"

# ─── the closed-issue listing is time-limited (DSSTEP-13) ─────────────────────
# Given: no issue and no Release PR yet, and a GitHub that does not answer the listing of
# closed issues a new release issue is written from, in time
rr_new noch-list; rr_seed_window
# When
RR_STALL="--state closed" rr_fail open-release-pr
# Then
assert_eq "(DSSTEP-13) the closed-issue listing was tried and hit its time limit" "yes" "$(rr_stalled)"
assert_eq "(DSSTEP-13) unlisted: the report step adds no failure of its own" "1:0" "$RR_REPORTED:$RR_RC"
assert_contains_regex "(DSSTEP-13) unlisted: the log says GitHub did not answer in time" "$(rr_said)" "$RR_LATE"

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

# ─── [#2535/DSLIST-1] the release's own tag is not "the last release" ─────────
# Given: publishing tagged the version and then failed, with no issue yet; the last release
# is read from the repository's tags
unnamed owntag
had_since="$ZBUILD_RELEASE_SINCE" had_tag="$ZBUILD_RELEASE_LAST_TAG"
unset ZBUILD_RELEASE_SINCE ZBUILD_RELEASE_LAST_TAG
RGF_FAIL_RELEASE_CREATE=1 rr_publish publish
tagged="$(git -C "$RR_FIX" tag -l "v$REL_VER")"
# When
rr_fail publish
# Then
body="$(rgf_field "$REL_TITLE" '.body // ""')"
assert_eq "[#2535/DSLIST-1] the release's own tag is there" "v$REL_VER" "$tagged"
assert_eq "[#2535/DSLIST-1] the issue lists what closed since the release before, and nothing older" "1:1:0:0" \
    "$(rr_names "$body" 101):$(rr_names "$body" 102):$(rr_names "$body" 90):$(rr_names "$body" 91)"
# Cleanup
export ZBUILD_RELEASE_SINCE="$had_since" ZBUILD_RELEASE_LAST_TAG="$had_tag"

# Cleanup — everything lives under $TEST_TEMP_DIR.
cleanup_test_env
print_test_results
exit $((FAIL > 0))
