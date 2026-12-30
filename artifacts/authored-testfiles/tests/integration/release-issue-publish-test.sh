#!/usr/bin/env bash
# tests/integration/release-issue-publish-test.sh — publishing and a later failure
# on the release's own issue (ADR-048, #2535).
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

print_test_header "release.sh publish — the release's own issue (#2535)"
setup_test_env "release-issue-publish"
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
        export ZBUILD_GIT_CMD="$TEST_TEMP_DIR/bin/stub-ok" ZBUILD_GIT_TAG_CMD="$TEST_TEMP_DIR/bin/stub-ok"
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

# ─── [#2535/DSRCLS-1] a release that is not published keeps its issue open ────
# Given
rgf_install "$TEST_TEMP_DIR/rgf-clf"
_prepare || true
# When
rc_clf=0; RGF_FAIL_RELEASE_CREATE=1 _pub_run || rc_clf=$?
# Then
assert_eq "[#2535/DSRCLS-1] publish fails when gh release create fails" "1" "$(( rc_clf != 0 ))"
assert_eq "[#2535/DSRCLS-1] the issue is still open" "OPEN" "$(rgf_field "$REL_TITLE" .state)"

# ─── an issue that cannot be closed still publishes, warned (step DSSTEP-6) ──
# Given: the release's issue is open and GitHub refuses to close it
rgf_install "$TEST_TEMP_DIR/rgf-clsf"
_prepare || true
assert_eq "prepare left the release's issue open" "1:OPEN" "$(rgf_count "$REL_TITLE"):$(rgf_field "$REL_TITLE" .state)"
# When
rc_clsf=0; RGF_FAIL_CLOSE=1 _pub_run || rc_clsf=$?
# Then
assert_eq "publishing succeeds though the close is refused" "0:1" "$rc_clsf:$(jq 'length' "$RGF_STATE/releases.json")"
assert_contains_regex "the run warns that the release issue could not be closed" \
    "$(_said)" "(could not|cannot|failed to) close (the )?release('s)? issue"
assert_contains "and the warning gives GitHub's reason" "$(_said)" "403"

# ─── [#2535/DSSRFR-1] a failed issue search still publishes, and is said ──────
# Given: GitHub can create the release, but the search for its issue fails
rgf_install "$TEST_TEMP_DIR/rgf-clss"
# When
rc_clss=0; RGF_FAIL_SEARCH=1 _pub_run || rc_clss=$?
# Then
clss_log="$(cat "$RUN_OUT" "$RUN_ERR" | tr '[:upper:]' '[:lower:]')"
assert_eq "[#2535/DSSRFR-1] publishing succeeds" "0:1" "$rc_clss:$(jq 'length' "$RGF_STATE/releases.json")"
assert_contains_regex "[#2535/DSSRFR-1] the run says the issue search failed" "$clss_log" \
    "(issue.*(search|look ?up|listing).*fail|could not (search|look|list|find).*issue)"
assert_contains "[#2535/DSSRFR-1] and gives GitHub's reason" "$clss_log" "502"
assert_eq "[#2535/DSSRFR-1] no issue is opened" "0:0" "$(rgf_count "$REL_TITLE"):$(_creates)"

# ─── publishing closes an issue of the title someone else opened ─
# Given: the only issue with the title is open and unassigned
rgf_install "$TEST_TEMP_DIR/rgf-posc"
rgf_seed 500 "$REL_TITLE" OPEN ""
# When
rc_posc=0; _pub_run || rc_posc=$?
# Then
assert_eq "publish exits 0 and that issue is closed" "0:CLOSED" "$rc_posc:$(rgf_field "$REL_TITLE" .state)"

# ─── [#2535/DSCLAR-1] publishing holds the claim while it writes ──────────────
# Given: no run holds the claim on the release's issue
rgf_install "$TEST_TEMP_DIR/rgf-clar"
_prepare || true
n_clar="$(rgf_field "$REL_TITLE" .number)"
: > "$RGF_STATE/writes.log"
# When
rc_clar=0; _pub_run || rc_clar=$?
# Then
clar_writes="$(rgf_writes)"
assert_eq "[#2535/DSCLAR-1] publish exits 0 and writes on the issue" "0:1" "$rc_clar:$(( $(grep -c . <<< "$clar_writes" || true) > 0 ))"
assert_eq "[#2535/DSCLAR-1] the issue carries the claim at every write" "0" "$(grep -c 'claimed=no' <<< "$clar_writes" || true)"
assert_eq "[#2535/DSCLAR-1] the claim is gone afterwards" "no" "$(rgf_claimed "${n_clar}")"

