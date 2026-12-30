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
REL_TITLE="zbuild v${REL_VER}"   # the name publishing gives the GitHub Release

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
        export ZBUILD_REPO_ROOT="$repo" ZBUILD_RELEASE_LOCK_HELD="${RUN_LOCK_HELD-1}" NO_GITHUB=
        export ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins"
        export ZBUILD_GH_CMD="$TEST_TEMP_DIR/bin/gh" ZBUILD_GH_RELEASE_CMD="$TEST_TEMP_DIR/bin/gh"
        export ZBUILD_GIT_CMD="${RUN_GIT_CMD:-$TEST_TEMP_DIR/bin/stub-ok}" ZBUILD_GIT_TAG_CMD="$TEST_TEMP_DIR/bin/stub-ok"
        export ZBUILD_DOC_PUBLISH_CMD="$TEST_TEMP_DIR/bin/stub-ok"
        export ZBUILD_RELEASE_VERSION_FILE="${RUN_VERSION_FILE:-$P_VER}" ZBUILD_RELEASE_CHANGELOG="${RUN_CHANGELOG:-$P_CL}"
        export ZBUILD_RELEASE_OUTDIR="$TEST_TEMP_DIR/out"
        bash "$REPO_ROOT/scripts/release.sh" "$@"
    ) > "$RUN_OUT" 2> "$RUN_ERR"
}
# _prepare — a prepare from an empty changelog
_prepare() { printf '# Changelog\n' > "$P_CL"; _rel_run "$REPO_ROOT"; }
_creates() { grep -c '^issue create' <<< "$(rgf_calls)" || true; }
_assignees() { rgf_field "$1" '[.assignees[]?.login] | join(",")'; }
_said() { cat "$RUN_OUT" "$RUN_ERR" | tr '[:upper:]' '[:lower:]'; }
# _mentions <body> <login> — lines where GitHub would read @login as a mention
_mentions() {
    local seen; seen="$(jq -Rrs 'gsub("`[^`\n]*`"; "")' <<< "$1")"
    grep -cE "(^|[^A-Za-z0-9_])@$2([^A-Za-z0-9-]|\$)" <<< "$seen" || true
}
CLAIMED_SAID='((another|other) run[^.]*(claim|hold|working)|claimed by (another|other)|is held by)'
_lower_err() { tr '[:upper:]' '[:lower:]' < "$RUN_ERR"; }
# _lookup_failed_lines <text> — how many lines say the lookup of the release's issue failed: one line that
# names the release's issue, a lookup and its failure.
_lookup_failed_lines() {
    local hit
    hit="$(grep -E "(release issue|release's issue|release v[0-9])" <<< "$1" || true)"
    hit="$(grep -E "(search|look(ed|ing)?[ -]?up|list|find)" <<< "$hit" || true)"
    grep -cE "(fail|could not|couldn't|cannot|can't|unable)" <<< "$hit" || true
}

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

# ─── [#2535/DSNTFY-1] the maintainer is mentioned, never assigned ─────────────
# Given: the release has no issue yet
rgf_install "$TEST_TEMP_DIR/rgf-ntfy"
# When
_prepare || true
# Then
assert_eq "[#2535/DSNTFY-1] its body @mentions the maintainer" "1" \
    "$(( $(_mentions "$(rgf_field "$REL_TITLE" '.body // ""')" "$MAINT") > 0 ))"
assert_eq "[#2535/DSNTFY-1] the one issue has no assignee" "1:" "$(rgf_count "$REL_TITLE"):$(_assignees "$REL_TITLE")"

# A released repository of its own, for the cases its .zbuild/config.yaml decides
_fixture_repo() {
    mkdir -p "$1/docs/wiki" "$1/.zbuild"
    printf '1.0.0.0\n' > "$1/VERSION"
    printf '# Changelog\n' > "$1/CHANGELOG.md"
    printf '# Fixture\n\nThis is a small project for anyone checking who a release tells.\n' > "$1/README.md"
}
# _prepare_in <repo> — prepare that repository with no owner preset: gh names it
_prepare_in() (
    unset ZBUILD_RELEASE_REPO
    export RGF_SLUG="octo-org/widgets" GITHUB_REPOSITORY="octo-org/widgets"
    printf '# Changelog\n' > "$P_CL"
    _rel_run "$1"
)

# ─── [#2535/DSNTCF-1] the maintainer named in config is the one mentioned ──────
# Given: the repository's config names a maintainer who is not its owner
CF="$TEST_TEMP_DIR/cf-repo"; _fixture_repo "$CF"
printf 'release:\n  maintainer: hubot-jane\n' > "$CF/.zbuild/config.yaml"
rgf_install "$TEST_TEMP_DIR/rgf-ntcf"
# When
rc_cf=0; _prepare_in "$CF" || rc_cf=$?
# Then
cf_body="$(rgf_field "$REL_TITLE" '.body // ""')"
assert_eq "[#2535/DSNTCF-1] prepare exits 0 and opens the issue" "0:1" "$rc_cf:$(rgf_count "$REL_TITLE")"
assert_eq "[#2535/DSNTCF-1] its body @mentions the configured user" "1" "$(( $(_mentions "$cf_body" hubot-jane) > 0 ))"
assert_eq "[#2535/DSNTCF-1] and not the owner instead" "0" "$(_mentions "$cf_body" octo-org)"

# ─── [#2535/DSNTFD-1] with no maintainer in config the owner is mentioned ──────
# Given: one repository with no config file, one whose config names no maintainer
NC="$TEST_TEMP_DIR/nc-repo"; _fixture_repo "$NC"
NK="$TEST_TEMP_DIR/nk-repo"; _fixture_repo "$NK"
printf 'test:\n  build: ""\n' > "$NK/.zbuild/config.yaml"
for r in "$NC" "$NK"; do
    rgf_install "$TEST_TEMP_DIR/rgf-ntfd-${r##*/}"
    # When
    rc_nc=0; _prepare_in "$r" || rc_nc=$?
    # Then
    nc_body="$(rgf_field "$REL_TITLE" '.body // ""')"
    assert_eq "[#2535/DSNTFD-1] ${r##*/}: the issue's body @mentions the repository's owner" "0:1" \
        "$rc_nc:$(( $(_mentions "$nc_body" octo-org) > 0 ))"
done

# ─── [#2535/DSRLST-1] the issue lists each issue closed since the last release ───
# Given: issues closed after the last release, two before it, one open
rgf_install "$TEST_TEMP_DIR/rgf-lst"
_seed_closed_window
# When
rc_lst=0; _prepare || rc_lst=$?
# Then
assert_eq "[#2535/DSRLST-1] prepare exits 0" "0" "$rc_lst"
lst_body="$(rgf_field "$REL_TITLE" .body)"
for n in 101 102 103; do
    assert_eq "[#2535/DSRLST-1] its body names closed issue #${n}" "1" \
        "$(( $(grep -cE "(#|/issues/)${n}([^0-9]|\$)" <<< "$lst_body" || true) > 0 ))"
done
for n in 90 91 92; do
    other="$(jq -r --argjson n "$n" '.[] | select(.number == $n) | .title' "$RGF_STATE/issues.json")"
    assert_eq "[#2535/DSRLST-1] it does not name #${n} (closed before, or open)" "0" \
        "$(grep -cE "(#|/issues/)${n}([^0-9]|\$)" <<< "$lst_body" || true)"
    assert_eq "[#2535/DSRLST-1] nor hold #${n}'s title" "0" "$(grep -cF -- "${other:?no seeded issue}" <<< "$lst_body" || true)"
done

# ─── [#2535/DSRLST-1] a list too long for GitHub still names every issue ──────
# Given: 300 issues closed since the last release, numbers and titles past 65536 characters
rgf_install "$TEST_TEMP_DIR/rgf-long"
jq -c '[range(300; 600) | {number: ., title: ("add " + ("x" * 240) + " " + tostring), body: "", state: "CLOSED",
    closedAt: "2026-07-05T10:00:00Z", labels: [], comments: [], assignees: []}]' <<< 'null' > "$RGF_STATE/issues.json"
long_total="$(jq '[.[] | (.title | length)] | add' "$RGF_STATE/issues.json")"
# When
rc_long=0; _prepare || rc_long=$?
# Then
assert_eq "[#2535/DSRLST-1] the titles alone pass GitHub's limit" "1" "$(( long_total > 65536 ))"
assert_eq "[#2535/DSRLST-1] prepare exits 0 and the issue is opened" "0:1" "$rc_long:$(rgf_count "$REL_TITLE")"
missing="$(rgf_field "$REL_TITLE" '.body // ""' | jq -Rrs '[scan("#([0-9]+)") | .[0] | tonumber] as $got | [range(300; 600)] - $got | length')"
assert_eq "[#2535/DSRLST-1] the body names every closed issue by number" "0" "$missing"

# ─── a listed title mentions nobody ──────────────────────────────────────────
# The plan's maintainer decision (only the maintainer is mentioned), ADR-048 §3.
# Given: closed issues whose titles spell an @mention plainly and as character references
rgf_install "$TEST_TEMP_DIR/rgf-ment"
rgf_seed 201 "thank @octo-user for the report" CLOSED "2026-07-05T10:00:00Z"
rgf_seed 202 "decimal &#64;dec-user" CLOSED "2026-07-05T10:00:00Z"
rgf_seed 203 "hex &#x40;hex-user" CLOSED "2026-07-05T10:00:00Z"
rgf_seed 204 "named &commat;named-user" CLOSED "2026-07-05T10:00:00Z"
# When
rc_ment=0; _prepare || rc_ment=$?
# Then
ment_body="$(rgf_field "$REL_TITLE" '.body // ""')"
assert_eq "prepare exits 0 with such titles" "0" "$rc_ment"
for n in 201 202 203 204; do
    assert_eq "the body lists #${n}" "1" "$(( $(grep -cE "#${n}([^0-9]|\$)" <<< "$ment_body" || true) > 0 ))"
done
assert_eq "a plain @name in a title mentions nobody" "0" "$(_mentions "$ment_body" octo-user)"
ment_seen="$(jq -Rrs 'gsub("`[^`\n]*`"; "")' <<< "$ment_body")"   # a code span shows a reference as typed
for ref in '&#64;dec-user' '&#x40;hex-user' '&commat;named-user'; do
    assert_eq "the reference ${ref} is not left to render as a mention" "0" \
        "$(grep -cF -- "$ref" <<< "$ment_seen" || true)"
done

# ─── a configured maintainer that is no login opens no issue ─────────────────
# The plan's maintainer decision, ADR-048 §3.
# Given: the config names something GitHub could not have as a login
BL="$TEST_TEMP_DIR/bl-repo"; _fixture_repo "$BL"
printf 'release:\n  maintainer: "jane doe, @all"\n' > "$BL/.zbuild/config.yaml"
rgf_install "$TEST_TEMP_DIR/rgf-badlogin"
# When
_prepare_in "$BL" || true
# Then
assert_eq "no issue is opened for a maintainer that is no login" "0:0" "$(rgf_count "$REL_TITLE"):$(_creates)"
assert_contains "and the run says the maintainer is why" "$(_said)" "maintainer"

# ─── an owner gh cannot name opens no issue ──────────────────────────────────
# The plan's maintainer decision, ADR-048 §3.
# Given: no maintainer in config, no owner preset, and gh cannot say who owns the repository
rgf_install "$TEST_TEMP_DIR/rgf-noowner"
# When
RGF_FAIL_REPO_VIEW=1 _prepare_in "$NC" || true
# Then
assert_eq "no issue is opened when the owner cannot be named" "0:0" "$(rgf_count "$REL_TITLE"):$(_creates)"
assert_contains_regex "and the run says nobody could be named" "$(_said)" "(maintainer|owner)"

# ─── [#2535/DSRRRN-1] a rerun of the same release reuses its issue ────────────
# Given: the first prepare opened the issue, and more than 1000 newer issues followed
rgf_install "$TEST_TEMP_DIR/rgf-rrn"
_seed_closed_window
rc_first=0; _prepare || rc_first=$?
jq -c '. + [range(3000; 4001) | {number: ., title: ("later work " + tostring), body: "", state: "OPEN", closedAt: null,
    labels: [], comments: [], assignees: []}]' "$RGF_STATE/issues.json" > "$RGF_STATE/issues.next" \
    && mv "$RGF_STATE/issues.next" "$RGF_STATE/issues.json"
