#!/usr/bin/env bash
# tests/integration/release-notes-limit-test.sh — a release publishes even when
# its notes pass GitHub's limit on a release's body (ADR-048 §3, Publishing).
#
# DSNOTE-1 notes longer than GitHub takes: the release is still created, its
#          body is under the limit and points at CHANGELOG.md at the tag
# DSNOTE-2 notes that fit are published as they are
# DSNOTE-3 the limit is counted in bytes, so notes of many-byte letters are cut too
#
# The fake gh keeps the body our code sends and, as GitHub does, refuses one
# over 125000 characters.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "a release publishes when its notes pass GitHub's limit (ADR-048 §3)"
setup_test_env "release-notes-limit"

export ZBUILD_RELEASE_REPO="ezigus/zBuild"
export ZBUILD_VERSION_ANCHOR="1.0"
export ZBUILD_VERSION_RELEASE_COUNT="1"
export ZBUILD_VERSION_ISSUES_SINCE="5"
export ZBUILD_RELEASE_SINCE="2026-07-04T00:00:00Z"
export ZBUILD_RELEASE_LAST_TAG="v1.0.0"
export ZBUILD_RELEASE_CHANGELOG="$TEST_TEMP_DIR/CHANGELOG.md"
export ZBUILD_RELEASE_VERSION_FILE="$TEST_TEMP_DIR/VERSION"
export ZBUILD_RELEASE_OUTDIR="$TEST_TEMP_DIR/release-out"
mkdir -p "$ZBUILD_RELEASE_OUTDIR"
export MOCK_ISSUE_LIST_JSON="$TEST_TEMP_DIR/issues.json"
export MOCK_PR_LIST_JSON="$TEST_TEMP_DIR/prs.json"
export RELEASE_BODY="$TEST_TEMP_DIR/release-body.md"
printf '[]\n' > "$MOCK_PR_LIST_JSON"

# shellcheck disable=SC2016  # the fake's body is its own script, expanded when it runs
mock_binary "gh" '
jq_filter="" notes="" limit=30
for ((i=1; i<=$#; i++)); do
    j=$((i+1))
    [[ "${!i}" == "--jq" ]] && jq_filter="${!j}"
    [[ "${!i}" == "--limit" ]] && limit="${!j}"
    [[ "${!i}" == "--notes-file" ]] && notes="${!j}"
done
case "${1:-} ${2:-}" in
    "repo view")  echo "ezigus/zBuild" ;;
    "issue list"|"pr list")
        # GitHub returns at most --limit rows (30 when not given).
        [[ "$1" == "issue" ]] && list="$MOCK_ISSUE_LIST_JSON" || list="$MOCK_PR_LIST_JSON"
        jq ".[:$limit]" "$list" | jq -r "${jq_filter:-.}" ;;  # sigpipe-ok: jq reads all its input
    "release view") exit 1 ;;
    "release create")
        if (( $(wc -c < "$notes") > 125000 )); then
            echo "HTTP 422: Validation Failed (https://api.github.com/repos/ezigus/zBuild/releases)" >&2
            echo "body is too long (maximum is 125000 characters)" >&2
            exit 1
        fi
        cp "$notes" "$RELEASE_BODY" ;;
    *) exit 0 ;;
esac
'
mock_binary "mock-git-tag" 'exit 0'
export ZBUILD_GIT_TAG_CMD="$TEST_TEMP_DIR/bin/mock-git-tag"
mock_binary "mock-doc-publish" 'exit 0'
export ZBUILD_DOC_PUBLISH_CMD="$TEST_TEMP_DIR/bin/mock-doc-publish"

_publish() {
    cp "$REPO_ROOT/CHANGELOG.md" "$ZBUILD_RELEASE_CHANGELOG"
    : > "$RELEASE_BODY"
    bash "$REPO_ROOT/scripts/release.sh" --force --milestone "Initiative 1.1" 2>&1
}

