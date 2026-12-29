#!/usr/bin/env bash
# tests/integration/release-report-failure-test.sh
# A failure in the weekly release is reported on the release's own issue (ADR-048, #2535):
# scripts/release-report-failure.sh <job> and the release.yml steps that call it.
# gh is a FAKE (tests/lib/release-gh-fake.sh) that keeps what our code writes to it.
#
# DSRFRP-1: the report comments the job name and the run link on the release's issue
# DSRFRO-1: the report opens the issue first when it does not exist yet
# DSRFRX-1: the report exits 0 when GitHub cannot be reached
# DSNTFR-1: an issue an early failure opens is assigned to the maintainer
# DSPOSF-1: an outsider's issue of the same title gets no comment
# DSHELD-1: a held release lock does not stop the report
# DSRACR-1: no second issue while another run is opening it
# DSROLD-1: an old closed issue with the exact title is the one reported on
# DSSRFR-1: a failed issue search opens nothing and says why
# DSMANY-1: its own issue is found however many others the maintainer has
# The release.yml cases are in release-report-workflow-test.sh.
# shellcheck disable=SC2016  # jq and sed programs, quoted on purpose
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../tests/lib/release-gh-fake.sh
source "$REPO_ROOT/tests/lib/release-gh-fake.sh"

print_test_header "release-report-failure.sh — a release failure is commented on the release's issue (#2535)"
setup_test_env "release-report-failure"
unset GITHUB_ENV ZBUILD_RELEASE_ISSUE ZBUILD_VERSION_CADENCE ZBUILD_RELEASE_MAINTAINER   # a CI job's own must not reach a run here

# One version both ways the script may learn it: RELEASE_VERSION, or the versioning backend.
REL_VER="1.0.1.5"
REL_TITLE="Release v${REL_VER}"
export ZBUILD_RELEASE_REPO="acme/widgets"   # the maintainer is its owner
MAINT="acme"
export ZBUILD_VERSION_ANCHOR="1.0" ZBUILD_VERSION_RELEASE_COUNT="1" ZBUILD_VERSION_ISSUES_SINCE="5"
export ZBUILD_RELEASE_SINCE="2026-07-04T00:00:00Z" ZBUILD_RELEASE_LAST_TAG="v1.0.0"
RUN_URL_SERVER="https://github.example"
RUN_URL_REPO="acme/widgets"
RUN_URL_ID="987654"
RUN_LINK="${RUN_URL_SERVER}/${RUN_URL_REPO}/actions/runs/${RUN_URL_ID}"

# The report runs in a fixture checkout, its VERSION the fixture's own, never the real one's.
FIX="$TEST_TEMP_DIR/fixrepo"
mkdir -p "$FIX"
git init -q "$FIX"
git -C "$FIX" -c user.email=t@t -c user.name=t commit -q --allow-empty -m fixture   # a lock ref names HEAD
for d in scripts core config plugins; do ln -s "$REPO_ROOT/$d" "$FIX/$d"; done
printf '%s\n' "$REL_VER" > "$FIX/VERSION"

# _in_ci <command…> — as a workflow step runs it: the fake gh, the run's variables, no NO_GITHUB.
# Subshell: nothing it exports outlives the call. stdout → $OUT, stderr → $ERR.
OUT="$TEST_TEMP_DIR/run.out"; ERR="$TEST_TEMP_DIR/run.err"
_in_ci() {
    (
        cd "$FIX"
        unset NO_GITHUB
        export ZBUILD_REPO_ROOT="$FIX" ZBUILD_GH_CMD="$TEST_TEMP_DIR/bin/gh"
        export ZBUILD_RELEASE_VERSION_FILE="$FIX/VERSION"
        export GITHUB_SERVER_URL="$RUN_URL_SERVER" GITHUB_REPOSITORY="$RUN_URL_REPO" GITHUB_RUN_ID="$RUN_URL_ID"
        "$@"
    ) > "$OUT" 2> "$ERR"
}
_invoke_failure_script() { _in_ci bash scripts/release-report-failure.sh "$@"; }

mock_binary "stub-ok" 'exit 0'

