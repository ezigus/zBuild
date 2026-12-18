#!/usr/bin/env bash
# Tests: end-to-end command-kind stage-io capture for adopted call sites
# (ADR-015 v2, issue #439). Exercises hydrate's `gh issue view` (intake's
# until audit D2/D3, decided with the user 2026-12-14: hydrate reads the issue)
# and intake taking the issue from hydrate's read.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"

print_test_header "stage-io command-kind capture — hydrate's issue read (ADR-015 v2, #439)"
setup_test_env "stage-io-command-int"

# #1921 follow-up: reserved test identity — the QUOTED assignment form.
# These were real issue numbers used as run identity.
_ZB_ID="$(zb_test_issue)"

export ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/events/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"
export ZBUILD_RUN_ID="run-stage-io-cmd-$$"
mkdir -p "$ZBUILD_EVENTS_DIR" "$ZBUILD_STATE_DIR"


# ─── Load template machinery + mock destinations ─────────────────────────────
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"

TPL="$TEST_TEMP_DIR/cmd-io-template.yaml"
cat > "$TPL" <<'EOF'
id: cmd-io-int
name: Command IO Integration
defaults:
  strategy: fanout

stages:
  - id: hydrate
    gate: auto
    io:
      destinations: [file]
  - id: intake
    gate: auto
    io:
      destinations: [file]
  - id: build
    gate: auto
    io:
      destinations: [file]
EOF
load_template "$TPL"

# ─── Mock gh in $TEST_TEMP_DIR/bin so hydrate's run_captured_command captures it
cat > "$TEST_TEMP_DIR/bin/gh" <<'GHSHIM'
#!/usr/bin/env bash
# Mock: gh issue view <N> --json title,body --jq <filter>
# Produces title+body for jq's default filter to assemble.
if [[ "${1:-}" == "issue" && "${2:-}" == "view" ]]; then
    # Find --jq filter
    filter=""
    for ((i=1;i<=$#;i++)); do
        if [[ "${!i}" == "--jq" ]]; then
            j=$((i+1))
            filter="${!j}"
        fi
    done
    payload='{"title":"Test Issue Title","body":"Test issue body line."}'
    if [[ -n "$filter" ]]; then
        printf '%s' "$payload" | jq -r "$filter"
    else
        printf '%s' "$payload"
    fi
    exit 0
fi
exit 0
GHSHIM
chmod +x "$TEST_TEMP_DIR/bin/gh"

# ─── Source intake plugin ─────────────────────────────────────────────────────
# shellcheck source=../../plugins/agent/intake/plugin.sh
source "$REPO_ROOT/plugins/agent/intake/plugin.sh"
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=intake
# #2445: intake writes the issue's requirements with a model call and checks
# them with a second; this test is about the gh call's capture, so the model
# answers at once.
route_to_model() {
    [[ "$2" == *"THE REPOSITORY —"* ]] && { zb_test_repo_holds "$2"; return 0; }   # audit E: the repository check finds every requirement still needed
    if [[ "$2" == *"check the list of requirements"* ]]; then zb_test_intake_holds "$2"; else printf 'RQGOAL: open — the goal\nsource: HYTEXT-1:1\n'; fi
}

STATE_DIR="$TEST_TEMP_DIR/intake-state"
STATE_FILE="$STATE_DIR/pipeline-state.json"
mkdir -p "$STATE_DIR"
echo '{"schema_version":1,"run_id":"test","issue":"$_ZB_ID","stage_statuses":{}}' > "$STATE_FILE"

# The engine names every stage's artifact dir (core/plugin-registry/lifecycle.sh);
# intake no longer guesses one beside the state file (#1837).
export ZBUILD_ARTIFACT_DIR="$STATE_DIR/artifacts"
unset ZBUILD_GOAL 2>/dev/null || true
export ZBUILD_ISSUE="$_ZB_ID"

set +e
# Hydrate reads the issue (its gh call captured), in a git repo as it runs.
_hy_repo="$(setup_git_temp_repo stage-io-hydrate-repo)"
( cd "$_hy_repo" || exit 1
  export ZBUILD_RESUME=0 ZBUILD_CURRENT_STAGE=hydrate ZBUILD_STAGE_TRY=1
  # shellcheck source=../../plugins/tool/hydrate/plugin.sh
  source "$REPO_ROOT/plugins/tool/hydrate/plugin.sh" && hydrate_run hydrate "$STATE_FILE" ) >/dev/null 2>&1
hydrate_rc=$?
intake_run "intake" "$STATE_FILE" >/dev/null 2>&1
intake_rc=$?
set -e

assert_eq "hydrate_run with mocked gh returns rc=0" "0" "$hydrate_rc"
assert_eq "intake_run on hydrate's read returns rc=0" "0" "$intake_rc"
assert_file_exists "intake.md created" "$STATE_DIR/intake.md"
intake_md="$(cat "$STATE_DIR/intake.md")"
assert_contains "intake.md contains mocked title" "$intake_md" "Test Issue Title"
assert_contains "intake.md contains mocked body" "$intake_md" "Test issue body line."

artifact_hydrate="$ZBUILD_STATE_DIR/artifacts/stage-io/hydrate-1.json"
assert_file_exists "hydrate stage-io artifact written" "$artifact_hydrate"
json_hydrate="$(cat "$artifact_hydrate" 2>/dev/null || echo '{}')"
assert_json_key "hydrate artifact kind == command" "$json_hydrate" ".kind" "command"
assert_json_key "hydrate artifact stage == hydrate" "$json_hydrate" ".stage" "hydrate"
hydrate_input="$(printf '%s' "$json_hydrate" | jq -r .input)"
assert_contains "hydrate artifact .input starts with gh issue view" "$hydrate_input" "gh issue view"

# ─── Build adoption removed by #467 (ADR-027 Pattern 2) ──────────────────────
# Pre-#467 the build plugin invoked `git -C <repo> apply --check` on an LLM-
# emitted patch and that call was wrapped by `run_captured_command` to produce
# a build-*.json command-kind artifact under state/artifacts/stage-io. With
# Pattern 2 the build plugin derives diff.patch from the working tree (via
# `git diff HEAD` in route_to_model_loop) and no longer runs `git apply --check`
# inside the plugin — the test stage owns patch validation now. Hydrate's issue
# read is the remaining command-kind adoption site exercised by this test.

cleanup_test_env
print_test_results
exit $((FAIL > 0))
