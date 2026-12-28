#!/usr/bin/env bash
# tests/integration/release-sh-scheduled-test.sh
# Behavioral coverage for the scheduled-release additions (REL-F #1357):
#   --skip-if-no-issues flag in release.sh and the scheduled workflow yml.
#
# SPEC-1: --skip-if-no-issues exits rc=0 when D=0 (no closed issues)
# SPEC-2: --skip-if-no-issues prints a structured skip notice when D=0
# SPEC-3: --skip-if-no-issues does NOT skip when D>0
# SPEC-4: --dry-run + --skip-if-no-issues with D=0: skip wins (exits 0, no planned-version output)
# SPEC-5: --dry-run + --skip-if-no-issues with D>0: dry-run executes (prints planned version)
# SPEC-6: --skip-if-no-issues with D>0 does NOT print the skip notice
# SPEC-7: scheduled workflow yml exists with a schedule cron trigger (Monday default)
# SPEC-8: scheduled workflow yml contains the fork guard for ezigus/zBuild
# SPEC-9:  cron converges on the shared flow — calls release.yml (#1491, #1602)
# SPEC-10: cron no longer cuts a release directly (no release.sh call) (#1491)
# SPEC-11: the call passes skip_if_no_issues + auto_merge (#1491)
# SPEC-12: release.yml accepts 'patch' cadence + a skip_if_no_issues input (#1491)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "release.sh --skip-if-no-issues + scheduled workflow (REL-F #1357)"
setup_test_env "release-sh-scheduled"
unset GITHUB_ENV ZBUILD_RELEASE_ISSUE   # a CI job's own: no run here may append to it or use it

# ─── Shared env seams ─────────────────────────────────────────────────────────
export ZBUILD_RELEASE_REPO="ezigus/zBuild"
export ZBUILD_VERSION_ANCHOR="1.0"
export ZBUILD_VERSION_RELEASE_COUNT="1"
export ZBUILD_VERSION_ISSUES_SINCE="5"  # D too: how it is counted is release-version-count-test.sh
export ZBUILD_RELEASE_SINCE="2026-07-04T00:00:00Z"
export ZBUILD_RELEASE_LAST_TAG="v1.0.0"
# Suppress noisy stderr from the DOC-F dry-run preview added by #1466.
export ZBUILD_WIKI_REMOTE="https://example.com/fake.wiki.git"

# ─── Mock fixtures ────────────────────────────────────────────────────────────
EMPTY_ISSUES_JSON="$TEST_TEMP_DIR/empty-issues.json"
printf '[]' > "$EMPTY_ISSUES_JSON"

HAS_ISSUES_JSON="$TEST_TEMP_DIR/has-issues.json"
cat > "$HAS_ISSUES_JSON" <<'EOF'
[
  {"number":101,"title":"add scheduled release workflow","labels":[{"name":"enhancement"}],"closedAt":"2026-07-05T10:00:00Z"},
  {"number":102,"title":"add --skip-if-no-issues flag","labels":[{"name":"enhancement"}],"closedAt":"2026-07-06T10:00:00Z"},
  {"number":103,"title":"write REL-F integration tests","labels":[{"name":"testing"}],"closedAt":"2026-07-07T10:00:00Z"}
]
EOF

EMPTY_PRS_JSON="$TEST_TEMP_DIR/empty-prs.json"
printf '[]' > "$EMPTY_PRS_JSON"

# Build a gh mock that can serve either issue fixture via MOCK_ISSUE_LIST_JSON.
# The fixture path is baked at mock-creation time using the env at that point.
mock_binary "gh" '
GH_CALLS_LOG="'"$TEST_TEMP_DIR"'/gh-calls.log"
echo "gh $*" >> "$GH_CALLS_LOG"

jq_filter=""
for ((i=1; i<=$#; i++)); do
    if [[ "${!i}" == "--jq" ]]; then j=$((i+1)); jq_filter="${!j}"; break; fi
done
_emit() {
    local src="$1"
    if [[ -n "$jq_filter" && -s "$src" ]]; then jq -r "$jq_filter" < "$src"; else cat "$src"; fi
}
case "${1:-} ${2:-}" in
    "repo view")   echo "ezigus/zBuild"; exit 0 ;;
    "issue list")  _emit "${MOCK_ISSUE_LIST_JSON:-'"$EMPTY_ISSUES_JSON"'}"; exit 0 ;;
    "pr list")     _emit "${MOCK_PR_LIST_JSON:-'"$EMPTY_PRS_JSON"'}"; exit 0 ;;
    *) echo "[mock-gh] unhandled: $*" >&2; exit 1 ;;
