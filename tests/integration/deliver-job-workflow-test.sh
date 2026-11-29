#!/usr/bin/env bash
# tests/integration/deliver-job-workflow-test.sh — zBuild's PR is delivered by a
# job of its own, with a token minted for it (#2652; ADR-057).
#
# Reads the workflow files, as the other workflow tests do; nothing calls GitHub.
#
# DP1 [change] the pipeline job's run hands its PR off (ZBUILD_PR_HANDOFF=1)
# DP2 [change] it is ready only when this run's pr stage completed and handed off
#              and the run's state was pushed; it bundles the work since main,
#              uploads it, and publishes `ready` and the route (the step's own
#              script, run in a temporary repository)
# DJ1 [change] the daemon's deliver job needs the pipeline and runs only when it
#              is ready
# DJ2 [change] it mints the App token, for Contents and Pull requests only — no
#              workflows: a branch must not rewrite the checks auto-merge waits on
# DJ3 [change] it checks out main with that token, fetches the bundled branch
#              into a ref (never checked out there, so no template the branch
#              holds is read), and runs the deliver template with the run's
#              route as ZBUILD_PR_DELIVER, the token as GH_TOKEN, no status
#              comment and a local claim; its own token reads only; a cancel
#              stops it; it uploads nothing
# DJ4 [change] post-run needs it and reports a delivery that did not finish
# DJ5 [change] the App key reaches only the action that mints the token, and no
#              step of the pipeline job is given the App key or token
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "zBuild's PR is delivered by a job of its own (#2652)"
setup_test_env "deliver-job-workflow"
D="$REPO_ROOT/.github/workflows/zbuild-daemon.yml"
P="$REPO_ROOT/.github/workflows/zbuild-pipeline.yml"
_y() { yq e "$1" "$2" 2>/dev/null; }
_step() {   # <file> <job> <step name prefix> <yq path in the step>
    _y ".jobs.$2.steps[] | select(.name // \"\" | test(\"^$3\")) | $4" "$1"
}

print_test_section "DP1–DP2: the pipeline job hands off"
assert_eq "[DP1] the run hands its PR off" "1" "$(_step "$P" pipeline 'Run pipeline' '.env.ZBUILD_PR_HANDOFF')"
_h="$(_step "$P" pipeline 'Hand delivery off' '.run')"
# The step's own script, run in a repository with origin/main and the work branch,
# against state written in the shapes their writers write (pipeline-state's
# stage_statuses, pr's handoff, persist's pushed).
W="$TEST_TEMP_DIR/w"; mkdir -p "$W"
( cd "$W" && git init -q -b main && git config user.email t@t && git config user.name t \
  && echo a > a && git add a && git commit -qm a && git update-ref refs/remotes/origin/main HEAD \
  && git checkout -q -b zbuild/issue-7-ci && echo b > b && git add b && git commit -qm b ) >/dev/null 2>&1
_hand() {   # <pr status> <handoff> <pushed> — prints the step's ready|route
    local s="$TEST_TEMP_DIR/s-$1-$2-$3"; mkdir -p "$s/artifacts"
    [[ "$1" != none ]] && jq -n --arg st "$1" '{stage_statuses:{pr:$st}}' > "$s/pipeline-state.json"
    [[ "$2" != none ]] && jq -n --arg h "$2" '{outcome:"pass",data:{handoff:$h}}' > "$s/artifacts/pr-result.json"
    jq -n --argjson p "$3" '{data:{pushed:$p}}' > "$s/artifacts/persist-result.json"
    : > "$s/out"
    ( cd "$W" && ZBUILD_STATE_DIR="$s" ZBUILD_WORKSPACE_BRANCH=zbuild/issue-7-ci RUNNER_TEMP="$s" GITHUB_OUTPUT="$s/out" \
      bash -e -c "$_h" ) >/dev/null 2>&1
    printf '%s|%s' "$(sed -n 's/^ready=//p' "$s/out")" "$(sed -n 's/^route=//p' "$s/out")"
}
assert_eq "[DP2] pr completed this run, handed off a merge, state pushed: ready, route merge" "yes|merge" "$(_hand complete merge true)"
assert_eq "[DP2] ...the bundle holds the work since main" "yes" \
    "$(git -C "$W" bundle list-heads "$TEST_TEMP_DIR/s-complete-merge-true/zbuild-work.bundle" 2>/dev/null | grep -q 'refs/heads/zbuild/issue-7-ci' && echo yes)"
assert_eq "[DP2] pr did not run this run (an earlier run's hand-off put back): not ready" "no|" "$(_hand none merge true)"
assert_eq "[DP2] pr did not complete: not ready" "no|" "$(_hand failed open true)"
assert_eq "[DP2] no hand-off recorded: not ready" "no|" "$(_hand complete none true)"
assert_eq "[DP2] the state was not pushed: not ready" "no|" "$(_hand complete open false)"
assert_eq "[DP2] ...and an open is passed on as open" "yes|open" "$(_hand complete open true)"
assert_eq "[DP2] ...uploads the bundle when ready" "steps.handoff.outputs.ready == 'yes'" \
    "$(_step "$P" pipeline 'Upload the work' '.if')"
assert_eq "[DP2] ...publishes ready and the route" '${{ steps.handoff.outputs.ready }}|${{ steps.handoff.outputs.route }}' \
    "$(_y '.jobs.pipeline.outputs.ready + "|" + .jobs.pipeline.outputs.route' "$P")"
