#!/usr/bin/env bash
# plugins/agent/intake/tests/intake-test-lib.sh — the environment every intake
# test file shares: identity, event sinks, a fake state dir with the engine's
# artifact dir, the plugin loaded, and the `gh` mock. Sourced AFTER helpers,
# test-helpers and setup_test_env (it writes under $TEST_TEMP_DIR).
# shellcheck disable=SC2034  # the variables are read by the sourcing test file

# #1921 follow-up: reserved test identity — the QUOTED assignment form.
# These were real issue numbers used as run identity.
_ZB_ID="$(zb_test_issue)"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"

# shellcheck source=../../../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"

PLUGIN_DIR="$REPO_ROOT/plugins/agent/intake"

# ─── Fake state file (intake reads dirname to find platforms.json) ────────────
STATE_DIR="$TEST_TEMP_DIR/state"
STATE_FILE="$STATE_DIR/pipeline-state.json"
mkdir -p "$STATE_DIR"
echo '{"schema_version":1,"run_id":"test","issue":"0","stage_statuses":{}}' > "$STATE_FILE"

# Artifact dir for SPEC-2/3/9/15 result file checks (ZBUILD_ARTIFACT_DIR set
# early so every intake_run in this file writes its result here)
ARTIFACT_DIR="$STATE_DIR/artifacts"
mkdir -p "$ARTIFACT_DIR"
export ZBUILD_ARTIFACT_DIR="$ARTIFACT_DIR"

# ─── Source plugin under test ─────────────────────────────────────────────────
# The stage its code runs as (ADR-054): its stage file gives the id prefix.
export ZBUILD_CURRENT_STAGE=intake
# shellcheck source=../../../../plugins/agent/intake/plugin.sh
source "$PLUGIN_DIR/plugin.sh"

# #2445: intake writes an issue's requirements with a model call and checks them
# with a second, each in the record reply form (#2678). The default model here
# lists the issue's title as its one requirement (a requirement of an earlier
# issue the edit left to judge again it removes) and finds nothing missing; a
# test about the list sets its own.
route_to_model() {
    # Audit E, F15: the words check states holds on each requirement it is shown.
    if [[ "$2" == *"check the list of requirements"* ]]; then zb_test_intake_holds "$2"; return 0; fi
    # Audit E: the repository check finds every requirement still needed.
    if [[ "$2" == *"THE REPOSITORY —"* ]]; then zb_test_repo_holds "$2"; return 0; fi
    local _p="$2" _t="HYTEXT-1" _l
    while [[ "$_p" =~ (RQ[A-Z0-9]{3,4}-[0-9]+)\ \(rejudge ]]; do
        printf '%s: removed — the issue changed\n\n' "${BASH_REMATCH[1]}"; _p="${_p#*"${BASH_REMATCH[0]}"}"
    done
    # The issue's text record under Records: its title is its part [1].
    while IFS= read -r _l; do
        [[ "$_l" =~ ^-\ ([A-Z]{2}TEXT-[0-9]+)[^:]*:\ .*\;\ parts:\ \[1\] ]] && { _t="${BASH_REMATCH[1]}"; break; }
    done <<< "$2"
    printf 'RQGOAL: open — %s\nsource: %s:1\n' "${MOCK_GH_ISSUE_TITLE:-the goal}" "$_t"
}

# The stand-ins for intake's checks (tests/lib/intake-records-fixture.sh).
# shellcheck source=../../../../tests/lib/intake-records-fixture.sh
declare -F zb_test_repo_holds >/dev/null 2>&1 || source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"

# The fake gh, shared with every test of a run on an issue.
# shellcheck source=../../../../tests/lib/gh-issue-fake.sh
source "$REPO_ROOT/tests/lib/gh-issue-fake.sh"


# _test_hydrate_run — the issue read as a run reads it (audit D2/D3): the real
# hydrate, in a subshell, from the fake gh as the test set it, keeping its texts
# in $ARTIFACT_DIR, where intake finds them. A fresh start (ZBUILD_RESUME=0):
# no earlier run's work is put back over the test's own files.
_HY_REPO=""
_test_hydrate_run() {
    [[ -n "$_HY_REPO" ]] || _HY_REPO="$(setup_git_temp_repo intake-hydrate-repo)"
    ( cd "$_HY_REPO" || exit 1
      export ZBUILD_RESUME=0 ZBUILD_CURRENT_STAGE=hydrate ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-intake-test}" ZBUILD_STAGE_TRY=1
      # shellcheck source=../../../tool/hydrate/plugin.sh
      source "$REPO_ROOT/plugins/tool/hydrate/plugin.sh" && hydrate_run hydrate "$STATE_FILE" ) > /dev/null 2>&1 || true
}
