#!/usr/bin/env bash
# tests/integration/release-publish-test.sh — #1602: publishing a merged release,
# on the offline GitHub of release-flow-test.sh.
set -euo pipefail
# shellcheck source=./release-flow-test.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/release-flow-test.sh"

print_test_header "publishing a release on an offline GitHub (#1602)"
setup_test_env "release-publish"
# The offline GitHub stands in for an Ubuntu runner: its Python YAML, Bash 5,
# flock and timeout in /usr/bin.
skip_unless_platform linux

# ── DSPDOC-1 ──
# Given: a hand-merged Release PR, a page gone stale since, no model CLI
sim_new
sim_run dispatch
sim_person_merges 100 || true
sim_commit_stale() { env SIM_DIR="$SIM_DIR" python3 -I -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import release_sim; release_sim.make_docs_stale()' "$TEST_TEMP_DIR/sim-py"; }
sim_commit_stale
sim_set '.claude_preinstalled=false'
: >"$SIM_DIR/calls.jsonl"
# When
sim_run merged 100
# Then
sim_check "[#1602/DSPDOC-1] the publish step finds claude and has the model token" \
    test "$(sim_count ".kind==\"claude\" and .job==\"publish\" and .token==\"$MODEL_TOKEN\"")" -ge 1
assert_eq "[#1602/DSPDOC-1] the Publish job succeeds" "success" "$(sim_conclusion)"

# ── DSFORK-2 ──
# Given: a fork's PR on a release/auto-* branch, merged by a person
sim_new
sim_run dispatch
sim_set '(.prs[] | select(.number == 100)).isCrossRepository = true'
sim_person_merges 100 || true
# When
sim_run merged 100
# Then
assert_eq "[#1602/DSFORK-2] a fork's merged PR is never published" "0 0" "$(sim_gh_count release create) $(sim_new_tags)"

# ── DSADOC-1 ──
# Given: auto-merge, a page gone stale by the merge, no model CLI
sim_new
sim_set '.claude_preinstalled=false | .merge_after=600 | .stale_on_merge=true'
# When
sim_run dispatch auto_merge=true
# Then
sim_check "[#1602/DSADOC-1] publishing after the merge finds claude and has the model token" \
    test "$(sim_count ".kind==\"claude\" and .merged and .token==\"$MODEL_TOKEN\"")" -ge 1
assert_eq "[#1602/DSADOC-1] the run that publishes succeeds" "success" "$(sim_conclusion)"

# ── DSMVER-1 ──
# Given: an issue closes while the Release PR waits to merge
sim_new
sim_set '.merge_after=600 | .close_issue_on_merge=true'
# When: a patch, whose last part counts closed issues, so a recount would differ
sim_run dispatch auto_merge=true cadence=patch
# Then
_named="v$(/usr/bin/git --git-dir "$SIM_DIR/gh/zBuild.git" show main:VERSION 2>/dev/null || echo none)"
assert_eq "[#1602/DSMVER-1] what is published is the version the merged Release PR names" "$_named" \
    "$(sim_tags | grep -v '^v1\.0\.0\.0$' || echo untagged)"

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
assert_eq "[#1602/DSPBLS-1] one GitHub release is published, for that tag" "1 $_tag" \
    "$(sim_get '.releases | "\(length) \(map(.tag) | join(" "))"')"

# ── DSPUBW-1 ──
# Given
sim_new
sim_set '.merge_after=600 | .fail_release_create=true'
# When
sim_run dispatch auto_merge=true
# Then
assert_eq "[#1602/DSPUBW-1] a failed publish is attempted and fails the run that opened the PR" "1 failure" \
    "$(sim_gh_count release create) $(sim_conclusion)"

# ── DSMVER-2 ──
# Given: a Release PR merged by a person, with an issue closing as it lands
sim_new
sim_run dispatch
sim_set '.close_issue_on_merge=true'
sim_person_merges 100 || true
# When: the Publish job runs for that merge
sim_run merged 100
# Then
_named="v$(/usr/bin/git --git-dir "$SIM_DIR/gh/zBuild.git" show main:VERSION 2>/dev/null || echo none)"
assert_eq "[#1602/DSMVER-2] the Publish job publishes the version the merged Release PR names" "$_named" \
    "$(sim_tags | grep -v '^v1\.0\.0\.0$' || echo untagged)"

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
sim_check "[#1602/DSWIKI-1] publishing pushes the wiki" test "$(sim_count "$_wiki")" -ge 1
assert_eq "[#1602/DSWIKI-1] every wiki push authenticates with the workflow token" "0" \
    "$(sim_count "$_wiki and (.url|contains(\"x-access-token:$WF_TOKEN@\")|not)")"

# Given: an auto-merged release, published by the run that opened it
sim_new
sim_set '.merge_after=600'
# When
sim_run dispatch auto_merge=true
# Then
sim_check "[#1602/DSWIKI-1] the run that opened the PR pushes the wiki" test "$(sim_count "$_wiki")" -ge 1
assert_eq "[#1602/DSWIKI-1] each of that run's wiki pushes authenticates with the workflow token" "0" \
    "$(sim_count "$_wiki and (.url|contains(\"x-access-token:$WF_TOKEN@\")|not)")"

# ── DSSEC-1 ──
# Given: every secret in play, and a wiki someone edits after each push, so every
# wiki publish has something to push and report; first the auto-merged release
sim_new
sim_wiki_keeps_changing
sim_set '.merge_after=600'
# When
sim_run dispatch auto_merge=true
_printed="$(sim_step_output)"
_auto_pushes="$(sim_count "$_wiki")"
# Given: a hand-merged release, published by the Publish job
sim_new
sim_wiki_keeps_changing
sim_run dispatch
sim_person_merges 100 || true
# When
sim_run merged 100
_printed+=$'\n'"$(sim_step_output)"
_hand_pushes="$(sim_count "$_wiki")"
# Given: an auto-merged release whose wiki push the server rejects
sim_new
sim_wiki_rejects_push
sim_set '.merge_after=600'
_head="$(sim_wiki_head)"
# When
sim_run dispatch auto_merge=true
_printed+=$'\n'"$(sim_step_output)"
_auto_rejected="$(sim_count "$_wiki") $([[ "$(sim_wiki_head)" == "$_head" ]] && echo unchanged || echo moved)"
# Given: a hand-merged release whose wiki push the server rejects
sim_new
sim_wiki_rejects_push
sim_run dispatch
sim_person_merges 100 || true
_head="$(sim_wiki_head)"
# When
sim_run merged 100
_printed+=$'\n'"$(sim_step_output)"
_hand_rejected="$(sim_count "$_wiki") $([[ "$(sim_wiki_head)" == "$_head" ]] && echo unchanged || echo moved)"
# Then
sim_check "[#1602/DSSEC-1] the auto-merged release really pushed the wiki" test "$_auto_pushes" -ge 1
sim_check "[#1602/DSSEC-1] the hand-merged release really pushed the wiki" test "$_hand_pushes" -ge 1
sim_check "[#1602/DSSEC-1] the auto-merged release's wiki push was tried and rejected" \
    test "${_auto_rejected%% *}" -ge 1 -a "${_auto_rejected##* }" = "unchanged"
sim_check "[#1602/DSSEC-1] the hand-merged release's wiki push was tried and rejected" \
    test "${_hand_rejected%% *}" -ge 1 -a "${_hand_rejected##* }" = "unchanged"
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
