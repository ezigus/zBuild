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
# DSSCHP-1: the weekly caller grants issues write to the jobs it calls
# DSROLD-1: an old closed issue with the exact title is the one reported on
# DSSRFR-1: a failed issue search opens nothing and says why
# DSCADN-1: an early failure of a minor release opens the minor version's issue
# DSMRGF-1: a failed publish of a merged release is reported on the merged version's issue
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
unset GITHUB_ENV ZBUILD_RELEASE_ISSUE ZBUILD_VERSION_CADENCE   # a CI job's own must not reach a run here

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

# The report runs in a fixture checkout, its VERSION the fixture's own, never the real one's.
FIX="$TEST_TEMP_DIR/fixrepo"
mkdir -p "$FIX"
git init -q "$FIX"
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

# ─── [#2535/DSRFRP-1] the report comments the job name and the run link ───────
# Given
rgf_install "$TEST_TEMP_DIR/rgf-frp"
rgf_seed 7 "$REL_TITLE" OPEN ""
# When
rc_frp=0; _invoke_failure_script publish || rc_frp=$?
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
# Given: the search by title fails; every other gh call works
rgf_install "$TEST_TEMP_DIR/rgf-srfr"
rgf_seed 101 "add scheduled release workflow" CLOSED "2026-07-05T10:00:00Z"
# When
RGF_FAIL_SEARCH=1 _invoke_failure_script publish || true
# Then
assert_eq "[#2535/DSSRFR-1] no issue is opened" "1" "$(jq 'length' "$RGF_STATE/issues.json")"
assert_eq "[#2535/DSSRFR-1] no issue create call was made" "0" "$(grep -c '^issue create' <<< "$(rgf_calls)" || true)"
assert_contains "[#2535/DSSRFR-1] the run says the issue search failed" \
    "$(cat "$OUT" "$ERR" | tr '[:upper:]' '[:lower:]')" "search"   # the fake gh's own error text holds no "search"

# ─── [#2535/DSSRFR-1] a search at the 1000 limit is a failed search ────────────
for near in 999 1000; do
    # Given: the title search returns $near issues, none with the exact title
    rgf_install "$TEST_TEMP_DIR/rgf-srfr-$near"
    rgf_seed_near "$near" "$REL_TITLE"
    # When
    _invoke_failure_script publish || true
    # Then
    if (( near < 1000 )); then
        assert_eq "[#2535/DSSRFR-1] $near results, under the limit: the issue is opened" "1" "$(rgf_count "$REL_TITLE")"
    else
        assert_eq "[#2535/DSSRFR-1] $near results: no issue is opened" "0" "$(rgf_count "$REL_TITLE")"
        assert_eq "[#2535/DSSRFR-1] $near results: no issue create call was made" "0" "$(grep -c '^issue create' <<< "$(rgf_calls)" || true)"
        assert_contains "[#2535/DSSRFR-1] $near results: the run says why, naming the search" \
            "$(cat "$OUT" "$ERR" | tr '[:upper:]' '[:lower:]')" "search"
    fi
done

# ─── [#2535/DSROLD-1] an old closed issue with the exact title gets the comment ─
# Given: a closed issue titled for the release, 150 newer issues, and a near title
rgf_install "$TEST_TEMP_DIR/rgf-old"
rgf_seed 5 "$REL_TITLE" CLOSED "2025-01-01T00:00:00Z"
jq -c --arg t "${REL_TITLE}.1" '. + [range(1000; 1150) | {number: ., title: ("later work " + tostring), body: "", state: "OPEN", closedAt: null, labels: [], comments: []}]
    + [{number: 1200, title: $t, body: "near", state: "OPEN", closedAt: null, labels: [], comments: []}]' \
    "$RGF_STATE/issues.json" > "$RGF_STATE/issues.next" && mv "$RGF_STATE/issues.next" "$RGF_STATE/issues.json"
old_total="$(jq 'length' "$RGF_STATE/issues.json")"
# When
rc_old=0; _invoke_failure_script publish || rc_old=$?
# Then
assert_eq "[#2535/DSROLD-1] the report exits 0" "0" "$rc_old"
assert_contains "[#2535/DSROLD-1] the old closed issue gets the failure comment" "$(rgf_comments "$REL_TITLE")" "$RUN_LINK"
assert_eq "[#2535/DSROLD-1] no new issue is opened" "$old_total" "$(jq 'length' "$RGF_STATE/issues.json")"
assert_eq "[#2535/DSROLD-1] no issue create call was made" "0" "$(grep -c '^issue create' <<< "$(rgf_calls)" || true)"
assert_eq "[#2535/DSROLD-1] the near-title issue is left untouched" "OPEN:0" \
    "$(rgf_field "${REL_TITLE}.1" '"\(.state):\(.comments | length)"')"