# When
rc_again=0; _prepare || rc_again=$?
# Then
assert_eq "[#2535/DSRRRN-1] both runs exit 0" "0:0" "$rc_first:$rc_again"
assert_eq "[#2535/DSRRRN-1] exactly one issue has the title" "1" "$(rgf_count "$REL_TITLE")"
assert_eq "[#2535/DSRRRN-1] it was created once across both runs" "1" "$(_creates)"

# ─── [#2535/DSRRRN-1] a rerun right after opening, search not showing it yet ──
# Given: the issue was just opened, search lags, and no number is handed on
rgf_install "$TEST_TEMP_DIR/rgf-lagr"
_seed_closed_window
RGF_SEARCH_LAG=1 _prepare || true
# When
rc_lagr=0; RGF_SEARCH_LAG=1 _prepare || rc_lagr=$?
# Then
assert_eq "[#2535/DSRRRN-1] the second run exits 0 and there is still one issue with the title" "0:1" \
    "$rc_lagr:$(rgf_count "$REL_TITLE")"

# ─── [#2535/DSFIND-1] a closed issue of the title, anyone's, is the release's ──
# Given: a closed, unassigned issue with the release's title, opened by someone else
rgf_install "$TEST_TEMP_DIR/rgf-find"
_seed_closed_window
rgf_seed 500 "$REL_TITLE" CLOSED "2026-01-05T00:00:00Z"
# When
rc_find=0; _prepare || rc_find=$?
find_creates="$(_creates)"
# Then
assert_eq "[#2535/DSFIND-1] prepare exits 0 and opens no other issue" "0:1:0" "$rc_find:$(rgf_count "$REL_TITLE"):$find_creates"

