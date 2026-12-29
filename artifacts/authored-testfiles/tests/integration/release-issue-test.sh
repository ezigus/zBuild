#!/usr/bin/env bash
# tests/integration/release-issue-test.sh — each weekly release has its own issue
# (ADR-048, #2535): what release.sh prepare and publish do with it.
# gh is a FAKE (tests/lib/release-gh-fake.sh); every issue a case reads back was
# written by release.sh, apart from outsiders' issues, which our code never writes.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../tests/lib/release-gh-fake.sh
source "$REPO_ROOT/tests/lib/release-gh-fake.sh"

print_test_header "release.sh — each release's own issue (#2535)"
setup_test_env "release-issue"
unset GITHUB_ENV ZBUILD_RELEASE_ISSUE ZBUILD_RELEASE_MAINTAINER ZBUILD_VERSION_CADENCE

export ZBUILD_RELEASE_REPO="ezigus/zBuild"
MAINT="ezigus"
export ZBUILD_VERSION_ANCHOR="1.0" ZBUILD_VERSION_RELEASE_COUNT="1" ZBUILD_VERSION_ISSUES_SINCE="5"
export ZBUILD_RELEASE_SINCE="2026-07-04T00:00:00Z" ZBUILD_RELEASE_LAST_TAG="v1.0.0"
export ZBUILD_WIKI_REMOTE="https://example.com/fake.wiki.git"
REL_VER="${ZBUILD_VERSION_ANCHOR}.${ZBUILD_VERSION_RELEASE_COUNT}.${ZBUILD_VERSION_ISSUES_SINCE}"
REL_TITLE="Release v${REL_VER}"

mock_binary "stub-ok" 'exit 0'
# `git` sees no commits merged since the last tag, and pushes nothing.
mock_binary "git" 'exit 0'

P_VER="$TEST_TEMP_DIR/prep-VERSION"
P_CL="$TEST_TEMP_DIR/prep-CHANGELOG.md"
RUN_OUT="$TEST_TEMP_DIR/run.out"; RUN_ERR="$TEST_TEMP_DIR/run.err"
# _rel_run <repo> <args…> — release.sh with every outside call going to the fake gh.
_rel_run() {
    local repo="$1"; shift
    (
        cd "$repo"
        export ZBUILD_REPO_ROOT="$repo" ZBUILD_RELEASE_LOCK_HELD=1
        export ZBUILD_GH_CMD="$TEST_TEMP_DIR/bin/gh" ZBUILD_GH_RELEASE_CMD="$TEST_TEMP_DIR/bin/gh"
        export ZBUILD_GIT_CMD="$TEST_TEMP_DIR/bin/stub-ok" ZBUILD_GIT_TAG_CMD="$TEST_TEMP_DIR/bin/stub-ok"
        export ZBUILD_DOC_PUBLISH_CMD="$TEST_TEMP_DIR/bin/stub-ok"
        export ZBUILD_RELEASE_VERSION_FILE="${RUN_VERSION_FILE:-$P_VER}" ZBUILD_RELEASE_CHANGELOG="${RUN_CHANGELOG:-$P_CL}"
        export ZBUILD_RELEASE_OUTDIR="$TEST_TEMP_DIR/out"
        bash "$REPO_ROOT/scripts/release.sh" "$@"
    ) > "$RUN_OUT" 2> "$RUN_ERR"
}
# _prepare — a prepare from an empty changelog
_prepare() { printf '# Changelog\n' > "$P_CL"; _rel_run "$REPO_ROOT" "$@"; }
_creates() { grep -c '^issue create' <<< "$(rgf_calls)" || true; }
_assignees() { rgf_field "$1" '[.assignees[]?.login] | join(",")'; }
_lower_err() { tr '[:upper:]' '[:lower:]' < "$RUN_ERR"; }

