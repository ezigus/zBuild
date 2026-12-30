#!/usr/bin/env bash
# tests/integration/release-version-count-test.sh — #2838: a release's last
# number counts every issue closed since its initiative's release A.B.0.0, and
# never gets smaller within one A.B (ADR-048 §1).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "a release's last number counts the issues closed since A.B.0.0 (#2838)"
setup_test_env "release-version-count"

# Given: a repository released as v1.2.0.0 (July 1) and then v1.2.1.30 (July 15)
FIX="$TEST_TEMP_DIR/target"
mkdir -p "$FIX"
( cd "$FIX" && git init -q && git config user.email t@t && git config user.name t \
    && printf '1.2.1.30\n' >VERSION && printf '# Changelog\n' >CHANGELOG.md && git add -A \
    && GIT_COMMITTER_DATE=2026-07-01T12:00:00+00:00 git commit -qm initiative && git tag v1.2.0.0 \
    && printf 'b\n' >b && git add b \
    && GIT_COMMITTER_DATE=2026-07-15T12:00:00+00:00 git commit -qm patch && git tag v1.2.1.30 ) >/dev/null

# A stand-in GitHub that holds the closed issues' dates, newest first, in
# closed.txt. `issue list` returns at most --limit of them, as GitHub does;
# search answers its total for the window its query names; the REST issue listing
# is release-gh-rest.sh's.
CLOSED="$TEST_TEMP_DIR/closed.txt"
REST="$REPO_ROOT/tests/lib/release-gh-rest.sh"
mock_binary gh 'closed="'"$CLOSED"'"; rest="'"$REST"'"
if [[ "${1:-}" == api && "$*" == *repos/*/issues* ]]; then
    shift
    jq -Rnc "[inputs] | to_entries | map({number: (.key + 1), title: \"issue \(.key + 1)\", body: \"\",
        state: \"CLOSED\", closedAt: .value, labels: [], assignees: []})" "$closed" > "$closed.json"
    exec bash "$rest" "$closed.json" "$@"
fi
jqx=""; q=""; limit=30; prev=""
for a in "$@"; do
    [[ "$prev" == "--jq" ]] && jqx="$a"
    [[ "$prev" == "--limit" ]] && limit="$a"
    case "$a" in q=*) q="${a#q=}" ;; esac
    prev="$a"
done
case "$*" in
    *search/issues*)
        [[ -n "${GH_SEARCH_FAILS:-}" ]] && { echo "gh: HTTP 502" >&2; exit 1; }
        [[ "$q" == *is:issue* && "$q" == *is:closed* ]] || { echo "gh: not an issue search" >&2; exit 1; }
        d="$(sed -nE "s/.*closed:>=?([^ ]+).*/\1/p" <<<"$q")"
        n=0
        while IFS= read -r c; do [[ "$c" > "$d" || "$c" == "$d" ]] && n=$((n + 1)); done <"$closed"
        out="{\"total_count\":$n,\"incomplete_results\":${GH_SEARCH_INCOMPLETE:-false},\"items\":[]}" ;;
    "issue list"*)
        out="[" i=0
        while IFS= read -r c && (( i < limit )); do
            i=$((i + 1)); (( i > 1 )) && out+=","
            out+="{\"number\":$i,\"title\":\"issue $i\",\"labels\":[],\"closedAt\":\"$c\"}"
        done <"$closed"
        out+="]" ;;
    "repo view"*) out="{\"nameWithOwner\":\"ezigus/zBuild\"}" ;;
    *) out="[]" ;;
esac
if [[ -n "$jqx" ]]; then jq -rj "$jqx" <<<"$out"; else printf "%s\n" "$out"; fi'

# closes <count> <date> — that many issues closed at that date, appended (oldest last).
closes() { local i; for ((i = 0; i < $1; i++)); do printf '%s\n' "$2"; done >>"$CLOSED"; }
# planned [repo] — the version a patch release of the repository (the fixture) plans.
planned() {
    local repo="${1:-$FIX}"
    ( cd "$repo" && ZBUILD_REPO_ROOT="$repo" NO_GITHUB=true \
        bash "$REPO_ROOT/scripts/release.sh" --dry-run --force --patch 2>&1 ) || true
}

# ── DSCOUNT-1 ──
# Given: 518 issues closed before v1.2.1.30 and 3 after, 521 since v1.2.0.0, and 40 before it
: >"$CLOSED"
closes 3 2026-08-01T00:00:00Z
closes 518 2026-07-10T00:00:00Z
closes 40 2026-06-01T00:00:00Z
# When
out="$(planned)"
# Then
assert_contains "[#2838/DSCOUNT-1] the last number counts every issue closed since v1.2.0.0, past 500" \
    "$out" "planned version: 1.2.2.521"

# ── DSNOLESS-1 ──
# Given: fewer issues closed since v1.2.0.0 (10) than the last release's number (30), as when issues reopen
: >"$CLOSED"
closes 10 2026-07-10T00:00:00Z
# When
out="$(planned)"
# Then
assert_contains "[#2838/DSNOLESS-1] the last number never gets smaller within 1.2" "$out" "planned version: 1.2.2.30"

