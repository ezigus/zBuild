#!/usr/bin/env bash
# tests/integration/nested-loop-rounds-build-test.sh — the outer loop goes round
# when the build loop ends without converging (#2271, ADR-068). Split from
# nested-loop-rounds-test.sh (#2310), which holds L1, L2, L4 and L5.
#
# Why: the default flow becomes one outer loop holding the design loop and the
# build loop (Eric, 2026-10-04). An inner loop that uses up its rounds must not
# halt the run while the outer loop has rounds left, and must not let the outer
# round carry on into later members as if nothing happened: build must not run
# on a design its checks still reject. The outer round ends there, the outer
# loop goes round from the top, and each inner loop starts again with a fresh
# counter. When the outer rounds are spent, the run stops.
#
# L3 [change] the build loop runs out of rounds with tests failing: the run is
#             not halted at once — the outer loop goes round (D: design, which
#             nothing waits on, is skipped)
# L8 [change] (lenses on D-1) a member that broke in the build loop's last
#             round is run again in the next outer round's first build round,
#             though nothing waits on it: the build loop starting again does
#             not forget it; the run does not succeed
# L7 [change] a member that halts the run (broken) inside the build loop stops
#             the run there, naming what it said (ADR-068 §3, amended 2026-10-26)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "the outer loop goes round when the build loop ends unconverged (#2271)"
setup_test_env "nested-loop-rounds-build"

# shellcheck source=../lib/nested-loop-rounds-fixture.sh
source "$REPO_ROOT/tests/lib/nested-loop-rounds-fixture.sh"

print_test_section "L3: the build loop runs out of rounds with tests failing"
DESIGN_GATE=pass TEST=fail _run; rc=$?
# D (2026-12-14): the outer loop goes round, and design, which nothing waits
# on in it (test's finding waits on build), is not run again (was: runs again).
assert_eq "[L3] the outer loop goes round: design is skipped in its second round, nothing waits on it" "1|1" \
    "$(_count design 1)|$(jq -r 'select(.type == "cycle.member.skipped" and .data.stage == "design") | 1' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | grep -c . || true)"
assert_eq "[L3] the build loop starts again at round 1" "2" "$(_count build 1)"
if [[ "$rc" -ne 0 ]]; then
    assert_pass "[L3] when the outer rounds are spent the run does not succeed (rc=$rc)"
else
    assert_fail "[L3] when the outer rounds are spent the run does not succeed" "rc=0"
fi

print_test_section "L7: a member that halts the run inside the build loop stops the run"
# #1801 run 40390919951: test was broken (it changed the repository twice), the
# outer loop went round anyway, and design was then blamed for the halt.
DESIGN_GATE=pass TEST=broken _run; rc=$?
assert_eq "[L7] the outer loop does not go round" "1" "$(_count design 1)"
assert_eq "[L7] ...the run stops (rc=1, failed)" "1 failed" "$rc ${_CYCLE_LAST_OUTCOME:-unset}"
assert_contains "[L7] ...naming what the halting member said" "${_CYCLE_LAST_TERMINATED_REASON:-}" \
    "test changed the repository: /repo/stray"

print_test_section "L8: a member that broke runs again when its loop starts again"
TEST=breaks _run; rc=$?
assert_eq "[L8] test, broken in outer round 1, runs in round 1 of the build loop in both outer rounds" "2" "$(_count test 1)"
assert_eq "[L8] ...it is never skipped" "0" \
    "$(jq -r 'select(.type == "cycle.member.skipped" and .data.stage == "test") | 1' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | grep -c . || true)"
if [[ "$rc" -ne 0 ]]; then
    assert_pass "[L8] the run does not succeed (rc=$rc)"
else
    assert_fail "[L8] the run does not succeed" "rc=0"
fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