# ── DSNOTE-1 ──
# Given: 500 closed issues and 500 merged PRs with long titles, as many as the
# notes list, and more than GitHub takes as notes
jq -n '[range(1; 501) | {number: (1000 + .), title: ("a closed issue whose title is long enough to fill the notes, number " + tostring), labels: [{name: "bug"}], closedAt: "2026-07-05T10:00:00Z"}]' > "$MOCK_ISSUE_LIST_JSON"
jq -n '[range(1; 501) | {number: (3000 + .), title: ("a merged pull request whose title is long enough to fill the notes, number " + tostring), labels: [], mergedAt: "2026-07-05T10:00:00Z"}]' > "$MOCK_PR_LIST_JSON"
# When
_publish >/dev/null; rc=$?
# Then
assert_eq "[DSNOTE-1] the release is published when its notes pass GitHub's limit" "0" "$rc"
body_len="$(wc -c < "$RELEASE_BODY" | tr -d ' ')"
if (( body_len > 0 && body_len <= 125000 )); then
    assert_pass "[DSNOTE-1] the release's body is under GitHub's limit and not empty"
else
    assert_fail "[DSNOTE-1] the release's body must be under GitHub's limit and not empty" "$body_len characters"
fi
assert_contains "[DSNOTE-1] the release's body points at CHANGELOG.md at its tag" "$(cat "$RELEASE_BODY")" \
    "https://github.com/ezigus/zBuild/blob/v1.0.1.5/CHANGELOG.md"
assert_contains "[DSNOTE-1] the release's body keeps the version's heading" "$(cat "$RELEASE_BODY")" "## [1.0.1.5]"

# ── DSNOTE-2 ──
# Given: a week with a few closed issues
jq -n '[range(1; 4) | {number: (100 + .), title: ("a short issue " + tostring), labels: [{name: "bug"}], closedAt: "2026-07-05T10:00:00Z"}]' > "$MOCK_ISSUE_LIST_JSON"
printf '[]\n' > "$MOCK_PR_LIST_JSON"
# When
_publish >/dev/null; rc=$?
# Then
assert_eq "[DSNOTE-2] the release is published" "0" "$rc"
body="$(cat "$RELEASE_BODY")"
assert_contains "[DSNOTE-2] notes that fit are published as they are" "$body" "a short issue 1"
assert_contains "[DSNOTE-2] notes that fit are published as they are" "$body" "a short issue 3"
assert_eq "[DSNOTE-2] notes that fit get no pointer to CHANGELOG.md" "0" "$(grep -c 'CHANGELOG.md' "$RELEASE_BODY")"

# ── DSNOTE-3 ──
# Given: titles of two-byte letters, so the notes are under the limit in letters
# but over it in bytes, under a UTF-8 locale as on GitHub's runners
jq -n '[range(1; 501) | {number: (5000 + .), title: ("é" * 58 + " " + tostring), labels: [{name: "bug"}], closedAt: "2026-07-05T10:00:00Z"}]' > "$MOCK_ISSUE_LIST_JSON"
jq -n '[range(1; 501) | {number: (7000 + .), title: ("é" * 58 + " " + tostring), labels: [], mergedAt: "2026-07-05T10:00:00Z"}]' > "$MOCK_PR_LIST_JSON"
locales="$(locale -a 2>/dev/null || true)"
utf8="$(grep -im1 -E '^(c|en_us)\.utf-?8$' <<<"$locales" || true)"
# When
LC_ALL="${utf8:-C.UTF-8}" _publish >/dev/null; rc=$?
# Then
assert_eq "[DSNOTE-3] the release is published when its notes pass GitHub's limit in bytes" "0" "$rc"
assert_contains "[DSNOTE-3] the release's body points at CHANGELOG.md at its tag" "$(cat "$RELEASE_BODY")" \
    "https://github.com/ezigus/zBuild/blob/v1.0.1.5/CHANGELOG.md"

print_test_results