# Issues closed around the last release (ZBUILD_RELEASE_SINCE).
_seed_closed_window() {
    rgf_seed 101 "add scheduled release workflow" CLOSED "2026-07-05T10:00:00Z"
    rgf_seed 102 "add --skip-if-no-issues flag" CLOSED "2026-07-06T10:00:00Z"
    rgf_seed 103 "write REL-F integration tests" CLOSED "2026-07-07T10:00:00Z"
    rgf_seed 90 "closed long before the last release" CLOSED "2026-06-01T10:00:00Z"
    rgf_seed 91 "closed one second before the last release" CLOSED "2026-07-03T23:59:59Z"
    rgf_seed 92 "still open" OPEN ""
}

# ─── [#2535/DSRISU-1] preparing a release opens one issue titled with its version ─
# Given
rgf_install "$TEST_TEMP_DIR/rgf-isu"
_seed_closed_window
# When
rc_isu=0; _prepare || rc_isu=$?
# Then
assert_eq "[#2535/DSRISU-1] prepare exits 0" "0" "$rc_isu"
assert_eq "[#2535/DSRISU-1] it computed the version the setup gives" "$REL_VER" "$(cat "$P_VER" 2>/dev/null || true)"
assert_eq "[#2535/DSRISU-1] one issue is titled exactly '${REL_TITLE}'" "1" "$(rgf_count "$REL_TITLE")"

# ─── [#2535/DSNTFY-1] the issue prepare opens is the maintainer's ─────────────
# Given: the release has no issue yet
rgf_install "$TEST_TEMP_DIR/rgf-ntfy"
# When
_prepare || true
# Then
assert_eq "[#2535/DSNTFY-1] the issue is assigned to the maintainer" "$MAINT" "$(_assignees "$REL_TITLE")"

# ─── [#2535/DSRLST-1] the issue lists number and title of each issue closed since ─
# Given: issues closed after the last release, two before it, one open
rgf_install "$TEST_TEMP_DIR/rgf-lst"
_seed_closed_window
# When
rc_lst=0; _prepare || rc_lst=$?
# Then
assert_eq "[#2535/DSRLST-1] prepare exits 0" "0" "$rc_lst"
lst_body="$(rgf_field "$REL_TITLE" .body)"
for n in 101 102 103; do
    want="- #${n} $(jq -r --argjson n "$n" '.[] | select(.number == $n) | .title' "$RGF_STATE/issues.json")"
    assert_eq "[#2535/DSRLST-1] its body has the line '${want}'" "1" "$(grep -cxF -- "$want" <<< "$lst_body" || true)"
