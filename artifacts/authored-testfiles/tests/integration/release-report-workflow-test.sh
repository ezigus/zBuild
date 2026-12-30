#!/usr/bin/env bash
# tests/integration/release-report-workflow-test.sh
# release.yml reports a failed job on the release's own issue (ADR-048, #2535).
# gh is a FAKE (tests/lib/release-gh-fake.sh) that keeps what our code writes to it.
#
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

print_test_header "release.yml — each failed release job reports itself (#2535)"
setup_test_env "release-report-workflow"
unset GITHUB_ENV ZBUILD_RELEASE_ISSUE ZBUILD_VERSION_CADENCE ZBUILD_RELEASE_MAINTAINER   # a CI job's own must not reach a run here

# One version both ways the script may learn it: RELEASE_VERSION, or the versioning backend.
REL_VER="1.0.1.5"
REL_TITLE="zbuild v${REL_VER}"
export ZBUILD_RELEASE_REPO="acme/widgets"   # the maintainer is its owner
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

mock_binary "stub-ok" 'exit 0'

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
assert_eq "[#2535/DSRFRP-1] release.yml parses to at least one job" "yes" "$([[ ${#WF_JOBS[@]} -gt 0 ]] && echo yes || echo no)"

# ─── [#2535/DSRFRP-1] a failed job reports itself; a job that did not fail does not ─
# _step_runs <if-text> <failure|success> [dry_run] [checkout outcome] — GitHub's rule for a step's
# `if`: && terms; a condition with no status function also needs success().
# A step outcome may be read only of the job's first checkout, $CO_ID.
_checkout_id() { jq -r --arg j "$1" '[.jobs[$j].steps[] | select((.uses // "") | startswith("actions/checkout"))][0].id // ""' "$WF_JSON"; }
_step_runs() {
    local cond="$1" status="$2" dry="${3:-false}" co="${4:-success}" term ok=1 has_status=""
    cond="${cond//'${{'/}"; cond="${cond//'}}'/}"
    [[ "$cond" != *"||"* ]] || { echo unreadable; return 0; }
    while IFS= read -r term; do
        term="${term#"${term%%[![:space:]]*}"}"; term="${term%"${term##*[![:space:]]}"}"
        case "$term" in
            "failure()") has_status=1; [[ "$status" == failure ]] || ok=0 ;;
            "success()") has_status=1; [[ "$status" == success ]] || ok=0 ;;
            "always()") has_status=1 ;;
            "inputs.dry_run != true"|"!inputs.dry_run"|"inputs.dry_run == false") [[ "$dry" == false ]] || ok=0 ;;
            "inputs.dry_run == true"|"inputs.dry_run") [[ "$dry" == true ]] || ok=0 ;;
            "steps.${CO_ID:-?}.outcome"*"== 'failure'") [[ "$co" == failure ]] || ok=0 ;;
            "steps.${CO_ID:-?}.outcome"*"!= 'failure'"|"steps.${CO_ID:-?}.outcome"*"== 'success'") [[ "$co" == success ]] || ok=0 ;;
            "") ;;
            *) ok=0 ;;   # any other term can be false on a real failed run
        esac
    done <<< "${cond//&&/$'\n'}"
    [[ -n "$has_status" || "$status" == success ]] || ok=0
    if (( ok )); then echo runs; else echo skipped; fi
}
# The release's issue is the one release.sh itself opens, preparing this version
rgf_install "$TEST_TEMP_DIR/rgf-yml-prep"
rgf_seed 101 "add scheduled release workflow" CLOSED "2026-07-05T10:00:00Z"
rc_yml_prep=0; rgf_prepare || rc_yml_prep=$?
assert_eq "[#2535/DSRFRP-1] prepare, which opens the release's issue, exits 0" "0" "$rc_yml_prep"
yml_issue="$(rgf_field "$REL_TITLE" .number)"
assert_contains_regex "[#2535/DSRFRP-1] prepare opens the release's issue" "$yml_issue" '^[0-9]+$'
yml_issues="$TEST_TEMP_DIR/yml-issues.json"
cp "$RGF_STATE/issues.json" "$yml_issues"
for job in "${WF_JOBS[@]}"; do
    # Given: the job's last step, and the release's issue as prepare left it
    rgf_install "$TEST_TEMP_DIR/rgf-yml-$job"
    cp "$yml_issues" "$RGF_STATE/issues.json"
    CO_ID="$(_checkout_id "$job")"
    step_if="$(jq -r --arg j "$job" '.jobs[$j].steps[-1].if // "" | tostring | gsub("^\\s+|\\s+$"; "")' "$WF_JSON")"
    step_run="$(jq -r --arg j "$job" '.jobs[$j].steps[-1].run // ""' "$WF_JSON")"
    # When: the job fails, so its failure step runs (its run text, with ${{ }} expressions left to GitHub)
    run_text="$(sed -E 's/\$\{\{[^}]*\}\}//g' <<< "$step_run")"
    # Only a step that is the failure step is run here: any other last step is the job's own work.
    rc_yml=0
    if [[ "$(_step_runs "$step_if" failure)" == runs ]] && grep -qF "release-report-failure.sh" <<< "$run_text"; then
        _in_ci bash -c "$run_text" || rc_yml=$?
    else
        rc_yml=99
    fi
    # Then
    assert_eq "[#2535/DSRFRP-1] ${job}: its condition is true for a failed job" "runs" "$(_step_runs "$step_if" failure)"
    assert_eq "[#2535/DSRFRP-1] ${job}: its condition is false for a job that succeeded, so no report is made" "skipped" "$(_step_runs "$step_if" success)"
    assert_contains_regex "[#2535/DSRFRP-1] ${job}: the last step calls the report script with the job's name" \
        "$step_run" "release-report-failure\\.sh[[:space:]]+${job}([[:space:]]|\$)"
    assert_eq "[#2535/DSRFRP-1] ${job}: running that step exits 0" "0" "$rc_yml"
    assert_contains "[#2535/DSRFRP-1] ${job}: the release's issue gets a comment naming the job" \
        "$(jq -r --arg n "$yml_issue" '.[] | select((.number | tostring) == $n) | .comments[]?.body' "$RGF_STATE/issues.json")" "$job"
    # the fake gh needs no token, the real one does: the step's env (workflow, job, step) must give it the run's
    has_token="$(jq -r --arg j "$job" '((.env // {}) + (.jobs[$j].env // {}) + (.jobs[$j].steps[-1].env // {})) as $e
        | ($e.GH_TOKEN // $e.GITHUB_TOKEN // "") | tostring
        | if test("^\\s*\\$\\{\\{\\s*(secrets\\.GITHUB_TOKEN|github\\.token)\\s*\\}\\}\\s*$") then "yes" else "no" end' "$WF_JSON")"
    assert_eq "[#2535/DSRFRP-1] ${job}: the report step gives gh the run's token" "yes" "$has_token"
done

# Given: every step of every job that calls the report script (the last steps above and any other)
report_ifs="$(jq -r '(.jobs // {}) | to_entries[] | .key as $j | .value.steps[]?
    | select((.run // "") | contains("release-report-failure.sh"))
    | "\($j)\t\(.if // "" | tostring | gsub("\n"; " ") | gsub("\\$\\{\\{|\\}\\}"; "") | gsub("^\\s+|\\s+$"; ""))"' "$WF_JSON")"
assert_eq "[#2535/DSRFRP-1] release.yml has a step that calls the report script" "yes" "$([[ -n "$report_ifs" ]] && echo yes || echo no)"
# When: each such step's condition is read for a job that has not failed
ungated=""
while IFS=$'\t' read -r job cond; do
    [[ -n "$job" ]] || continue
    # only "failure()", alone or narrowed by &&, is false for a job that has not failed
    [[ "$cond" =~ ^failure\(\)([[:space:]]*\&\&.*)?$ && "$cond" != *"||"* ]] || ungated+="${job}: '${cond}'; "
done <<< "$report_ifs"
# Then
assert_eq "[#2535/DSRFRP-1] no report step can run for a job that has not failed" "" "$ungated"

# ─── [#2535/DSRFRP-1] a job whose checkout failed can still report it ─────────
for job in "${WF_JOBS[@]}"; do
    # Given: the job's first checkout step fails, so the runner holds none of the scripts
    first_id="$(_checkout_id "$job")"; CO_ID="$first_id"
    # When: the later steps' conditions are read for that failure
    restored=no
    while IFS=$'\t' read -r uses cond; do
        [[ "$uses" == actions/checkout* ]] || continue
        [[ "$cond" == *"steps."* && "$cond" != *"steps.${first_id}.outcome"* ]] && continue
        [[ "$(_step_runs "$cond" failure false failure)" == runs ]] && restored=yes
    done < <(jq -r --arg j "$job" '([.jobs[$j].steps[] | select((.uses // "") | startswith("actions/checkout"))] | .[1:][]),
        empty | "\(.uses)\t\(.if // "" | tostring | gsub("\n"; " "))"' "$WF_JSON")
    report_if="$(jq -r --arg j "$job" '.jobs[$j].steps[-1].if // "" | tostring' "$WF_JSON")"
    # Then
    assert_eq "[#2535/DSRFRP-1] ${job}: a failed checkout is followed by one that restores the scripts" "yes" "$restored"
    assert_eq "[#2535/DSRFRP-1] ${job}: and the report step still runs" "runs" "$(_step_runs "$report_if" failure false failure)"
done

# ─── [#2535/DSRFRP-1] the token of each reporting job can write issues ────────
# Given: the workflow's permissions, the workflow's own and each job's own block
# When: each job's effective permissions are resolved (the job's block replaces the workflow's)
for job in "${WF_JOBS[@]}"; do
    eff="$(jq -r --arg j "$job" '(.jobs[$j].permissions // .permissions) as $p
        | if $p == "write-all" then "write" elif ($p | type) == "object" then ($p.issues // "none") else "none" end' "$WF_JSON")"
    # Then
    assert_eq "[#2535/DSRFRP-1] ${job}: its token can write issues" "write" "$eff"
done

# ─── [#2535/DSSCHD-1] the weekly run lets its release jobs write issues ───────
# Given: the weekly workflow, which calls release.yml
WEEKLY="$REPO_ROOT/.github/workflows/zbuild-release-scheduled.yml"
WEEKLY_JSON="$TEST_TEMP_DIR/weekly-workflow.json"
_yaml_json "$WEEKLY" "$WEEKLY_JSON"
# When: the permissions of each job that calls release.yml are resolved
callers="$(jq -r '. as $w | (.jobs // {}) | to_entries[] | select(.value.uses == "./.github/workflows/release.yml")
    | (.value.permissions // $w.permissions) as $p
    | if $p == "write-all" then "write" elif ($p | type) == "object" then ($p.issues // "none") else "none" end' "$WEEKLY_JSON")"
# Then
assert_eq "[#2535/DSSCHD-1] the calling job grants issues write" "write" "$callers"

# _jobs_running <text> — the release.yml jobs with a step whose run text holds it, one per line
_jobs_running() {
    jq -r --arg t "$1" '(.jobs // {}) | to_entries[]
        | select([.value.steps[]?.run // ""] | join("\n") | contains($t)) | .key' "$WF_JSON"
}
# _gh_value <job> <cadence> <version> <expression> — what GitHub puts for ${{ expression }}: the
# run's cadence; a version output of a step this job has (<version>, empty when never produced);
# nothing for a step it does not have; the dry_run input is $GH_DRY; any other expression → dummy.
_gh_value() {
    local job="$1" cadence="$2" version="$3" expr="$4" id
    if [[ "$expr" =~ ^[[:space:]]*inputs\.dry_run[[:space:]]*$ ]]; then printf '%s' "${GH_DRY:-false}"; return 0; fi
    if [[ "$expr" == *inputs.cadence* ]]; then printf '%s' "$cadence"; return 0; fi
    if [[ "$expr" == *inputs.skip_if_no_issues* ]]; then printf '%s' "${GH_SKIP:-false}"; return 0; fi
    if [[ "$expr" == *inputs.major* ]]; then return 0; fi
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

# ─── [#2535/DSRFRO-1] an early failure opens the issue under the run's cadence ─
# Given: a release that fails before its version was computed; VERSION still names the last one.
# The preparing job is the one that passes release.sh the empty-week flag.
prep_job="$(_jobs_running '--skip-if-no-issues')"
assert_eq "[#2535/DSRFRO-1] release.yml has one job that prepares the release" "1" "$(grep -c . <<< "$prep_job" || true)"
# minor from anchor 1.0 is 1.1.0.0; a patch run (the other cadence) is the seams' own 1.0.1.5
for pair in "minor:zbuild v1.1.0.0" "patch:${REL_TITLE}"; do
    cad="${pair%%:*}"; want="${pair#*:}"
    rgf_install "$TEST_TEMP_DIR/rgf-cadn-$cad"
    # When
    _report_step "$prep_job" "$cad" "" || true
    # Then
    assert_eq "[#2535/DSRFRO-1] ${cad} run: the opened issue is titled '${want}'" "$want" "$(jq -r '[.[].title] | join(",")' "$RGF_STATE/issues.json")"
    assert_contains "[#2535/DSRFRO-1] ${cad} run: the opened issue holds a comment naming the failed job" \
        "$(rgf_comments "$want")" "$prep_job"
    assert_contains "[#2535/DSRFRO-1] ${cad} run: and linking to its run" "$(rgf_comments "$want")" "$RUN_LINK"
done

# ─── a failed job of a dry run writes on no issue (step DSSTEP-8) ──────────────
CO_ID="$(_checkout_id "$prep_job")"
dry_if="$(jq -r --arg j "$prep_job" '.jobs[$j].steps[-1].if // "" | tostring' "$WF_JSON")"
dry_run_text="$(jq -r --arg j "$prep_job" '.jobs[$j].steps[-1].run // ""' "$WF_JSON")"
# _fail_dry <cadence> — the preparing job of a dry run fails; a report step whose condition holds then is run
_fail_dry() {
    if grep -qF "release-report-failure.sh" <<< "$dry_run_text" && [[ "$(_step_runs "$dry_if" failure true)" != skipped ]]; then
        GH_DRY=true _report_step "$prep_job" "$1" "" || true
    fi
}

# Given: the release workflow runs as a dry run; the release has no issue
rgf_install "$TEST_TEMP_DIR/rgf-dry"
# When
_fail_dry minor
# Then
assert_eq "dry run: no issue is opened or commented on" "0" "$(jq 'length' "$RGF_STATE/issues.json")"
assert_eq "dry run: no issue call writes anything" "0" "$(grep -cE '^issue (create|comment|close)' <<< "$(rgf_calls)" || true)"

# Given: a dry run of a patch release whose issue, opened by release.sh prepare, exists
rgf_install "$TEST_TEMP_DIR/rgf-dry-open"
cp "$yml_issues" "$RGF_STATE/issues.json"
dry_before="$(jq -cS '[.[] | {number, state, comments}]' "$RGF_STATE/issues.json")"
assert_eq "dry run: the release's issue exists before the dry run fails" "1" \
    "$(jq --arg t "$REL_TITLE" '[.[] | select(.title == $t)] | length' "$RGF_STATE/issues.json")"
# When
_fail_dry patch
# Then
assert_eq "dry run: with the release's issue there, no comment is added and no issue is opened" "$dry_before" \
    "$(jq -cS '[.[] | {number, state, comments}]' "$RGF_STATE/issues.json")"
assert_eq "dry run: with the release's issue there, no issue call writes anything" "0" \
    "$(grep -cE '^issue (create|comment|close)' <<< "$(rgf_calls)" || true)"

# Given: the same state, the run not a dry one — the case that shows the checks above can fail
rgf_install "$TEST_TEMP_DIR/rgf-dry-not"
cp "$yml_issues" "$RGF_STATE/issues.json"
# When
GH_DRY=false _report_step "$prep_job" patch "" || true
# Then
assert_contains "not a dry run: the same failure is commented on that issue" \
    "$(rgf_comments "$REL_TITLE")" "$prep_job"

# ─── [#2535/DSPUBV-1] a failed publish of a merged release: the merged version's issue ─
# Given: release.sh prepared the release (writing VERSION and opening its issue); more issues have
# closed since, so a fresh count would name another version
rgf_install "$TEST_TEMP_DIR/rgf-mrg"
rgf_seed 101 "add scheduled release workflow" CLOSED "2026-07-05T10:00:00Z"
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
assert_eq "[#2535/DSPUBV-1] prepare exits 0" "0" "$rc_mrg_prep"
prep_env=()
while IFS= read -r line; do [[ "$line" == *=* ]] && prep_env+=("$line"); done < "$TEST_TEMP_DIR/mrg-github-env"
merged_issues="$TEST_TEMP_DIR/mrg-issues.json"
cp "$RGF_STATE/issues.json" "$merged_issues"
pub_jobs="$(_jobs_running 'release.sh --force --merged')"
assert_eq "[#2535/DSPUBV-1] release.yml has a job that publishes a merged release" "yes" "$([[ -n "$pub_jobs" ]] && echo yes || echo no)"
while IFS= read -r pub_job; do
    [[ -n "$pub_job" ]] || continue
    cp "$merged_issues" "$RGF_STATE/issues.json"
    # the job that prepared the release still has what prepare wrote to GITHUB_ENV; another job does not
    job_env=()
    if [[ "$pub_job" == "$prep_job" ]]; then job_env=(${prep_env[@]+"${prep_env[@]}"}); fi
    # When: the job publishing the merged release fails
    rc_mrg=0; ZBUILD_VERSION_ISSUES_SINCE=9 _report_step "$pub_job" patch "v${REL_VER}" ${job_env[@]+"${job_env[@]}"} < /dev/null || rc_mrg=$?
    # Then
    assert_eq "[#2535/DSPUBV-1] ${pub_job}: its failure step exits 0" "0" "$rc_mrg"
    mrg_comments="$(rgf_comments "$REL_TITLE")"
    assert_contains "[#2535/DSPUBV-1] ${pub_job}: the merged version's issue gets a comment naming the job" "$mrg_comments" "$pub_job"
    assert_contains "[#2535/DSPUBV-1] ${pub_job}: the comment links the run" "$mrg_comments" "$RUN_LINK"
    assert_eq "[#2535/DSPUBV-1] ${pub_job}: no issue for another version is opened" "$REL_TITLE" \
        "$(jq -r '[.[].title | select(startswith("zbuild v"))] | join(",")' "$RGF_STATE/issues.json")"
done <<< "$pub_jobs"

# ─── [#2535/DSCVER-1] a failure is reported under the computed version ─────────
# Given: the prepare job computed a version, more issues have closed since, and no issue is open yet
rgf_install "$TEST_TEMP_DIR/rgf-cver"
# VERSION (1.0.0.3) and a fresh count (1.0.1.9) both name other versions than the computed one
printf '1.0.0.3\n' > "$FIX/VERSION"
# When: the job fails
rc_cver=0; ZBUILD_VERSION_ISSUES_SINCE=9 _report_step "$prep_job" patch "v${REL_VER}" || rc_cver=$?
# Then
assert_eq "[#2535/DSCVER-1] the failure step exits 0" "0" "$rc_cver"
assert_eq "[#2535/DSCVER-1] the only issue is titled for the computed version, not a recount" "$REL_TITLE" \
    "$(jq -r '[.[].title] | join(",")' "$RGF_STATE/issues.json")"
assert_contains "[#2535/DSCVER-1] and it holds the failure comment" "$(rgf_comments "$REL_TITLE")" "$RUN_LINK"
# Cleanup
printf '%s\n' "$REL_VER" > "$FIX/VERSION"

# _run_prepare_steps <cadence> <skip> — the preparing job's own lock and prepare steps, as GitHub runs
# them: each step's run text, its env filled in, GITHUB_ENV handed from one to the next.
_run_prepare_steps() {
    local cadence="$1" skip="$2" env_file="$TEST_TEMP_DIR/run-github-env" step run k v line
    : > "$env_file"; : > "$TEST_TEMP_DIR/run-github-output"
    printf '# Changelog\n' > "$TEST_TEMP_DIR/run-CHANGELOG.md"
    while IFS= read -r step; do
        run="$(GH_SKIP="$skip" _gh_expand "$prep_job" "$cadence" "v${REL_VER}" "$(jq -r '.run' <<< "$step")")"
        local -a envs=()
        while IFS=$'\t' read -r k v; do
            [[ -n "$k" ]] && envs+=("$k=$(GH_SKIP="$skip" _gh_expand "$prep_job" "$cadence" "v${REL_VER}" "$v")")
        done < <(jq -r '(.env // {}) | to_entries[] | "\(.key)\t\(.value)"' <<< "$step")
        while IFS= read -r line; do [[ "$line" == *=* ]] && envs+=("$line"); done < "$env_file"
        (
            cd "$REPO_ROOT" || exit 1
            unset NO_GITHUB
            export ZBUILD_REPO_ROOT="$REPO_ROOT" ZBUILD_GH_CMD="$TEST_TEMP_DIR/bin/gh" ZBUILD_GH_RELEASE_CMD="$TEST_TEMP_DIR/bin/gh"
            export ZBUILD_GIT_CMD="$TEST_TEMP_DIR/bin/stub-ok" ZBUILD_DOC_PUBLISH_CMD="$TEST_TEMP_DIR/bin/stub-ok"
            export ZBUILD_RELEASE_VERSION_FILE="$TEST_TEMP_DIR/run-VERSION" ZBUILD_RELEASE_CHANGELOG="$TEST_TEMP_DIR/run-CHANGELOG.md"
            export ZBUILD_WIKI_REMOTE="https://example.com/fake.wiki.git"
            export GITHUB_ENV="$env_file" GITHUB_OUTPUT="$TEST_TEMP_DIR/run-github-output"
            env ${envs[@]+"${envs[@]}"} bash -e -c "$run"
        ) > "$OUT" 2> "$ERR" || return 1
    done < <(jq -c --arg j "$prep_job" '.jobs[$j].steps[] | select((.run // "") as $r
        | ($r | contains("release_lock_take")) or (($r | contains("--skip-if-no-issues")) and ($r | contains("--dry-run") | not)))' "$WF_JSON")
}

# ─── [#2535/DSSCHD-1] a scheduled release gets an issue ───────────────────────
# Given: what the weekly workflow passes to release.yml on its schedule (no dispatch inputs)
rgf_install "$TEST_TEMP_DIR/rgf-schd"
sched_cad="$(jq -r '[.jobs[] | select(.uses == "./.github/workflows/release.yml") | .with.cadence][0]
    | capture("\\|\\| *\u0027(?<d>[a-z]+)\u0027").d' "$WEEKLY_JSON")"
sched_skip="$(jq -r '[.jobs[] | select(.uses == "./.github/workflows/release.yml") | .with.skip_if_no_issues][0]' "$WEEKLY_JSON")"
rgf_seed 101 "add scheduled release workflow" CLOSED "2026-07-05T10:00:00Z"
# When
rc_schd=0; _run_prepare_steps "$sched_cad" "$sched_skip" || rc_schd=$?
# Then
assert_eq "[#2535/DSSCHD-1] the run succeeds and the release has its issue" "0:1" "$rc_schd:$(rgf_count "$REL_TITLE")"

# ─── [#2535/DSHAND-1] a release started by hand gets an issue ─────────────────
# Given: the release workflow's own dispatch defaults
rgf_install "$TEST_TEMP_DIR/rgf-hand"
hand_cad="$(jq -r '(.on // .["true"]).workflow_dispatch.inputs.cadence.default' "$WF_JSON")"
rgf_seed 101 "add scheduled release workflow" CLOSED "2026-07-05T10:00:00Z"
# When
rc_hand=0; _run_prepare_steps "$hand_cad" false || rc_hand=$?
# Then: the minor default from anchor 1.0 names 1.1.0.0
assert_eq "[#2535/DSHAND-1] the run succeeds and the release has its issue" "0:zbuild v1.1.0.0" \
    "$rc_hand:$(jq -r '[.[].title | select(startswith("zbuild v"))] | join(",")' "$RGF_STATE/issues.json")"

# ─── [#2535/DSNORN-1] a job that never runs a step writes on no issue ──────────
# Given: every writer of a report is a step: no job, here or in another workflow, waits on a
# release job to report for it
# When: release.yml's jobs and the workflows that follow a run are read
outside="$(jq -r '(.jobs // {}) | to_entries[]
    | select((.value.needs != null) or ((.value.if // "" | tostring) | test("failure\\(\\)|always\\(\\)")))
    | select([.value.steps[]?.run // ""] | join("\n") | contains("release-report-failure.sh")) | .key' "$WF_JSON")"
followers="$(grep -l 'workflow_run' "$REPO_ROOT"/.github/workflows/*.yml 2>/dev/null \
    | while IFS= read -r f; do grep -l 'release-report-failure' "$f" || true; done || true)"
# _caller_reports <workflow json> — jobs beside the release call that write on an issue
_caller_reports() {
    jq -r '(.jobs // {}) | to_entries[]
        | select([.value.steps[]? | (.run // ""), (.uses // "")] | join("\n")
            | test("release-report-failure|gh issue (comment|create)|actions/github-script")) | .key' "$1"
}
caller_count=0; caller_reports=""
for f in "$REPO_ROOT"/.github/workflows/*.yml; do
    _yaml_json "$f" "$TEST_TEMP_DIR/caller.json"
    jq -e 'any(.jobs[]?; .uses == "./.github/workflows/release.yml")' "$TEST_TEMP_DIR/caller.json" >/dev/null || continue
    caller_count=$(( caller_count + 1 ))
    caller_reports+="$(_caller_reports "$TEST_TEMP_DIR/caller.json")"
done
# a follow-up job as it would look, so the check above is one that can find something
printf '%s' '{"jobs":{"release":{"uses":"./.github/workflows/release.yml"},"tell":{"needs":"release","if":"failure()",
    "steps":[{"run":"bash scripts/release-report-failure.sh release"}]}}}' > "$TEST_TEMP_DIR/follow.json"
# Then
assert_eq "[#2535/DSNORN-1] a workflow that calls release.yml was read" "yes" "$([[ $caller_count -gt 0 ]] && echo yes || echo no)"
assert_eq "[#2535/DSNORN-1] the check finds a follow-up job that reports" "tell" "$(_caller_reports "$TEST_TEMP_DIR/follow.json")"
assert_eq "[#2535/DSNORN-1] no job in a calling workflow reports after the release jobs fail" "" "$caller_reports"
assert_eq "[#2535/DSNORN-1] release.yml was read" "yes" "$([[ ${#WF_JOBS[@]} -gt 0 ]] && echo yes || echo no)"
assert_eq "[#2535/DSNORN-1] nothing reports on behalf of a job that ran no step" ":" "${outside}:${followers}"

# Cleanup — everything lives under $TEST_TEMP_DIR; nothing outside it changed.
cleanup_test_env
print_test_results
exit $((FAIL > 0))
