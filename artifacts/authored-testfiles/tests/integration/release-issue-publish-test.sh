#!/usr/bin/env bash
# tests/integration/release-issue-publish-test.sh — publishing a release closes its
# issue (ADR-048, #2535). gh is a FAKE that keeps what our code writes; the issue
# and the Release PR are written by release.yml's own steps.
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

print_test_header "release — publishing closes the release's issue (#2535)"
setup_test_env "release-issue-publish"
rr_init
url_of() { jq -r --arg t "v$REL_VER" '[.[] | select(.tagName == $t)][0].url // "not published"' "$RGF_STATE/releases.json"; }
# opened <name> — a release run up to its open Release PR, its issue then retitled by a
# person (only the PR's description still leads to it), then merged
opened() { rr_new "$1"; rr_seed_window; rr_prepare; rr_open_pr; num="$(rr_num)"; rr_retitle "$num"; rr_merge; }

# ─── [#2535/DSCLOS-1] the publish job closes a hand-merged release's issue ────
# Given: a merged Release PR naming the issue; the publish job is its own run
opened clos; rr_new_run; rr_lock publish
# When
rr_publish publish
# Then
assert_eq "[#2535/DSCLOS-1] the Release PR's description names the retitled issue" "1" "$(rr_names_issue "$num")"
assert_eq "[#2535/DSCLOS-1] publishing passes and the issue is closed" "0:CLOSED" "$RR_RC:$(rr_issue "$num" .state)"
assert_contains "[#2535/DSCLOS-1] it holds a comment linking the published release" "$(rr_comments "$num")" "$(url_of)"

# Given: a Release PR whose publishing GitHub refuses
opened clos-unpublished; rr_new_run; rr_lock publish
# When
RGF_FAIL_RELEASE_CREATE=1 rr_publish publish
# Then
assert_eq "[#2535/DSCLOS-1] a release that is not published keeps its issue open" "failed:not published:OPEN" \
    "$( (( RR_RC != 0 )) && echo failed ):$(url_of):$(rr_issue "$num" .state)"
# Given: a merged Release PR naming no issue, and an open release issue of the same name
rr_new clos-unnamed; rr_seed_window
RGF_FAIL_ISSUE_CREATE=1 rr_prepare
rr_open_pr; rr_merge; rr_new_run; rr_lock publish
rgf_seed 500 "$REL_TITLE" OPEN "" "" github-actions
# When
rr_publish publish
# Then
assert_eq "[#2535/DSCLOS-1] publishing never looks an issue up by title: it stays open, uncommented" "0:OPEN:" \
    "$RR_RC:$(rr_issue 500 .state):$(rr_comments 500)"

# ─── [#2535/DSCLAU-1] the auto-merging run closes the issue itself ────────────
# Given: an auto-merge run whose Release PR has merged
opened clau
# When
RR_AUTO=true rr_publish open-release-pr
# Then
assert_eq "[#2535/DSCLAU-1] publishing passes and the issue is closed" "0:CLOSED" "$RR_RC:$(rr_issue "$num" .state)"
assert_contains "[#2535/DSCLAU-1] with a link to the release" "$(rr_comments "$num")" "$(url_of)"

# ─── [#2535/DSHAND-1] publishing by hand closes it too ────────────────────────
# Given: a merged, unpublished Release PR naming the issue
opened hand
state_before="$(rr_issue "$num" .state)"
# the runner's own Actions variables, seeded so that they must be taken away
had_ci="${CI-}" had_actions="${GITHUB_ACTIONS-}"
export CI=true GITHUB_ACTIONS=true
rr_new_run; rr_hand_exec bash -c 'compgen -e | grep -cE "^(GITHUB_|RUNNER_|ACTIONS_|CI$)" || true'
assert_eq "[#2535/DSHAND-1] a by-hand shell holds no GitHub Actions variable" "0" "$(cat "$RR_OUT")"
# When: scripts/release.sh --force --merged, no lock mark, no job environment
rr_by_hand
# Then
assert_eq "[#2535/DSHAND-1] the Release PR's description names the retitled issue" "1" "$(rr_names_issue "$num")"
assert_eq "[#2535/DSHAND-1] the issue was open and is now closed" "OPEN:0:CLOSED" "$state_before:$RR_RC:$(rr_issue "$num" .state)"
assert_contains "[#2535/DSHAND-1] it holds a comment linking the published release" "$(rr_comments "$num")" "$(url_of)"

# ─── [#2535/DSNOCC-1] an issue that cannot be closed does not fail publishing ─
# Given
opened nocc; rr_new_run; rr_lock publish
# When
RGF_FAIL_CLOSE=1 rr_publish publish
# Then
assert_eq "[#2535/DSNOCC-1] the publish step passes" "0" "$RR_RC"
assert_contains "[#2535/DSNOCC-1] the release is published" "$(url_of)" "/releases/tag/v$REL_VER"
assert_contains "[#2535/DSNOCC-1] the log says why the issue was not closed" "$(rr_said)" "403"
# Given: a GitHub that does not answer the close in time
opened nocc-late; rr_new_run; rr_lock publish
# When
RR_STALL="issue close" rr_publish publish
# Then
assert_eq "[#2535/DSNOCC-1] the close was tried and hit its time limit" "yes" "$(rr_stalled)"
assert_eq "[#2535/DSNOCC-1] unanswered: the publish step passes" "0" "$RR_RC"
assert_contains "[#2535/DSNOCC-1] unanswered: the release is published" "$(url_of)" "/releases/tag/v$REL_VER"
assert_contains_regex "[#2535/DSNOCC-1] the log says GitHub did not answer in time" "$(rr_said)" "$RR_LATE"

# Cleanup — the two seeded variables go back; all else lives under $TEST_TEMP_DIR.
if [[ -n "$had_ci" ]]; then export CI="$had_ci"; else unset CI; fi
if [[ -n "$had_actions" ]]; then export GITHUB_ACTIONS="$had_actions"; else unset GITHUB_ACTIONS; fi
cleanup_test_env
print_test_results
exit $((FAIL > 0))
