#!/usr/bin/env bash
# tests/unit/template-load-defaults-test.sh — the defaults load_template applies
# when a template leaves a setting out, and the stale settings it clears (#2743:
# the split moved this code into template-load.sh; nothing tested these).
#
# LD0 [guard] a template with no settings loads
# LD1 [guard] a template with no branch: gets zbuild/{key}
# LD2 [guard] a stage with no strategy, in a template with no defaults.strategy,
#             gets fanout
# LD3 [guard] a fail rule, map membership or requires: all left in the
#             environment is cleared when a template that sets none is loaded
# LD4 [guard] an old-shape loop with no on_max: gets continue
# LD5 [change] a section outside the flow whose name is no shell name does not
#             refuse the load (as before the split)
# LD6 [change] a bad stage name is refused saying why (as before the split)
# LD7 [change] a loop keeps no unowned setting: the retired key is refused, and
#             nothing reads one
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "load_template: defaults and stale settings (#2743)"
setup_test_env "template-load-defaults"

export ZBUILD_PLUGINS_ROOT="$TEST_TEMP_DIR/plugins"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"
mkdir -p "$ZBUILD_PLUGINS_ROOT" "$ZBUILD_STATE_DIR"

# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"

BARE="$TEST_TEMP_DIR/bare.yaml"
printf '%s\n' 'flow:' '  - build' '' 'build:' > "$BARE"

# ── LD3 first: the stale values are in the environment before any load ───────
export _TPL_STAGE_FAIL_ON_build="low medium" _TPL_MAP_OF_build="lenses" _TPL_REQUIRES_ALL_build="1"
load_template "$BARE"; rc=$?
assert_eq "[LD0] a template with no settings loads" "0" "$rc"
assert_eq "[LD3] a stale fail rule is cleared" "unset" "${_TPL_STAGE_FAIL_ON_build-unset}"
assert_eq "[LD3] a stale map membership is cleared" "unset" "${_TPL_MAP_OF_build-unset}"
assert_eq "[LD3] a stale requires: all is cleared" "unset" "${_TPL_REQUIRES_ALL_build-unset}"

assert_eq "[LD1] no branch: gives zbuild/{key}" "zbuild/{key}" "$(template_branch)"
assert_eq "[LD2] no strategy anywhere gives fanout" "fanout" "$(template_stage_strategy build)"

OLD="$TEST_TEMP_DIR/old-loop.yaml"
printf '%s\n' 'stages:' '  - id: build-test' '    type: cycle' '    stages: [build, test]' \
    '    max_iterations: 5' '' 'stage_definitions:' '  build:' '  test:' > "$OLD"
load_template "$OLD" 2>/dev/null; rc=$?
assert_eq "[LD4] an old-shape loop with no on_max: loads" "0" "$rc"
assert_eq "[LD4] ...and gets on_max continue" "continue" "${_TPL_CYCLE_ON_MAX_build_test:-}"
assert_eq "[LD7] a loop keeps no unowned setting (retired, ADR-067 §1)" "" "${!_TPL_CYCLE_UNOWNED_*}"

# ── LD5 / LD6: a step's last command does not decide the load ─────────────────
ODD="$TEST_TEMP_DIR/odd-section.yaml"
printf '%s\n' 'flow:' '  - build' '' 'build:' '' 'my.note:' '  blocking: true' > "$ODD"
load_template "$ODD" 2>/dev/null; rc=$?
assert_eq "[LD5] a section outside the flow with an odd name does not refuse the load" "0|build" "$rc|${_TPL_STAGES[*]:-}"
BADID="$TEST_TEMP_DIR/bad-id.yaml"
printf '%s\n' 'flow:' '  - build' '  - my.stage' '' 'build:' '' 'my.stage:' > "$BADID"
out="$(load_template "$BADID" 2>&1)"; rc=$?
assert_eq "[LD6] a bad stage name is refused" "1" "$rc"
assert_contains "[LD6] ...saying why" "$out" "'my.stage' is not a stage name"

print_test_results