esac
'

mock_binary "git" '
GIT_CALLS_LOG="'"$TEST_TEMP_DIR"'/git-calls.log"
echo "git $*" >> "$GIT_CALLS_LOG"
exit 0
'

# ─── SPEC-1: --skip-if-no-issues exits rc=0 when D=0 ─────────────────────────
rc_skip=0
out_skip="$(MOCK_ISSUE_LIST_JSON="$EMPTY_ISSUES_JSON" \
    bash "$REPO_ROOT/scripts/release.sh" --patch --skip-if-no-issues 2>&1)" \
    || rc_skip=$?
assert_eq "[SPEC-1] --skip-if-no-issues exits rc=0 when D=0" "0" "$rc_skip"

# ─── SPEC-2: --skip-if-no-issues prints a structured skip notice when D=0 ─────
assert_contains "[SPEC-2] --skip-if-no-issues prints skip notice when D=0" \
    "$out_skip" "no issues closed since last release"

# ─── SPEC-3: --skip-if-no-issues does NOT skip when D>0 ──────────────────────
# --force skips the doc/coverage gate; NO_GITHUB=true (from setup_test_env)
# skips git tag + publish. The VERSION file being written proves we didn't exit
# at the skip gate.
sandbox_version_file="$TEST_TEMP_DIR/sandbox-VERSION-spec3"
sandbox_changelog="$TEST_TEMP_DIR/sandbox-CHANGELOG-spec3.md"
cp "$REPO_ROOT/CHANGELOG.md" "$sandbox_changelog"

rc_no_skip=0
out_no_skip="$(MOCK_ISSUE_LIST_JSON="$HAS_ISSUES_JSON" \
    ZBUILD_RELEASE_VERSION_FILE="$sandbox_version_file" \
    ZBUILD_RELEASE_CHANGELOG="$sandbox_changelog" \
    bash "$REPO_ROOT/scripts/release.sh" --patch --skip-if-no-issues --force 2>&1)" \
    || rc_no_skip=$?
assert_eq "[SPEC-3] --skip-if-no-issues does NOT skip when D>0 (rc=0)" "0" "$rc_no_skip"
assert_file_exists "[SPEC-3] VERSION file written — release proceeded, not skipped" \
    "$sandbox_version_file"

# ─── SPEC-4: --dry-run + --skip-if-no-issues with D=0: skip wins ─────────────
rc_dry_skip=0
out_dry_skip="$(MOCK_ISSUE_LIST_JSON="$EMPTY_ISSUES_JSON" \
    bash "$REPO_ROOT/scripts/release.sh" --dry-run --patch --skip-if-no-issues 2>&1)" \
    || rc_dry_skip=$?
assert_eq "[SPEC-4] dry-run + --skip-if-no-issues D=0: exits rc=0 (skip wins)" "0" "$rc_dry_skip"
assert_contains "[SPEC-4] dry-run + --skip-if-no-issues D=0: prints skip notice" \
    "$out_dry_skip" "no issues closed since last release"
if grep -q "planned version:" <<< "$out_dry_skip"; then
    assert_fail "[SPEC-4] dry-run + --skip-if-no-issues D=0: must NOT print 'planned version'"
else
    assert_pass "[SPEC-4] dry-run + --skip-if-no-issues D=0: 'planned version' absent (skip gate fired first)"
fi

# ─── SPEC-5: --dry-run + --skip-if-no-issues with D>0: dry-run executes ───────
rc_dry_run=0
out_dry_run="$(MOCK_ISSUE_LIST_JSON="$HAS_ISSUES_JSON" \
    bash "$REPO_ROOT/scripts/release.sh" --dry-run --patch --skip-if-no-issues 2>&1)" \
    || rc_dry_run=$?
assert_eq "[SPEC-5] dry-run + --skip-if-no-issues D>0: exits rc=0" "0" "$rc_dry_run"
assert_contains "[SPEC-5] dry-run + --skip-if-no-issues D>0: prints planned version" \
    "$out_dry_run" "planned version:"

# ─── SPEC-6: --skip-if-no-issues with D>0 does NOT print the skip notice ──────
# Match the exact skip-notice phrase; avoid false-positive on "--skip-if-no-issues"
# appearing in issue titles inside the release notes.
if grep -qi "skip — no issues\|no issues closed since last release" <<< "$out_dry_run"; then
    assert_fail "[SPEC-6] D>0: must NOT print the skip-if-no-issues notice"
