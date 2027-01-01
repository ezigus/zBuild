#!/usr/bin/env bash
# tests/integration/release-issue-test.sh — each release has its own issue (ADR-048,
# #2535): preparing it. release.yml's own steps run against a FAKE gh that keeps
# what our code writes (tests/lib/release-run.sh).
# shellcheck disable=SC2016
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

print_test_header "release — each release's own issue is opened (#2535)"
setup_test_env "release-issue"
rr_init
body_of() { rgf_field "$REL_TITLE" '.body // ""'; }

# ─── [#2535/DSOPEN-1] a hand-started run opens one issue named as the release ──
# Given
rr_new open; rr_seed_window
# When
rr_prepare; rc=$RR_RC
n_titled="$(rgf_count "$REL_TITLE")"; n_made="$(rr_creates)"
rr_open_pr; rr_merge; rr_by_hand
# Then
assert_eq "[#2535/DSOPEN-1] the prepare step exits 0" "0" "$rc"
assert_eq "[#2535/DSOPEN-1] preparing opened exactly one issue, titled '${REL_TITLE}'" "1:1" "$n_titled:$n_made"
assert_eq "[#2535/DSOPEN-1] its title is the name the GitHub Release is given" "$REL_TITLE" \
    "$(jq -r --arg t "v$REL_VER" '.[] | select(.tagName == $t) | .name' "$RGF_STATE/releases.json")"

# Given: a person's shell, outside any release workflow run
rr_new byhand; rr_seed_window
# When
rr_hand_exec bash scripts/release.sh --patch
# Then
assert_eq "[#2535/DSOPEN-1] preparing by hand cuts the version and opens no issue" "0:$REL_VER:0" \
    "$RR_RC:$(cat "$RR_FIX/VERSION"):$(rr_creates)"
# Given: the same, shipping in one step (it stops at the checks, after its Release PR)
rr_new ship; rr_seed_window
# When
rr_hand_exec bash scripts/release.sh --ship --patch --yes
# Then
assert_eq "[#2535/DSOPEN-1] --ship gets to its Release PR and opens no issue" "chore: release v$REL_VER:0" \
    "$(rr_pr .title):$(rr_creates)"

# ─── [#2535/DSSCHD-1] the weekly run opens its own issue ──────────────────────
# Given: a week with a releasable change, and the weekly workflow that calls release.yml
rr_new sched; rr_seed_window
weekly="$TEST_TEMP_DIR/weekly.json"
_rr_yaml "$REPO_ROOT/.github/workflows/zbuild-release-scheduled.yml" "$weekly"
grant="$(jq -r '. as $w | (.jobs // {}) | to_entries[] | select(.value.uses == "./.github/workflows/release.yml")
    | (.value.permissions // $w.permissions) as $p
    | if $p == "write-all" then "write" elif ($p | type) == "object" then ($p.issues // "none") else "none" end' "$weekly")"
own="$(jq -r '(.jobs["open-release-pr"].permissions // .permissions).issues // "none"' "$RR_WF")"
# When: the release job prepares as the weekly caller asks it to
RR_SKIP_EMPTY=true rr_prepare
# Then
assert_eq "[#2535/DSSCHD-1] the run opens an issue titled with the release's name" "0:1" "$RR_RC:$(rgf_count "$REL_TITLE")"
assert_eq "[#2535/DSSCHD-1] the weekly caller grants issues write" "write" "$grant"
assert_eq "[#2535/DSSCHD-1] the release job takes issues write" "write" "$own"

# ─── [#2535/DSLIST-1] the issue lists what closed since the last release ──────
# Given: issues closed before and after the tag
rr_new list; rr_seed_window
# When
rr_prepare
# Then
body="$(body_of)"
for i in 101 102; do
    assert_eq "[#2535/DSLIST-1] the body names #${i}, closed since the tag" "1" "$(rr_names "$body" "$i")"
done
for i in 90 91; do
    assert_eq "[#2535/DSLIST-1] one issue is opened and does not name #${i}" "1:0" "$(rgf_count "$REL_TITLE"):$(rr_names "$body" "$i")"
done
# Given: more closed since the tag than GitHub's 65536-character body can title
rr_new long
jq -nc '[range(300; 600) | {number: ., title: ("add " + ("x" * 240) + " " + tostring), body: "", state: "CLOSED",
    closedAt: "2026-07-05T10:00:00Z", labels: [], comments: [], assignees: []}]' > "$RGF_STATE/issues.json"