# ─── release.yml: the workflow's own steps, parsed from the file ──────────────
WF="$REPO_ROOT/.github/workflows/release.yml"
WF_JSON="$TEST_TEMP_DIR/release-workflow.json"
# _yaml_json <file.yml> <out.json> — "null" when nothing here can parse it, so its assertions fail
_yaml_json() {
    if python3 -c "import yaml, json, sys; json.dump(yaml.safe_load(open(sys.argv[1])), sys.stdout)" "$1" > "$2" 2>/dev/null; then :
    elif yq -o=json '.' "$1" > "$2" 2>/dev/null; then :
    else printf 'null' > "$2"; fi
}
_yaml_json "$WF" "$WF_JSON"
WF_JOBS=()
while IFS= read -r _j; do [[ -n "$_j" ]] && WF_JOBS+=("$_j"); done < <(jq -r '(.jobs // {}) | keys[]' "$WF_JSON")
assert_eq "[#2535/DSRYML-1] release.yml parses to at least one job" "yes" "$([[ ${#WF_JOBS[@]} -gt 0 ]] && echo yes || echo no)"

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
for job in "${WF_JOBS[@]}"; do
    # Given: the job's last step, and the release's issue
    rgf_install "$TEST_TEMP_DIR/rgf-yml-$job"
    rgf_seed 7 "$REL_TITLE" OPEN ""
    step_if="$(jq -r --arg j "$job" '.jobs[$j].steps[-1].if // "" | tostring | gsub("^\\s+|\\s+$"; "")' "$WF_JSON")"
    step_run="$(jq -r --arg j "$job" '.jobs[$j].steps[-1].run // ""' "$WF_JSON")"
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
    assert_contains_regex "[#2535/DSRYML-1] ${job}: the last step calls the report script with the job's name" \
        "$step_run" "release-report-failure\\.sh[[:space:]]+${job}([[:space:]]|\$)"
    assert_eq "[#2535/DSRYML-1] ${job}: running that step exits 0" "0" "$rc_yml"
    assert_contains "[#2535/DSRYML-1] ${job}: the release's issue gets a comment naming the job" "$(rgf_comments "$REL_TITLE")" "$job"
    # the fake gh needs no token, the real one does: the step's env (workflow, job, step) must give it the run's
    has_token="$(jq -r --arg j "$job" '((.env // {}) + (.jobs[$j].env // {}) + (.jobs[$j].steps[-1].env // {})) as $e
        | ($e.GH_TOKEN // $e.GITHUB_TOKEN // "") | tostring
        | if test("^\\s*\\$\\{\\{\\s*(secrets\\.GITHUB_TOKEN|github\\.token)\\s*\\}\\}\\s*$") then "yes" else "no" end' "$WF_JSON")"
    assert_eq "[#2535/DSRYML-1] ${job}: the report step gives gh the run's token" "yes" "$has_token"
done

# Given: every step of every job that calls the report script (the last steps above and any other)
report_ifs="$(jq -r '(.jobs // {}) | to_entries[] | .key as $j | .value.steps[]?
    | select((.run // "") | contains("release-report-failure.sh"))
    | "\($j)\t\(.if // "" | tostring | gsub("\n"; " ") | gsub("\\$\\{\\{|\\}\\}"; "") | gsub("^\\s+|\\s+$"; ""))"' "$WF_JSON")"
assert_eq "[#2535/DSRYML-1] release.yml has a step that calls the report script" "yes" "$([[ -n "$report_ifs" ]] && echo yes || echo no)"
# When: each such step's condition is read for a job that has not failed
ungated=""
while IFS=$'\t' read -r job cond; do
    [[ -n "$job" ]] || continue
    # only "failure()", alone or narrowed by &&, is false for a job that has not failed
    [[ "$cond" =~ ^failure\(\)([[:space:]]*\&\&.*)?$ && "$cond" != *"||"* ]] || ungated+="${job}: '${cond}'; "
done <<< "$report_ifs"
# Then
assert_eq "[#2535/DSRYML-1] no report step can run for a job that has not failed" "" "$ungated"

# ─── [#2535/DSRYMP-1] the token of each reporting job can write issues ────────
# Given: the workflow's permissions, the workflow's own and each job's own block
# When: each job's effective permissions are resolved (the job's block replaces the workflow's)
for job in "${WF_JOBS[@]}"; do
    eff="$(jq -r --arg j "$job" '(.jobs[$j].permissions // .permissions) as $p
        | if $p == "write-all" then "write" elif ($p | type) == "object" then ($p.issues // "none") else "none" end' "$WF_JSON")"
    # Then
    assert_eq "[#2535/DSRYMP-1] ${job}: its token can write issues" "write" "$eff"
done

# ─── [#2535/DSSCHP-1] the weekly run lets its release jobs write issues ───────
# Given: the weekly workflow, which calls release.yml
WEEKLY="$REPO_ROOT/.github/workflows/zbuild-release-scheduled.yml"
WEEKLY_JSON="$TEST_TEMP_DIR/weekly-workflow.json"
_yaml_json "$WEEKLY" "$WEEKLY_JSON"
# When: the permissions of each job that calls release.yml are resolved
callers="$(jq -r '. as $w | (.jobs // {}) | to_entries[] | select(.value.uses == "./.github/workflows/release.yml")
    | (.value.permissions // $w.permissions) as $p
    | if $p == "write-all" then "write" elif ($p | type) == "object" then ($p.issues // "none") else "none" end' "$WEEKLY_JSON")"
# Then
assert_eq "[#2535/DSSCHP-1] the calling job grants issues write" "write" "$callers"

# _jobs_running <text> — the release.yml jobs with a step whose run text holds it, one per line
_jobs_running() {
    jq -r --arg t "$1" '(.jobs // {}) | to_entries[]
        | select([.value.steps[]?.run // ""] | join("\n") | contains($t)) | .key' "$WF_JSON"
}
# _gh_value <job> <cadence> <version> <expression> — what GitHub puts for ${{ expression }}: the
# run's cadence; a version output of a step this job has (<version>, empty when never produced);
# nothing for a step it does not have; any other expression is GitHub's own → dummy.
_gh_value() {
    local job="$1" cadence="$2" version="$3" expr="$4" id
    if [[ "$expr" == *inputs.cadence* ]]; then printf '%s' "$cadence"; return 0; fi
    if [[ "$expr" =~ steps\.([A-Za-z0-9_-]+)\.outputs\.([A-Za-z0-9_-]+) ]]; then
        id="${BASH_REMATCH[1]}"
        [[ -n "$version" ]] || return 0   # early failure: no step produced an output
        jq -e --arg j "$job" --arg i "$id" 'any(.jobs[$j].steps[]?; .id == $i)' "$WF_JSON" >/dev/null || return 0
        if [[ "${BASH_REMATCH[2]}" == version ]]; then printf '%s' "$version"; return 0; fi
    fi
    printf 'dummy'
}
# _gh_expand <job> <cadence> <version> <text> — every ${{ }} in the text, as GitHub would fill it
_gh_expand() {
    local text="$4" out="" expr
    while [[ "$text" == *'${{'*'}}'* ]]; do
        out+="${text%%'${{'*}"; text="${text#*'${{'}"
        expr="${text%%'}}'*}"; text="${text#*'}}'}"
        out+="$(_gh_value "$1" "$2" "$3" "$expr")"
    done
    printf '%s' "$out$text"
}
# _report_step <job> <cadence> <version> [NAME=value…] — run the job's failure step as GitHub would:
# its run text and its env; the extra pairs are what earlier steps wrote to GITHUB_ENV.
_report_step() {
    local job="$1" cadence="$2" version="$3" cond run k v
    shift 3
    cond="$(jq -r --arg j "$job" '.jobs[$j].steps[-1].if // ""' "$WF_JSON")"
    run="$(jq -r --arg j "$job" '.jobs[$j].steps[-1].run // ""' "$WF_JSON")"
    [[ "$cond" == *"failure()"* ]] && grep -qF "release-report-failure.sh" <<< "$run" || return 99
    run="$(_gh_expand "$job" "$cadence" "$version" "$run")"
    local -a envs=()
    while IFS=$'\t' read -r k v; do
        [[ -n "$k" ]] || continue
        envs+=("$k=$(_gh_expand "$job" "$cadence" "$version" "$v")")
    done < <(jq -r --arg j "$job" '((.env // {}) + (.jobs[$j].env // {}) + (.jobs[$j].steps[-1].env // {}))
        | to_entries[] | "\(.key)\t\(.value)"' "$WF_JSON")
    _in_ci env "$@" ${envs[@]+"${envs[@]}"} bash -c "$run"
}

# ─── [#2535/DSCADN-1] an early failure opens the issue under the run's cadence ─
# Given: a release that fails before its version was computed; VERSION still names the last one.
# The preparing job is the one that passes release.sh the empty-week flag.
prep_job="$(_jobs_running '--skip-if-no-issues')"
assert_eq "[#2535/DSCADN-1] release.yml has one job that prepares the release" "1" "$(grep -c . <<< "$prep_job" || true)"
# minor from anchor 1.0 is 1.1.0.0; a patch run (the other cadence) is the seams' own 1.0.1.5
for pair in "minor:Release v1.1.0.0" "patch:${REL_TITLE}"; do
    cad="${pair%%:*}"; want="${pair#*:}"
    rgf_install "$TEST_TEMP_DIR/rgf-cadn-$cad"
    # When
    _report_step "$prep_job" "$cad" "" || true
    # Then
    assert_eq "[#2535/DSCADN-1] ${cad} run: the opened issue is titled '${want}'" "$want" "$(jq -r '[.[].title] | join(",")' "$RGF_STATE/issues.json")"
done

# ─── [#2535/DSMRGF-1] a failed publish of a merged release: the merged version's issue ─
# Given: release.sh prepared the release (writing VERSION and opening its issue); more issues have
# closed since, so a fresh count would name another version
rgf_install "$TEST_TEMP_DIR/rgf-mrg"
rgf_seed 101 "add scheduled release workflow" CLOSED "2026-07-05T10:00:00Z"
mock_binary "stub-ok" 'exit 0'
cp "$REPO_ROOT/CHANGELOG.md" "$TEST_TEMP_DIR/mrg-CHANGELOG.md"
rm -f "$FIX/VERSION"
: > "$TEST_TEMP_DIR/mrg-github-env"
rc_mrg_prep=0
(
    cd "$REPO_ROOT"
    export ZBUILD_REPO_ROOT="$REPO_ROOT" ZBUILD_RELEASE_LOCK_HELD=1
    export ZBUILD_GH_CMD="$TEST_TEMP_DIR/bin/gh" ZBUILD_GH_RELEASE_CMD="$TEST_TEMP_DIR/bin/gh"
    export ZBUILD_GIT_CMD="$TEST_TEMP_DIR/bin/stub-ok" ZBUILD_DOC_PUBLISH_CMD="$TEST_TEMP_DIR/bin/stub-ok"
    export ZBUILD_RELEASE_VERSION_FILE="$FIX/VERSION" ZBUILD_RELEASE_CHANGELOG="$TEST_TEMP_DIR/mrg-CHANGELOG.md"
    export ZBUILD_WIKI_REMOTE="https://example.com/fake.wiki.git"
    export GITHUB_ENV="$TEST_TEMP_DIR/mrg-github-env"
    bash "$REPO_ROOT/scripts/release.sh"
) > "$OUT" 2> "$ERR" || rc_mrg_prep=$?
assert_eq "[#2535/DSMRGF-1] prepare exits 0" "0" "$rc_mrg_prep"
prep_env=()
while IFS= read -r line; do [[ "$line" == *=* ]] && prep_env+=("$line"); done < "$TEST_TEMP_DIR/mrg-github-env"
merged_issues="$TEST_TEMP_DIR/mrg-issues.json"
cp "$RGF_STATE/issues.json" "$merged_issues"
pub_jobs="$(_jobs_running 'release.sh --force --merged')"
assert_eq "[#2535/DSMRGF-1] release.yml has a job that publishes a merged release" "yes" "$([[ -n "$pub_jobs" ]] && echo yes || echo no)"
while IFS= read -r pub_job; do
    [[ -n "$pub_job" ]] || continue
    cp "$merged_issues" "$RGF_STATE/issues.json"
    # the job that prepared the release still has what prepare wrote to GITHUB_ENV; another job does not
    job_env=()
    if [[ "$pub_job" == "$prep_job" ]]; then job_env=(${prep_env[@]+"${prep_env[@]}"}); fi
    # When: the job publishing the merged release fails
    rc_mrg=0; ZBUILD_VERSION_ISSUES_SINCE=9 _report_step "$pub_job" patch "v${REL_VER}" ${job_env[@]+"${job_env[@]}"} < /dev/null || rc_mrg=$?
    # Then
    assert_eq "[#2535/DSMRGF-1] ${pub_job}: its failure step exits 0" "0" "$rc_mrg"
    mrg_comments="$(rgf_comments "$REL_TITLE")"
    assert_contains "[#2535/DSMRGF-1] ${pub_job}: the merged version's issue gets a comment naming the job" "$mrg_comments" "$pub_job"
    assert_contains "[#2535/DSMRGF-1] ${pub_job}: the comment links the run" "$mrg_comments" "$RUN_LINK"
    assert_eq "[#2535/DSMRGF-1] ${pub_job}: no issue for another version is opened" "$REL_TITLE" \
        "$(jq -r '[.[].title | select(startswith("Release v"))] | join(",")' "$RGF_STATE/issues.json")"
done <<< "$pub_jobs"

# Cleanup — everything lives under $TEST_TEMP_DIR; nothing outside it changed.
cleanup_test_env
print_test_results
exit $((FAIL > 0))