# ─── [#2535/DSFIND-1] later writes for the release go to that issue ───────────
# Given: the same, the release prepared
# When
rc_findp=0
printf '%s\n' "$REL_VER" > "$TEST_TEMP_DIR/find-VERSION"
cp "$REPO_ROOT/CHANGELOG.md" "$TEST_TEMP_DIR/find-CHANGELOG.md"
mkdir -p "$TEST_TEMP_DIR/findrepo"; printf 'fixture\n' > "$TEST_TEMP_DIR/findrepo/README.md"
RUN_VERSION_FILE="$TEST_TEMP_DIR/find-VERSION" RUN_CHANGELOG="$TEST_TEMP_DIR/find-CHANGELOG.md" \
    ZBUILD_RELEASE_PAYLOAD="README.md" _rel_run "$TEST_TEMP_DIR/findrepo" --force --merged || rc_findp=$?
# Then
assert_contains "[#2535/DSFIND-1] the release link is written on that issue" "$(rgf_comments "$REL_TITLE")" \
    "$(jq -r '.[0].url // "no release"' "$RGF_STATE/releases.json")"

# ─── [#2535/DSFIND-1] a title that only starts like it is not the release's ────
# Given: the only near issue has a longer title
rgf_install "$TEST_TEMP_DIR/rgf-findn"
rgf_seed 501 "$REL_TITLE notes are wrong" OPEN ""
# When
_prepare || true
# Then
assert_eq "[#2535/DSFIND-1] the release opens its own issue" "1" "$(rgf_count "$REL_TITLE")"

