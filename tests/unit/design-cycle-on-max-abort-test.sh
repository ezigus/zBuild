#!/usr/bin/env bash
# design-cycle-on-max-abort-test.sh — a design its own gate rejected three
# times is not built (#2176).
#
# ADR-068 chose `on_max: continue` for design_verify_cycle: an imperfect design
# flows to build. #1841 (runs 35636825115, 35660759727): the gate failed on
# the last pass, the run proceeded, and the build cycle inherited RESOLVE
# findings it could not act on (the contract is not the builder's to change).
# The template now says `on_max: halt` — the runner already ends the run as
# failed for that value (cycle-on-max-continue-pipeline-status-test T2).
#
# SPEC-1[change]: simple.yaml's delivery_loop names design in stop_run_on_fail
#                 (#2369: design checks its own design.md; design_verify_cycle
#                 is retired. ADR-021 §2 amended: a design that still fails
#                 ends the run)
# SPEC-2[guard]:  build_test_cycle keeps on_max: continue (its fall-through goes to review)
# SPEC-3[change]: the ADR says a loop member named in stop_run_on_fail that
#                 failed ends the run (ADR-021 §3; design_verify_cycle is gone)
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
export REPO_ROOT
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "design cycle: no build from a design its gate rejected (#2176)"
setup_test_env "design-cycle-on-max-abort"
_on_max() { awk -v id="$1" '$0 ~ "^"id":" {f=1; next} /^[a-z_-]+:/ {f=0} f && /^[[:space:]]+on_max:/ {print $2}' "$REPO_ROOT/config/templates/simple.yaml"; }
assert_contains "[SPEC-1] build_test_cycle ends the run when design fails (design runs in it, ADR-021 §1, 2026-10-31)" \
    "$(awk '/^build_test_cycle:/ {f=1; next} /^[a-z_-]+:/ {f=0} f' "$REPO_ROOT/config/templates/simple.yaml")" \
    "stop_run_on_fail: [design]"
assert_eq "[SPEC-2] build_test_cycle on_max stays continue" "continue" "$(_on_max build_test_cycle)"
assert_contains "[SPEC-3] ADR-021 §3: a member stop_run_on_fail names that failed ends the run" \
    "$(cat "$REPO_ROOT"/docs/adr/ADR-021-runs.md)" "\`stop_run_on_fail\` (a member it names that failed ends the run)"
cleanup_test_env
print_test_results
exit $((FAIL > 0))
