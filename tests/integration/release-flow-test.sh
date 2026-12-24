#!/usr/bin/env bash
# tests/integration/release-flow-test.sh — #1602: the release workflows' own
# steps, run on an offline GitHub (tests/lib/release-sim.sh): opening the Release
# PR, waiting for its merge and publishing it.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../tests/lib/release-sim.sh
source "$REPO_ROOT/tests/lib/release-sim.sh"

print_test_header "release workflows on an offline GitHub (#1602)"
setup_test_env "release-flow"

WF_TOKEN="ghs_workflowTOKENvalue0001"
APP_TOKEN="ghs_appTOKENvalue0004"
MODEL_TOKEN="sk-ant-oat-modelTOKENvalue0003"

# check <label> <command…> — the command's status is the assertion.
check() {
    local label="$1"
    shift
    if "$@"; then
        assert_pass "$label"
    else
        assert_fail "$label" "$(sim_why)"
    fi
}

# ── DSTOKN-1 ──
# Given
sim_new
# When
sim_run dispatch auto_merge=true
# Then
assert_eq "[#1602/DSTOKN-1] the Release PR is created with the zbuild-bot App token" "$APP_TOKEN" \
    "$(jq -r 'select(.kind=="gh" and .args[0]=="pr" and .args[1]=="create") | .token' "$SIM_DIR/calls.jsonl")"
assert_eq "[#1602/DSTOKN-1] auto-merge is requested with the workflow token" "$WF_TOKEN" \
    "$(jq -r 'select(.kind=="gh" and .args[1]=="merge" and (.args|index("--auto"))) | .token' "$SIM_DIR/calls.jsonl")"

# ── DSSEEN-1 ──
# Given: closed issues, nothing else that would keep the week from being empty
sim_new
# When
sim_run dispatch skip_if_no_issues=true
# Then
assert_eq "[#1602/DSSEEN-1] a week with closed issues gets a Release PR" "1" "$(sim_gh_count pr create)"
assert_eq "[#1602/DSSEEN-1] the closed-issue lookups are all authenticated" "0" \
    "$(sim_count '.kind=="gh" and .args[0]=="issue" and .token==""')"

# ── DSMRGD-1 ──
# Given: merged commits, no closed issue
sim_new
sim_set '.issues=[]'
# When
sim_run dispatch skip_if_no_issues=true
# Then
assert_eq "[#1602/DSMRGD-1] merged changes with no closed issue get a Release PR" "1" "$(sim_gh_count pr create)"
# Given: nothing merged and nothing closed since the tag
sim_new
sim_set '.issues=[]'
/usr/bin/git --git-dir "$SIM_DIR/gh/zBuild.git" update-ref refs/heads/main "refs/tags/v1.0.0.0"
# When
sim_run dispatch skip_if_no_issues=true
# Then
assert_eq "[#1602/DSMRGD-1] a week with nothing merged opens no PR and does not fail" "0 success" \
    "$(sim_gh_count pr create) $(sim_conclusion)"

# ── DSDOCS-1 ──
# Given: no model CLI on the runner, a docs page never generated
sim_new
sim_set '.claude_preinstalled=false'
# When
sim_run dispatch
# Then
check "[#1602/DSDOCS-1] the docs step finds claude and has the model token" \
    test "$(sim_count ".kind==\"claude\" and .token==\"$MODEL_TOKEN\"")" -ge 1
assert_eq "[#1602/DSDOCS-1] the Open Release PR job gets through to its PR" "1" "$(sim_gh_count pr create)"

# ── DSPDOC-1 ──
# Given: a hand-merged Release PR, a page gone stale since, no model CLI
sim_new
sim_run dispatch
sim_person_merges 100 || true
sim_commit_stale() { env SIM_DIR="$SIM_DIR" python3 -I -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import release_sim; release_sim.make_docs_stale()' "$REPO_ROOT/tests/lib"; }
sim_commit_stale
sim_set '.claude_preinstalled=false'
: >"$SIM_DIR/calls.jsonl"
# When
sim_run merged 100
# Then
check "[#1602/DSPDOC-1] the publish step finds claude and has the model token" \
    test "$(sim_count ".kind==\"claude\" and .job==\"publish\" and .token==\"$MODEL_TOKEN\"")" -ge 1
assert_eq "[#1602/DSPDOC-1] the Publish job succeeds" "success" "$(sim_conclusion)"

# ── DSADOC-1 ──
# Given: auto-merge, a page gone stale by the merge, no model CLI
sim_new
sim_set '.claude_preinstalled=false | .merge_after=600 | .stale_on_merge=true'
# When
sim_run dispatch auto_merge=true
# Then
check "[#1602/DSADOC-1] publishing after the merge finds claude and has the model token" \
    test "$(sim_count ".kind==\"claude\" and .merged and .token==\"$MODEL_TOKEN\"")" -ge 1
assert_eq "[#1602/DSADOC-1] the run that publishes succeeds" "success" "$(sim_conclusion)"

