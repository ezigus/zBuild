#!/usr/bin/env bash
# tests/integration/deliver-job-workflow-test.sh — zBuild's PR is delivered by a
# job of its own, with a token minted for it (#2652; ADR-057).
#
# Reads the workflow files, as the other workflow tests do; nothing calls GitHub.
#
# DP1 [change] the pipeline job's run hands its PR off (ZBUILD_PR_HANDOFF=1)
# DP2 [change] it says it is ready only when its pr stage handed off, bundles the
#              work branch and uploads it, and publishes `ready`
# DJ1 [change] the daemon's deliver job needs the pipeline and runs only when it
#              is ready
# DJ2 [change] it mints the App token, for Contents, Pull requests and Workflows
# DJ3 [change] it checks out with that token, puts the bundled branch in place,
#              and runs the deliver template with ZBUILD_PR_DELIVER=1, the token
#              as GH_TOKEN, no status comment and a local claim
# DJ4 [change] post-run needs it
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
assert_contains "[DP2] ready only when pr handed off: it reads the hand-off from pr's result" "$_h" '.data.handoff'
assert_contains "[DP2] ...bundles the work branch" "$_h" 'git bundle create'
assert_eq "[DP2] ...uploads the bundle when ready" "steps.handoff.outputs.ready == 'yes'" \
    "$(_step "$P" pipeline 'Upload the work' '.if')"
assert_eq "[DP2] ...and publishes ready" '${{ steps.handoff.outputs.ready }}' "$(_y '.jobs.pipeline.outputs.ready' "$P")"
assert_eq "[DP2] ...to the calling workflow" '${{ jobs.pipeline.outputs.ready }}' "$(_y '.on.workflow_call.outputs.ready.value' "$P")"

print_test_section "DJ1–DJ4: the deliver job"
assert_contains "[DJ1] it needs the pipeline" " $(_y '.jobs.deliver.needs[]' "$D" | tr '\n' ' ') " " pipeline "
assert_contains "[DJ1] ...and runs only when it is ready" "$(_y '.jobs.deliver.if' "$D")" "needs.pipeline.outputs.ready == 'yes'"
_m='select(.uses // "" | test("^actions/create-github-app-token@"))'
assert_eq "[DJ2] it mints the App token" "1" "$(_y "[.jobs.deliver.steps[] | $_m] | length" "$D")"
assert_eq "[DJ2] ...from the App's id and key" '${{ secrets.ZBUILD_APP_ID }}|${{ secrets.ZBUILD_APP_PRIVATE_KEY }}' \
    "$(_y ".jobs.deliver.steps[] | $_m | .with.app-id + \"|\" + .with.private-key" "$D")"
assert_eq "[DJ2] ...for Contents, Pull requests and Workflows only" "permission-contents=write permission-pull-requests=write permission-workflows=write" \
    "$(_y ".jobs.deliver.steps[] | $_m | .with | to_entries | map(select(.key | test(\"^permission-\"))) | map(.key + \"=\" + .value) | join(\" \")" "$D")"
_tok='${{ steps.app.outputs.token }}'
assert_eq "[DJ3] it checks out with the App token" "$_tok" \
    "$(_y '.jobs.deliver.steps[] | select(.uses // "" | test("^actions/checkout@")) | .with.token' "$D")"
assert_contains "[DJ3] ...puts the bundled branch in place" "$(_step "$D" deliver 'Put the work branch' '.run')" 'git fetch'
_r="$(_step "$D" deliver 'Deliver' '.run')"
assert_contains "[DJ3] ...runs the deliver template" "$_r" '--template deliver'
assert_eq "[DJ3] ...carrying out the hand-off, with the App token, no status comment and a local claim" \
    "1|$_tok|0|local-fs" "$(_step "$D" deliver 'Deliver' '.env.ZBUILD_PR_DELIVER + "|" + .env.GH_TOKEN + "|" + .env.ZBUILD_STATUS_COMMENT + "|" + .env.ZBUILD_CLAIM_BACKEND')"
assert_contains "[DJ4] post-run needs it" " $(_y '.jobs.post-run.needs[]' "$D" | tr '\n' ' ') " " deliver "

print_test_section "DJ5: the App key and token stay in the deliver job"
assert_eq "[DJ5] the App key is named once, in the action that mints the token" "1" \
    "$(grep -c 'secrets.ZBUILD_APP_PRIVATE_KEY' "$D" "$P" | awk -F: '{s += $2} END {print s}')"
assert_eq "[DJ5] ...and the pipeline job is given neither the key nor the token" "0" \
    "$(grep -cE 'ZBUILD_APP_|steps\.app\.outputs' "$P" || true)"

cleanup_test_env
print_test_results
