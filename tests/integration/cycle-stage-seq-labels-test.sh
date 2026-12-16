#!/usr/bin/env bash
# Integration test: cycle orchestrator threads hierarchical seq labels to the
# per-stage banner via ZBUILD_STAGE_IO_SEQ_LABEL (#682 Wave 15-D, #698 Wave 16-A,
# #718 Wave 19-B).
#
# Drives cycle_orchestrator_run TWICE against a 2-iter, 3-stage cycle:
#
#   Pass A (3-level, runner-driven path):
#     ZBUILD_SEQ_PREFIX=3 → labels "<prefix>.<iter>.<position>"
#     iter 1: build=3.1.1, test=3.1.2, test_assessment=3.1.3
#     iter 2: build=3.2.1, test=3.2.2, test_assessment=3.2.3
#
#   Pass B (2-level back-compat, orchestrator invoked standalone):
#     ZBUILD_SEQ_PREFIX unset → labels "<iter>.<position>"
#     iter 1: build=1.1, test=1.2, test_assessment=1.3
#     iter 2: build=2.1, test=2.2, test_assessment=2.3
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

source "$REPO_ROOT/scripts/lib/helpers.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "cycle orchestrator hierarchical seq labels (#682, #698)"
setup_test_env "cycle-seq-labels"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"; mkdir -p "$ZBUILD_STATE_DIR"

# shellcheck disable=SC1090
source "$REPO_ROOT/core/pipeline/cycle-orchestrator.sh"
# shellcheck disable=SC1090
source "$REPO_ROOT/core/pipeline/template.sh"

STATE_FILE="$ZBUILD_STATE_DIR/pipeline-state.json"
LABEL_LOG="$TEST_TEMP_DIR/labels.log"
: > "$LABEL_LOG"

cycle_dispatch_stage() {
    local stage="$1" iter="$2"
    printf 'iter=%s stage=%s label=%s\n' "$iter" "$stage" \
        "${ZBUILD_STAGE_IO_SEQ_LABEL:-MISSING}" >> "$LABEL_LOG"
    _CYCLE_DISPATCH_VERDICT="pass"; _CYCLE_DISPATCH_STATUS="complete"
    # test's finding for build is open after round 1 and closed in round 2, so
    # the loop runs exactly 2 rounds (audit C1: a loop ends by its records).
    # Each stand-in answers what waits on it, as its records would (D: a
    # member nothing waits on is skipped).
    case "$stage" in
        build) zb_test_turn "$ZBUILD_STATE_DIR/artifacts" build ;;
        test) if (( iter < 2 )); then zb_test_turn "$ZBUILD_STATE_DIR/artifacts" test open change
              else zb_test_turn "$ZBUILD_STATE_DIR/artifacts" test; fi ;;
    esac
    return 0
}

# Before each run: a fresh set of records, and test's finding meant for build
# open, so build has work.
_seed() { rm -rf "$ZBUILD_STATE_DIR/artifacts"; zb_test_hold_loop "$ZBUILD_STATE_DIR/artifacts" test change open; }

# Build an inline cycle template via load_template using a temp file.
TPL="$TEST_TEMP_DIR/seq-label-cycle.yaml"
cat >"$TPL" <<'YAML'
id: seq-label-cycle
name: Seq label test
defaults:
  strategy: fanout
stages:
  - id: build-test
    type: cycle
    stages: [build, test, test_assessment]
    max_iterations: 5
    on_max: continue
stage_definitions:
  build:
  test:
  test_assessment:
YAML

jq -n '{schema_version:1, stage_statuses:{}, updated_at:"seed"}' > "$STATE_FILE"
load_template "$TPL"

# Pass A: simulate the runner publishing the cycle's seq prefix (cardinal).
export ZBUILD_SEQ_PREFIX=3
_seed; set +e; cycle_orchestrator_run "build-test" "$ZBUILD_STATE_DIR" "$STATE_FILE"; rc=$?; set -e
assert_eq "orchestrator converged (pass A, 3-level)" "0" "$rc"

# Verify each (iter,stage) → label binding from the most recent pass.
expect_label() {
    local iter="$1" stage="$2" expected="$3"
    local actual
    actual="$(grep "^iter=$iter stage=$stage " "$LABEL_LOG" | tail -1 | sed -n 's/.*label=\(.*\)$/\1/p')"
    assert_eq "iter=$iter stage=$stage label=$expected" "$expected" "$actual"
}

expect_label 1 build           "3.1.1"
expect_label 1 test            "3.1.2"
expect_label 1 test_assessment "3.1.3"
expect_label 2 build           "3.2.1"
expect_label 2 test            "3.2.2"
expect_label 2 test_assessment "3.2.3"

# Pass B: orchestrator invoked standalone (no prefix env) → 2-level
# back-compat path. This is the contract that protects unit/integration tests
# that drive the orchestrator directly without going through the runner.
unset ZBUILD_SEQ_PREFIX
: > "$LABEL_LOG"
jq -n '{schema_version:1, stage_statuses:{}, updated_at:"seed"}' > "$STATE_FILE"
_seed; set +e; cycle_orchestrator_run "build-test" "$ZBUILD_STATE_DIR" "$STATE_FILE"; rc=$?; set -e
assert_eq "orchestrator converged (pass B, 2-level back-compat)" "0" "$rc"

expect_label 1 build           "1.1"
expect_label 1 test            "1.2"
expect_label 1 test_assessment "1.3"
expect_label 2 build           "2.1"
expect_label 2 test            "2.2"
expect_label 2 test_assessment "2.3"

print_test_results
cleanup_test_env
