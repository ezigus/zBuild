#!/usr/bin/env bash
# tests/integration/release-report-failure-test.sh
# A failure in the weekly release is reported on the release's own issue (ADR-048, #2535):
# scripts/release-report-failure.sh <job> and the release.yml steps that call it.
# gh is a FAKE (tests/lib/release-gh-fake.sh) that keeps what our code writes to it.
#
# DSRFRP-1: the report comments the job name and the run link on the release's issue
# DSRFRO-1: the report opens the issue first when it does not exist yet
# DSRFRX-1: the report exits 0 when GitHub cannot be reached
# DSRYML-1: a failed job of release.yml reports itself; a job that did not fail does not
# DSRYMP-1: the token of each reporting job can write issues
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

# One version both ways the script may learn it: RELEASE_VERSION, or the versioning backend.
REL_VER="1.0.1.5"
REL_TITLE="Release v${REL_VER}"
export ZBUILD_RELEASE_REPO="ezigus/zBuild"
export ZBUILD_VERSION_ANCHOR="1.0" ZBUILD_VERSION_RELEASE_COUNT="1" ZBUILD_VERSION_ISSUES_SINCE="5"
export ZBUILD_RELEASE_SINCE="2026-07-04T00:00:00Z" ZBUILD_RELEASE_LAST_TAG="v1.0.0"
RUN_URL_SERVER="https://github.example"
RUN_URL_REPO="acme/widgets"
RUN_URL_ID="987654"
RUN_LINK="${RUN_URL_SERVER}/${RUN_URL_REPO}/actions/runs/${RUN_URL_ID}"

# _in_ci <command…> — as a workflow step runs it: the fake gh, the run's variables, no NO_GITHUB.
# Subshell: nothing it exports outlives the call. stdout → $OUT, stderr → $ERR.
OUT="$TEST_TEMP_DIR/run.out"; ERR="$TEST_TEMP_DIR/run.err"
_in_ci() {
    (
        cd "$REPO_ROOT"
        unset NO_GITHUB
        export ZBUILD_REPO_ROOT="$REPO_ROOT" ZBUILD_GH_CMD="$TEST_TEMP_DIR/bin/gh" RELEASE_VERSION="$REL_VER"
        export GITHUB_SERVER_URL="$RUN_URL_SERVER" GITHUB_REPOSITORY="$RUN_URL_REPO" GITHUB_RUN_ID="$RUN_URL_ID"
        "$@"
    ) > "$OUT" 2> "$ERR"
}
_report() { _in_ci bash "$REPO_ROOT/scripts/release-report-failure.sh" "$@"; }

# ─── [#2535/DSRFRP-1] the report comments the job name and the run link ───────
# Given
rgf_install "$TEST_TEMP_DIR/rgf-frp"
rgf_seed 7 "$REL_TITLE" OPEN ""
# When
rc_frp=0; _report publish || rc_frp=$?
# Then
frp_comments="$(rgf_comments "$REL_TITLE")"
assert_eq "[#2535/DSRFRP-1] the report exits 0" "0" "$rc_frp"
assert_contains "[#2535/DSRFRP-1] the issue holds a comment with the job's name" "$frp_comments" "publish"
assert_contains "[#2535/DSRFRP-1] the comment holds the run's link" "$frp_comments" "$RUN_LINK"

# ─── [#2535/DSRFRO-1] the report opens the issue first when it does not exist ──
# Given: no issue titled for the release; issues closed since the last release
rgf_install "$TEST_TEMP_DIR/rgf-fro"
rgf_seed 101 "add scheduled release workflow" CLOSED "2026-07-05T10:00:00Z"
# When
rc_fro=0; _report open-release-pr || rc_fro=$?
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
rc_frx=0; RGF_FAIL_ALL=1 _report publish || rc_frx=$?
# Then
assert_eq "[#2535/DSRFRX-1] the report exits 0" "0" "$rc_frx"
frx_all="$(tr '[:upper:]' '[:lower:]' < "$OUT")$(tr '[:upper:]' '[:lower:]' < "$ERR")"
assert_contains_regex "[#2535/DSRFRX-1] a status line says the report could not be made" "$frx_all" 'report.*(could not|cannot|unable|failed|not reach)|(could not|cannot|unable|failed|not reach).*report'

