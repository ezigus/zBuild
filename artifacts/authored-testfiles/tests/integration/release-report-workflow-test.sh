#!/usr/bin/env bash
# tests/integration/release-report-workflow-test.sh — which release runs are never
# reported: one that got no runner, and a dry run (ADR-048, #2535).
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

print_test_header "release.yml — runs that are never reported (#2535)"
setup_test_env "release-report-workflow"
rr_init
# every way a step's text or action opens or comments on an issue
WRITES='release-report-failure|gh issue (create|comment|reopen|edit)|issues\.(create|createComment|update)|(gh api|curl) [^|]*issues|createIssue|addComment|updateIssue|reopenIssue|create-an-issue|create-issue|issue-comment'
# writing_jobs <workflow.json> <all: true|false> — the jobs that write to an issue; without
# <all>, only those that wait on another job
writing_jobs() {
    jq -r --arg re "$WRITES" --argjson all "$2" '.jobs | to_entries[] | select($all or .value.needs != null)
        | select([.value.uses // "", (.value.steps[]? | .run // "", .uses // "", .with.script // "")]
            | join("\n") | test($re)) | .key' "$1"
}
# reporters <dir> — each workflow there that watches a release run and writes to an issue
reporters() {
    local f json="$TEST_TEMP_DIR/watcher.json"
    for f in "$1"/*.yml; do
        _rr_yaml "$f" "$json"
        jq -e '((.on // .["true"]) | objects | .workflow_run.workflows // [])
            | any(. == "Release" or . == "zbuild-release-scheduled" or test("[Rr]elease"))' "$json" >/dev/null 2>&1 || continue
        [[ -z "$(writing_jobs "$json" true)" ]] || printf '%s ' "${f##*/}"
    done
    return 0
}
# caller_reporters <dir> — "file:job" for each job that waits, directly or through other
# jobs, on a call of release.yml and writes to an issue
caller_reporters() {
    local f json="$TEST_TEMP_DIR/caller.json" after="$TEST_TEMP_DIR/after.json" job
    for f in "$1"/*.yml; do
        _rr_yaml "$f" "$json"
        jq '.jobs as $j
            | def needs: .value.needs // [] | if type == "array" then . else [.] end;
              def grow: . as $seen
                  | ($seen + [$j | to_entries[] | select(needs | any(. as $n | $seen | index($n))) | .key] | unique) as $next
                  | if $next == ($seen | unique) then $next else ($next | grow) end;
              [$j | to_entries[] | select(.value.uses // "" | test("/release\\.yml(@|$)")) | .key] as $calls
            | (($calls | grow) - $calls) as $after
            | {jobs: ($j | with_entries(select(.key as $k | $after | index($k))))}' "$json" > "$after"
        for job in $(writing_jobs "$after" true); do printf '%s:%s ' "${f##*/}" "$job"; done
    done
    return 0
}
mkdir -p "$TEST_TEMP_DIR/call"
jq -n '{jobs: {release: {uses: "./.github/workflows/release.yml"},
    direct: {needs: "release", if: "failure()", "runs-on": "x", steps: [{run: "gh issue comment 1 --body lost"}]},
    quiet: {needs: ["release"], "runs-on": "x", steps: [{run: "echo seen"}]},
    later: {needs: ["quiet"], if: "failure()", "runs-on": "x", steps: [{run: "gh issue create --title lost"}]},
    apart: {"runs-on": "x", steps: [{run: "gh issue comment 1 --body other"}]}}}' > "$TEST_TEMP_DIR/call/caller.yml"
jq -n '{jobs: {release: {uses: "./.github/workflows/other.yml"},
    direct: {needs: "release", "runs-on": "x", steps: [{run: "gh issue comment 1 --body red"}]}}}' > "$TEST_TEMP_DIR/call/unrelated.yml"
calls_seen="$(caller_reporters "$TEST_TEMP_DIR/call")"
calls_real="$(caller_reporters "$REPO_ROOT/.github/workflows")"
callers="$(grep -lE 'uses:.*/release\.yml' "$REPO_ROOT"/.github/workflows/*.yml || true)"