done
for n in 90 91 92; do
    other="$(jq -r --argjson n "$n" '.[] | select(.number == $n) | .title' "$RGF_STATE/issues.json")"
    assert_eq "[#2535/DSRLST-1] it does not name #${n} (closed before, or open)" "0" \
        "$(grep -cE "(#|/issues/)${n}([^0-9]|\$)" <<< "$lst_body" || true)"
    assert_eq "[#2535/DSRLST-1] nor hold #${n}'s title" "0" "$(grep -cF -- "${other:?no seeded issue}" <<< "$lst_body" || true)"
done

# ─── [#2535/DSPING-1] a listed title mentions no one ──────────────────────────
# Given: issues closed since the last release whose titles hold @ before a user's name
rgf_install "$TEST_TEMP_DIR/rgf-ping"
ping_titles=("@octocat asked for a dry-run flag" "thank @octocat for the fix" "credit the reporter (@octocat)")
for i in 0 1 2; do
    rgf_seed "$(( 101 + i ))" "${ping_titles[$i]}" CLOSED "2026-07-05T10:00:00Z"
done
# When
_prepare || true
# Then
ping_body="$(rgf_field "$REL_TITLE" '.body // ""')"
# what a reader sees: invisible separators and code-span marks taken away
ping_seen="$(jq -Rrs 'gsub("<!--.*?-->|</?[a-z]+[^>]*>|&#8203;|&#x200[Bb];|&ZeroWidthSpace;|&#8288;|[\u200b\u200c\u200d\u2060`]"; "")' <<< "$ping_body")"
for i in 0 1 2; do
    want="- #$(( 101 + i )) ${ping_titles[$i]}"
    assert_eq "[#2535/DSPING-1] the issue lists '${want}'" "1" "$(grep -cxF -- "$want" <<< "$ping_seen" || true)"
done
# GitHub mentions where a name follows @ directly, outside a code span
ping_outside="$(jq -Rrs 'gsub("`[^`\n]*`"; "")' <<< "$ping_body")"
assert_eq "[#2535/DSPING-1] the opened issue holds nothing GitHub reads as a mention of the user" "1:0" \
    "$(rgf_count "$REL_TITLE"):$(grep -cE '(^|[^A-Za-z0-9_])@octocat' <<< "$ping_outside" || true)"

# ─── [#2535/DSPING-1] a title writing @ as an HTML entity mentions no one ──────
# Given: closed issues whose titles write the @ before a user's name as an entity
rgf_install "$TEST_TEMP_DIR/rgf-enty"
enty_titles=("thank &#64;octocat" "thank &#064;octocat" "thank &#x40;octocat" "thank &commat;octocat")
for i in 0 1 2 3; do
    rgf_seed "$(( 101 + i ))" "${enty_titles[$i]}" CLOSED "2026-07-05T10:00:00Z"
done
# When
_prepare || true
# Then
enty_body="$(rgf_field "$REL_TITLE" '.body // ""')"
for i in 0 1 2 3; do
    assert_eq "[#2535/DSPING-1] #$(( 101 + i )) is listed, written '${enty_titles[$i]}'" "1" \
        "$(grep -cE "^- #$(( 101 + i )) thank .*octocat" <<< "$enty_body" || true)"
done
enty_outside="$(jq -Rrs 'gsub("`[^`\n]*`"; "")' <<< "$enty_body")"
assert_eq "[#2535/DSPING-1] no entity in the opened issue renders as a mention of the user" "1:0" \
    "$(rgf_count "$REL_TITLE"):$(grep -cE '&(commat|#0*64|#[xX]0*40);octocat|(^|[^A-Za-z0-9_])@octocat' <<< "$enty_outside" || true)"

# ─── [#2535/DSLONG-1] a list too long for GitHub still names every issue ──────
# Given: 300 issues closed since the last release, numbers and titles past 65536 characters
rgf_install "$TEST_TEMP_DIR/rgf-long"
jq -c '[range(300; 600) | {number: ., title: ("add " + ("x" * 240) + " " + tostring), body: "", state: "CLOSED",
    closedAt: "2026-07-05T10:00:00Z", labels: [], comments: [], assignees: []}]' <<< 'null' > "$RGF_STATE/issues.json"
long_total="$(jq '[.[] | (.title | length)] | add' "$RGF_STATE/issues.json")"
# When
rc_long=0; _prepare || rc_long=$?
# Then
assert_eq "[#2535/DSLONG-1] the titles alone pass GitHub's limit" "1" "$(( long_total > 65536 ))"
assert_eq "[#2535/DSLONG-1] prepare exits 0 and the issue is opened" "0:1" "$rc_long:$(rgf_count "$REL_TITLE")"
missing="$(rgf_field "$REL_TITLE" '.body // ""' | jq -Rrs '[scan("#([0-9]+)") | .[0] | tonumber] as $got | [range(300; 600)] - $got | length')"
assert_eq "[#2535/DSLONG-1] the body names every closed issue by number" "0" "$missing"

