#!/usr/bin/env bash
# tests/integration/release-report-failure-test.sh
# A failure in the weekly release is reported on the release's own issue (ADR-048, #2535):
# scripts/release-report-failure.sh <job> and the release.yml steps that call it.
# gh is a FAKE (tests/lib/release-gh-fake.sh) that keeps what our code writes to it.
#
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
REL_TITLE="zbuild v${REL_VER}"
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
        export ZBUILD_REPO_ROOT="$FIX" ZBUILD_GH_CMD="$TEST_TEMP_DIR/bin/gh" ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins"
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

# ─── [#2535/DSRRRN-1] its own issue is found among more than 1000 others ────────────────
# Given: the release's own issue (opened by release.sh) and 1001 newer issues of the maintainer's
rgf_install "$TEST_TEMP_DIR/rgf-many"
rc_many_prep=0; rgf_prepare || rc_many_prep=$?
rgf_seed_near 1001 "$REL_TITLE"
# When
rc_many=0; _invoke_failure_script publish || rc_many=$?
# Then
assert_eq "[#2535/DSRRRN-1] the release was prepared and the report exits 0" "0:0" "$rc_many_prep:$rc_many"
assert_contains "[#2535/DSRRRN-1] the existing issue gets the failure comment" "$(rgf_comments "$REL_TITLE")" "$RUN_LINK"
assert_eq "[#2535/DSRRRN-1] no second issue is opened" "1:1002" "$(rgf_count "$REL_TITLE"):$(jq 'length' "$RGF_STATE/issues.json")"

# ─── [#2535/DSFIND-1] an old closed issue with the exact title gets the comment ─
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
assert_eq "[#2535/DSFIND-1] the release's issue was opened, then closed" "0:0" "$rc_old_prep:$rc_old_close"
assert_eq "[#2535/DSFIND-1] the report exits 0" "0" "$rc_old"
assert_contains "[#2535/DSFIND-1] the old closed issue gets the failure comment" "$(rgf_comments "$REL_TITLE")" "$RUN_LINK"
assert_eq "[#2535/DSFIND-1] no new issue is opened" "$old_total" "$(jq 'length' "$RGF_STATE/issues.json")"
assert_eq "[#2535/DSFIND-1] the report makes no issue create call" "$old_creates" "$(grep -c '^issue create' <<< "$(rgf_calls)" || true)"
assert_eq "[#2535/DSFIND-1] the near-title issue is left untouched" "OPEN:0" \
    "$(rgf_field "${REL_TITLE}.1" '"\(.state):\(.comments | length)"')"

# ─── an early failure's issue mentions the maintainer ─────────
# Given: the release has no issue yet
rgf_install "$TEST_TEMP_DIR/rgf-ntfr"
# When
_invoke_failure_script open-release-pr || true
# Then
assert_contains_regex "the opened issue @mentions the maintainer" \
    "$(rgf_field "$REL_TITLE" '.body // ""')" "(^|[^A-Za-z0-9_\`])@${MAINT}([^A-Za-z0-9-]|\$)"
assert_eq "and has no assignee" "1:0" "$(rgf_count "$REL_TITLE"):$(rgf_field "$REL_TITLE" '.assignees | length')"

# ─── [#2535/DSFIND-1] the title alone decides: anyone's issue is commented on ──
# Given: the only issue with the release's title is one someone else opened, unassigned
rgf_install "$TEST_TEMP_DIR/rgf-posf"
rgf_seed 999 "$REL_TITLE" OPEN ""
# When
rc_posf=0; _invoke_failure_script publish || rc_posf=$?
# Then
assert_eq "[#2535/DSFIND-1] the report exits 0 and opens no second issue" "0:1:1" \
    "$rc_posf:$(rgf_count "$REL_TITLE"):$(jq 'length' "$RGF_STATE/issues.json")"
assert_contains "[#2535/DSFIND-1] that issue gets the failure comment" "$(rgf_comments "$REL_TITLE")" "$RUN_LINK"

# ─── of several issues with the title, the oldest is used ─────────
# The plan's decision on which issue is used, ADR-048 §3.
# Given: two issues have the release's title, the older one closed
rgf_install "$TEST_TEMP_DIR/rgf-two"
rgf_seed 400 "$REL_TITLE" CLOSED "2026-01-05T00:00:00Z"
rgf_seed 500 "$REL_TITLE" OPEN ""
# When
rc_two=0; _invoke_failure_script publish || rc_two=$?
# Then
assert_eq "the report exits 0 and opens no third issue" "0:2" "$rc_two:$(jq 'length' "$RGF_STATE/issues.json")"
assert_eq "the oldest gets the comment, the newer none" "400:1 500:0" \
    "$(jq -r '[.[] | "\(.number):\(.comments | length)"] | sort | join(" ")' "$RGF_STATE/issues.json")"