# ── DSWAIT-1 ──
# Given: a PR that merges two hours after it is opened
sim_new
sim_set '.merge_after=7200'
# When
sim_run dispatch auto_merge=true
# Then
assert_eq "[#1602/DSWAIT-1] the wait sees the merge two hours later and ends successfully" "MERGED success" \
    "$(sim_get '.prs[0].state') $(sim_conclusion)"

# ── DSPBLS-1 ──
# Given
sim_new
sim_set '.merge_after=600'
# When
sim_run dispatch auto_merge=true
# Then
_merged="$(sim_get '.prs[0].mergeCommit.oid // "none"')"
_tag="$(sim_tags | grep -v '^v1\.0\.0\.0$' || true)"
_tagged="$(/usr/bin/git --git-dir "$SIM_DIR/gh/zBuild.git" rev-parse "${_tag:-none}^{commit}" 2>/dev/null || echo untagged)"
assert_eq "[#1602/DSPBLS-1] the merged commit is tagged by the run that opened the PR" "$_merged" "$_tagged"
assert_eq "[#1602/DSPBLS-1] a GitHub release is published for that tag" "$_tag" \
    "$(sim_get '.releases | map(.tag) | join(" ")')"

# ── DSPUBW-1 ──
# Given
sim_new
sim_set '.merge_after=600 | .fail_release_create=true'
# When
sim_run dispatch auto_merge=true
# Then
assert_eq "[#1602/DSPUBW-1] a failed publish is attempted and fails the run that opened the PR" "1 failure" \
    "$(sim_gh_count release create) $(sim_conclusion)"

# ── DSCLSD-1 ──
# Given
sim_new
sim_set '.close_after=60'
# When
sim_run dispatch auto_merge=true
# Then
assert_eq "[#1602/DSCLSD-1] a PR closed unmerged fails the run" "failure" "$(sim_conclusion)"
check "[#1602/DSCLSD-1] the run does not wait out its limit" test "$(sim_get '.clock')" -lt 1800
assert_eq "[#1602/DSCLSD-1] nothing is published" "0 0" "$(sim_gh_count release create) $(sim_new_tags)"

# ── DSTIMO-1 ──
# Given: a PR that stays open
sim_new
# When
sim_run dispatch auto_merge=true
# Then
assert_eq "[#1602/DSTIMO-1] the run fails when the wait reaches its limit" "failure" "$(sim_conclusion)"
assert_eq "[#1602/DSTIMO-1] the limit is the release's own, inside the job's six hours" "false" \
    "$(sim_get '.job_limit_hit // false')"
assert_eq "[#1602/DSTIMO-1] nothing is published" "0 0" "$(sim_gh_count release create) $(sim_new_tags)"

# ── DSREQ-1 ──
# Given
sim_new
sim_set '.required_checks=false'
# When
sim_run dispatch auto_merge=true
# Then
assert_eq "[#1602/DSREQ-1] with no required checks the run fails" "failure" "$(sim_conclusion)"
check "[#1602/DSREQ-1] the error names the missing required checks" \
    grep -qiE 'required.*check' <<<"$(sim_step_output)"
assert_eq "[#1602/DSREQ-1] no auto-merge is requested" "0" "$(sim_gh_count pr merge)"

# ── DSAUTO-1 ──
# Given: required checks on main
sim_new
sim_set '.merge_after=60'
# When
sim_run dispatch auto_merge=true
# Then
check "[#1602/DSAUTO-1] auto-merge is asked for" \
    test "$(sim_count '.kind=="gh" and .args[1]=="merge" and (.args|index("--auto"))')" -ge 1
assert_eq "[#1602/DSAUTO-1] no immediate or admin merge is ever asked for" "0" \
    "$(sim_count '.kind=="gh" and .args[1]=="merge" and ((.args|index("--auto")|not) or (.args|index("--admin")))')"

# ── DSWKRN-1 ──
# Given: the weekly run on the canonical repository, nothing wrong
sim_new
sim_set '.merge_after=600'
# When
sim_run weekly
# Then
assert_eq "[#1602/DSWKRN-1] the weekly run itself releases, and succeeds" "success 1" \
    "$(sim_conclusion) $(sim_get '.prs | length')"
# Given: a release job that will fail
sim_new
sim_set '.issues_fail=true'
# When
sim_run weekly
# Then
assert_eq "[#1602/DSWKRN-1] a failing release job ends the weekly run as failed" "failure" "$(sim_conclusion)"

# ── DSREF-1 ──
# Given: release.sh passes its dry run and refuses while preparing
sim_new
echo 2 >"$SIM_DIR/lint_fail"
# When
sim_run dispatch
# Then
check "[#1602/DSREF-1] release.sh was reached a second time, to prepare" \
    test "$(cat "$SIM_DIR/lint.count" 2>/dev/null || echo 0)" -ge 2
assert_eq "[#1602/DSREF-1] a refused release fails the job" "failure" "$(sim_conclusion)"
assert_eq "[#1602/DSREF-1] no PR is opened" "0" "$(sim_gh_count pr create)"