# ─── [#2535/DSRRRN-1] a rerun of the same release reuses its issue ────────────
# Given: the first prepare opened the issue
rgf_install "$TEST_TEMP_DIR/rgf-rrn"
_seed_closed_window
rc_first=0; _prepare || rc_first=$?
# When
rc_again=0; _prepare || rc_again=$?
# Then
assert_eq "[#2535/DSRRRN-1] both runs exit 0" "0:0" "$rc_first:$rc_again"
assert_eq "[#2535/DSRRRN-1] exactly one issue has the title" "1" "$(rgf_count "$REL_TITLE")"
assert_eq "[#2535/DSRRRN-1] it was created once across both runs" "1" "$(_creates)"

# ─── [#2535/DSLAGR-1] a rerun right after opening, search not showing it yet ──
# Given: the issue was just opened, search lags, and no number is handed on
rgf_install "$TEST_TEMP_DIR/rgf-lagr"
_seed_closed_window
RGF_SEARCH_LAG=1 _prepare || true
# When
rc_lagr=0; RGF_SEARCH_LAG=1 _prepare || rc_lagr=$?
# Then
assert_eq "[#2535/DSLAGR-1] the second run exits 0" "0" "$rc_lagr"
assert_eq "[#2535/DSLAGR-1] there is still exactly one issue with the title" "1" "$(rgf_count "$REL_TITLE")"

# ─── [#2535/DSPOSE-1] an outsider's issue of the title is not the release's own ─
# Given: an unassigned issue titled as the upcoming release
rgf_install "$TEST_TEMP_DIR/rgf-pose"
_seed_closed_window
rgf_seed 500 "$REL_TITLE" OPEN ""
# When
rc_pose=0; _prepare || rc_pose=$?
# Then
assert_eq "[#2535/DSPOSE-1] prepare exits 0 and there are two issues with the title" "0:2" "$rc_pose:$(rgf_count "$REL_TITLE")"
assert_contains "[#2535/DSPOSE-1] the release's own issue lists the closed work" \
    "$(jq -r --arg t "$REL_TITLE" '.[] | select(.title == $t and .number != 500) | .body' "$RGF_STATE/issues.json")" "#101"

# ─── [#2535/DSRACE-1] no second issue while another run is opening it ─────────
# Given: another run holds the release-issue lock: it is inside its `issue create`,
# where the fake runs the hook below
rgf_install "$TEST_TEMP_DIR/rgf-race"
RACE="$TEST_TEMP_DIR/race"
mkdir -p "$RACE"
cat > "$RACE/hook.sh" <<HOOK
cat "\$RGF_STATE/refs" > "$RACE/held"
cd "$REPO_ROOT" || exit 1
unset GITHUB_ENV ZBUILD_RELEASE_LOCK_HELD
printf '# Changelog\\n' > "$RACE/CHANGELOG.md"
export ZBUILD_RELEASE_CHANGELOG="$RACE/CHANGELOG.md" ZBUILD_RELEASE_VERSION_FILE="$RACE/VERSION"
# When: the release is prepared by hand
rc=0; bash scripts/release.sh > "$RACE/out" 2> "$RACE/err" || rc=\$?
echo "\$rc" > "$RACE/rc"
jq 'length' "\$RGF_STATE/issues.json" > "$RACE/issues"
HOOK
RGF_ON_CREATE="$RACE/hook.sh" _prepare || true
held="$(cat "$RACE/held" 2>/dev/null || true)"
race_err="$(cat "$RACE/err" 2>/dev/null || true)"
# Then
assert_eq "[#2535/DSRACE-1] the other run was holding one lock while opening the issue" "1" "$(grep -c . <<< "$held" || true)"
assert_eq "[#2535/DSRACE-1] no issue is opened" "0" "$(cat "$RACE/issues" 2>/dev/null || echo never-ran)"
assert_eq "[#2535/DSRACE-1] the preparation fails" "yes" "$([[ -f "$RACE/rc" && "$(cat "$RACE/rc")" != 0 ]] && echo yes || echo no)"
assert_contains "[#2535/DSRACE-1] naming the lock the other run holds" "$race_err" "${held:-no lock was held}"
assert_eq "[#2535/DSRACE-1] the release ends with one issue" "1" "$(rgf_count "$REL_TITLE")"