# ─── a claim that cannot be made writes nothing ──────────────────────────────
# The plan's claim decision, ADR-048 §3.
# Given: the release's issue exists and the claim's store cannot be written (not a folder)
rgf_install "$TEST_TEMP_DIR/rgf-nomake"
rc_nm_prep=0; rgf_prepare || rc_nm_prep=$?
: > "$TEST_TEMP_DIR/not-a-folder"
# When
rc_nm=0; ZBUILD_CLAIM_STORE="$TEST_TEMP_DIR/not-a-folder" _invoke_failure_script publish || rc_nm=$?
# Then
assert_eq "the issue exists and the report exits 0" "0:1:0" "$rc_nm_prep:$(rgf_count "$REL_TITLE"):$rc_nm"
assert_eq "no comment is added without a claim" "0" "$(rgf_field "$REL_TITLE" '.comments | length')"
assert_contains_regex "the output says the claim was not made" \
    "$(cat "$OUT" "$ERR" | tr '[:upper:]' '[:lower:]')" "(no[^.]*claim|claim[^.]*(not|fail|could))"

# ─── [#2535/DSCLAM-1] a claimed release issue is not written ───────────────────
# Given: another run holds the claim on the release's issue
rgf_install "$TEST_TEMP_DIR/rgf-clam"
rc_clam_prep=0; rgf_prepare || rc_clam_prep=$?
n_clam="$(rgf_field "$REL_TITLE" .number)"
rgf_claim_other "$n_clam" || true
# When
rc_clam=0; _invoke_failure_script publish || rc_clam=$?
# Then
assert_eq "[#2535/DSCLAM-1] the issue exists and the report exits 0" "0:1:0" "$rc_clam_prep:$(rgf_count "$REL_TITLE"):$rc_clam"
assert_eq "[#2535/DSCLAM-1] no comment is added to the issue" "0" "$(rgf_field "$REL_TITLE" '.comments | length')"
assert_contains_regex "[#2535/DSCLAM-1] the output says another run holds the claim" \
    "$(cat "$OUT" "$ERR" | tr '[:upper:]' '[:lower:]')" \
    "((another|other) run[^.]*(claim|hold|working)|claimed by (another|other)|is held by)"
assert_eq "[#2535/DSCLAM-1] and the other run keeps its claim" "yes" "$(rgf_claimed "$n_clam")"

# ─── [#2535/DSCLAR-1] the report holds the claim while it writes ───────────────
# Given: no run holds the claim on the release's issue
rgf_install "$TEST_TEMP_DIR/rgf-clar"
rgf_prepare || true
n_clar="$(rgf_field "$REL_TITLE" .number)"
: > "$RGF_STATE/writes.log"
# When
_invoke_failure_script publish || true
# Then
assert_eq "[#2535/DSCLAR-1] the comment is written while the issue carries the claim" \
    "comment ${n_clar} claimed=yes" "$(rgf_writes)"
assert_eq "[#2535/DSCLAR-1] the claim is gone afterwards" "no" "$(rgf_claimed "$n_clar")"

# _config_fix <dir> <maintainer> — a fixture checkout whose config names that maintainer
_config_fix() {
    mkdir -p "$1/.zbuild"
    git init -q "$1"
    git -C "$1" -c user.email=t@t -c user.name=t commit -q --allow-empty -m fixture
    local d; for d in scripts core config plugins; do ln -s "$REPO_ROOT/$d" "$1/$d"; done
    printf '%s\n' "$REL_VER" > "$1/VERSION"
    printf 'release:\n  maintainer: "%s"\n' "$2" > "$1/.zbuild/config.yaml"
}
_mention_count() { grep -cE "(^|[^A-Za-z0-9_\`])@$2([^A-Za-z0-9-]|\$)" <<< "$1" || true; }

# ─── [#2535/DSMENT-1] a failure comment mentions the maintainer ───────────────
# Given: the release's issue was opened by someone else and mentions nobody; no maintainer in config
rgf_install "$TEST_TEMP_DIR/rgf-ment"
rgf_seed 999 "$REL_TITLE" OPEN ""
# When
_invoke_failure_script publish || true
# Then
assert_eq "[#2535/DSMENT-1] with none configured the comment mentions the repository's owner" "1" \
    "$(( $(_mention_count "$(rgf_comments "$REL_TITLE")" "$MAINT") > 0 ))"