# ─── [#2535/DSLOST-1] a run that gets no runner reports nothing ───────────────
# Given: a run with no runner runs no step, so only another job or workflow could report it
jobs="$(jq -r '.jobs | keys[]' "$RR_WF")"
# When: every job and workflow that would act for it is listed
others="$(writing_jobs "$RR_WF" false)"
jq -n '{jobs: {api: {needs: "publish", steps: [{run: "gh api repos/a/b/issues -f title=lost"}]},
    script: {needs: "publish", steps: [{uses: "actions/github-script@v7", with: {script: "github.rest.issues.createComment()"}}]},
    cli: {needs: "publish", steps: [{run: "gh issue comment 1 --body lost"}]},
    curl: {needs: "publish", steps: [{run: "curl -d lost \\\n  https://api.github.example/repos/a/b/issues"}]},
    gql: {needs: "publish", steps: [{run: "gh api graphql -f query=\"mutation { addComment(input: {}) { clientMutationId } }\""}]},
    quiet: {needs: "publish", steps: [{run: "echo seen"}]}}}' > "$TEST_TEMP_DIR/jobs.json"
mkdir -p "$TEST_TEMP_DIR/watch"
for w in "lost:Release:gh issue comment 1 --body lost" "new:Release:gh issue create --title lost" \
    "curl:Release:curl -d lost https://api.github.example/repos/a/b/issues" \
    "gql:Release:gh api graphql -f query='mutation { createIssue(input: {}) { issue { id } } }'" \
    "quiet:Release:echo seen" "tests:Test:gh issue comment 1 --body red"; do
    IFS=: read -r name watched cmd <<< "$w"
    printf 'on:\n  workflow_run:\n    workflows: [%s]\njobs:\n  a:\n    runs-on: x\n    steps:\n      - run: |\n          %s\n' \
        "$watched" "$cmd" > "$TEST_TEMP_DIR/watch/$name.yml"
done
watching="$(reporters "$REPO_ROOT/.github/workflows")"
# Then
assert_contains "[#2535/DSLOST-1] release.yml's jobs were read" "$jobs" "publish"
assert_eq "[#2535/DSLOST-1] a job that writes an issue for another, any way, would be seen" "api script cli curl gql " \
    "$(writing_jobs "$TEST_TEMP_DIR/jobs.json" false | tr '\n' ' ')"
assert_eq "[#2535/DSLOST-1] no job reports for another job" "" "$others"
assert_eq "[#2535/DSLOST-1] a watcher that comments on or opens an issue would be seen" "curl.yml gql.yml lost.yml new.yml " "$(reporters "$TEST_TEMP_DIR/watch")"
assert_eq "[#2535/DSLOST-1] no other workflow reports a release run" "" "$watching"
assert_contains "[#2535/DSLOST-1] a workflow that calls release.yml was read" "$callers" "zbuild-release-scheduled.yml"
assert_eq "[#2535/DSLOST-1] a caller's job that reports after the release call would be seen" "caller.yml:direct caller.yml:later " "$calls_seen"
assert_eq "[#2535/DSLOST-1] no caller of release.yml reports for it" "" "$calls_real"

# ─── [#2535/DSDRYF-1] a failed dry run is not reported ────────────────────────
# Given: the release workflow started with dry_run
rr_new dry; rr_seed_window
# When: a step of the dry run fails, early or at checkout
rr_dry_fail success "$WRITES"; uses="$RR_USES"
rr_dry_fail failure "$WRITES"; uses+="$RR_USES"
writes="$(rr_issue_writes)"
# the same run of a job whose failure steps do write, so the check above can fail
rr_new drybad; real="$RR_WF"; RR_WF="$TEST_TEMP_DIR/drybad.json"
jq -n '{jobs: {"open-release-pr": {steps: [{if: "failure()", run: "gh issue comment 1 --body red"},
    {if: "failure()", run: "gh api repos/a/b/issues/1/comments -f body=red || true"},
    {if: "failure()", run: "gh api --method POST repos/a/b/issues || true"},
    {if: "failure()", run: "curl -d red https://api.github.example/repos/a/b/issues"},
    {if: "failure()", run: "gh api repos/a/b/issues || true"},
    {if: "always()", name: "script", uses: "actions/github-script@v7", with: {script: "github.rest.issues.create()"}}]}}}' > "$RR_WF"
rr_dry_fail success "$WRITES"; RR_WF="$real"
# Then
assert_eq "[#2535/DSDRYF-1] no step of the failed dry run opens or comments on an issue" "0:" "$writes:$uses"
assert_eq "[#2535/DSDRYF-1] a caller's job that reports a failed dry run would be seen" "caller.yml:direct caller.yml:later " "$calls_seen"
assert_eq "[#2535/DSDRYF-1] no job after a call of release.yml opens or comments on an issue" "" "$calls_real"
assert_eq "[#2535/DSDRYF-1] a failure step that writes in any way would be seen" "4:script " "$(rr_issue_writes):$RR_USES"

# Cleanup — everything lives under $TEST_TEMP_DIR.
cleanup_test_env
print_test_results
exit $((FAIL > 0))
