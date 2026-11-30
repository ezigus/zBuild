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
#              comment and the run's own claim (no local claim, #2663); its own token reads only; a cancel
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
assert_contains "[DP2] the step runs the installed engine's hand-off" "$_h" 'zb_ci_handoff'
# The hand-off, run in a repository with origin/main, the work branch and a state
# branch, against state written by its writers' own code.
# shellcheck source=../../scripts/lib/ci-handoff.sh
source "$REPO_ROOT/scripts/lib/ci-handoff.sh"
# shellcheck source=../../core/state/atomic.sh
source "$REPO_ROOT/core/state/atomic.sh"
# shellcheck source=../../core/pipeline/state_helpers.sh
source "$REPO_ROOT/core/pipeline/state_helpers.sh"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events" ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json" ZBUILD_RUN_ID="deliver-wf-$$"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; mkdir -p "$ZBUILD_EVENTS_DIR"; : > "$ZBUILD_EVENTS_JSONL"
# shellcheck source=../../plugins/agent/pr-delivery/plugin.sh
source "$REPO_ROOT/plugins/agent/pr-delivery/plugin.sh"
W="$TEST_TEMP_DIR/w"; O="$TEST_TEMP_DIR/w-origin.git"; mkdir -p "$W"
( git init -q --bare "$O" && cd "$W" && git init -q -b main && git config user.email t@t && git config user.name t \
  && git remote add origin "$O" && echo a > a && git add a && git commit -qm a && git push -q origin main \
  && git fetch -q origin && git checkout -q -b zbuild/issue-7-ci && echo b > b && git add b && git commit -qm b \
  && git branch -q zbuild/state/issue-7 main && git push -q origin zbuild/state/issue-7 ) >/dev/null 2>&1