# Given: the same, with a configured maintainer who is not the owner
_config_fix "$TEST_TEMP_DIR/ment-fix" hubot-jane
rgf_install "$TEST_TEMP_DIR/rgf-ment-cf"
rgf_seed 999 "$REL_TITLE" OPEN ""
# When
FIX="$TEST_TEMP_DIR/ment-fix" _invoke_failure_script publish || true
# Then
ment_cf="$(rgf_comments "$REL_TITLE")"
assert_eq "[#2535/DSMENT-1] the comment mentions the configured maintainer, not the owner" "1:0" \
    "$(( $(_mention_count "$ment_cf" hubot-jane) > 0 )):$(_mention_count "$ment_cf" "$MAINT")"

# ─── [#2535/DSMENF-1] a failure is still reported when nobody can be named ────
# Given: the release's issue exists and the configured maintainer is not a GitHub login
_config_fix "$TEST_TEMP_DIR/menf-fix" "jane doe, @all"
rgf_install "$TEST_TEMP_DIR/rgf-menf"
rgf_seed 999 "$REL_TITLE" OPEN ""
# When
rc_menf=0; FIX="$TEST_TEMP_DIR/menf-fix" _invoke_failure_script publish || rc_menf=$?
# Then
menf="$(rgf_comments "$REL_TITLE")"
assert_eq "[#2535/DSMENF-1] the report exits 0" "0" "$rc_menf"
assert_contains "[#2535/DSMENF-1] the comment names the job" "$menf" "publish"
assert_contains "[#2535/DSMENF-1] and links its run" "$menf" "$RUN_LINK"
assert_eq "[#2535/DSMENF-1] it mentions nobody" "0" "$(grep -c '@' <<< "$menf" || true)"
menf_said="$(cat "$OUT" "$ERR" | tr '[:upper:]' '[:lower:]')"
assert_contains_regex "[#2535/DSMENF-1] the run says nobody is mentioned" \
    "$menf_said" "(no maintainer to mention|nobody (is |was )?mentioned|without (a |the )?mention)"
assert_contains_regex "[#2535/DSMENF-1] and why: the configured maintainer is not a GitHub login" \
    "$menf_said" "(release\.maintainer.*not a github login|not a github login.*release\.maintainer)"

# ─── [#2535/DSCLSG-1] a release ended by TERM gives up its claim ──────────────
# Given: the report holds the claim and is inside its comment, where the fake's hook waits
rgf_install "$TEST_TEMP_DIR/rgf-clsg"
rgf_seed 999 "$REL_TITLE" OPEN ""
CLSG="$TEST_TEMP_DIR/clsg"; mkdir -p "$CLSG"
mkfifo "$CLSG/ready" "$CLSG/hold" "$CLSG/out"
cat > "$CLSG/hook.sh" <<HOOK
echo writing > "$CLSG/ready"
exec 3<> "$CLSG/hold"
read -r -t 60 -u 3 _ || true
HOOK
exec 7<> "$CLSG/ready"
set -m   # the run gets a process group of its own, as a cancelled job does
# fd 8 is the pipe itself, held by every process of the run: the report's own output goes to files
{ set +e; RGF_ON_COMMENT="$CLSG/hook.sh" _invoke_failure_script publish 8>&1; echo exited > "$CLSG/ready"; cat "$OUT" "$ERR"; } > "$CLSG/out" 2>&1 &
clsg_pid=$!
set +m
exec 6< "$CLSG/out"
clsg_state=""; read -r -t 60 -u 7 clsg_state || true
clsg_before="$(rgf_claimed 999)"
# When
kill -TERM -- "-$clsg_pid" 2>/dev/null || true
clsg_eof=0; read -r -t 60 -d '' -u 6 _ || clsg_eof=$?   # EOF once every process of the run is gone
wait "$clsg_pid" 2>/dev/null || true
exec 6<&- 7<&-
# Then
assert_eq "[#2535/DSCLSG-1] the run was writing, holding the claim" "writing:yes" "$clsg_state:$clsg_before"
assert_eq "[#2535/DSCLSG-1] every process of the run ended" "1" "$clsg_eof"
assert_eq "[#2535/DSCLSG-1] the issue no longer carries the claim label" "no" "$(rgf_claimed 999)"

