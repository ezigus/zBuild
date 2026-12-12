#!/usr/bin/env bash
# Tests: simple.yaml build_test_cycle feedback edge + the no-progress stall-break
# (issue #1117). simple.yaml's build_test_cycle loops on failure but declared no
# feedback edge, so build re-ran each iter with the identical task and zero
# failure context → empty_diff → no convergence, burning all 5 iterations.
#
# SPEC-1: the feedback edge delivers failure detail — _cycle_apply_feedback writes
#         a non-empty <to_field>.txt in the next-iter feedback dir referencing the
#         failure (B2/ADR-040: build's gate_feedback input).
# SPEC-2: the simple.yaml edge parses + the producer (gate-aggregator:gate_feedback)
#         resolves to a path that EXISTS in simple.yaml's flow (no required-edge
#         cycle.feedback.missing surprise — it is required:false regardless).
# SPEC-3: the stall-break fires — build verdict=empty_diff + a failing gate
#         verdict!=pass ⇒ cycle terminates reason=stalled within <=2 iterations
#         (NOT max_iterations=5), emitting cycle.stalled.
# SPEC-4: empty_diff + every gate pass ⇒ converged (no false stall).
# B6 (#1138, ADR-040): build_test_cycle converges when nothing open waits on
# its stages (audit C1) — the stub drives the decomposed gate roster.
# #2191: split from core-pipeline-cycle-stall-break-test.sh (SPEC-5/6/7), which
# ran past the 480s per-file timeout on loaded CI runners.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "build_test_cycle: reuse on an unchanged tree, re-verify a non-reproduction (#2170 #2183)"
setup_test_env "cycle-reuse-route-back"

# shellcheck source=../lib/cycle-stall-break-fixture.sh
source "$REPO_ROOT/tests/lib/cycle-stall-break-fixture.sh"

# ─── SPEC-5 (#2170): an unchanged tree re-yields the SAME verdicts, failing ones too ─
# #1841: build changed nothing (blocked on testfiles it may not edit), so the
# tree was identical to the previous iteration's — and the 25-minute suite ran
# again to fail the same way, five times. #2117 reused only PASSING members;
# a deterministic member's failure on the same tree is just as reusable.
print_test_section "SPEC-5: empty_diff on the tree a previous iteration FAILED ⇒ that failure is reused, not re-run"
_GATE_VERDICT="fail"; _TEST_VERDICT="fail"; _AG_VERDICT="fail"
_run_cycle "refail"
_n_test_f="$(grep -c '"cycle.member.dispatch.complete".*"member":"test"' "$ZBUILD_EVENTS_JSONL" || true)"
assert_eq "[SPEC-5] the FAILING test member is dispatched exactly ONCE across the 3 iterations" "1" "$_n_test_f"
_n_reused="$(grep -c '"cycle.iteration.reused".*"member":"test"' "$ZBUILD_EVENTS_JSONL" || true)"
assert_eq "[SPEC-5] …and reused on each of the other two" "2" "$_n_reused"
# #2372: the acceptance check runs inside test, so its failure is test's,
# reused with it (SPEC-5 above).
_AG_VERDICT="pass"
# #2271: no jump back. Audit C1: out of rounds with the failing test's finding
# still open is unconverged (rc 1), naming what waits; the runner applies
# on_max.
assert_eq "[SPEC-5] out of rounds with the test's finding open ⇒ rc=1, outcome unconverged" "1 unconverged" "$_RUN_RC ${_CYCLE_LAST_OUTCOME:-unset}"
assert_eq "[SPEC-5] …with reason max_iterations" "max_iterations" "${_CYCLE_LAST_TERMINATED_REASON:-}"
assert_contains "[SPEC-5] …naming the finding that waits on build" "${_CYCLE_LAST_WAITS:-}" " build"
_TEST_VERDICT="pass"

# ─── SPEC-7 (#2183): a finding that did not reproduce is re-verified ───────
# #1841 run 35802918016: the builder ran the named test 15 times, it passed
# every time, and its prompt forbade saying so — six model calls and 92 minutes
# went into proving a failure that does not exist on this tree. A stage may now
# REPORT non-reproduction; it is not a verdict of done. The engine re-runs the
# member that raised the finding, on the same tree, instead of reusing its
# previous verdict — which is the only way to tell a real intermittent failure
# from a stale one.
print_test_section "SPEC-7: a reported non-reproduction re-runs the member that raised it"
_GATE_VERDICT="fail"; _TEST_VERDICT="fail"; _AG_VERDICT="fail"
# Baseline: an unchanged tree reuses the failing member exactly once (#2170).
_BUILD_NOT_REPRODUCED=""
_run_cycle "no-report"
_n_base="$(grep -c '"cycle.member.dispatch.complete".*"member":"test"' "$ZBUILD_EVENTS_JSONL" || true)"
assert_eq "[SPEC-7 guard] with no report the failing member is dispatched once and reused after" "1" "$_n_base"
# With the report, the member that raised the finding is dispatched again on
# that same unchanged tree — the only way to tell a real intermittent failure
# from a stale one.
_BUILD_NOT_REPRODUCED="tests/integration/per-run-state-isolation-test.sh"
_run_cycle "not-repro"
_n_repro="$(grep -c '"cycle.member.dispatch.complete".*"member":"test"' "$ZBUILD_EVENTS_JSONL" || true)"
if [[ "${_n_repro:-0}" -gt "${_n_base:-0}" ]]; then
    assert_pass "[SPEC-7] the reported member is re-run rather than reused (${_n_repro} vs ${_n_base} without the report)"
else
    assert_fail "[SPEC-7] the reported member is re-run rather than reused" \
        "dispatched ${_n_repro}x with the report, ${_n_base}x without — the stale failure was reused"
fi
_BUILD_NOT_REPRODUCED=""
_TEST_VERDICT="pass"; _AG_VERDICT="pass"

# ─── [C2] SPEC-8 (audit C2, ADR-077): reuse reads whether it broke, never its word ─
print_test_section "[C2] SPEC-8: an unchanged tree reuses a member that finished, whatever it judged"
_GATE_VERDICT="fail"; _AG_VERDICT="fail"; _TEST_VERDICT="warn"; _TEST_HOLD=open
_run_cycle "warn"
assert_eq "[C2] SPEC-8 a test that judged warn, its finding open, is dispatched once and reused after" "1" \
    "$(grep -c '"cycle.member.dispatch.complete".*"member":"test"' "$ZBUILD_EVENTS_JSONL" || true)"
_TEST_VERDICT="error"
_run_cycle "broke"
assert_eq "[C2] SPEC-8 (guard) one that broke is run again every round" "3" \
    "$(grep -c '"cycle.member.dispatch.complete".*"member":"test"' "$ZBUILD_EVENTS_JSONL" || true)"
unset _TEST_HOLD; _TEST_VERDICT="pass"; _AG_VERDICT="pass"

# SPEC-6 (#2178: a denied scope request ended the loop blocked_on_scope) is
# retired with the scope request itself (#2508, ADR-030 §8): build has no file
# list, so there is nothing to deny.

cleanup_test_env
print_test_results
exit $((FAIL > 0))