# _lookup_failed_lines <text> — how many lines say the lookup of the release's issue failed: one line that
# names the release's issue, a lookup and its failure.
_lookup_failed_lines() {
    local hit
    hit="$(grep -E "(release issue|release's issue|release v[0-9])" <<< "$1" || true)"
    hit="$(grep -E "(search|look(ed|ing)?[ -]?up|list|find)" <<< "$hit" || true)"
    grep -cE "(fail|could not|couldn't|cannot|can't|unable)" <<< "$hit" || true
}

# ─── [#2535/DSRFRP-1] the report comments the job name and the run link ───────
# Given
rgf_install "$TEST_TEMP_DIR/rgf-frp"
rc_frp_prep=0; rgf_prepare || rc_frp_prep=$?
# When
rc_frp=0; _invoke_failure_script publish || rc_frp=$?
# Then
frp_comments="$(rgf_comments "$REL_TITLE")"
assert_eq "[#2535/DSRFRP-1] the release was prepared, opening its issue" "0:1" "$rc_frp_prep:$(rgf_count "$REL_TITLE")"
assert_eq "[#2535/DSRFRP-1] the report exits 0" "0" "$rc_frp"
assert_contains "[#2535/DSRFRP-1] the issue holds a comment with the job's name" "$frp_comments" "publish"
assert_contains "[#2535/DSRFRP-1] the comment holds the run's link" "$frp_comments" "$RUN_LINK"

# ─── [#2535/DSRFRO-1] the report opens the issue first when it does not exist ──
# Given: no issue titled for the release; issues closed since the last release
rgf_install "$TEST_TEMP_DIR/rgf-fro"
rgf_seed 101 "add scheduled release workflow" CLOSED "2026-07-05T10:00:00Z"
# When
rc_fro=0; _invoke_failure_script open-release-pr || rc_fro=$?
# Then
assert_eq "[#2535/DSRFRO-1] the report exits 0" "0" "$rc_fro"
assert_eq "[#2535/DSRFRO-1] the fake gh holds one issue titled '${REL_TITLE}'" "1" "$(rgf_count "$REL_TITLE")"
fro_comments="$(rgf_comments "$REL_TITLE")"
assert_contains "[#2535/DSRFRO-1] the opened issue holds a comment naming the job" "$fro_comments" "open-release-pr"
assert_contains "[#2535/DSRFRO-1] the comment holds the run's link" "$fro_comments" "$RUN_LINK"

# ─── [#2535/DSRFRX-1] the report exits 0 when GitHub cannot be reached ─────────
# Given: a gh that fails every call
rgf_install "$TEST_TEMP_DIR/rgf-frx"
# When
rc_frx=0; RGF_FAIL_ALL=1 _invoke_failure_script publish || rc_frx=$?
# Then
assert_eq "[#2535/DSRFRX-1] the report exits 0" "0" "$rc_frx"
assert_contains_regex "[#2535/DSRFRX-1] it warns that the failure could not be reported" \
    "$(cat "$OUT" "$ERR" | tr '[:upper:]' '[:lower:]')" "(could not|cannot|unable to|failed to|not) .*report"

# ─── [#2535/DSSRFR-1] a failed issue search opens no issue and says why ────────
# Given: the lookup of the release's issue fails; every other gh call works
rgf_install "$TEST_TEMP_DIR/rgf-srfr"
rgf_seed 101 "add scheduled release workflow" CLOSED "2026-07-05T10:00:00Z"
# When
RGF_FAIL_SEARCH=1 _invoke_failure_script publish || true
# Then
assert_eq "[#2535/DSSRFR-1] no issue is opened" "1" "$(jq 'length' "$RGF_STATE/issues.json")"
assert_eq "[#2535/DSSRFR-1] no issue create call was made" "0" "$(grep -c '^issue create' <<< "$(rgf_calls)" || true)"
srfr_said="$(cat "$OUT" "$ERR" | tr '[:upper:]' '[:lower:]')"
assert_eq "[#2535/DSSRFR-1] one line says the lookup of the release's issue failed" "1" \
    "$(( $(_lookup_failed_lines "$srfr_said") > 0 ))"
assert_contains "[#2535/DSSRFR-1] and says why, with GitHub's reason" "$srfr_said" "502"

# ─── [#2535/DSSRFR-1] a long list of the maintainer's issues is not a failed search ─
for near in 999 1000; do
    # Given: the maintainer's list holds $near issues, none with the exact title
    rgf_install "$TEST_TEMP_DIR/rgf-srfr-$near"
    rgf_seed_near "$near" "$REL_TITLE"
    # When
    _invoke_failure_script publish || true
    # Then
    assert_eq "[#2535/DSSRFR-1] $near results: the release's issue is opened" "1" "$(rgf_count "$REL_TITLE")"
done

# ─── [#2535/DSMANY-1] its own issue is found among 1000 others ────────────────
# Given: the release's own issue (opened by release.sh) and 1000 newer issues of the maintainer's
rgf_install "$TEST_TEMP_DIR/rgf-many"
rc_many_prep=0; rgf_prepare || rc_many_prep=$?
rgf_seed_near 1000 "$REL_TITLE"
# When
rc_many=0; _invoke_failure_script publish || rc_many=$?
# Then
assert_eq "[#2535/DSMANY-1] the release was prepared and the report exits 0" "0:0" "$rc_many_prep:$rc_many"
assert_contains "[#2535/DSMANY-1] the existing issue gets the failure comment" "$(rgf_comments "$REL_TITLE")" "$RUN_LINK"
assert_eq "[#2535/DSMANY-1] no second issue is opened" "1:1001" "$(rgf_count "$REL_TITLE"):$(jq 'length' "$RGF_STATE/issues.json")"

# ─── [#2535/DSROLD-1] an old closed issue with the exact title gets the comment ─
# Given: the release's own issue closed long ago, 150 newer issues, and a near title
rgf_install "$TEST_TEMP_DIR/rgf-old"
rc_old_prep=0; rgf_prepare || rc_old_prep=$?
rc_old_close=0; rgf_close "$REL_TITLE" "2025-01-01T00:00:00Z" || rc_old_close=$?
jq -c --arg t "${REL_TITLE}.1" --arg a "$MAINT" '. + [range(1000; 1150) | {number: ., title: ("later work " + tostring), body: "", state: "OPEN", closedAt: null, labels: [], comments: [], assignees: [{login: $a}]}]
    + [{number: 1200, title: $t, body: "near", state: "OPEN", closedAt: null, labels: [], comments: [], assignees: [{login: $a}]}]' \
    "$RGF_STATE/issues.json" > "$RGF_STATE/issues.next" && mv "$RGF_STATE/issues.next" "$RGF_STATE/issues.json"
old_total="$(jq 'length' "$RGF_STATE/issues.json")"
old_creates="$(grep -c '^issue create' <<< "$(rgf_calls)" || true)"
# When
rc_old=0; _invoke_failure_script publish || rc_old=$?
# Then
assert_eq "[#2535/DSROLD-1] the release's issue was opened, then closed" "0:0" "$rc_old_prep:$rc_old_close"
assert_eq "[#2535/DSROLD-1] the report exits 0" "0" "$rc_old"
assert_contains "[#2535/DSROLD-1] the old closed issue gets the failure comment" "$(rgf_comments "$REL_TITLE")" "$RUN_LINK"
assert_eq "[#2535/DSROLD-1] no new issue is opened" "$old_total" "$(jq 'length' "$RGF_STATE/issues.json")"
assert_eq "[#2535/DSROLD-1] the report makes no issue create call" "$old_creates" "$(grep -c '^issue create' <<< "$(rgf_calls)" || true)"
assert_eq "[#2535/DSROLD-1] the near-title issue is left untouched" "OPEN:0" \
    "$(rgf_field "${REL_TITLE}.1" '"\(.state):\(.comments | length)"')"

# ─── [#2535/DSNTFR-1] the issue an early failure opens is the maintainer's ────
# Given: the release has no issue yet
rgf_install "$TEST_TEMP_DIR/rgf-ntfr"
# When
_invoke_failure_script open-release-pr || true
# Then
assert_eq "[#2535/DSNTFR-1] the opened issue is assigned to the maintainer" "$MAINT" \
    "$(rgf_field "$REL_TITLE" '[.assignees[]?.login] | join(",")')"

# ─── [#2535/DSPOSF-1] the failure is not commented on an outsider's issue ──────
# Given: the release's own issue, and a newer unassigned one with the same title
rgf_install "$TEST_TEMP_DIR/rgf-posf"
rc_posf_prep=0; rgf_prepare || rc_posf_prep=$?
rgf_seed 999 "$REL_TITLE" OPEN ""
# When
_invoke_failure_script publish || true
# Then
assert_eq "[#2535/DSPOSF-1] the release was prepared, opening its own issue" "0:2" "$rc_posf_prep:$(rgf_count "$REL_TITLE")"
assert_contains "[#2535/DSPOSF-1] the comment is on the release's own issue" \
    "$(jq -r '.[] | select(.number != 999) | .comments[]?.body' "$RGF_STATE/issues.json")" "$RUN_LINK"
assert_eq "[#2535/DSPOSF-1] the outsider's issue has no comment" "0" \
    "$(jq '.[] | select(.number == 999) | .comments | length' "$RGF_STATE/issues.json")"

# ─── [#2535/DSHELD-1] a held release lock does not stop the report ─────────────
# Given: no issue for the release, and the release lock taken (by the lock's own code)
rgf_install "$TEST_TEMP_DIR/rgf-held"
rc_held_take=0; _in_ci bash -c 'source scripts/lib/release-lock.sh; release_lock_take' || rc_held_take=$?
held_refs="$(rgf_refs)"
# When
_invoke_failure_script publish || true
# Then
assert_eq "[#2535/DSHELD-1] the release lock was held when the report ran" "0:yes" "$rc_held_take:$([[ -n "$held_refs" ]] && echo yes || echo no)"
assert_eq "[#2535/DSHELD-1] the release's issue is opened" "1" "$(rgf_count "$REL_TITLE")"
assert_contains "[#2535/DSHELD-1] it has a comment naming the failed job" "$(rgf_comments "$REL_TITLE")" "publish"
assert_contains "[#2535/DSHELD-1] and linking to its run" "$(rgf_comments "$REL_TITLE")" "$RUN_LINK"

# ─── [#2535/DSRACR-1] no second issue while another run is opening it ──────────
# Given: another run holds the release-issue lock: it is inside its `issue create`,
# where the fake runs the hook below
rgf_install "$TEST_TEMP_DIR/rgf-racr"
RACR="$TEST_TEMP_DIR/racr"
mkdir -p "$RACR"
cat > "$RACR/hook.sh" <<HOOK
cd "$FIX" || exit 1
unset NO_GITHUB
export ZBUILD_REPO_ROOT="$FIX" ZBUILD_RELEASE_VERSION_FILE="$FIX/VERSION"
export GITHUB_SERVER_URL="$RUN_URL_SERVER" GITHUB_REPOSITORY="$RUN_URL_REPO" GITHUB_RUN_ID="$RUN_URL_ID"
# When: a job's failure is reported
rc=0; bash scripts/release-report-failure.sh publish > "$RACR/out" 2>&1 || rc=\$?
echo "\$rc" > "$RACR/rc"
jq 'length' "\$RGF_STATE/issues.json" > "$RACR/issues"
HOOK
RGF_ON_CREATE="$RACR/hook.sh" rgf_prepare || true
# Then
assert_eq "[#2535/DSRACR-1] the report ran while the other run was opening the issue" "yes" "$([[ -f "$RACR/rc" ]] && echo yes || echo no)"
assert_eq "[#2535/DSRACR-1] the report opens no issue" "0" "$(cat "$RACR/issues" 2>/dev/null || echo never-ran)"
assert_eq "[#2535/DSRACR-1] the report ends successfully" "0" "$(cat "$RACR/rc" 2>/dev/null || echo never-ran)"
assert_contains_regex "[#2535/DSRACR-1] with a warning" \
    "$(tr '[:upper:]' '[:lower:]' < "$RACR/out" 2>/dev/null || true)" "(⚠|warn|could not|cannot)"
assert_eq "[#2535/DSRACR-1] the release ends with one issue" "1" "$(rgf_count "$REL_TITLE")"

# ─── [#2535/DSTWIC-1] an issue opened just after the lookup found none ─────────
# Given: this run's lookup finds no issue; before it goes on, another run reports
# its own failed job, opening the issue and giving the release-issue lock back
rgf_install "$TEST_TEMP_DIR/rgf-twic"
TWIC="$TEST_TEMP_DIR/twic"
mkdir -p "$TWIC"
cat > "$TWIC/hook.sh" <<HOOK
cd "$FIX" || exit 1
unset NO_GITHUB ZBUILD_RELEASE_ISSUE
export ZBUILD_REPO_ROOT="$FIX" ZBUILD_RELEASE_VERSION_FILE="$FIX/VERSION"
export GITHUB_SERVER_URL="$RUN_URL_SERVER" GITHUB_REPOSITORY="$RUN_URL_REPO" GITHUB_RUN_ID="$RUN_URL_ID"
rc=0; bash scripts/release-report-failure.sh open-release-pr > "$TWIC/out" 2>&1 || rc=\$?
echo "\$rc" > "$TWIC/rc"
jq 'length' "\$RGF_STATE/issues.json" > "$TWIC/issues"
cat "\$RGF_STATE/refs" > "$TWIC/refs"
HOOK
# When: this run goes on to report its failed job
RGF_AFTER_LOOKUP="$TWIC/hook.sh" _invoke_failure_script publish || true
# Then
assert_eq "[#2535/DSTWIC-1] the other run opened the issue and gave the lock back in between" "0:1:" \
    "$(cat "$TWIC/rc" 2>/dev/null || echo never-ran):$(cat "$TWIC/issues" 2>/dev/null || true):$(cat "$TWIC/refs" 2>/dev/null || true)"
assert_contains "[#2535/DSTWIC-1] this run's comment naming its job is on that issue" "$(rgf_comments "$REL_TITLE")" "publish"
assert_eq "[#2535/DSTWIC-1] exactly one issue has the release's title" "1" "$(rgf_count "$REL_TITLE")"

# ─── the report given only what the workflow gives it: no preset owner or cutoff ─
# _tagged_fix <dir> — a fixture checkout whose last release, v1.0.0, was tagged on July 4
_tagged_fix() {
    mkdir -p "$1"
    git init -q "$1"
    GIT_COMMITTER_DATE=2026-07-04T00:00:00+00:00 git -C "$1" -c user.email=t@t -c user.name=t commit -q --allow-empty -m last
    git -C "$1" tag v1.0.0
    local d; for d in scripts core config plugins; do ln -s "$REPO_ROOT/$d" "$1/$d"; done
    printf '%s\n' "$REL_VER" > "$1/VERSION"
}
# _report_bare <dir> — a failed publish job reported from that checkout
_report_bare() (
    FIX="$1"; RUN_URL_REPO="octo-org/widgets"
    unset ZBUILD_RELEASE_REPO ZBUILD_RELEASE_SINCE ZBUILD_RELEASE_LAST_TAG
    export RGF_SLUG="$RUN_URL_REPO"
    _invoke_failure_script publish
)
_seed_around_tag() {
    rgf_seed 101 "closed before the last release" CLOSED "2026-07-01T00:00:00Z"
    rgf_seed 102 "closed since the last release" CLOSED "2026-07-10T00:00:00Z"
}

# ─── [#2535/DSNTFR-1] the maintainer is the owner of the repository gh names ───
# Given: no owner preset, and no issue for the release
rgf_install "$TEST_TEMP_DIR/rgf-bare"
_seed_around_tag
_tagged_fix "$TEST_TEMP_DIR/bare-fix"
# When
_report_bare "$TEST_TEMP_DIR/bare-fix" || true
# Then
assert_eq "[#2535/DSNTFR-1] with no owner preset, the issue is assigned to the repository's owner" "octo-org" \
    "$(rgf_field "$REL_TITLE" '[.assignees[]?.login] | join(",")')"

# Cleanup — everything lives under $TEST_TEMP_DIR; nothing outside it changed.
cleanup_test_env
print_test_results
exit $((FAIL > 0))