# ─── [#2535/DSNOWN-1] a week whose only closed issue is the last release's own is empty ─
# Given: the last release's own issue, opened by release.sh and closed after the tag, alone
NOWN_VER="$TEST_TEMP_DIR/nown-VERSION"
NOWN_CL="$TEST_TEMP_DIR/nown-CHANGELOG.md"
# _skip_run — a patch run with the empty-week flag
_skip_run() {
    printf '# Changelog\n' > "$NOWN_CL"
    rm -f "$NOWN_VER"
    RUN_VERSION_FILE="$NOWN_VER" RUN_CHANGELOG="$NOWN_CL" _rel_run "$REPO_ROOT" --patch --skip-if-no-issues
}
for own in 4 three; do
    rgf_install "$TEST_TEMP_DIR/rgf-nown-$own"
    if [[ "$own" == three ]]; then
        # a three-part version: this scheme's code never writes one
        title="Release v1.0.1"
        rgf_seed 80 "$title" CLOSED "2026-07-05T10:00:00Z" "$MAINT"
    else
        title="Release v1.0.1.${own}"
        ZBUILD_VERSION_ISSUES_SINCE="$own" _prepare || true
        rgf_close "$title" "2026-07-05T10:00:00Z" || true
    fi
    # When
    rc_nown=0; _skip_run || rc_nown=$?
    # Then
    assert_eq "[#2535/DSNOWN-1] '${title}': the last release has its own issue" "1" "$(rgf_count "$title")"
    assert_eq "[#2535/DSNOWN-1] '${title}' alone: the run exits 0" "0" "$rc_nown"
    assert_contains "[#2535/DSNOWN-1] '${title}' alone: the release is skipped" "$(cat "$RUN_OUT" "$RUN_ERR")" "no issues closed since last release"
    assert_eq "[#2535/DSNOWN-1] '${title}' alone: no VERSION is written" "absent" "$([[ -e "$NOWN_VER" ]] && echo written || echo absent)"
done
# Given: the only closed issue merely starts like a release title
rgf_install "$TEST_TEMP_DIR/rgf-nown-near"
rgf_seed 81 "Release v1.0.1.4 notes are wrong" CLOSED "2026-07-05T10:00:00Z" "$MAINT"
# When
rc_near=0; _skip_run || rc_near=$?
# Then
assert_eq "[#2535/DSNOWN-1] a title that only starts like a release's is work: not skipped" "0:written" \
    "$rc_near:$([[ -e "$NOWN_VER" ]] && echo written || echo absent)"

# ─── [#2535/DSNLIS-1] an earlier release's own issue is not listed as work ─────
# Given: the previous release's issue, opened by release.sh, closed after its tag, beside real work
rgf_install "$TEST_TEMP_DIR/rgf-nlis"
ZBUILD_VERSION_ISSUES_SINCE=4 _prepare || true
prev="Release v1.0.1.4"
rgf_close "$prev" "2026-07-05T10:00:00Z" || true
prev_n="$(rgf_field "$prev" .number)"
rgf_seed 101 "add scheduled release workflow" CLOSED "2026-07-06T10:00:00Z"
# When
rc_nlis=0; _prepare || rc_nlis=$?
# Then
nlis_body="$(rgf_field "$REL_TITLE" .body)"
nlis_notes="$(cat "$P_CL")"
assert_eq "[#2535/DSNLIS-1] the previous release has its own issue and prepare exits 0" "1:0" "$(rgf_count "$prev"):$rc_nlis"
assert_contains "[#2535/DSNLIS-1] the new issue lists the real issue" "$nlis_body" "#101"
assert_contains "[#2535/DSNLIS-1] the notes list the real issue" "$nlis_notes" "add scheduled release workflow"
assert_eq "[#2535/DSNLIS-1] the new issue does not list the previous release's issue" "0" \
    "$(grep -cE "#${prev_n}([^0-9]|\$)|Release v1\.0\.1\.4" <<< "$nlis_body" || true)"
