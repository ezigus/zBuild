#!/usr/bin/env bash
# Tests: a release's notes list every issue closed and pull request merged in its
# window, or the release stops (ADR-048 §3 Publishing).
#
# DSLIST-1 a window larger than GitHub's list limit is listed in full
# DSLIST-2 a window of 1000 or more stops the release; nothing is published
# DSLIST-3 a lookup that fails stops the release; it never reads as an empty list
# DSLIST-4 a cutoff in any time zone keeps every item from the window's first hours
#
# The fake gh answers as GitHub does: a list holds the newest-created first and
# stops at --limit (30 when not given); --search "closed:>=" / "merged:>=" keeps
# only that window, and search returns at most 1000. The release reads the issue
# list twice, for the empty-week count and then for the notes: MOCK_FROM_CALL
# picks the call from which MOCK_LIST_FAILS and MOCK_LATE_ISSUES apply.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "a release's notes list its whole window, or the release stops (ADR-048 §3)"
setup_test_env "release-notes-complete"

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
export GH_RELEASES="$TEST_TEMP_DIR/releases.log"
export MOCK_LIST_FAILS="" MOCK_LATE_ISSUES="" MOCK_FROM_CALL=1
export MOCK_CALLS="$TEST_TEMP_DIR/calls"

# shellcheck disable=SC2016  # the fake's body is its own script, expanded when it runs
mock_binary "gh" '
jq_filter="" limit=30 search=""
for ((i=1; i<=$#; i++)); do
    j=$((i+1))
    [[ "${!i}" == "--jq" ]] && jq_filter="${!j}"
    [[ "${!i}" == "--limit" ]] && limit="${!j}"
    [[ "${!i}" == "--search" ]] && search="${!j}"
done
case "${1:-} ${2:-}" in
    "repo view")  echo "ezigus/zBuild" ;;
    "issue list"|"pr list")
        echo "$1" >> "$MOCK_CALLS"
        late=false; (( $(grep -c "^$1\$" "$MOCK_CALLS") >= MOCK_FROM_CALL )) && late=true
        $late && [[ "$MOCK_LIST_FAILS" == "$1" ]] && { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
        [[ "$1" == "issue" ]] && { list="$MOCK_ISSUE_LIST_JSON"; field=closedAt; } || { list="$MOCK_PR_LIST_JSON"; field=mergedAt; }
        $late && [[ "$1" == "issue" && -n "$MOCK_LATE_ISSUES" ]] && list="$MOCK_LATE_ISSUES"
        since=""
        if [[ "$search" =~ (closed|merged):\>=([^[:space:]]+) ]]; then
            since="${BASH_REMATCH[2]}"; (( limit > 1000 )) && limit=1000
        fi
        # GitHub reads the cutoff with its time-zone offset.
        jq --arg f "$field" --arg s "$since" --argjson n "$limit" \
            "[.[] | select(\$s == \"\" or ((.[\$f] // \"\" | fromdateiso8601) >= (\$s | sub(\"Z\$\"; \"+00:00\") | (.[0:19] + \"Z\" | fromdateiso8601) - ((.[20:22] | tonumber) * 3600 + (.[23:25] | tonumber) * 60) * (if .[19:20] == \"+\" then 1 else -1 end))))] | .[:\$n]" "$list" \
            | jq -r "${jq_filter:-.}" ;;  # sigpipe-ok: jq reads all its input
    "release view") exit 1 ;;
    "release create") echo "$*" >> "$GH_RELEASES" ;;
    *) exit 0 ;;
esac
'
mock_binary "mock-git-tag" 'exit 0'
export ZBUILD_GIT_TAG_CMD="$TEST_TEMP_DIR/bin/mock-git-tag"
mock_binary "mock-doc-publish" 'exit 0'
export ZBUILD_DOC_PUBLISH_CMD="$TEST_TEMP_DIR/bin/mock-doc-publish"
export ZBUILD_WIKI_REMOTE="$TEST_TEMP_DIR/wiki.git"