_hand() {   # <pr status|none> <handoff|none> <state pushed: yes|no> [branch] [issue] — prints handed|ready|route
    local s="$TEST_TEMP_DIR/s-$1-$2-$3"; mkdir -p "$s/artifacts"
    printf '{}\n' > "$s/pipeline-state.json"
    [[ "$1" != none ]] && _update_stage_status "$s/pipeline-state.json" pr "$1" >/dev/null 2>&1
    [[ "$2" != none ]] && ( ZBUILD_BRANCH=zbuild/issue-7-ci _pr_delivery_write_result "$s/artifacts" pass "handed off" "" "$2" ) >/dev/null 2>&1
    # Pushed this run: origin's state tip is the local one; not pushed: local moved on.
    if [[ "$3" == no ]]; then git -C "$W" update-ref refs/heads/zbuild/state/issue-7 zbuild/issue-7-ci; else git -C "$W" update-ref refs/heads/zbuild/state/issue-7 "$(git -C "$W" rev-parse origin/zbuild/state/issue-7 2>/dev/null || git -C "$O" rev-parse zbuild/state/issue-7)"; fi
    : > "$s/out"
    ( cd "$W" && zb_ci_handoff "$s" "${4:-zbuild/issue-7-ci}" "${5:-7}" "$s/out" "$s/work.bundle" ) >/dev/null 2>&1
    printf '%s|%s|%s' "$(sed -n 's/^handed=//p' "$s/out")" "$(sed -n 's/^ready=//p' "$s/out")" "$(sed -n 's/^route=//p' "$s/out")"
}
assert_eq "[DP2] pr completed this run, handed off a merge, state pushed: ready, route merge" "yes|yes|merge" "$(_hand complete merge yes)"
_heads="$(git -C "$W" bundle list-heads "$TEST_TEMP_DIR/s-complete-merge-yes/work.bundle" 2>/dev/null)"
assert_eq "[DP2] ...the bundle holds the work branch" "yes" "$(grep -q 'refs/heads/zbuild/issue-7-ci' <<< "$_heads" && echo yes)"
assert_eq "[DP2] pr did not run this run (an earlier run's hand-off put back): nothing handed, not ready" "no|no|" "$(_hand none merge yes)"
assert_eq "[DP2] pr did not complete: not ready" "no|no|" "$(_hand failed open yes)"
assert_eq "[DP2] no hand-off recorded: not ready" "no|no|" "$(_hand complete none yes)"
assert_eq "[DP2] handed off but this run's state not on origin: handed, not ready" "yes|no|" "$(_hand complete open no)"
assert_eq "[DP2] ...and an open is passed on as open" "yes|yes|open" "$(_hand complete open yes)"
git -C "$W" branch -q zbuild/issue-8-ci main
assert_eq "[DP2] the work could not be bundled (nothing since main): handed, not ready" "yes|no|" "$(_hand complete merge yes zbuild/issue-8-ci)"
assert_eq "[DP2] no state branch for the issue, here or on origin: handed, not ready" "yes|no|" "$(_hand complete merge yes zbuild/issue-7-ci 9)"
# Decoy refs on origin whose names end in the state branch's, at the local state
# tip, one sorting before its ref and one after: ls-remote matches by the end of
# a name. Origin's own state branch is not this run's.
git -C "$W" push -q origin "zbuild/issue-7-ci:refs/heads/a/refs/heads/zbuild/state/issue-7" "zbuild/issue-7-ci:refs/heads/zz/refs/heads/zbuild/state/issue-7" >/dev/null 2>&1
assert_eq "[DP2] state not on origin, behind a decoy ref named like the state branch: handed, not ready" "yes|no|" "$(_hand complete open no)"
git -C "$W" push -q origin --delete "refs/heads/a/refs/heads/zbuild/state/issue-7" "refs/heads/zz/refs/heads/zbuild/state/issue-7" >/dev/null 2>&1
git -C "$W" update-ref refs/heads/zbuild/state/issue-7 "$(git -C "$O" rev-parse zbuild/state/issue-7)"
# The step's own script, run as the workflow runs it, with the repository as the installed engine.
_s="$TEST_TEMP_DIR/s-complete-merge-yes"; : > "$_s/out2"; mkdir -p "$TEST_TEMP_DIR/rt"
( cd "$W" && ZBUILD_HOME="$REPO_ROOT" ISSUE_NUMBER=7 ZBUILD_STATE_DIR="$_s" ZBUILD_WORKSPACE_BRANCH=zbuild/issue-7-ci \
  RUNNER_TEMP="$TEST_TEMP_DIR/rt" GITHUB_OUTPUT="$_s/out2" bash -e -c "$_h" ) >/dev/null 2>&1
assert_eq "[DP2] the step itself, as written: ready, route merge" "yes|merge" "$(sed -n 's/^ready=//p' "$_s/out2")|$(sed -n 's/^route=//p' "$_s/out2")"
assert_eq "[DP2] ...the issue's number reaches it as ISSUE_NUMBER" '${{ inputs.issue_number }}' "$(_step "$P" pipeline 'Hand delivery off' '.env.ISSUE_NUMBER')"
assert_eq "[DP2] the upload runs when ready, even after a failed step" "always() && steps.handoff.outputs.ready == 'yes'" "$(_step "$P" pipeline 'Upload the work' '.if')"
assert_eq "[DP2] ...publishes handed, ready and the route" '${{ steps.handoff.outputs.handed }}|${{ steps.handoff.outputs.ready }}|${{ steps.handoff.outputs.route }}' \
    "$(_y '.jobs.pipeline.outputs.handed + "|" + .jobs.pipeline.outputs.ready + "|" + .jobs.pipeline.outputs.route' "$P")"
assert_eq "[DP2] ...to the calling workflow" '${{ jobs.pipeline.outputs.handed }}|${{ jobs.pipeline.outputs.ready }}|${{ jobs.pipeline.outputs.route }}' \
    "$(_y '.on.workflow_call.outputs.handed.value + "|" + .on.workflow_call.outputs.ready.value + "|" + .on.workflow_call.outputs.route.value' "$P")"