# ─── [#2535/DSCLAP-1] publishing does not write on a claimed issue ────────────
# Given: another run holds the claim on the release's issue
rgf_install "$TEST_TEMP_DIR/rgf-clap"
_prepare || true
n_clap="$(rgf_field "$REL_TITLE" .number)"
rgf_claim_other "$n_clap" || true
# When
rc_clap=0; _pub_run || rc_clap=$?
# Then
assert_eq "[#2535/DSCLAP-1] the release is published" "0:1" "$rc_clap:$(jq 'length' "$RGF_STATE/releases.json")"
assert_eq "[#2535/DSCLAP-1] no comment is added and the issue stays open" "OPEN:0" \
    "$(rgf_field "$REL_TITLE" '"\(.state):\(.comments | length)"')"
assert_contains_regex "[#2535/DSCLAP-1] the output says another run holds the claim" "$(_said)" "$CLAIMED_SAID"
assert_eq "[#2535/DSCLAP-1] and the other run keeps its claim" "yes" "$(rgf_claimed "$n_clap")"

# ─── [#2535/DSNOLP-1] publishing creates no lock besides the release lock ─────
# Given: the release was prepared
rgf_install "$TEST_TEMP_DIR/rgf-nolp"
_prepare || true
: > "$RGF_STATE/ref-creates.log"
# When
rc_nolp=0; _pub_run || rc_nolp=$?
# Then
assert_eq "[#2535/DSNOLP-1] publish exits 0" "0" "$rc_nolp"
assert_eq "[#2535/DSNOLP-1] the only lock ref it creates, if any, is the release lock" "" "$(rgf_extra_locks)"

# ─── [#2535/DSRFRP-1] a later failure comments on the issue prepare opened ────
# Given: release.sh prepared the release in a job (GITHUB_ENV set); an older issue of the same
# title then appears, which a lookup by title would pick over the one prepare opened
rgf_install "$TEST_TEMP_DIR/rgf-fak"
_seed_closed_window
FAK_ENV="$TEST_TEMP_DIR/fak-github-env"
: > "$FAK_ENV"
rc_fak_prep=0; GITHUB_ENV="$FAK_ENV" _prepare || rc_fak_prep=$?
fak_n="$(rgf_field "$REL_TITLE" .number)"
rgf_seed 50 "$REL_TITLE" OPEN ""
# When: a later step of the job fails and reports, with what prepare put in GITHUB_ENV
rc_fak=0
(
    cd "$REPO_ROOT"
    unset NO_GITHUB
    while IFS= read -r _kv; do [[ "$_kv" == *=* ]] && export "${_kv?}"; done < "$FAK_ENV"
    export ZBUILD_REPO_ROOT="$REPO_ROOT" ZBUILD_GH_CMD="$TEST_TEMP_DIR/bin/gh"
    export ZBUILD_RELEASE_VERSION_FILE="$P_VER"
    export GITHUB_SERVER_URL="https://github.example" GITHUB_REPOSITORY="ezigus/zBuild" GITHUB_RUN_ID="4242"
    bash "$REPO_ROOT/scripts/release-report-failure.sh" publish
) > "$RUN_OUT" 2> "$RUN_ERR" || rc_fak=$?
# Then
assert_eq "[#2535/DSRFRP-1] prepare and the report exit 0" "0:0" "$rc_fak_prep:$rc_fak"
# _on <number> — that issue's comments
_on() { jq -r --argjson n "$1" '.[] | select(.number == $n) | .comments[].body' "$RGF_STATE/issues.json"; }
assert_contains "[#2535/DSRFRP-1] the comment is on the issue prepare opened" "$(_on "${fak_n:-0}")" "https://github.example/ezigus/zBuild/actions/runs/4242"
assert_contains "[#2535/DSRFRP-1] the comment names the failed job" "$(_on "${fak_n:-0}")" "publish"
assert_eq "[#2535/DSRFRP-1] the older issue of the title is not written" "" "$(_on 50)"
assert_eq "[#2535/DSRFRP-1] no further issue is opened" "2" "$(rgf_count "$REL_TITLE")"

# Cleanup — the fake and sandboxes live under $TEST_TEMP_DIR; nothing outside it changed.
cleanup_test_env
print_test_results
exit $((FAIL > 0))