# When
rr_prepare
# Then
missing="$(body_of | jq -Rrs '[scan("#([0-9]+)") | .[0] | tonumber] as $got | [range(300; 600)] - $got | length')"
assert_eq "[#2535/DSLIST-1] a list too long for titles still names every issue" "1:0" "$(rgf_count "$REL_TITLE"):$missing"

# ─── [#2535/DSMENT-1] the configured maintainer is mentioned, nobody assigned ─
# Given
rr_new ment; rr_seed_window
printf 'release:\n  maintainer: hubot-jane\n' > "$RR_FIX/.zbuild/config.yaml"
# When
rr_prepare
# Then
body="$(body_of)"
assert_eq "[#2535/DSMENT-1] the body @mentions the configured user" "1" "$(rr_mentions "$body" hubot-jane)"
assert_eq "[#2535/DSMENT-1] and not the owner in their place" "0" "$(rr_mentions "$body" acme)"
assert_eq "[#2535/DSMENT-1] the issue has no assignee" "1:0" "$(rgf_count "$REL_TITLE"):$(rgf_field "$REL_TITLE" '.assignees | length')"

# ─── step DSSTEP-3: no listed title mentions anyone ─────────────────────────
# Given: closed issues whose titles would mention someone, plainly or by a character reference
rr_new ment-title; rr_seed_window
rgf_seed 105 "thank @alice-dev" CLOSED "2026-07-05T10:00:00Z"
rgf_seed 106 "thank &#64;bob-dev and &#x40;carol-dev and &commat;dan-dev" CLOSED "2026-07-05T10:00:00Z"
# When
rr_prepare
# Then
body="$(body_of)"
shown="${body//'&#64;'/@}"; shown="${shown//'&#x40;'/@}"; shown="${shown//'&commat;'/@}"
assert_eq "(DSSTEP-3) both titles' issues are listed" "1:1" "$(rr_names "$body" 105):$(rr_names "$body" 106)"
assert_eq "(DSSTEP-3) and no title mentions anyone" "0:0:0:0" \
    "$(rr_mentions "$shown" alice-dev):$(rr_mentions "$shown" bob-dev):$(rr_mentions "$shown" carol-dev):$(rr_mentions "$shown" dan-dev)"

# ─── [#2535/DSOWNR-1] with none configured the owner is mentioned ─────────────
for shape in none otherkeys; do
    # Given: no config file, and a config that names no maintainer
    rr_new "ownr-$shape"; rr_seed_window
    [[ "$shape" == none ]] || printf 'test:\n  build: ""\n' > "$RR_FIX/.zbuild/config.yaml"
    # When
    rr_prepare
    # Then
    body="$(body_of)"
    assert_eq "[#2535/DSOWNR-1] config $shape: the body @mentions the owner" "1" "$(rr_mentions "$body" acme)"
    assert_eq "[#2535/DSOWNR-1] config $shape: the issue is opened with no assignee" "1:0" \
        "$(rgf_count "$REL_TITLE"):$(rgf_field "$REL_TITLE" '.assignees | length')"
    assert_eq "[#2535/DSOWNR-1] config $shape: it does not say none was identified" "0" \
        "$(grep -ci 'no maintainer identified' <<< "$body" || true)"
done

# ─── [#2535/DSNOMN-1] nobody to identify: the issue opens and says so ─────────
# Given: no maintainer configured and an unreadable owner
rr_new nomn; rr_seed_window
# When
ZBUILD_RELEASE_REPO="" RGF_FAIL_REPO_VIEW=1 rr_prepare
# Then
body="$(body_of)"
assert_eq "[#2535/DSNOMN-1] the issue is opened and the step passes" "0:1" "$RR_RC:$(rgf_count "$REL_TITLE")"
assert_contains "[#2535/DSNOMN-1] its body says no maintainer identified" "$body" "no maintainer identified"
assert_contains "[#2535/DSNOMN-1] the job's log says so" "$(rr_said)" "no maintainer identified"
assert_eq "[#2535/DSNOMN-1] the body mentions nobody" "0" "$(rr_mentions "$body" '[A-Za-z0-9][A-Za-z0-9-]*')"