# ─── the title alone decides, whoever opened it ──────────────
# Given: an unassigned open issue titled as the upcoming release
rgf_install "$TEST_TEMP_DIR/rgf-pose"
_seed_closed_window
rgf_seed 500 "$REL_TITLE" OPEN ""
# When
rc_pose=0; _prepare || rc_pose=$?
# Then
assert_eq "prepare exits 0 and opens no second issue" "0:1:0" "$rc_pose:$(rgf_count "$REL_TITLE"):$(_creates)"

# ─── [#2535/DSBODY-1] preparing writes the body of an issue someone else opened ─
# Given: an issue of the release's name opened by someone else, mentioning nobody, listing nothing
rgf_install "$TEST_TEMP_DIR/rgf-body"
_seed_closed_window
rgf_seed 500 "$REL_TITLE" OPEN ""
# When
rc_body=0; _prepare || rc_body=$?
# Then
body_now="$(rgf_field "$REL_TITLE" '.body // ""')"
assert_eq "[#2535/DSBODY-1] its body mentions the maintainer" "0:1" "$rc_body:$(( $(_mentions "$body_now" "$MAINT") > 0 ))"
for n in 101 102 103; do
    assert_eq "[#2535/DSBODY-1] and lists closed issue #${n}" "1" \
        "$(( $(grep -cE "#${n}([^0-9]|\$)" <<< "$body_now" || true) > 0 ))"
done
assert_eq "[#2535/DSBODY-1] no second issue is opened and nobody is assigned" "1:0:" \
    "$(rgf_count "$REL_TITLE"):$(_creates):$(_assignees "$REL_TITLE")"