else
    assert_pass "[SPEC-6] D>0: skip notice absent (only fires when D=0)"
fi

# ─── SPEC-7: scheduled workflow yml exists with a schedule/cron trigger ────────
WORKFLOW_YML="$REPO_ROOT/.github/workflows/zbuild-release-scheduled.yml"
if [[ -f "$WORKFLOW_YML" ]]; then
    assert_pass "[SPEC-7] zbuild-release-scheduled.yml exists"
else
    assert_fail "[SPEC-7] zbuild-release-scheduled.yml not found"
fi

if /usr/bin/grep -q "schedule:" "$WORKFLOW_YML" && /usr/bin/grep -q "cron:" "$WORKFLOW_YML"; then
    assert_pass "[SPEC-7] workflow yml contains schedule/cron trigger"
else
    assert_fail "[SPEC-7] workflow yml missing schedule/cron trigger"
fi

# Day-of-week=1 (Monday) must appear as the 5th field in the cron string
if /usr/bin/grep -E "cron:.*\* 1['\"]" "$WORKFLOW_YML" >/dev/null 2>&1; then
    assert_pass "[SPEC-7] workflow defaults to Monday (DOW=1) in cron expression"
else
    assert_fail "[SPEC-7] workflow cron does not default to Monday (DOW=1)"
fi

# ─── SPEC-8: scheduled workflow yml contains the fork guard ───────────────────
if /usr/bin/grep -q "ezigus/zBuild" "$WORKFLOW_YML"; then
    assert_pass "[SPEC-8] workflow yml contains fork guard referencing ezigus/zBuild"
else
    assert_fail "[SPEC-8] workflow yml missing fork guard (github.repository == 'ezigus/zBuild')"
fi

# ─── SPEC-9: cron CONVERGES on the shared flow — calls release.yml (#1491, #1602) ─
# Given: the scheduled workflow
# When: its jobs are read for a reusable-workflow call
_shared="$(/usr/bin/grep -E "^[[:space:]]+uses:[[:space:]]+\./\.github/workflows/release\.yml[[:space:]]*$" "$WORKFLOW_YML" || true)"
# Then
if [[ -n "$_shared" ]]; then
    assert_pass "[SPEC-9] scheduled workflow uses the one shared release.yml flow"
else
    assert_fail "[SPEC-9] scheduled workflow does not call ./.github/workflows/release.yml"
fi

# ─── SPEC-10: cron NO LONGER cuts a release directly (#1491) ──────────────────
# The old divergence was `bash scripts/release.sh --patch …` in the job itself
# (tags+publishes with no PR, drops the VERSION commit). That direct call must be
# gone — the flow is owned by release.yml now.
if /usr/bin/grep -Eq "release\.sh" "$WORKFLOW_YML"; then
    assert_fail "[SPEC-10] scheduled workflow still calls release.sh directly (must dispatch release.yml instead)"
else
    assert_pass "[SPEC-10] scheduled workflow no longer cuts a release directly (no release.sh call)"
fi

# ─── SPEC-11: cron keeps the empty-week no-op + auto-merge (#1491, #1602) ───
# skip_if_no_issues keeps empty weeks a no-op through the shared flow;
# auto_merge lets the Release PR merge on green so it gets published.
# Given: the scheduled workflow
# When: the inputs it passes to the called workflow are read
# Then
if /usr/bin/grep -Eq "^[[:space:]]+skip_if_no_issues:[[:space:]]+true[[:space:]]*$" "$WORKFLOW_YML"; then
    assert_pass "[SPEC-11a] the call passes skip_if_no_issues: true (empty weeks no-op)"
else
    assert_fail "[SPEC-11a] the call is missing skip_if_no_issues: true (empty weeks would cut a PR)"
fi
if /usr/bin/grep -Eq "^[[:space:]]+auto_merge:[[:space:]]+true[[:space:]]*$" "$WORKFLOW_YML"; then
    assert_pass "[SPEC-11b] the call passes auto_merge: true (PR merges on green → publish)"
else
    assert_fail "[SPEC-11b] the call is missing auto_merge: true (Release PR would stall unmerged)"
fi