# Given: a configured value that is not a GitHub login, and an unreadable owner
for bad in 'acme/everyone' 'two words'; do
    rr_new "nomn-${bad//[^a-z]/-}"; rr_seed_window
    printf 'release:\n  maintainer: "%s"\n' "$bad" > "$RR_FIX/.zbuild/config.yaml"
    # When
    ZBUILD_RELEASE_REPO="" RGF_FAIL_REPO_VIEW=1 rr_prepare
    # Then
    body="$(body_of)"
    assert_eq "[#2535/DSNOMN-1] '$bad': the issue is opened" "0:1" "$RR_RC:$(rgf_count "$REL_TITLE")"
    assert_contains "[#2535/DSNOMN-1] '$bad': its body says no maintainer identified" "$body" "no maintainer identified"
    assert_contains "[#2535/DSNOMN-1] '$bad': the log says so" "$(rr_said)" "no maintainer identified"
    assert_eq "[#2535/DSNOMN-1] '$bad': the body mentions nobody" "0" "$(rr_mentions "$body" '[A-Za-z0-9][A-Za-z0-9-]*')"
done

# ─── step DSSTEP-3: a bad configured value does not fall back to the owner ───
# Given: a configured value that is not a GitHub login, and an owner that can be read
for bad in 'acme/everyone' 'two words'; do
    rr_new "nofall-${bad//[^a-z]/-}"; rr_seed_window
    printf 'release:\n  maintainer: "%s"\n' "$bad" > "$RR_FIX/.zbuild/config.yaml"
    # When
    rr_prepare
    # Then
    body="$(body_of)"
    assert_eq "(DSSTEP-3) '$bad', owner readable: the issue is opened" "0:1" "$RR_RC:$(rgf_count "$REL_TITLE")"
    assert_contains "(DSSTEP-3) '$bad', owner readable: its body says no maintainer identified" "$body" "no maintainer identified"
    assert_contains "(DSSTEP-3) '$bad', owner readable: the log says so" "$(rr_said)" "no maintainer identified"
    assert_eq "(DSSTEP-3) '$bad', owner readable: the body mentions nobody" "0" "$(rr_mentions "$body" '[A-Za-z0-9][A-Za-z0-9-]*')"
done

# ─── [#2535/DSPRNO-1] the Release PR's description holds the number ───────────
# Given: a run that opened its issue
rr_new prno; rr_seed_window
rr_prepare
num="$(rr_num)"
# When
rr_open_pr
# Then
assert_eq "[#2535/DSPRNO-1] the Release PR is opened" "0:Release v$REL_VER" "$RR_RC:$(rr_pr .title)"
assert_contains_regex "[#2535/DSPRNO-1] the run opened an issue" "$num" '^[0-9]+$'
assert_eq "[#2535/DSPRNO-1] its description holds the line 'Release issue: #<n>'" "1" \
    "$(grep -cx "Release issue: #${num:-none}" <<< "$(rr_pr .body)" || true)"
# Given: the validate step planned a lower version than preparing then cut
rr_new prno-ver; rr_seed_window
# When
RR_VALIDATE="v1.0.1.4" rr_prepare
RR_VALIDATE="v1.0.1.4" rr_open_pr
# Then
assert_eq "[#2535/DSPRNO-1] and names the prepared version's issue" "1:1" \
    "$(rgf_count "$REL_TITLE"):$(rr_names_issue "$(rr_num)")"

# ─── [#2535/DSRRUN-1] a rerun takes the issue the description names ───────────
# Given: a release whose PR names its issue, since retitled by a person; a fork's PR names another
rr_new rrun; rr_seed_window
rr_prepare; rr_open_pr
num="$(rr_num)"
rr_retitle "$num"
rgf_seed 777 "outsider's issue" OPEN ""
jq -c '. + [(.[0] | .number += 50 | .isCrossRepository = true | .body = "Release issue: #777")]' \
    "$RGF_STATE/prs.json" > "$RGF_STATE/prs.next" && mv "$RGF_STATE/prs.next" "$RGF_STATE/prs.json"
