#!/usr/bin/env bash
# Tests: cycle-orchestrator max_iterations check (ADR-021, #512). A loop's end
# by its records is tests/unit/loop-waits-test.sh and
# tests/integration/loop-ends-by-records-test.sh (audit C1).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "cycle-orchestrator — the max_iterations check (ADR-021)"
setup_test_env "cycle-convergence"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"

# shellcheck disable=SC1090
source "$REPO_ROOT/core/pipeline/cycle-orchestrator.sh"

# T7: max_iterations strict — iter >= max returns 0 (terminate)
set +e; _cycle_check_max_iterations 3 3; rc=$?; set -e
assert_eq "iter==max → terminate (rc=0)" "0" "$rc"
set +e; _cycle_check_max_iterations 2 3; rc=$?; set -e
assert_eq "iter<max → continue (rc=1)" "1" "$rc"
set +e; _cycle_check_max_iterations 4 3; rc=$?; set -e
assert_eq "iter>max → terminate (rc=0)" "0" "$rc"

# T8: non-numeric inputs fail-closed (rc=0=terminate, emits metric.invalid)
set +e; _cycle_check_max_iterations abc 3; rc=$?; set -e
assert_eq "non-numeric iter → terminate (fail-closed)" "0" "$rc"

print_test_results