assert_eq "[#2535/DSNLIS-1] nor do the notes" "0" "$(grep -cE "issues/${prev_n}\)|Release v1\.0\.1\.4" <<< "$nlis_notes" || true)"

# ─── [#2535/DSPOSN-1] a release-titled issue that is not the maintainer's is work ─
# Given: an unassigned issue titled like a release, closed since the last release
rgf_install "$TEST_TEMP_DIR/rgf-posn"
rgf_seed 82 "Release v0.9.0.1" CLOSED "2026-07-05T10:00:00Z"
# When
rc_posn=0; _prepare || rc_posn=$?
# Then
assert_eq "[#2535/DSPOSN-1] prepare exits 0" "0" "$rc_posn"
assert_contains "[#2535/DSPOSN-1] the release notes name it" "$(cat "$P_CL")" "issues/82)"

# ─── [#2535/DSRSRF-1] a failed lookup stops prepare and opens no issue ────────
# Given
rgf_install "$TEST_TEMP_DIR/rgf-srf"
_seed_closed_window
# When
rc_srf=0; RGF_FAIL_SEARCH=1 _prepare || rc_srf=$?
# Then
assert_eq "[#2535/DSRSRF-1] prepare exits non-zero" "1" "$(( rc_srf != 0 ))"
assert_contains_regex "[#2535/DSRSRF-1] stderr names the release's issue it could not look up" "$(_lower_err)" "(release issue|release v[0-9])"
assert_contains "[#2535/DSRSRF-1] and says why, with GitHub's reason" "$(_lower_err)" "502"
assert_eq "[#2535/DSRSRF-1] no issue has the title" "0" "$(rgf_count "$REL_TITLE")"
assert_eq "[#2535/DSRSRF-1] no issue create call was made" "0" "$(_creates)"

# ─── [#2535/DSRSRF-1] a list at the 1000 limit is a failed lookup ─────────────
for near in 999 1000; do
    # Given: the maintainer's list holds $near issues, none with the exact title
    rgf_install "$TEST_TEMP_DIR/rgf-srf-$near"
    rgf_seed_near "$near" "$REL_TITLE"
    # When
    rc_lim=0; _prepare || rc_lim=$?
    # Then
    if (( near < 1000 )); then
        assert_eq "[#2535/DSRSRF-1] $near results: prepare exits 0 and opens the issue" "0:1" "$rc_lim:$(rgf_count "$REL_TITLE")"
    else
        assert_eq "[#2535/DSRSRF-1] $near results: prepare exits non-zero" "1" "$(( rc_lim != 0 ))"
        assert_contains_regex "[#2535/DSRSRF-1] $near results: stderr says the list is full" "$(_lower_err)" "(full|1000|incomplete)"
        assert_eq "[#2535/DSRSRF-1] $near results: no issue is opened" "0:0" "$(rgf_count "$REL_TITLE"):$(_creates)"
    fi
done

# ─── publish: --force --merged on a fixture repo, VERSION as the merged PR set it ─
PUB_REPO="$TEST_TEMP_DIR/pubrepo"
mkdir -p "$PUB_REPO"
printf 'fixture\n' > "$PUB_REPO/README.md"
printf '%s\n' "$REL_VER" > "$TEST_TEMP_DIR/pub-VERSION"
cp "$REPO_ROOT/CHANGELOG.md" "$TEST_TEMP_DIR/pub-CHANGELOG.md"
_pub_run() {
    RUN_VERSION_FILE="$TEST_TEMP_DIR/pub-VERSION" RUN_CHANGELOG="$TEST_TEMP_DIR/pub-CHANGELOG.md" \
        ZBUILD_RELEASE_PAYLOAD="README.md" _rel_run "$PUB_REPO" --force --merged
}

