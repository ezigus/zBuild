#!/usr/bin/env bash
# Tests: the loop switch (ADR-021 §1, #2782). A template that declares a loop
# runs it as a loop by itself (`cycle.auto_enabled`); ZBUILD_CYCLES_ENABLED=0
# turns loops off, and the run says so: a `cycle.disabled` event with
# reason=env_override, and a warning naming the template. #2760 dropped this
# rule from the ADRs; nothing tested it.
#
# CS1 [guard] a template with a loop, no switch set: cycle.auto_enabled, and
#             the loop runs as a loop (its round events)
# CS2 [guard] ZBUILD_CYCLES_ENABLED=0: cycle.disabled reason=env_override, a
#             warning that names the template, no loop round, and each stage
#             once, in the order the template lists them
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
RUNNER="$REPO_ROOT/core/pipeline/runner.sh"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "the loop switch: on by itself, off with ZBUILD_CYCLES_ENABLED=0 (#2782)"
setup_test_env "cycles-switch"

_ZB_ID="$(zb_test_issue)"
export ZBUILD_VISION_GATE=off
PLUGINS_ROOT="$TEST_TEMP_DIR/plugins"
export ZBUILD_PLUGINS_ROOT="$PLUGINS_ROOT"
fixture_link_personas "$PLUGINS_ROOT"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_STATE_DIR" "$ZBUILD_EVENTS_DIR"
mock_plugin_factory "intake" "agent" 0 >/dev/null
mock_plugin_factory "build" "agent" 0 >/dev/null

OVERLAY_REPO="$(setup_git_temp_repo cycles-switch-repo)"
install_template_overlay "$OVERLAY_REPO" runner-state-dir-minimal
cat > "$OVERLAY_REPO/.zbuild/templates/loop-switch.yaml" <<'EOF'
id: loop-switch
name: A template with one loop
extends: simple
defaults:
  strategy: fanout
flow:
  - intake
  - build_loop
build_loop:
  type: cycle
  flow:
    - build
  max_iterations: 1
  on_max: continue
intake:
build:
EOF
cd "$OVERLAY_REPO" || exit 1

_run() {   # [env assignments...] — one run of loop-switch; stderr to $ERR
    rm -f "$ZBUILD_EVENTS_JSONL" "$ZBUILD_STATE_DIR/pipeline-state.json"
    env "$@" bash "$RUNNER" --template loop-switch --issue "$_ZB_ID" --no-resume >/dev/null 2>"$ERR"
}
_starts() { jq -r 'select(.type == "stage.start") | .data.stage // .stage // "-"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | paste -sd, -; }
_rounds() { jq -r 'select(.type | startswith("cycle.iteration")) | .type' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | grep -c . || true; }
_events() { jq -r 'select(.type == "'"$1"'") | .data.reason // .reason // "-"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null; }
ERR="$TEST_TEMP_DIR/err.txt"

print_test_section "CS1: a template with a loop runs it as a loop by itself"
_run -u ZBUILD_CYCLES_ENABLED
assert_eq "[CS1] the run says loops are on (cycle.auto_enabled)" "1" "$(_events cycle.auto_enabled | grep -c . || true)"
assert_eq "[CS1] ...and does not say they are off" "0" "$(_events cycle.disabled | grep -c . || true)"
assert_eq "[CS1] ...and the loop goes round as a loop" "yes" "$([[ "$(_rounds)" -gt 0 ]] && echo yes || echo no)"

print_test_section "CS2: ZBUILD_CYCLES_ENABLED=0 turns loops off, and the run says so"
_run ZBUILD_CYCLES_ENABLED=0
assert_eq "[CS2] cycle.disabled, reason env_override" "env_override" "$(_events cycle.disabled)"
assert_contains "[CS2] ...and a warning names the template" "$(cat "$ERR")" "Template 'loop-switch' declares cycles[] but ZBUILD_CYCLES_ENABLED=0"
assert_eq "[CS2] no loop round is run" "0" "$(_rounds)"
assert_eq "[CS2] each stage runs once, in the template's order" "intake,build" "$(_starts)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