print_test_section "DJ1–DJ4: the deliver job"
_dtm="$(_y '.jobs.deliver."timeout-minutes"' "$D")"
assert_eq "[DJ1] it has a time limit of its own (a hung push would hold post-run up to GitHub's 6 hours)" "yes" "$([[ "$_dtm" =~ ^[0-9]+$ && "$_dtm" -ge 5 && "$_dtm" -le 30 ]] && echo yes || echo "no: '$_dtm'")"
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
assert_eq "[DJ3] it checks out main (no ref: the default branch)" "" \
    "$(_y '.jobs.deliver.steps[] | select(.uses // "" | test("^actions/checkout@")) | .with.ref // ""' "$D")"
assert_eq "[DJ3] it checks out with the App token" "$_tok" \
    "$(_y '.jobs.deliver.steps[] | select(.uses // "" | test("^actions/checkout@")) | .with.token' "$D")"
_pb="$(_step "$D" deliver 'Put the work branch' '.run')"
assert_contains "[DJ3] ...fetches the bundled branch into a ref" "$_pb" 'git fetch "$RUNNER_TEMP/zbuild-work/zbuild-work.bundle"'
if [[ "$_pb" == *"git checkout"* ]]; then assert_fail "[DJ3] ...and never checks it out (a template it holds would be read)" "$_pb"; else assert_pass "[DJ3] ...and never checks it out (a template it holds would be read)"; fi
assert_eq "[DJ3] its own token reads only" "read" "$(_y '.jobs.deliver.permissions.contents' "$D")"
assert_eq "[DJ3] it uploads nothing" "0" "$(_y '[.jobs.deliver.steps[] | select(.uses // "" | test("upload-artifact"))] | length' "$D")"
_r="$(_step "$D" deliver 'Deliver' '.run')"
assert_contains "[DJ3] ...runs the deliver template" "$_r" '--template deliver'
# #2663 (ADR-005): the claim is the run's own (the GitHub label), never a local file.
assert_eq "[DJ3] ...carrying out the run's route, with the App token, no status comment and the run's own claim" \
    "\${{ needs.pipeline.outputs.route }}|$_tok|0|" "$(_step "$D" deliver 'Deliver' '.env.ZBUILD_PR_DELIVER + "|" + .env.GH_TOKEN + "|" + .env.ZBUILD_STATUS_COMMENT + "|" + (.env.ZBUILD_CLAIM_BACKEND // "")')"
assert_contains "[DJ4] post-run needs it" " $(_y '.jobs.post-run.needs[]' "$D" | tr '\n' ' ') " " deliver "
assert_contains "[DJ4] post-run folds the delivery in with the engine's fold" "$(_step "$D" post-run 'Fold in the delivery' '.run')" 'zb_ci_fold'
assert_eq "[DJ4] post-run is told whether the run handed off" '${{ needs.pipeline.outputs.handed }}|${{ needs.deliver.result }}' \
    "$(_y '.jobs.post-run.env.HANDED + "|" + .jobs.post-run.env.DELIVER_RESULT' "$D")"
_fs="$(_step "$D" post-run 'Fold in the delivery' '.run')"
# post-run checks out scripts/lib alone: its steps run from a copy of only that.
SP="$TEST_TEMP_DIR/postrun"; mkdir -p "$SP/scripts"; cp -R "$REPO_ROOT/scripts/lib" "$SP/scripts/lib"
_fold() { ( cd "$SP" && PIPELINE_RESULT="$1" HANDED="$2" DELIVER_RESULT="$3" GITHUB_ENV="$TEST_TEMP_DIR/fe" bash -e -c ": > \"\$GITHUB_ENV\"; $_fs" ) >/dev/null 2>&1
    sed -n 's/^RUN_RESULT=//p' "$TEST_TEMP_DIR/fe"; }