# ── DSCOUNT-2 ──
# Given: a repository with no release yet, and 7 issues closed
BARE="$TEST_TEMP_DIR/bare"
mkdir -p "$BARE"
( cd "$BARE" && git init -q && git config user.email t@t && git config user.name t \
    && printf '1.0.0.0\n' >VERSION && printf '# Changelog\n' >CHANGELOG.md && git add -A && git commit -qm first ) >/dev/null
: >"$CLOSED"
closes 7 2026-07-10T00:00:00Z
# When
out="$(planned "$BARE")"
# Then
assert_contains_regex "[#2838/DSCOUNT-2] with no release yet, every closed issue counts" "$out" 'planned version: [0-9]+\.[0-9]+\.[0-9]+\.7$'

# ── DSCFAIL-1 ──
# Given: the count cannot be read
# When
out="$(GH_SEARCH_FAILS=1 planned)"
# Then
if [[ "$out" != *"planned version:"* ]]; then
    assert_pass "[#2838/DSCFAIL-1] a failed count plans no version"
else
    assert_fail "[#2838/DSCFAIL-1] a failed count plans no version" "$out"
fi
assert_contains "[#2838/DSCFAIL-1] and shows GitHub's reason" "$out" "HTTP 502"
# Given: GitHub's search timed out, so its total may be short
out="$(GH_SEARCH_INCOMPLETE=true planned)"
if [[ "$out" != *"planned version:"* ]]; then
    assert_pass "[#2838/DSCFAIL-1] an incomplete count plans no version"
else
    assert_fail "[#2838/DSCFAIL-1] an incomplete count plans no version" "$out"
fi

# ── [#2535/DSDCNT-1] an earlier release's own issue is not counted ──
# Given: a repository released as v1.2.0.0, an earlier release's own issue (opened by
# release.sh, closed since), 3 closed work issues and one whose title only starts like a release's
# shellcheck source=../../tests/lib/release-gh-fake.sh
source "$REPO_ROOT/tests/lib/release-gh-fake.sh"
unset GITHUB_ENV ZBUILD_RELEASE_ISSUE ZBUILD_RELEASE_MAINTAINER
export ZBUILD_RELEASE_REPO="ezigus/zBuild"
OWN="$TEST_TEMP_DIR/own"
mkdir -p "$OWN/docs/wiki"   # the prepare gate wants the folder
( cd "$OWN" && git init -q && git config user.email t@t && git config user.name t \
    && printf '1.2.0.0\n' >VERSION && printf '# Changelog\n' >CHANGELOG.md \
    && printf '# Fixture\n\nThis is a small project for anyone checking how a release counts issues.\n' >README.md && git add -A \
    && GIT_COMMITTER_DATE=2026-07-01T12:00:00+00:00 git commit -qm initiative && git tag v1.2.0.0 ) >/dev/null
rgf_install "$TEST_TEMP_DIR/rgf-dcnt"
mock_binary stub-ok 'exit 0'
( cd "$OWN" && export ZBUILD_REPO_ROOT="$OWN" ZBUILD_RELEASE_LOCK_HELD=1 ZBUILD_GH_CMD="$TEST_TEMP_DIR/bin/gh" \
    ZBUILD_GIT_CMD="$TEST_TEMP_DIR/bin/stub-ok" ZBUILD_DOC_PUBLISH_CMD="$TEST_TEMP_DIR/bin/stub-ok" \
    ZBUILD_RELEASE_VERSION_FILE="$TEST_TEMP_DIR/own-VERSION" ZBUILD_RELEASE_CHANGELOG="$TEST_TEMP_DIR/own-CHANGELOG.md" \
    && printf '# Changelog\n' > "$ZBUILD_RELEASE_CHANGELOG" && bash "$REPO_ROOT/scripts/release.sh" ) \
    >"$TEST_TEMP_DIR/own.log" 2>&1 || true