# ─── [#2535/DSRCLS-1] publishing closes the issue its preparation opened ──────
# Given: the release was prepared
rgf_install "$TEST_TEMP_DIR/rgf-cls"
rc_cls_prep=0; _prepare || rc_cls_prep=$?
# When
rc_cls=0; _pub_run || rc_cls=$?
# Then
assert_eq "[#2535/DSRCLS-1] prepare and publish exit 0" "0:0" "$rc_cls_prep:$rc_cls"
assert_eq "[#2535/DSRCLS-1] the release was created" "1" "$(jq 'length' "$RGF_STATE/releases.json")"
assert_eq "[#2535/DSRCLS-1] the one issue is closed" "1:CLOSED" "$(rgf_count "$REL_TITLE"):$(rgf_field "$REL_TITLE" .state)"
cls_url="$(jq -r '.[0].url // "no release"' "$RGF_STATE/releases.json")"
assert_contains "[#2535/DSRCLS-1] it holds a comment linking the release" "$(rgf_comments "$REL_TITLE")" "$cls_url"

# ─── [#2535/DSRCLS-1] an issue already closed still gets the release link ─────
# Given: the release was prepared and its issue closed before publishing
rgf_install "$TEST_TEMP_DIR/rgf-clsd"
_prepare || true
clsd_rc=0; rgf_close "$REL_TITLE" "2026-07-05T10:00:00Z" || clsd_rc=$?
assert_eq "[#2535/DSRCLS-1] the issue is closed before publishing" "0:CLOSED" "$clsd_rc:$(rgf_field "$REL_TITLE" .state)"
# When
rc_clsd=0; _pub_run || rc_clsd=$?
# Then
assert_eq "[#2535/DSRCLS-1] publishing an already-closed release issue succeeds" "0:1" \
    "$rc_clsd:$(jq 'length' "$RGF_STATE/releases.json")"
assert_eq "[#2535/DSRCLS-1] the one issue ends closed" "1:CLOSED" "$(rgf_count "$REL_TITLE"):$(rgf_field "$REL_TITLE" .state)"
assert_contains "[#2535/DSRCLS-1] the already-closed issue holds the release link" "$(rgf_comments "$REL_TITLE")" \
    "$(jq -r '.[0].url // "no release"' "$RGF_STATE/releases.json")"

# ─── [#2535/DSRCLF-1] a release that is not published keeps its issue open ────
# Given
rgf_install "$TEST_TEMP_DIR/rgf-clf"
_prepare || true
# When
rc_clf=0; RGF_FAIL_RELEASE_CREATE=1 _pub_run || rc_clf=$?
# Then
assert_eq "[#2535/DSRCLF-1] publish fails when gh release create fails" "1" "$(( rc_clf != 0 ))"
assert_eq "[#2535/DSRCLF-1] the issue is still open" "OPEN" "$(rgf_field "$REL_TITLE" .state)"

# ─── [#2535/DSCLSF-1] an issue that cannot be closed still publishes, warned ──
# Given: the release's issue is open and GitHub refuses to close it
rgf_install "$TEST_TEMP_DIR/rgf-clsf"
_prepare || true
assert_eq "[#2535/DSCLSF-1] prepare left the release's issue open" "1:OPEN" "$(rgf_count "$REL_TITLE"):$(rgf_field "$REL_TITLE" .state)"
# When
rc_clsf=0; RGF_FAIL_CLOSE=1 _pub_run || rc_clsf=$?
# Then
assert_eq "[#2535/DSCLSF-1] publishing succeeds" "0:1" "$rc_clsf:$(jq 'length' "$RGF_STATE/releases.json")"
assert_contains_regex "[#2535/DSCLSF-1] the run warns that the release issue could not be closed" \
    "$(cat "$RUN_OUT" "$RUN_ERR" | tr '[:upper:]' '[:lower:]')" "(could not|cannot|failed to) close (the )?release('s)? issue"