made="$(rr_creates)"
# When
rr_new_run; printf '1.0.0.0\n' > "$RR_FIX/VERSION"; printf '# Changelog\n' > "$RR_FIX/CHANGELOG.md"
rr_prepare
rr_fail open-release-pr
# Then
assert_eq "[#2535/DSRRUN-1] the first run opened one issue and the rerun none" "1:1" "$made:$(rr_creates)"
assert_contains "[#2535/DSRRUN-1] what the rerun reports goes to the issue the description names" "$(rr_comments "$num")" "$RR_LINK"
assert_eq "[#2535/DSRRUN-1] nothing goes to the issue a fork's PR names" "" "$(rr_comments 777)"
# Given: the pull requests cannot be listed, so whether an issue is named is unknown
rr_new nolist; rr_seed_window
rr_prepare; rr_open_pr
rr_retitle "$(rr_num)"
made="$(rr_creates)"
# When
rr_new_run; printf '1.0.0.0\n' > "$RR_FIX/VERSION"; printf '# Changelog\n' > "$RR_FIX/CHANGELOG.md"
RGF_FAIL_PR_LIST=1 rr_prepare
# Then
assert_eq "[#2535/DSRRUN-1] no second issue is opened for the named release" "0:1:1" "$RR_RC:$made:$(rr_creates)"

# Given: the validate step planned a lower version than preparing then cut; the PR names its
# issue, since retitled by a person (only the description still leads to it)
rr_new rrun-ver; rr_seed_window
RR_VALIDATE="v1.0.1.4" rr_prepare
num="$(rr_num)"
RR_VALIDATE="v1.0.1.4" rr_open_pr
rr_retitle "$num"
made="$(rr_creates)"
# When
rr_new_run; printf '1.0.0.0\n' > "$RR_FIX/VERSION"; printf '# Changelog\n' > "$RR_FIX/CHANGELOG.md"
RR_VALIDATE="v1.0.1.4" rr_prepare
RR_VALIDATE="v1.0.1.4" rr_fail open-release-pr
# Then
assert_eq "[#2535/DSRRUN-1] the rerun opens no second issue for the prepared version" "1:1" "$made:$(rr_creates)"
assert_contains "[#2535/DSRRUN-1] it reports to the issue the prepared version's PR names" "$(rr_comments "$num")" "$RR_LINK"

# ─── [#2535/DSAUTH-1] a stranger's issue of the release's name is left alone ──
# Given: someone else opened an issue titled with the release's name, and no Release PR exists
rr_new auth; rr_seed_window
rgf_seed 500 "$REL_TITLE" OPEN ""
# When
rr_prepare; rc=$RR_RC
rr_open_pr
# a later failure of the job comments on whatever it took as the release's issue
rr_fail open-release-pr
# Then
named="$(sed -n 's/^Release issue: #//p' <<< "$(rr_pr .body)")"
assert_eq "[#2535/DSAUTH-1] a new issue with that name is opened" "0:1:2" "$rc:$(rr_creates):$(rgf_count "$REL_TITLE")"
assert_eq "[#2535/DSAUTH-1] it mentions the maintainer" "1" "$(rr_mentions "$(rr_issue "${named:-0}" .body)" acme)"
assert_contains_regex "[#2535/DSAUTH-1] the Release PR's description names an issue" "$named" '^[0-9]+$'
assert_eq "[#2535/DSAUTH-1] and it is the new one" "new" "$([[ "$named" != 500 ]] && echo new || echo "$named")"
assert_contains "[#2535/DSAUTH-1] a later report goes to the new issue" "$(rr_comments "${named:-0}")" "$RR_LINK"
assert_eq "[#2535/DSAUTH-1] the other person's issue gets no comment" "" "$(rr_comments 500)"