assert_eq "[DP2] ...to the calling workflow" '${{ jobs.pipeline.outputs.ready }}|${{ jobs.pipeline.outputs.route }}' \
    "$(_y '.on.workflow_call.outputs.ready.value + "|" + .on.workflow_call.outputs.route.value' "$P")"

print_test_section "DJ1–DJ4: the deliver job"
assert_contains "[DJ1] it needs the pipeline" " $(_y '.jobs.deliver.needs[]' "$D" | tr '\n' ' ') " " pipeline "
assert_eq "[DJ1] ...runs only when it is ready, and not after a cancel" "\${{ !cancelled() && needs.pipeline.outputs.ready == 'yes' }}" "$(_y '.jobs.deliver.if' "$D")"
assert_eq "[DJ1] ...downloads what the pipeline uploaded, by the same name" \
    "$(_step "$P" pipeline 'Upload the work' '.with.name' | sed 's/inputs.issue_number/needs.trigger.outputs.issue_number/')" \
    "$(_y '.jobs.deliver.steps[] | select(.uses // "" | test("^actions/download-artifact@")) | .with.name' "$D")"
assert_eq "[DJ1] ...and works on the pipeline's branch" "zbuild/issue-\${{ needs.trigger.outputs.issue_number }}-ci" "$(_y '.jobs.deliver.env.ZBUILD_WORKSPACE_BRANCH' "$D")"
_m='select(.uses // "" | test("^actions/create-github-app-token@"))'
assert_eq "[DJ2] it mints the App token" "1" "$(_y "[.jobs.deliver.steps[] | $_m] | length" "$D")"
assert_eq "[DJ2] ...from the App's id and key" '${{ secrets.ZBUILD_APP_ID }}|${{ secrets.ZBUILD_APP_PRIVATE_KEY }}' \
    "$(_y ".jobs.deliver.steps[] | $_m | .with.app-id + \"|\" + .with.private-key" "$D")"
assert_eq "[DJ2] ...for Contents and Pull requests only" "permission-contents=write permission-pull-requests=write" \
    "$(_y ".jobs.deliver.steps[] | $_m | .with | to_entries | map(select(.key | test(\"^permission-\"))) | map(.key + \"=\" + .value) | join(\" \")" "$D")"
_tok='${{ steps.app.outputs.token }}'
assert_eq "[DJ3] it checks out with the App token" "$_tok" \
    "$(_y '.jobs.deliver.steps[] | select(.uses // "" | test("^actions/checkout@")) | .with.token' "$D")"
_pb="$(_step "$D" deliver 'Put the work branch' '.run')"
assert_contains "[DJ3] ...fetches the bundled branch into a ref" "$_pb" 'git fetch "$RUNNER_TEMP/zbuild-work/zbuild-work.bundle"'
if [[ "$_pb" == *"git checkout"* ]]; then assert_fail "[DJ3] ...and never checks it out (a template it holds would be read)" "$_pb"; else assert_pass "[DJ3] ...and never checks it out (a template it holds would be read)"; fi
assert_eq "[DJ3] its own token reads only" "read" "$(_y '.jobs.deliver.permissions.contents' "$D")"
assert_eq "[DJ3] it uploads nothing" "0" "$(_y '[.jobs.deliver.steps[] | select(.uses // "" | test("upload-artifact"))] | length' "$D")"
_r="$(_step "$D" deliver 'Deliver' '.run')"
assert_contains "[DJ3] ...runs the deliver template" "$_r" '--template deliver'
assert_eq "[DJ3] ...carrying out the run's route, with the App token, no status comment and a local claim" \
    "\${{ needs.pipeline.outputs.route }}|$_tok|0|local-fs" "$(_step "$D" deliver 'Deliver' '.env.ZBUILD_PR_DELIVER + "|" + .env.GH_TOKEN + "|" + .env.ZBUILD_STATUS_COMMENT + "|" + .env.ZBUILD_CLAIM_BACKEND')"
assert_contains "[DJ4] post-run needs it" " $(_y '.jobs.post-run.needs[]' "$D" | tr '\n' ' ') " " deliver "
_pr="$(_step "$D" post-run 'Fold in the delivery' '.run')"
_fold() { ( PIPELINE_RESULT="$1" READY="$2" DELIVER_RESULT="$3" GITHUB_ENV="$TEST_TEMP_DIR/fe"; : > "$GITHUB_ENV"; export PIPELINE_RESULT READY DELIVER_RESULT GITHUB_ENV
    bash -e -c "$_pr" >/dev/null 2>&1; sed -n 's/^RUN_RESULT=//p' "$GITHUB_ENV" ); }
assert_eq "[DJ4] a hand-off the deliver job did not finish is reported as a failure" "failure" "$(_fold success yes failure)"
assert_eq "[DJ4] ...and one it delivered, as the run ended" "success" "$(_fold success yes success)"
assert_eq "[DJ4] ...and a run that handed nothing off, as it ended" "failure" "$(_fold failure no skipped)"
assert_contains "[DJ4] the completion comment reports the result with the delivery folded in" "$(_step "$D" post-run 'Post run-completion' '.run')" 'RUN_RESULT'

print_test_section "DJ5: the App key and token stay in the deliver job"
assert_eq "[DJ5] the App key is named once, in the action that mints the token" "1" \
    "$(grep -c 'secrets.ZBUILD_APP_PRIVATE_KEY' "$D" "$P" | awk -F: '{s += $2} END {print s}')"
assert_eq "[DJ5] ...and the pipeline job is given neither the key nor the token" "0" \
    "$(grep -cE 'ZBUILD_APP_|steps\.app\.outputs' "$P" || true)"

cleanup_test_env
print_test_results