# ─── [#2535/DSCLSS-1] a failed issue search still publishes, and is said ──────
# Given: GitHub can create the release, but the search for its issue fails
rgf_install "$TEST_TEMP_DIR/rgf-clss"
# When
rc_clss=0; RGF_FAIL_SEARCH=1 _pub_run || rc_clss=$?
# Then
clss_log="$(cat "$RUN_OUT" "$RUN_ERR" | tr '[:upper:]' '[:lower:]')"
assert_eq "[#2535/DSCLSS-1] publishing succeeds" "0:1" "$rc_clss:$(jq 'length' "$RGF_STATE/releases.json")"
assert_contains_regex "[#2535/DSCLSS-1] the run says the issue search failed" "$clss_log" \
    "(issue.*(search|look ?up|listing).*fail|could not (search|look|list|find).*issue)"
assert_eq "[#2535/DSCLSS-1] no issue is opened" "0:0" "$(rgf_count "$REL_TITLE"):$(_creates)"

# ─── [#2535/DSPOSC-1] publishing leaves an outsider's issue open ──────────────
# Given: the only issue with the title is open and unassigned
rgf_install "$TEST_TEMP_DIR/rgf-posc"
rgf_seed 500 "$REL_TITLE" OPEN ""
# When
rc_posc=0; _pub_run || rc_posc=$?
# Then
assert_eq "[#2535/DSPOSC-1] publish exits 0" "0" "$rc_posc"
assert_eq "[#2535/DSPOSC-1] that issue is still open" "OPEN" "$(jq -r '.[] | select(.number == 500) | .state' "$RGF_STATE/issues.json")"

# ─── [#2535/DSRFAK-1] a later failure comments on the issue prepare opened ────
# Given: release.sh prepared the release in a job (GITHUB_ENV set); search does not show its issue yet
rgf_install "$TEST_TEMP_DIR/rgf-fak"
_seed_closed_window
FAK_ENV="$TEST_TEMP_DIR/fak-github-env"
: > "$FAK_ENV"
rc_fak_prep=0; GITHUB_ENV="$FAK_ENV" RGF_SEARCH_LAG=1 _prepare || rc_fak_prep=$?
# When: a later step of the job fails and reports, with what prepare put in GITHUB_ENV
rc_fak=0
(
    cd "$REPO_ROOT"
    unset NO_GITHUB
    while IFS= read -r _kv; do [[ "$_kv" == *=* ]] && export "${_kv?}"; done < "$FAK_ENV"
    export ZBUILD_REPO_ROOT="$REPO_ROOT" ZBUILD_GH_CMD="$TEST_TEMP_DIR/bin/gh" RGF_SEARCH_LAG=1
    export ZBUILD_RELEASE_VERSION_FILE="$P_VER"
    export GITHUB_SERVER_URL="https://github.example" GITHUB_REPOSITORY="ezigus/zBuild" GITHUB_RUN_ID="4242"
    bash "$REPO_ROOT/scripts/release-report-failure.sh" publish
) > "$RUN_OUT" 2> "$RUN_ERR" || rc_fak=$?
# Then
assert_eq "[#2535/DSRFAK-1] prepare and the report exit 0" "0:0" "$rc_fak_prep:$rc_fak"
assert_contains "[#2535/DSRFAK-1] the comment is on the issue prepare opened" "$(rgf_comments "$REL_TITLE")" "https://github.example/ezigus/zBuild/actions/runs/4242"
assert_eq "[#2535/DSRFAK-1] no second issue is opened" "1" "$(rgf_count "$REL_TITLE")"

# Cleanup — the fake and sandboxes live under $TEST_TEMP_DIR; nothing outside it changed.
cleanup_test_env
print_test_results
exit $((FAIL > 0))