# ─── [#2535/DSBODF-1] a body that cannot be written is said, and goes on ──────
# Given: another run holds the claim on an existing issue of the release's name
rgf_install "$TEST_TEMP_DIR/rgf-bodf"
_seed_closed_window
rgf_seed 500 "$REL_TITLE" OPEN ""
rgf_claim_other 500 || true
rm -f "$P_VER"
# When
rc_bodf=0; _prepare || rc_bodf=$?
# Then
assert_contains_regex "[#2535/DSBODF-1] the run says why nothing was written on the issue" "$(_said)" "$CLAIMED_SAID"
assert_eq "[#2535/DSBODF-1] the body is unchanged" "" "$(rgf_field "$REL_TITLE" '.body')"
assert_eq "[#2535/DSBODF-1] and the release is prepared" "0:$REL_VER" "$rc_bodf:$(cat "$P_VER" 2>/dev/null || true)"

# ─── preparing holds no other lock while it opens the issue ──
# Given: the fake records the lock refs held inside `issue create`
rgf_install "$TEST_TEMP_DIR/rgf-race"
printf 'cp "$RGF_STATE/refs" "$RGF_STATE/held"\n' > "$TEST_TEMP_DIR/race-hook.sh"
# When
rc_race=0; RGF_ON_CREATE="$TEST_TEMP_DIR/race-hook.sh" _prepare || rc_race=$?
# Then
assert_eq "prepare exits 0 and the issue was created" "0:yes" \
    "$rc_race:$([[ -f "$RGF_STATE/held" ]] && echo yes || echo no)"
assert_eq "no lock besides the release lock was held" "" \
    "$(grep -vxF 'refs/zbuild/release-lock' "$RGF_STATE/held" 2>/dev/null || true)"

# ─── [#2535/DSNOLK-1] preparing creates no lock besides the release lock ──────
# Given: no issue yet
rgf_install "$TEST_TEMP_DIR/rgf-nolk"
_seed_closed_window
# When
rc_nolk=0; _prepare || rc_nolk=$?
# Then
assert_eq "[#2535/DSNOLK-1] prepare exits 0" "0" "$rc_nolk"
assert_eq "[#2535/DSNOLK-1] the only lock ref it creates, if any, is the release lock" "" "$(rgf_extra_locks)"

# ─── [#2535/DSOUTW-1] outside the release workflow no issue is opened ─────────
# Given: the release has no issue, and the workflow's mark is not set
rgf_install "$TEST_TEMP_DIR/rgf-outw"
_seed_closed_window
rm -f "$P_VER"
# When
rc_outw=0; RUN_LOCK_HELD="" _prepare || rc_outw=$?
# Then
assert_eq "[#2535/DSOUTW-1] the preparation outside the workflow completes" "0:$REL_VER" \
    "$rc_outw:$(cat "$P_VER" 2>/dev/null || true)"
assert_eq "[#2535/DSOUTW-1] no issue is opened" "0:0" "$(rgf_count "$REL_TITLE"):$(_creates)"

# ─── [#2535/DSOUTW-1] --ship outside the release workflow opens no issue either ─
# Given: the release has no issue and the workflow's mark is not set; a clean tree on main, checks that pass
OW="$TEST_TEMP_DIR/outw-repo"; _fixture_repo "$OW"
rgf_install "$TEST_TEMP_DIR/rgf-outw-ship"
_seed_closed_window
printf '# Changelog\n' > "$P_CL"; rm -f "$P_VER"
mock_binary "main-git" 'if [[ "$*" == "rev-parse --abbrev-ref HEAD" ]]; then echo main; fi; exit 0'
mock_binary "pr-gh" 'if [[ "${1:-} ${2:-}" == "pr create" ]]; then echo "https://github.com/ezigus/zBuild/pull/999"; fi; exit 0'
# When
rc_ship=0
RUN_LOCK_HELD="" RUN_GIT_CMD="$TEST_TEMP_DIR/bin/main-git" ZBUILD_GH_PR_CMD="$TEST_TEMP_DIR/bin/pr-gh" \
    ZBUILD_RELEASE_PAYLOAD="README.md" _rel_run "$OW" --ship --yes || rc_ship=$?
# Then
assert_eq "[#2535/DSOUTW-1] --ship outside the workflow completes and publishes its release" "0:1" \
    "$rc_ship:$(jq --arg t "v$REL_VER" '[.[] | select(.tagName == $t)] | length' "$RGF_STATE/releases.json")"