# _items <first> <count> <field> <date>: issues or PRs, numbered from <first>.
_items() {
    jq -n --argjson a "$1" --argjson c "$2" --arg f "$3" --arg d "$4" \
        '[range($a; $a + $c) | {number: ., title: ("item " + tostring), labels: [], ($f): $d}]'
}
# _fixture <issues in window> <PRs in window>: older ones are the newest created,
# so they come first in GitHub's list.
_fixture() {
    jq -s 'add' <(_items 1 300 closedAt "2026-06-01T00:00:00Z") <(_items 1000 "$1" closedAt "2026-07-05T00:00:00Z") > "$MOCK_ISSUE_LIST_JSON"
    jq -s 'add' <(_items 5000 200 mergedAt "2026-06-01T00:00:00Z") <(_items 6000 "$2" mergedAt "2026-07-05T00:00:00Z") > "$MOCK_PR_LIST_JSON"
}
_run() {
    cp "$REPO_ROOT/CHANGELOG.md" "$ZBUILD_RELEASE_CHANGELOG"
    : > "$GH_RELEASES"; : > "$MOCK_CALLS"
    bash "$REPO_ROOT/scripts/release.sh" --force "$@" 2>&1
}

# ── DSLIST-1 ──
# Given: 700 issues closed and 650 pull requests merged in the window, beside older ones
_fixture 700 650
# When
out="$(_run --dry-run)"; rc=$?
# Then
assert_eq "[DSLIST-1] the notes are made" "0" "$rc"
issues="$(grep -cE '/issues/(1[0-9]{3})\)' <<<"$out" || true)"
prs="$(grep -cE '/pull/(6[0-9]{3})\)' <<<"$out" || true)"
assert_eq "[DSLIST-1] every issue closed in the window is listed" "700" "$issues"
assert_eq "[DSLIST-1] every pull request merged in the window is listed" "650" "$prs"
assert_eq "[DSLIST-1] nothing from before the window is listed" "0" "$(grep -cE '/(issues/[1-9][0-9]?[0-9]?|pull/5[0-9]{3})\)' <<<"$out" || true)"

# ── DSLIST-2 ──
for kind in issues prs; do
    # Given: 1000 of one kind in the window, more than GitHub's search returns in
    # full; issues reach it only when the notes read them, after the count
    if [[ "$kind" == issues ]]; then
        _fixture 1000 3; mv "$MOCK_ISSUE_LIST_JSON" "$TEST_TEMP_DIR/late.json"; _fixture 3 3
        export MOCK_LATE_ISSUES="$TEST_TEMP_DIR/late.json" MOCK_FROM_CALL=2
    else
        _fixture 3 1000; export MOCK_LATE_ISSUES="" MOCK_FROM_CALL=1
    fi
    # When
    out="$(_run)"; rc=$?
    # Then
    assert_eq "[DSLIST-2] a window of 1000 $kind stops the release" "1" "$(( rc != 0 ))"
    assert_contains "[DSLIST-2] the error names the limit ($kind)" "$out" "1000"
    assert_eq "[DSLIST-2] nothing is published ($kind)" "0" "$(grep -c 'release create' "$GH_RELEASES" || true)"
done
export MOCK_LATE_ISSUES=""

# ── DSLIST-3 ──
for kind in issue pr; do
    # Given: a few of each in the window, and GitHub fails the $kind lookup the
    # notes make (for issues, the one after the empty-week count)
    _fixture 3 3
    export MOCK_LIST_FAILS="$kind" MOCK_FROM_CALL=1
    [[ "$kind" == issue ]] && export MOCK_FROM_CALL=2
    # When
    out="$(_run)"; rc=$?
    # Then
    assert_eq "[DSLIST-3] a failed $kind lookup stops the release" "1" "$(( rc != 0 ))"
    assert_eq "[DSLIST-3] nothing is published ($kind lookup failed)" "0" "$(grep -c 'release create' "$GH_RELEASES" || true)"
done
export MOCK_LIST_FAILS="" MOCK_FROM_CALL=1

# ── DSLIST-4 ──
# Given: the last release's time is 02:00 at +02:00 (00:00 UTC), and an issue and a
# pull request closed at 01:00 UTC, inside the window
_items 7000 1 closedAt "2026-07-04T01:00:00Z" > "$MOCK_ISSUE_LIST_JSON"
_items 8000 1 mergedAt "2026-07-04T01:00:00Z" > "$MOCK_PR_LIST_JSON"
# When
out="$(ZBUILD_RELEASE_SINCE="2026-07-04T02:00:00+02:00" _run --dry-run)"; rc=$?
# Then
assert_eq "[DSLIST-4] the notes are made" "0" "$rc"
assert_contains "[DSLIST-4] an issue closed in the window's first hours is listed" "$out" "/issues/7000)"
assert_contains "[DSLIST-4] a pull request merged in the window's first hours is listed" "$out" "/pull/8000)"

print_test_results