# ─── [#2535/DSNOLR-1] reporting creates no lock besides the release lock ───────
# Given: no issue yet, so the report opens it too
rgf_install "$TEST_TEMP_DIR/rgf-nolr"
# When
_invoke_failure_script publish || true
# Then
assert_eq "[#2535/DSNOLR-1] the report ran, opening the issue" "1" "$(rgf_count "$REL_TITLE")"
assert_eq "[#2535/DSNOLR-1] the only lock ref it creates, if any, is the release lock" "" "$(rgf_extra_locks)"

# ─── [#2535/DSRFRO-1] a held release lock does not stop the report ─────────────
# Given: no issue for the release, and the release lock taken (by the lock's own code)
rgf_install "$TEST_TEMP_DIR/rgf-held"
rc_held_take=0; _in_ci bash -c 'source scripts/lib/release-lock.sh; release_lock_take' || rc_held_take=$?
held_refs="$(rgf_refs)"
# When
_invoke_failure_script publish || true
# Then
assert_eq "[#2535/DSRFRO-1] the release lock was held when the report ran" "0:yes" "$rc_held_take:$([[ -n "$held_refs" ]] && echo yes || echo no)"
assert_eq "[#2535/DSRFRO-1] the release's issue is opened" "1" "$(rgf_count "$REL_TITLE")"
assert_contains "[#2535/DSRFRO-1] it has a comment naming the failed job" "$(rgf_comments "$REL_TITLE")" "publish"
assert_contains "[#2535/DSRFRO-1] and linking to its run" "$(rgf_comments "$REL_TITLE")" "$RUN_LINK"

# ─── no lock of another run's opening stops the report ────────
# Given: another run is inside its `issue create`, where the fake runs the hook below
rgf_install "$TEST_TEMP_DIR/rgf-racr"
RACR="$TEST_TEMP_DIR/racr"
mkdir -p "$RACR"
cat > "$RACR/hook.sh" <<HOOK
cd "$FIX" || exit 1
unset NO_GITHUB ZBUILD_RELEASE_LOCK_HELD
export ZBUILD_REPO_ROOT="$FIX" ZBUILD_RELEASE_VERSION_FILE="$FIX/VERSION" ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins"
export GITHUB_SERVER_URL="$RUN_URL_SERVER" GITHUB_REPOSITORY="$RUN_URL_REPO" GITHUB_RUN_ID="$RUN_URL_ID"
rc=0; bash scripts/release-report-failure.sh publish > "$RACR/out" 2>&1 || rc=\$?
echo "\$rc" > "$RACR/rc"
jq -r '[.[].comments[]?] | length' "\$RGF_STATE/issues.json" > "$RACR/comments"
HOOK
# When
RGF_ON_CREATE="$RACR/hook.sh" rgf_prepare || true
# Then
assert_eq "the report ran, exited 0 and reported its failure" "0:1" \
    "$(cat "$RACR/rc" 2>/dev/null || echo never-ran):$(cat "$RACR/comments" 2>/dev/null || true)"

# ─── two failed jobs, one after the other, share one issue ────
# Given: the release has no issue, and one failed job has been reported
rgf_install "$TEST_TEMP_DIR/rgf-twic"
_invoke_failure_script open-release-pr || true
# When
_invoke_failure_script publish || true
# Then
twic="$(rgf_comments "$REL_TITLE")"
assert_eq "exactly one issue has the release's title" "1" "$(rgf_count "$REL_TITLE")"
assert_contains "it holds the first job's comment" "$twic" "open-release-pr"
assert_contains "and the second job's" "$twic" "publish"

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

# ─── the maintainer is the owner of the repository gh names ───
# Given: no owner preset, and no issue for the release
rgf_install "$TEST_TEMP_DIR/rgf-bare"
_seed_around_tag
_tagged_fix "$TEST_TEMP_DIR/bare-fix"
# When
_report_bare "$TEST_TEMP_DIR/bare-fix" || true
# Then
assert_contains_regex "with no owner preset, the issue @mentions the repository's owner" \
    "$(rgf_field "$REL_TITLE" '.body // ""')" "(^|[^A-Za-z0-9_\`])@octo-org([^A-Za-z0-9-]|\$)"

# Cleanup — everything lives under $TEST_TEMP_DIR; nothing outside it changed.
cleanup_test_env
print_test_results
exit $((FAIL > 0))