# ─── [#2535/DSFIND-1] a run before any Release PR reuses the open issue ────────
# Given: an earlier run opened the release's issue and failed before its Release PR existed
rr_new find; rr_seed_window
rr_prepare
num="$(rr_num)"
held_prs="$(jq 'length' "$RGF_STATE/prs.json")"
rr_new_run; printf '1.0.0.0\n' > "$RR_FIX/VERSION"; printf '# Changelog\n' > "$RR_FIX/CHANGELOG.md"
# When
rr_prepare; rc=$RR_RC
rr_open_pr
# Then
assert_contains_regex "[#2535/DSFIND-1] the earlier run left an issue" "$num" '^[0-9]+$'
assert_eq "[#2535/DSFIND-1] and no Release PR" "0" "$held_prs"
assert_eq "[#2535/DSFIND-1] the next run passes and opens no second issue" "0:1:1" "$rc:$(rr_creates):$(rgf_count "$REL_TITLE")"
assert_eq "[#2535/DSFIND-1] the new Release PR names the open issue" "1" "$(rr_names_issue "$num")"
# Given: only a closed issue of the name, and an open one whose title merely starts with it
rr_new findnot; rr_seed_window
rgf_seed 500 "$REL_TITLE" CLOSED "2026-07-06T10:00:00Z" "" github-actions
rgf_seed 501 "$REL_TITLE notes are wrong" OPEN "" "" github-actions
# When
rr_prepare; rr_open_pr
# Then
named="$(sed -n 's/^Release issue: #//p' <<< "$(rr_pr .body)")"
assert_contains_regex "[#2535/DSFIND-1] neither is reused: the PR names an issue" "$named" '^[0-9]+$'
assert_eq "[#2535/DSFIND-1] and it is a newly opened one" "1:new" \
    "$(rr_creates):$([[ "$named" != 500 && "$named" != 501 ]] && echo new || echo "$named")"

# Given: two open issues of the name that the release workflow opened
rr_new findtwo; rr_seed_window
rgf_seed 500 "$REL_TITLE" OPEN "" "" github-actions
rgf_seed 501 "$REL_TITLE" OPEN "" "" github-actions
# When
rr_prepare; rr_open_pr
# Then
assert_eq "[#2535/DSFIND-1] the newest of two is reused and none opened" "1:0:0" \
    "$(rr_names_issue 501):$(rr_names_issue 500):$(rr_creates)"
# ─── decision DSDECI-2: an unreadable listing opens nothing ───────────────────
# Given: the open issues cannot be listed
rr_new unlisted; rr_seed_window
# When
RGF_FAIL_OPEN_LIST=1 rr_prepare
# Then
assert_eq "(DSDECI-2) an unreadable listing opens nothing and preparing passes" "0:0" "$RR_RC:$(rr_creates)"
assert_contains "(DSDECI-2) the log says why no issue was opened" "$(rr_said)" "502"

# ─── [#2535/DSNOCP-1] an issue that cannot be opened does not fail preparing ──
# Given
rr_new nocp; rr_seed_window
# When
RGF_FAIL_ISSUE_CREATE=1 rr_prepare; rc=$RR_RC
rr_open_pr
# Then
assert_eq "[#2535/DSNOCP-1] preparing and the Release PR step pass" "0:0" "$rc:$RR_RC"
assert_eq "[#2535/DSNOCP-1] the Release PR is still opened, naming no issue" "Release v$REL_VER:0" \
    "$(rr_pr .title):$(grep -c '^Release issue:' <<< "$(rr_pr .body)" || true)"
assert_contains "[#2535/DSNOCP-1] the log says why no issue was opened" "$(rr_said)" "403"
# Given: a GitHub that does not answer the issue's creation in time
rr_new nocp-late; rr_seed_window
# When
RR_STALL="issue create" rr_prepare; rc=$RR_RC
late="$(rr_said)"
rr_open_pr
# Then
assert_eq "[#2535/DSNOCP-1] the creation was tried and hit its time limit" "yes" "$(rr_stalled)"
assert_eq "[#2535/DSNOCP-1] unanswered: preparing and the Release PR step pass" "0:0" "$rc:$RR_RC"
assert_contains_regex "[#2535/DSNOCP-1] the log says GitHub did not answer in time" "$late" "$RR_LATE"

# ─── [#2535/DSDRYI-1] a dry run gets no issue ─────────────────────────────────
# Given: the workflow started with dry_run
rr_new dry; rr_seed_window
# When: every step the release job runs with dry_run true
RR_DRY=true rr_dry_run
writes="$(rr_issue_writes)"; uses="$RR_USES"; rc=$RR_RC; ran="$RR_RAN"
# the same run of a job that does open issues, so the check below can fail
rr_new drybad; real="$RR_WF"; RR_WF="$TEST_TEMP_DIR/dry-writes.json"
jq -n '{jobs: {"open-release-pr": {steps: [{name: "a", run: "gh issue create --title red --body red"},
    {name: "b", run: "gh api repos/a/b/issues -f title=red || true"},
    {name: "c", run: "curl -d red https://api.github.example/repos/a/b/issues"},
    {name: "script", uses: "actions/github-script@v7", with: {script: "github.rest.issues.create()"}}]}}}' > "$RR_WF"