# ─── SPEC-12: release.yml accepts 'patch' cadence + a skip_if_no_issues input ──
# The cron cuts patch releases and needs the skip passthrough, so the shared flow
# must accept both — otherwise the call above is rejected at the enum.
RELEASE_YML="$REPO_ROOT/.github/workflows/release.yml"
if /usr/bin/grep -Eq "^[[:space:]]*-[[:space:]]*patch[[:space:]]*$" "$RELEASE_YML"; then
    assert_pass "[SPEC-12a] release.yml cadence enum includes 'patch'"
else
    assert_fail "[SPEC-12a] release.yml cadence enum missing 'patch' (cron dispatch would be rejected)"
fi
if /usr/bin/grep -q "skip_if_no_issues:" "$RELEASE_YML"; then
    assert_pass "[SPEC-12b] release.yml declares the skip_if_no_issues input"
else
    assert_fail "[SPEC-12b] release.yml missing skip_if_no_issues input"
fi

# ─── #2535: each weekly release has its own issue ────────────────────────────
# A FAKE gh (tests/lib/release-gh-fake.sh) keeps the issues, comments and releases
# our code writes to it; every call below reads back what release.sh wrote.
# shellcheck source=../../tests/lib/release-gh-fake.sh
source "$REPO_ROOT/tests/lib/release-gh-fake.sh"
mock_binary "stub-ok" 'exit 0'
P_VER="$TEST_TEMP_DIR/prep-VERSION"
P_CL="$TEST_TEMP_DIR/prep-CHANGELOG.md"
cp "$REPO_ROOT/CHANGELOG.md" "$P_CL"

# _rel_run <repo> <args…> — release.sh with every outside call going to the fake gh.
# Subshell: nothing it exports outlives the call. stdout → $RUN_OUT, stderr → $RUN_ERR.
RUN_OUT="$TEST_TEMP_DIR/run.out"; RUN_ERR="$TEST_TEMP_DIR/run.err"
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

# Issues closed around the last release tag's commit date (ZBUILD_RELEASE_SINCE).
_seed_closed_window() {
    rgf_seed 101 "add scheduled release workflow" CLOSED "2026-07-05T10:00:00Z"
    rgf_seed 102 "add --skip-if-no-issues flag" CLOSED "2026-07-06T10:00:00Z"
    rgf_seed 103 "write REL-F integration tests" CLOSED "2026-07-07T10:00:00Z"
    rgf_seed 90 "closed long before the last release" CLOSED "2026-06-01T10:00:00Z"
    rgf_seed 91 "closed one second before the last release" CLOSED "2026-07-03T23:59:59Z"
    rgf_seed 92 "still open" OPEN ""
}

# ─── [#2535/DSRISU-1] preparing a release opens one issue listing the closed issues ─
# Given
rgf_install "$TEST_TEMP_DIR/rgf-isu"
_seed_closed_window
# When
rc_isu=0; _rel_run "$REPO_ROOT" || rc_isu=$?
rel_ver="$(cat "$P_VER" 2>/dev/null || true)"
rel_title="Release v${rel_ver}"
# Then
assert_eq "[#2535/DSRISU-1] prepare exits 0" "0" "$rc_isu"
assert_contains_regex "[#2535/DSRISU-1] the release computed a version" "$rel_ver" '^[0-9]+(\.[0-9]+){2,3}$'
assert_eq "[#2535/DSRISU-1] the fake gh holds one issue titled exactly '${rel_title}'" "1" "$(rgf_count "$rel_title")"
# ─── [#2535/DSRLST-1] the release's issue lists the issues closed since the last release ─
# Given: issues closed after the last release tag's date, and two closed before it (one a second before)
rgf_install "$TEST_TEMP_DIR/rgf-lst"
_seed_closed_window
# When
rc_lst=0; _rel_run "$REPO_ROOT" || rc_lst=$?
lst_title="Release v$(cat "$P_VER" 2>/dev/null || true)"
# Then
assert_eq "[#2535/DSRLST-1] prepare exits 0" "0" "$rc_lst"
lst_body="$(rgf_field "$lst_title" .body)"
for n in 101 102 103; do
    assert_contains_regex "[#2535/DSRLST-1] its body lists #${n}, closed after the last release's date" \
        "$lst_body" "#${n}([^0-9]|\$)"