assert_eq "[#2535/DSOUTW-1] --ship opens no issue" "0:0" "$(rgf_count "$REL_TITLE"):$(_creates)"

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
# Given: the last release's own issue, opened by release.sh and closed
rgf_install "$TEST_TEMP_DIR/rgf-nown"
title="zbuild v1.0.1.4"
ZBUILD_VERSION_ISSUES_SINCE=4 _prepare || true
rgf_close "$title" "2026-07-05T10:00:00Z" || true
# When
rc_nown=0; _skip_run || rc_nown=$?
# Then
assert_eq "[#2535/DSNOWN-1] '${title}': the last release has its own issue" "1" "$(rgf_count "$title")"
assert_eq "[#2535/DSNOWN-1] '${title}' alone: the run exits 0" "0" "$rc_nown"
assert_contains "[#2535/DSNOWN-1] '${title}' alone: the release is skipped" "$(cat "$RUN_OUT" "$RUN_ERR")" "no issues closed since last release"
assert_eq "[#2535/DSNOWN-1] '${title}' alone: no VERSION is written" "absent" "$([[ -e "$NOWN_VER" ]] && echo written || echo absent)"
# Given: the only closed issue merely starts like a release title
rgf_install "$TEST_TEMP_DIR/rgf-nown-near"
rgf_seed 81 "zbuild v1.0.1.4 notes are wrong" CLOSED "2026-07-05T10:00:00Z" "$MAINT"
# When
rc_near=0; _skip_run || rc_near=$?
# Then
assert_eq "[#2535/DSNOWN-1] a title that only starts like a release's is work: not skipped" "0:written" \
    "$rc_near:$([[ -e "$NOWN_VER" ]] && echo written || echo absent)"

# ─── [#2535/DSNLIS-1] an earlier release's own issue is not listed as work ─────
# Given: the previous release's issue, opened by release.sh, closed after its tag, beside real work
rgf_install "$TEST_TEMP_DIR/rgf-nlis"
ZBUILD_VERSION_ISSUES_SINCE=4 _prepare || true
prev="zbuild v1.0.1.4"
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
    "$(grep -cE "#${prev_n}([^0-9]|\$)|zbuild v1\.0\.1\.4" <<< "$nlis_body" || true)"
assert_eq "[#2535/DSNLIS-1] nor do the notes" "0" "$(grep -cE "issues/${prev_n}\)|zbuild v1\.0\.1\.4" <<< "$nlis_notes" || true)"

# ─── an unassigned issue titled like a release is not work ─
# Given: an unassigned issue titled exactly like a release, and real work, closed since the last release
rgf_install "$TEST_TEMP_DIR/rgf-posn"
rgf_seed 82 "zbuild v0.9.0.1" CLOSED "2026-07-05T10:00:00Z"
rgf_seed 83 "real work" CLOSED "2026-07-05T10:00:00Z"
# When
rc_posn=0; _prepare || rc_posn=$?
# Then
assert_eq "prepare exits 0" "0" "$rc_posn"
assert_contains "the release notes name the real work" "$(cat "$P_CL")" "issues/83)"
assert_eq "and not the release-titled issue" "0" "$(grep -cF -- "issues/82)" "$P_CL" || true)"

# ─── [#2535/DSSRFR-1] a failed lookup opens no issue and says why ─────────────
# Given: GitHub refuses to list issues
rgf_install "$TEST_TEMP_DIR/rgf-srf"
_seed_closed_window
# When
RGF_FAIL_SEARCH=1 _prepare || true
# Then
assert_eq "[#2535/DSSRFR-1] one line says the lookup of the release's issue failed" "1" \
    "$(( $(_lookup_failed_lines "$(_lower_err)") > 0 ))"
assert_contains "[#2535/DSSRFR-1] and says why, with GitHub's reason" "$(_lower_err)" "502"
assert_eq "[#2535/DSSRFR-1] no issue is opened" "0:0" "$(rgf_count "$REL_TITLE"):$(_creates)"

# ─── [#2535/DSSRFR-1] a long list of near titles is not a failed lookup ───────
for near in 999 1000; do
    # Given: $near issues with near titles, none with the exact title
    rgf_install "$TEST_TEMP_DIR/rgf-srf-$near"
    rgf_seed_near "$near" "$REL_TITLE"
    # When
    rc_lim=0; _prepare || rc_lim=$?
    # Then
    assert_eq "[#2535/DSSRFR-1] $near results: prepare exits 0 and opens the issue" "0:1" "$rc_lim:$(rgf_count "$REL_TITLE")"
done

# Cleanup — the fake and sandboxes live under $TEST_TEMP_DIR; nothing outside it changed.
cleanup_test_env
print_test_results
exit $((FAIL > 0))
