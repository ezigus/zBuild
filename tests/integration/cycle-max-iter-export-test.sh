#!/usr/bin/env bash
# tests/integration/cycle-max-iter-export-test.sh — a loop's member knows its
# loop's last round (#2574 review; ADR-072 §5, amended 2026-11-20).
#
# Why: a part a stage handed to another stage does not wait on the loop's last
# round, so a member must know that round. The cycle exports, beside
# ZBUILD_CYCLE_ITER, ZBUILD_CYCLE_MAX_ITER: the maximum of the loop the member
# runs in.
#
# X1 [change] a member of an inner loop sees the inner loop's maximum
# X2 [change] a member of the outer loop, dispatched after the inner loop has
#             returned, sees the outer loop's maximum
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a loop's member knows its loop's last round (#2574)"
setup_test_env "cycle-max-iter-export"
# shellcheck source=../lib/nested-loop-rounds-fixture.sh
source "$REPO_ROOT/tests/lib/nested-loop-rounds-fixture.sh"

# Two levels: the outer loop has 4 rounds, the inner loop 2.
cat > "$TPL" <<'EOF'
id: max-iter
name: Max iter export
defaults:
  strategy: fanout

flow:
  - intake
  - outer_loop

outer_loop:
  type: cycle
  flow:
    - design_loop
    - impact
  max_iterations: 4
  on_max: halt

design_loop:
  type: cycle
  flow:
    - design
  max_iterations: 2
  on_max: halt

intake:
design:
impact:
EOF
# Intake's requirement before the loop (intake is in the run, so its records
# are read), so design has work (D: a member nothing
# waits on is skipped); design states its status on it.
# shellcheck disable=SC2329  # called by _run
_run_seed() { local _rq=""; ZBUILD_RUN_ID=x ZBUILD_STAGE_TRY=1 zb_rec_new_v _rq "$ART/intake-records.json" intake requirement RQFLAG "the tool reads the flag once" > /dev/null; }
# The stub records what each member sees; every member passes.
# shellcheck disable=SC2329  # called by the orchestrator
cycle_dispatch_stage() {
    printf '%s|max=%s\n' "$1" "${ZBUILD_CYCLE_MAX_ITER:-unset}" >> "$LOG"
    [[ "$1" == design ]] && zb_test_turn "$ART" design
    _CYCLE_DISPATCH_VERDICT="pass"; _CYCLE_DISPATCH_STATUS="complete"; _CYCLE_DISPATCH_REPORT="{}"
    _CYCLE_DISPATCH_DISPOSITION=""; _CYCLE_DISPATCH_REASON=""
    return 0
}

print_test_section "X1/X2: each member sees its own loop's maximum"
_run; rc=$?
assert_eq "[X1/X2] setup: the run converges" "0" "$rc"
assert_contains "[X1] design, inside the inner loop, sees its maximum" "$(cat "$LOG")" "design|max=2"
assert_contains "[X2] impact, after the inner loop returned, sees the outer loop's" "$(cat "$LOG")" "impact|max=4"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