assert_eq "[DJ4] handed off, delivery failed: failure" "failure" "$(_fold success yes failure)"
assert_eq "[DJ4] handed off, delivery cancelled: failure" "failure" "$(_fold success yes cancelled)"
assert_eq "[DJ4] handed off, delivery skipped (not ready): failure" "failure" "$(_fold success yes skipped)"
assert_eq "[DJ4] handed off and delivered: as the run ended" "success" "$(_fold success yes success)"
assert_eq "[DJ4] nothing handed off: as the run ended" "success" "$(_fold success no skipped)"
assert_eq "[DJ4] ...a failed run that handed nothing off stays failed" "failure" "$(_fold failure no skipped)"
assert_contains "[DJ4] the status comment is finalized with the folded result" "$(_step "$D" post-run 'Finalize the run-status' '.run')" '"${RUN_RESULT:-$PIPELINE_RESULT}"'
_c="$(_step "$D" post-run 'Post run-completion' '.run')"
assert_contains "[DJ4] the completion comment reports the folded result" "$_c" '"${RUN_RESULT:-$PIPELINE_RESULT}"'
assert_contains "[DJ4] ...and says whether the PR was opened" "$_c" 'zb_ci_delivery_line'
# The completion step itself, with gh a stand-in that keeps the comment it is given.
mkdir -p "$TEST_TEMP_DIR/gbin"; printf '#!/usr/bin/env bash\nwhile (( $# )); do [[ "$1" == --body ]] && { printf "%%s" "$2" > "%s"; shift; }; shift; done\n' "$TEST_TEMP_DIR/body" > "$TEST_TEMP_DIR/gbin/gh"; chmod +x "$TEST_TEMP_DIR/gbin/gh"
_comment() { ( cd "$SP" && PATH="$TEST_TEMP_DIR/gbin:$PATH" RUN_RESULT=failure PIPELINE_RESULT=success HANDED="$1" DELIVER_RESULT="$2" \
    ISSUE_NUMBER=7 RUN_URL=u ABORT_REASON="" ABORT_DETAIL="" bash -e -c "${_c//\$\{\{ github.repository \}\}/o/r}" ) >/dev/null 2>&1; cat "$TEST_TEMP_DIR/body" 2>/dev/null; }
assert_contains "[DJ4] the comment itself says delivery did not finish when it failed" "$(_comment yes failure)" "check its head before merging"
assert_contains "[DJ4] ...and that it was, when it was" "$(_comment yes success)" "opened the PR"
assert_contains "[DJ4] a delivered PR is said" "$(zb_ci_delivery_line yes success)" "opened the PR"
assert_contains "[DJ4] ...and one that did not finish: a PR it opened is to be checked before it is merged" "$(zb_ci_delivery_line yes failure)" "check its head before merging"
assert_contains "[DJ4] ...and one that was cancelled, or hit its time limit (GitHub calls both cancelled)" "$(zb_ci_delivery_line yes cancelled)" "check its head before merging"
assert_contains "[DJ4] ...which says a cancel may be its time limit" "$(zb_ci_delivery_line yes cancelled)" "or its time limit"
assert_contains "[DJ4] ...and one never passed to the deliver job, saying why" "$(zb_ci_delivery_line yes skipped)" "could not pass it to the deliver job"
assert_eq "[DJ4] ...and nothing when nothing was handed off" "" "$(zb_ci_delivery_line no skipped)"

print_test_section "DJ5: the App key and token stay in the deliver job"
assert_eq "[DJ5] the App key is named once, in the action that mints the token" "1" \
    "$(grep -c 'secrets.ZBUILD_APP_PRIVATE_KEY' "$D" "$P" | awk -F: '{s += $2} END {print s}')"
assert_eq "[DJ5] ...and the pipeline job is given neither the key nor the token" "0" \
    "$(grep -cE 'ZBUILD_APP_|steps\.app\.outputs' "$P" || true)"

cleanup_test_env
print_test_results