own_title="zbuild v$(cat "$TEST_TEMP_DIR/own-VERSION" 2>/dev/null || true)"
rgf_close "$own_title" "2026-07-05T00:00:00Z" || true
for n in 301 302 303; do rgf_seed "$n" "work $n" CLOSED "2026-07-10T00:00:00Z"; done
rgf_seed 304 "zbuild v9.9.9.9 notes are wrong" CLOSED "2026-07-10T00:00:00Z"
# a release issue closed before the window (release.sh opens it): in neither count
# _own_prepare <name> [VAR=value…] — release.sh prepare in $OWN, writing that release's issue
_own_prepare() {
    local name="$1"; shift
    ( cd "$OWN" && export ZBUILD_REPO_ROOT="$OWN" ZBUILD_RELEASE_LOCK_HELD=1 ZBUILD_GH_CMD="$TEST_TEMP_DIR/bin/gh" \
        ZBUILD_GIT_CMD="$TEST_TEMP_DIR/bin/stub-ok" ZBUILD_DOC_PUBLISH_CMD="$TEST_TEMP_DIR/bin/stub-ok" \
        ZBUILD_RELEASE_VERSION_FILE="$TEST_TEMP_DIR/$name-VERSION" ZBUILD_RELEASE_CHANGELOG="$TEST_TEMP_DIR/$name-CHANGELOG.md" \
        && printf '# Changelog\n' > "$ZBUILD_RELEASE_CHANGELOG" && env "$@" bash "$REPO_ROOT/scripts/release.sh" ) \
        >"$TEST_TEMP_DIR/$name.log" 2>&1
}
_own_prepare before ZBUILD_VERSION_ANCHOR=1.1 ZBUILD_VERSION_RELEASE_COUNT=0 ZBUILD_VERSION_ISSUES_SINCE=0 || true
before_title="zbuild v$(cat "$TEST_TEMP_DIR/before-VERSION" 2>/dev/null || true)"
rgf_close "$before_title" "2026-06-01T00:00:00Z" || true
# When
out="$(ZBUILD_GH_CMD="$TEST_TEMP_DIR/bin/gh" planned "$OWN")"
# Then
planned_n="$(sed -nE 's/.*planned version: [0-9]+\.[0-9]+\.[0-9]+\.([0-9]+).*/\1/p' <<< "$out")"
assert_eq "[#2535/DSDCNT-1] with the earlier release's own issue closed, the last number counts the other 4 only" \
    "1:CLOSED:4" "$(rgf_count "$own_title"):$(rgf_field "$own_title" .state):${planned_n}"
assert_eq "[#2535/DSDCNT-1] the release issue closed before the window exists" "1:CLOSED" \
    "$(rgf_count "$before_title"):$(rgf_field "$before_title" .state)"

# ── [#2535/DSUNCP-1] release issues that cannot be told apart stop the release ──
# Given: the closed issues' titles cannot be listed; every other GitHub call works
# When: the release is run
rc_uncp=0
( cd "$OWN" && export ZBUILD_REPO_ROOT="$OWN" ZBUILD_RELEASE_LOCK_HELD=1 ZBUILD_GH_CMD="$TEST_TEMP_DIR/bin/gh" RGF_FAIL_OWN_LIST=1 \
    ZBUILD_GIT_CMD="$TEST_TEMP_DIR/bin/stub-ok" ZBUILD_DOC_PUBLISH_CMD="$TEST_TEMP_DIR/bin/stub-ok" \
    ZBUILD_RELEASE_VERSION_FILE="$TEST_TEMP_DIR/uncp-VERSION" ZBUILD_RELEASE_CHANGELOG="$TEST_TEMP_DIR/uncp-CHANGELOG.md" \
    && printf '# Changelog\n' > "$ZBUILD_RELEASE_CHANGELOG" && bash "$REPO_ROOT/scripts/release.sh" ) \
    >"$TEST_TEMP_DIR/uncp.log" 2>&1 || rc_uncp=$?
# Then
uncp_said="$(tr '[:upper:]' '[:lower:]' < "$TEST_TEMP_DIR/uncp.log")"
assert_eq "[#2535/DSUNCP-1] it exits non-zero without cutting a version" "1:absent" \
    "$(( rc_uncp != 0 )):$([[ -e "$TEST_TEMP_DIR/uncp-VERSION" ]] && echo written || echo absent)"
assert_contains_regex "[#2535/DSUNCP-1] its output says the release issues could not be told apart" "$uncp_said" "(tell|told)[^.]*apart"
assert_contains "[#2535/DSUNCP-1] and why, with GitHub's reason" "$uncp_said" "http 502"

# ── [#2535/DSDCNT-1] 1000 other closed issues are all counted, the release's own not ──
# Given: since the initiative release, the earlier release's own issue and 1000 others were
# closed; a later patch tag keeps them out of this release's notes
UNC="$TEST_TEMP_DIR/uncapped"
cp -R "$OWN" "$UNC"
( cd "$UNC" && printf 'c\n' >c && git add c \
    && GIT_COMMITTER_DATE=2026-07-20T12:00:00+00:00 git commit -qm patch && git tag v1.2.0.1 ) >/dev/null
jq -c --arg t "$own_title" '[.[] | select(.title == $t)] + [range(2000; 3000) | {number: ., title: ("work " + tostring),
    body: "", state: "CLOSED", closedAt: "2026-07-10T00:00:00Z", labels: [], comments: [], assignees: [{login: "ezigus"}]}]' \
    "$RGF_STATE/issues.json" > "$RGF_STATE/issues.next" && mv "$RGF_STATE/issues.next" "$RGF_STATE/issues.json"
# When
out="$(ZBUILD_GH_CMD="$TEST_TEMP_DIR/bin/gh" planned "$UNC")"
# Then
planned_n="$(sed -nE 's/.*planned version: [0-9]+\.[0-9]+\.[0-9]+\.([0-9]+).*/\1/p' <<< "$out")"
assert_eq "[#2535/DSDCNT-1] a version is planned counting the 1000 others and not the release's own" \
    "1:1000" "$(rgf_count "$own_title"):${planned_n}"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