# ── DSDRY-1 ──
# Given: release.sh exits nonzero under --dry-run only
sim_new
echo 1 >"$SIM_DIR/lint_fail"
# When
sim_run dispatch dry_run=true
# Then
assert_eq "[#1602/DSDRY-1] a failed dry-run validation fails the job" "failure" "$(sim_conclusion)"

# ── DSOPNP-1 ──
# Given: an earlier Release PR, opened by the workflow itself and still open
sim_new
sim_run dispatch
/usr/bin/git --git-dir "$SIM_DIR/gh/zBuild.git" branch -m "$(sim_get '.prs[0].headRefName')" release/auto-20200101 || true
sim_set '.prs[0].headRefName="release/auto-20200101"'
: >"$SIM_DIR/calls.jsonl"
# When
sim_run dispatch
# Then
assert_eq "[#1602/DSOPNP-1] another release fails while a Release PR is open" "failure" "$(sim_conclusion)"
check "[#1602/DSOPNP-1] the error names that PR" grep -qE '(#|pull/)100([^0-9]|$)' <<<"$(sim_step_output)"
assert_eq "[#1602/DSOPNP-1] it pushes no branch and opens no PR" "0 0" \
    "$(sim_branch_pushes) $(sim_gh_count pr create)"

# ── DSUNPB-1 ──
# Given: that PR merged by a person, never published
sim_new
sim_run dispatch
/usr/bin/git --git-dir "$SIM_DIR/gh/zBuild.git" branch -m "$(sim_get '.prs[0].headRefName')" release/auto-20200101 || true
sim_set '.prs[0].headRefName="release/auto-20200101"'
sim_person_merges 100 || true
: >"$SIM_DIR/calls.jsonl"
# When
sim_run dispatch
# Then
assert_eq "[#1602/DSUNPB-1] another release fails while a merged one is unpublished" "failure" "$(sim_conclusion)"
check "[#1602/DSUNPB-1] the error names that PR" grep -qE '(#|pull/)100([^0-9]|$)' <<<"$(sim_step_output)"
assert_eq "[#1602/DSUNPB-1] it pushes no branch and opens no PR" "0 0" \
    "$(sim_branch_pushes) $(sim_gh_count pr create)"
# Given: the same release, now published by the Publish job
sim_run merged 100
sim_commit "more work"
: >"$SIM_DIR/calls.jsonl"
# When
sim_run dispatch
# Then
assert_eq "[#1602/DSUNPB-1] once it is published another release is prepared" "success 1" \
    "$(sim_conclusion) $(sim_gh_count pr create)"

# ── DSHAND-1 ──
# Given: a merged release already published since its merge
sim_new
sim_run dispatch
sim_person_merges 100 || true
sim_run merged 100
_published="$(sim_get '.releases | length')"
: >"$SIM_DIR/calls.jsonl"
# When
sim_run merged 100
# Then
assert_eq "[#1602/DSHAND-1] the release was published once beforehand" "1" "$_published"
assert_eq "[#1602/DSHAND-1] the existing release is neither deleted nor recreated" "0 0" \
    "$(sim_gh_count release delete) $(sim_gh_count release create)"

# ── DSWIKI-1 ──
# Given: a merged release whose wiki differs from the published one
sim_new
sim_run dispatch
sim_person_merges 100 || true
: >"$SIM_DIR/calls.jsonl"
# When
sim_run merged 100
# Then
_wiki='.kind=="push" and (.url|contains(".wiki"))'
check "[#1602/DSWIKI-1] publishing pushes the wiki" test "$(sim_count "$_wiki")" -ge 1
assert_eq "[#1602/DSWIKI-1] every wiki push authenticates with the workflow token" "0" \
    "$(sim_count "$_wiki and (.url|contains(\"x-access-token:$WF_TOKEN@\")|not)")"

# ── DSSEC-1 ──
# Given: every secret in play, through opening, merging and both publishers
sim_new
sim_set '.merge_after=600'
# When
sim_run dispatch auto_merge=true
[[ "$(sim_get '.prs[0].state // ""')" == "MERGED" ]] || sim_person_merges 100 || true
sim_set '.releases=[]'
sim_run merged 100
# Then
_printed="$(sim_step_output)"
check "[#1602/DSSEC-1] the wiki publish ran and reported" grep -qi 'wiki' <<<"$_printed"
for _secret in "$WF_TOKEN" "$APP_TOKEN" "appPRIVATEkeyVALUE0002" "$MODEL_TOKEN"; do
    if [[ "$_printed" == *"$_secret"* ]]; then
        assert_fail "[#1602/DSSEC-1] no step prints the secret ending ${_secret: -4}" "found in step output"
    else
        assert_pass "[#1602/DSSEC-1] no step prints the secret ending ${_secret: -4}"
    fi
done

# Cleanup
unset SIM_DIR
cleanup_test_env
print_test_results
exit $((FAIL > 0))
