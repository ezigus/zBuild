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
opened clos; rr_new_run; rr_lock
# When
rr_publish publish
# Then
assert_eq "[#2535/DSCLOS-1] the Release PR's description names the retitled issue" "1" "$(rr_names_issue "$num")"
assert_eq "[#2535/DSCLOS-1] publishing passes and the issue is closed" "0:CLOSED" "$RR_RC:$(rr_issue "$num" .state)"
assert_contains "[#2535/DSCLOS-1] it holds a comment linking the published release" "$(rr_comments "$num")" "$(url_of)"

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
# When: scripts/release.sh --force --merged, no lock mark, no job environment
rr_by_hand
# Then
assert_eq "[#2535/DSHAND-1] the Release PR's description names the retitled issue" "1" "$(rr_names_issue "$num")"
assert_eq "[#2535/DSHAND-1] the issue was open and is now closed" "OPEN:0:CLOSED" "$state_before:$RR_RC:$(rr_issue "$num" .state)"
assert_contains "[#2535/DSHAND-1] it holds a comment linking the published release" "$(rr_comments "$num")" "$(url_of)"

# ─── [#2535/DSNOCC-1] an issue that cannot be closed does not fail publishing ─
# Given
opened nocc; rr_new_run; rr_lock
# When
RGF_FAIL_CLOSE=1 rr_publish publish
# Then
assert_eq "[#2535/DSNOCC-1] the publish step passes" "0" "$RR_RC"
assert_contains "[#2535/DSNOCC-1] the release is published" "$(url_of)" "/releases/tag/v$REL_VER"
assert_contains "[#2535/DSNOCC-1] the log says why the issue was not closed" "$(rr_said)" "403"

# Cleanup — everything lives under $TEST_TEMP_DIR.
cleanup_test_env
print_test_results
exit $((FAIL > 0))