RR_DRY=true rr_dry_run; RR_WF="$real"
# Then
assert_contains "[#2535/DSDRYI-1] the job's dry-run pass was among the steps run" "$ran" "dry-run pass"
assert_eq "[#2535/DSDRYI-1] the dry run completes and opens no issue, by any step or action" "0:0:" "$rc:$writes:$uses"
assert_eq "[#2535/DSDRYI-1] an issue opened in any of those ways would be seen" "3:script " "$(rr_issue_writes):$RR_USES"

# ─── [#2535/DSNOTE-1] a release's own issue is never listed in the notes ──────
# Given: a closed release issue among the closed issues
rr_new note; rr_seed_window
# When
rr_prepare
# Then
notes="$(cat "$RR_FIX/CHANGELOG.md")"
assert_eq "[#2535/DSNOTE-1] the notes list the work and not the release issue" "1:1:0" \
    "$(rr_names "$notes" 101):$(rr_names "$notes" 102):$(rr_names "$notes" 104)"

# ─── [#2535/DSLIST-1] a later release's issue leaves release issues out ───────
# Given: an earlier release prepared and published (its issue closed by our own code), a
# hand-kept older one, and work whose title only starts like a release's
rr_new omit; rr_seed_window
rgf_seed 81 "zbuild v1.0.0.3 notes are wrong" CLOSED "2026-07-06T10:00:00Z"
rr_prepare; rr_open_pr; rr_merge; rr_by_hand
earlier="$(rr_num)"
state="$(rr_issue "${earlier:-0}" '.state')"
was_ver="$REL_VER"; was_title="$REL_TITLE"
REL_VER="1.0.1.6"; REL_TITLE="zbuild v${REL_VER}"; export ZBUILD_VERSION_ISSUES_SINCE="6"
rr_new_run; printf '1.0.0.0\n' > "$RR_FIX/VERSION"; printf '# Changelog\n' > "$RR_FIX/CHANGELOG.md"
# When
rr_prepare
# Then
body="$(body_of)"
assert_eq "[#2535/DSLIST-1] the earlier release's issue is there and closed" "CLOSED" "$state"
assert_eq "[#2535/DSLIST-1] the later issue does not name the earlier release's issue" "1:0" \
    "$(rgf_count "$REL_TITLE"):$(rr_names "$body" "${earlier:-0}")"
assert_eq "[#2535/DSLIST-1] nor an older one titled like a release" "1:0" "$(rgf_count "$REL_TITLE"):$(rr_names "$body" 104)"
assert_eq "[#2535/DSLIST-1] a title that only starts like a release's is listed" "1" "$(rr_names "$body" 81)"
# Cleanup
REL_VER="$was_ver"; REL_TITLE="$was_title"; export ZBUILD_VERSION_ISSUES_SINCE="5"

# ─── [#2535/DSEMPT-1] a release issue does not keep a week from being empty ───
# Given: nothing merged, and the only issue closed since the last release is a release's own
rr_new empt
rgf_seed 104 "zbuild v1.0.0.3" CLOSED "2026-07-06T10:00:00Z"
# When
_rr_exec bash scripts/release.sh --patch --skip-if-no-issues
# Then
assert_eq "[#2535/DSEMPT-1] the run passes and cuts no version" "0:1.0.0.0" "$RR_RC:$(cat "$RR_FIX/VERSION")"
assert_contains "[#2535/DSEMPT-1] the release is skipped" "$(rr_said)" "no issues closed since last release"
# Given: the only closed issue merely starts like a release title
rr_new near
rgf_seed 81 "zbuild v1.0.0.3 notes are wrong" CLOSED "2026-07-06T10:00:00Z"
# When
_rr_exec bash scripts/release.sh --patch --skip-if-no-issues
# Then
assert_eq "[#2535/DSEMPT-1] a title that only starts like a release's is work: not skipped" "0:0" \
    "$RR_RC:$(grep -c 'no issues closed since last release' <<< "$(rr_said)" || true)"

# Cleanup — everything lives under $TEST_TEMP_DIR.
cleanup_test_env
print_test_results
exit $((FAIL > 0))