done
for n in 90 91 92; do
    lst_other="$(jq -r --argjson n "$n" '.[] | select(.number == $n) | .title' "$RGF_STATE/issues.json")"
    assert_eq "[#2535/DSRLST-1] its body nowhere names #${n} (closed before it, or still open)" "0" \
        "$(grep -cE "(#|/issues/)${n}([^0-9]|\$)" <<< "$lst_body" || true)"
    assert_eq "[#2535/DSRLST-1] its body does not hold #${n}'s title" "0" \
        "$(grep -cF -- "${lst_other:?no seeded issue}" <<< "$lst_body" || true)"
done

# ─── [#2535/DSRFAK-1] a later failure comments on the issue prepare opened, unsearchable yet ─
# Given: release.sh prepared the release in a job (GITHUB_ENV set); search does not show its issue yet
rgf_install "$TEST_TEMP_DIR/rgf-fak"
_seed_closed_window
FAK_ENV="$TEST_TEMP_DIR/fak-github-env"
: > "$FAK_ENV"
rc_fak_prep=0; GITHUB_ENV="$FAK_ENV" RGF_SEARCH_LAG=1 _rel_run "$REPO_ROOT" || rc_fak_prep=$?
fak_ver="$(cat "$P_VER" 2>/dev/null || true)"
fak_title="Release v${fak_ver}"
# When: a later step of the job fails and reports, with what prepare put in GITHUB_ENV
rc_fak=0
(
    cd "$REPO_ROOT"
    unset NO_GITHUB
    while IFS= read -r _kv; do [[ "$_kv" == *=* ]] && export "${_kv?}"; done < "$FAK_ENV"
    export ZBUILD_REPO_ROOT="$REPO_ROOT" ZBUILD_GH_CMD="$TEST_TEMP_DIR/bin/gh" RGF_SEARCH_LAG=1
    export ZBUILD_RELEASE_VERSION_FILE="$P_VER"
    export GITHUB_SERVER_URL="https://github.example" GITHUB_REPOSITORY="acme/widgets" GITHUB_RUN_ID="4242"
    bash "$REPO_ROOT/scripts/release-report-failure.sh" publish
) > "$RUN_OUT" 2> "$RUN_ERR" || rc_fak=$?
# Then
assert_eq "[#2535/DSRFAK-1] prepare exited 0" "0" "$rc_fak_prep"
assert_eq "[#2535/DSRFAK-1] the report exits 0" "0" "$rc_fak"
assert_contains "[#2535/DSRFAK-1] the comment is on the issue prepare opened" "$(rgf_comments "$fak_title")" "https://github.example/acme/widgets/actions/runs/4242"
assert_eq "[#2535/DSRFAK-1] no second issue is opened for the release" "1" "$(rgf_count "$fak_title")"

# ─── [#2535/DSRRRN-1] a rerun of the same release reuses its issue ────────────
# Given: the first prepare opened the issue
rgf_install "$TEST_TEMP_DIR/rgf-rrn"
_seed_closed_window
rc_first=0; _rel_run "$REPO_ROOT" || rc_first=$?
first_ver="$(cat "$P_VER" 2>/dev/null || true)"
# When: the same release is prepared again
rc_again=0; _rel_run "$REPO_ROOT" || rc_again=$?
# Then
assert_eq "[#2535/DSRRRN-1] the first prepare exits 0" "0" "$rc_first"
assert_eq "[#2535/DSRRRN-1] the rerun exits 0" "0" "$rc_again"
assert_eq "[#2535/DSRRRN-1] the rerun prepares the same version" "$first_ver" "$(cat "$P_VER" 2>/dev/null || true)"
assert_eq "[#2535/DSRRRN-1] the fake gh still holds exactly one issue with the title" "1" "$(rgf_count "Release v${first_ver}")"
assert_eq "[#2535/DSRRRN-1] the release's issue was created once, across both runs" "1" \
    "$(grep -c '^issue create' <<< "$(rgf_calls)" || true)"

# ─── [#2535/DSNOWN-1] a week whose only closed issue is the last release's own is empty ─
# Given: nothing merged since the last tag (the stub git names no commit); the only issue closed
# since it is the last release's own, titled with a four or a three part version
NOWN_VER="$TEST_TEMP_DIR/nown-VERSION"
NOWN_CL="$TEST_TEMP_DIR/nown-CHANGELOG.md"
for own in "Release v1.0.1.4" "Release v1.0.1"; do
    rgf_install "$TEST_TEMP_DIR/rgf-nown-${own##* }"
    rgf_seed 80 "$own" CLOSED "2026-07-05T10:00:00Z"
    printf '# Changelog\n' > "$NOWN_CL"
    rm -f "$NOWN_VER"
    # When
    rc_nown=0; RUN_VERSION_FILE="$NOWN_VER" RUN_CHANGELOG="$NOWN_CL" _rel_run "$REPO_ROOT" --patch --skip-if-no-issues || rc_nown=$?
    # Then
    assert_eq "[#2535/DSNOWN-1] '${own}' alone: the run exits 0" "0" "$rc_nown"
    assert_contains "[#2535/DSNOWN-1] '${own}' alone: the release is skipped" "$(cat "$RUN_OUT" "$RUN_ERR")" "no issues closed since last release"
    assert_eq "[#2535/DSNOWN-1] '${own}' alone: no VERSION is written" "absent" "$([[ -e "$NOWN_VER" ]] && echo written || echo absent)"
done
# Given: the only closed issue merely mentions a release title; it is work, not a release's own issue
rgf_install "$TEST_TEMP_DIR/rgf-nown-near"
rgf_seed 81 "Release v1.0.1.4 notes are wrong" CLOSED "2026-07-05T10:00:00Z"
printf '# Changelog\n' > "$NOWN_CL"
rm -f "$NOWN_VER"
# When
rc_near=0; RUN_VERSION_FILE="$NOWN_VER" RUN_CHANGELOG="$NOWN_CL" _rel_run "$REPO_ROOT" --patch --skip-if-no-issues || rc_near=$?
# Then
assert_eq "[#2535/DSNOWN-1] a title that only starts like a release's: the run exits 0" "0" "$rc_near"
assert_eq "[#2535/DSNOWN-1] a title that only starts like a release's: the release is not skipped" "written" "$([[ -e "$NOWN_VER" ]] && echo written || echo absent)"

# ─── [#2535/DSNLIS-1] an earlier release's own issue is not listed as work ─────
# Given: the previous release's issue was closed after its tag, beside one real issue
rgf_install "$TEST_TEMP_DIR/rgf-nlis"
rgf_seed 80 "Release v1.0.1.4" CLOSED "2026-07-05T10:00:00Z"
rgf_seed 101 "add scheduled release workflow" CLOSED "2026-07-06T10:00:00Z"
NLIS_CL="$TEST_TEMP_DIR/nlis-CHANGELOG.md"
printf '# Changelog\n' > "$NLIS_CL"
# When
rc_nlis=0; RUN_CHANGELOG="$NLIS_CL" _rel_run "$REPO_ROOT" || rc_nlis=$?
# Then
nlis_body="$(rgf_field "Release v$(cat "$P_VER" 2>/dev/null || true)" .body)"
nlis_notes="$(cat "$NLIS_CL")"
assert_eq "[#2535/DSNLIS-1] prepare exits 0" "0" "$rc_nlis"
assert_contains "[#2535/DSNLIS-1] the new issue lists the real issue" "$nlis_body" "#101"
assert_contains "[#2535/DSNLIS-1] the notes list the real issue" "$nlis_notes" "add scheduled release workflow"
assert_eq "[#2535/DSNLIS-1] the new issue does not list the previous release's issue" "0" \
    "$(grep -cE '#80([^0-9]|$)|Release v1\.0\.1\.4' <<< "$nlis_body" || true)"
assert_eq "[#2535/DSNLIS-1] the notes do not list the previous release's issue" "0" \
    "$(grep -cE 'issues/80\)|Release v1\.0\.1\.4' <<< "$nlis_notes" || true)"

# ─── [#2535/DSRSRF-1] a failed search stops prepare and opens no issue ────────
# Given
rgf_install "$TEST_TEMP_DIR/rgf-srf"
_seed_closed_window
# When
rc_srf=0; RGF_FAIL_SEARCH=1 _rel_run "$REPO_ROOT" || rc_srf=$?
# Then
if (( rc_srf != 0 )); then assert_pass "[#2535/DSRSRF-1] prepare exits non-zero (rc=$rc_srf)"
else assert_fail "[#2535/DSRSRF-1] prepare exits non-zero when the search fails"; fi
assert_contains "[#2535/DSRSRF-1] a status line on stderr names the search" "$(tr '[:upper:]' '[:lower:]' < "$RUN_ERR")" "search"   # the fake gh's own error text holds no "search"
assert_eq "[#2535/DSRSRF-1] the fake gh holds no issue titled for the release" "0" "$(rgf_count "Release v${first_ver}")"
assert_eq "[#2535/DSRSRF-1] no issue create call was made" "0" "$(grep -c '^issue create' <<< "$(rgf_calls)" || true)"

# ─── [#2535/DSRSRF-1] a search at the 1000 limit is a failed search ───────────
for near in 999 1000; do
    # Given: the title search returns $near issues, none with the exact title
    rgf_install "$TEST_TEMP_DIR/rgf-srf-$near"
    _seed_closed_window
    rgf_seed_near "$near" "Release v${first_ver}"
    # When
    rc_lim=0; _rel_run "$REPO_ROOT" || rc_lim=$?
    # Then
    if (( near < 1000 )); then
        assert_eq "[#2535/DSRSRF-1] $near results, under the limit: prepare exits 0" "0" "$rc_lim"
        assert_eq "[#2535/DSRSRF-1] $near results, under the limit: the issue is opened" "1" "$(rgf_count "Release v${first_ver}")"
    else
        assert_eq "[#2535/DSRSRF-1] $near results: prepare exits non-zero" "1" "$(( rc_lim != 0 ))"
        assert_contains "[#2535/DSRSRF-1] $near results: a status line on stderr names the search" \
            "$(tr '[:upper:]' '[:lower:]' < "$RUN_ERR")" "search"
        assert_eq "[#2535/DSRSRF-1] $near results: no issue is opened" "0" "$(rgf_count "Release v${first_ver}")"
        assert_eq "[#2535/DSRSRF-1] $near results: no issue create call was made" "0" "$(grep -c '^issue create' <<< "$(rgf_calls)" || true)"
    fi
done

# ─── publish: --force --merged on a fixture repo, its VERSION as the merged PR set it ─
PUB_REPO="$TEST_TEMP_DIR/pubrepo"
mkdir -p "$PUB_REPO"
printf 'fixture\n' > "$PUB_REPO/README.md"
PUB_VER="1.2.3.4"
printf '%s\n' "$PUB_VER" > "$TEST_TEMP_DIR/pub-VERSION"
cp "$REPO_ROOT/CHANGELOG.md" "$TEST_TEMP_DIR/pub-CHANGELOG.md"
_pub_run() {
    RUN_VERSION_FILE="$TEST_TEMP_DIR/pub-VERSION" RUN_CHANGELOG="$TEST_TEMP_DIR/pub-CHANGELOG.md" \
        ZBUILD_RELEASE_PAYLOAD="README.md" _rel_run "$PUB_REPO" --force --merged
}

# ─── [#2535/DSRCLS-1] publishing closes the release's issue with a comment linking it ─
# Given
rgf_install "$TEST_TEMP_DIR/rgf-cls"
rgf_seed 7 "Release v${PUB_VER}" OPEN ""
# When
rc_cls=0; _pub_run || rc_cls=$?
# Then
assert_eq "[#2535/DSRCLS-1] publish exits 0" "0" "$rc_cls"
assert_eq "[#2535/DSRCLS-1] the release was created on the fake gh" "1" "$(jq 'length' "$RGF_STATE/releases.json")"
assert_eq "[#2535/DSRCLS-1] the issue is closed" "CLOSED" "$(rgf_field "Release v${PUB_VER}" .state)"
cls_url="$(jq -r '.[0].url' "$RGF_STATE/releases.json")"
assert_contains "[#2535/DSRCLS-1] it holds a comment linking the release" "$(rgf_comments "Release v${PUB_VER}")" "$cls_url"

# ─── [#2535/DSRCLF-1] a failed gh release create leaves the issue open ─────────
# Given
rgf_install "$TEST_TEMP_DIR/rgf-clf"
rgf_seed 7 "Release v${PUB_VER}" OPEN ""
# When
rc_clf=0; RGF_FAIL_RELEASE_CREATE=1 _pub_run || rc_clf=$?
# Then
if (( rc_clf != 0 )); then assert_pass "[#2535/DSRCLF-1] publish fails when gh release create fails (rc=$rc_clf)"
else assert_fail "[#2535/DSRCLF-1] publish must fail when gh release create fails"; fi
assert_eq "[#2535/DSRCLF-1] the issue is still open" "OPEN" "$(rgf_field "Release v${PUB_VER}" .state)"

# Cleanup — the fake and sandboxes live under $TEST_TEMP_DIR; nothing outside it changed.
cleanup_test_env
print_test_results
exit $((FAIL > 0))
