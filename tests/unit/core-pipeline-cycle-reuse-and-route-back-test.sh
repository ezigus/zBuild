#!/usr/bin/env bash
# Tests: simple.yaml build_test_cycle feedback edge + the no-progress stall-break
# (issue #1117). simple.yaml's build_test_cycle loops on failure but declared no
# feedback edge, so build re-ran each iter with the identical task and zero
# failure context → empty_diff → no convergence, burning all 5 iterations.
#
# SPEC-1: the feedback edge delivers failure detail — _cycle_apply_feedback writes
#         a non-empty <to_field>.txt in the next-iter feedback dir referencing the
#         failure (B2/ADR-069: build's gate_feedback input).
# SPEC-2: the simple.yaml edge parses + the producer (gate-aggregator:gate_feedback)
#         resolves to a path that EXISTS in simple.yaml's flow (no required-edge
#         cycle.feedback.missing surprise — it is required:false regardless).
# SPEC-3: the stall-break fires — build verdict=empty_diff + a failing gate
#         verdict!=pass ⇒ cycle terminates reason=stalled within <=2 iterations
#         (NOT max_iterations=5), emitting cycle.stalled.
# SPEC-4: empty_diff + every gate pass ⇒ converged (no false stall).
# B6 (#1138, ADR-069): build_test_cycle converges when nothing open waits on
# its stages (audit C1) — the stub drives the decomposed gate roster.
# #2191: split from core-pipeline-cycle-stall-break-test.sh (SPEC-5/6/7), which
# ran past the 480s per-file timeout on loaded CI runners.
# SPEC-5 [change] (D, decided with the user 2026-12-14) a failing test is not
#     run again on a tree build did not change: nothing waits on it (was: its
#     verdict reused, #2170); the loop runs out naming build
# SPEC-7 [change] (D) build's answer to the finding on an unchanged tree runs
#     its raiser again to check it, every round (was: a not_reproduced report,
#     #2183); no verdict is copied
# SPEC-8 [change] (C2; D) a member that finished is not run again for its
#     word; one that broke runs again every round, though nothing waits on it;
#     one that broke and then finished is not run again: only its LAST
#     dispatch counts (tests lens on D-1)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "build_test_cycle: an unchanged tree runs only what waits (#2170 #2183, D)"
setup_test_env "cycle-reuse-route-back"

# shellcheck source=../lib/cycle-stall-break-fixture.sh
source "$REPO_ROOT/tests/lib/cycle-stall-break-fixture.sh"

# ─── SPEC-5 (#2170): an unchanged tree re-yields the SAME verdicts, failing ones too ─
# #1841: build changed nothing (blocked on testfiles it may not edit), so the
# tree was identical to the previous iteration's — and the 25-minute suite ran
# again to fail the same way, five times. #2117 reused only PASSING members;
# a deterministic member's failure on the same tree is just as reusable.
print_test_section "SPEC-5: a failing test is not run again on a tree build did not change"
_GATE_VERDICT="fail"; _TEST_VERDICT="fail"; _AG_VERDICT="fail"
_run_cycle "refail"
_disp() { grep -c '"cycle.member.dispatch.complete".*"member":"'"$1"'"' "$ZBUILD_EVENTS_JSONL" || true; }
_skips() { jq -r --arg m "$1" 'select(.type == "cycle.member.skipped" and .data.stage == $m) | 1' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | grep -c . || true; }
assert_eq "[SPEC-5] the FAILING test member is dispatched exactly ONCE across the iterations" "1" "$(_disp test)"
# D (decided with the user 2026-12-14): the unchanged-tree shortcut is gone;
# the test is not run again because nothing waits on it.
assert_eq "[SPEC-5] …and skipped on the next: nothing waits on it" "1" "$(_skips test)"
# ADR-021 §4: that round changed nothing, so the loop ends there (no_progress),
# unconverged with the finding still open.
assert_eq "[SPEC-5] the test's finding still open ⇒ rc=1, outcome unconverged" "1 unconverged" "$_RUN_RC ${_CYCLE_LAST_OUTCOME:-unset}"
assert_eq "[SPEC-5] …with reason no_progress: the second round changed nothing" "no_progress" "${_CYCLE_LAST_TERMINATED_REASON:-}"
assert_contains "[SPEC-5] …naming the finding that waits on build" "${_CYCLE_LAST_WAITS:-}" " build"

# ─── SPEC-7 (#2183), in records: an answer the raiser must check runs it ──────
# #1841 run 35802918016: the builder ran the named test 15 times, it passed
# every time. Build now answers the finding (it changed nothing: fixed, or
# wrong when it does not reproduce), and the member that raised it runs again
# on the same tree to check the answer — never a verdict copied from an
# earlier round (D, 2026-12-14: the shortcut and its not_reproduced report
# are gone).
print_test_section "SPEC-7: build answers the finding on an unchanged tree: its raiser runs again"
_BUILD_ANSWERS=wrong _run_cycle "answered"
assert_eq "[SPEC-7] build answers it wrong — not reproduced" "wrong|yes" \
    "$(jq -r '[.answers[]? | select(.state == "wrong")][0] | "\(.state)|\(if (.text | test("not reproduced")) then "yes" else "no" end)"' "$TEST_TEMP_DIR/run-answered/state/artifacts/build-output.json" 2>/dev/null)"
assert_eq "[SPEC-7] the test that raised it runs in every round, checking the answer" "3" "$(_disp test)"
assert_eq "[SPEC-7] …no verdict is copied from an earlier round" "0" "$(grep -c '"cycle.iteration.reused"' "$ZBUILD_EVENTS_JSONL" || true)"
_TEST_VERDICT="pass"; _AG_VERDICT="pass"

# ─── [C2] SPEC-8 (audit C2, ADR-077): whether it broke, never its word ────────
print_test_section "[C2] SPEC-8: a member that finished is not run again for its word; one that broke is"
_GATE_VERDICT="fail"; _AG_VERDICT="fail"; _TEST_VERDICT="warn"; _TEST_HOLD=open
_run_cycle "warn"
assert_eq "[C2] SPEC-8 a test that judged warn, its finding open, is dispatched once" "1" "$(_disp test)"
_TEST_VERDICT="error"
_run_cycle "broke"
assert_eq "[C2] SPEC-8 (guard) one that broke is run again every round, though nothing waits on it" "3" "$(_disp test)"
_TEST_VERDICT="warn"; _TEST_BREAKS_IN="1"
_run_cycle "broke-once"
assert_eq "[C2] SPEC-8 one that broke in round 1 and finished in round 2 is not run in round 3" "2" "$(_disp test)"
unset _TEST_BREAKS_IN
unset _TEST_HOLD; _TEST_VERDICT="pass"; _AG_VERDICT="pass"

# SPEC-6 (#2178: a denied scope request ended the loop blocked_on_scope) is
# retired with the scope request itself (#2508, ADR-069 §5): build has no file
# list, so there is nothing to deny.

cleanup_test_env
print_test_results
exit $((FAIL > 0))