# ─── release.yml: the workflow's own steps, parsed from the file ──────────────
WF="$REPO_ROOT/.github/workflows/release.yml"
WF_JSON="$TEST_TEMP_DIR/release-workflow.json"
if python3 -c "import yaml, json, sys; json.dump(yaml.safe_load(open(sys.argv[1])), sys.stdout)" "$WF" > "$WF_JSON" 2>/dev/null; then :
elif yq -o=json '.' "$WF" > "$WF_JSON" 2>/dev/null; then :
else printf 'null' > "$WF_JSON"; fi
assert_eq "[#2535/DSRYML-1] release.yml parses to its two jobs" "open-release-pr publish" \
    "$(jq -r '(.jobs // {}) | keys | sort | join(" ")' "$WF_JSON")"

# ─── [#2535/DSRYML-1] a failed job reports itself; a job that did not fail does not ─
# _step_runs <if-text> <failure|success> — GitHub's rule for a step's `if` given the job's status so far
# (only the status functions the workflow may use; any other text is taken as always true).
_step_runs() {
    local cond="$1" status="$2"
    case "$cond" in
        "failure()") [[ "$status" == failure ]] && echo runs || echo skipped ;;
        ""|"success()") [[ "$status" == success ]] && echo runs || echo skipped ;;
        *) echo runs ;;
    esac
}
for job in open-release-pr publish; do
    # Given: the job's last step, and the release's issue
    rgf_install "$TEST_TEMP_DIR/rgf-yml-$job"
    rgf_seed 7 "$REL_TITLE" OPEN ""
    step_if="$(jq -r --arg j "$job" '.jobs[$j].steps[-1].if // "" | tostring | gsub("^\\s+|\\s+$"; "")' "$WF_JSON")"
    step_run="$(jq -r --arg j "$job" '.jobs[$j].steps[-1].run // ""' "$WF_JSON")"
    n_calls="$(jq -r --arg j "$job" '[.jobs[$j].steps[]? | select((.run // "") | contains("release-report-failure.sh"))] | length' "$WF_JSON")"
    # When: the job fails, so its failure step runs (its run text, with ${{ }} expressions left to GitHub)
    run_text="$(sed -E 's/\$\{\{[^}]*\}\}//g' <<< "$step_run")"
    # Only a step that is the failure step is run here: any other last step is the job's own work.
    rc_yml=0
    if [[ "$step_if" == "failure()" ]] && grep -qF "release-report-failure.sh" <<< "$run_text"; then
        _in_ci bash -c "$run_text" || rc_yml=$?
    else
        rc_yml=99
    fi
    # Then
    assert_eq "[#2535/DSRYML-1] ${job}: the last step runs only when the job failed" "failure()" "$step_if"
    assert_eq "[#2535/DSRYML-1] ${job}: its condition is true for a failed job" "runs" "$(_step_runs "$step_if" failure)"
    assert_eq "[#2535/DSRYML-1] ${job}: its condition is false for a job that succeeded, so no report is made" "skipped" "$(_step_runs "$step_if" success)"
    assert_eq "[#2535/DSRYML-1] ${job}: exactly one step calls the report script" "1" "$n_calls"
    assert_contains_regex "[#2535/DSRYML-1] ${job}: the last step calls the report script with the job's name" \
        "$step_run" "release-report-failure\\.sh[[:space:]]+${job}([[:space:]]|\$)"
    assert_eq "[#2535/DSRYML-1] ${job}: running that step exits 0" "0" "$rc_yml"
    assert_contains "[#2535/DSRYML-1] ${job}: the release's issue gets a comment naming the job" "$(rgf_comments "$REL_TITLE")" "$job"
done

# ─── [#2535/DSRYMP-1] the token of each reporting job can write issues ────────
# Given: the workflow's permissions, the workflow's own and each job's own block
# When: each job's effective permissions are resolved (the job's block replaces the workflow's)
for job in open-release-pr publish; do
    eff="$(jq -r --arg j "$job" '(.jobs[$j].permissions // .permissions) as $p
        | if $p == "write-all" then "write" elif ($p | type) == "object" then ($p.issues // "none") else "none" end' "$WF_JSON")"
    # Then
    assert_eq "[#2535/DSRYMP-1] ${job}: its token can write issues" "write" "$eff"
done

# Cleanup — everything lives under $TEST_TEMP_DIR; nothing outside it changed.
cleanup_test_env
print_test_results
exit $((FAIL > 0))
