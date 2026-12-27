#!/usr/bin/env bash
# Tests: simple.yaml build_test_cycle feedback edge + the no-progress stall-break
# (issue #1117). simple.yaml's build_test_cycle loops on failure but declared no
# feedback edge, so build re-ran each iter with the identical task and zero
# failure context → empty_diff → no convergence, burning all 5 iterations.
#
# SPEC-1: the feedback edge delivers failure detail — _cycle_apply_feedback writes
#         a non-empty <to_field>.txt in the next-iter feedback dir referencing the
#         failure (B2/ADR-069: build's gate_feedback input).
# SPEC-2: simple.yaml wires no feedback edge (retired, ADR-067 §1).
# SPEC-3: the stall-break fires — build verdict=empty_diff + a failing gate
#         verdict!=pass ⇒ cycle terminates reason=stalled within <=2 iterations
#         (NOT max_iterations=5), emitting cycle.stalled.
# SPEC-4: empty_diff + every gate pass ⇒ converged (no false stall).
# B6 (#1138, ADR-069): build_test_cycle converges when every gate named by exit_when passes (#2368)
# — the stub drives the decomposed gate roster.
# #2191: SPEC-5/6/7 moved to core-pipeline-cycle-reuse-and-route-back-test.sh.
# SPEC-3b/3c/3d [change] (D, decided with the user 2026-12-14) on a tree build
#     did not change, a member nothing waits on is not run again (skipped, never
#     a verdict copied, #2117/#2170 gone); the failing gate's finding waits on build
# SPEC-3f [change] a round in which build changes the code runs test and the
#     gate again: the new change waits on them
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "build_test_cycle feedback edge + no-progress stall-break (#1117)"
setup_test_env "cycle-stall-break-1117"

# shellcheck source=../lib/cycle-stall-break-fixture.sh
source "$REPO_ROOT/tests/lib/cycle-stall-break-fixture.sh"

# ─── SPEC-2 (parse + producer resolution) ────────────────────────────────────
# #1979: the edge is retired, so this now asserts its ABSENCE plus the surviving
# invariant — the producer's artifact is still resolvable by output id, which is
# what the summaries collector depends on.
print_test_section "SPEC-2: no feedback edge"

# #1979: the gate-aggregator→build edge is retired, and with it every template
# feedback wire (ADR-067 §1, amended 2026-10-12): a failing gate's detail
# reaches build under Records. SPEC-1 below asserts it arrives.
assert_eq "[SPEC-2] simple.yaml declares no feedback edge" "" \
    "$(/usr/bin/grep -nE '^[[:space:]]+feedback:[[:space:]]*$' "$REPO_ROOT/config/templates/simple.yaml" || true)"

# ─── SPEC-1 (feedback delivery) ──────────────────────────────────────────────
print_test_section "SPEC-1: a failing gate\x27s detail reaches the prompt"

_CYCLE_TRAP_CYCLE_ID="build_test_cycle"
# #1979: the payload no longer travels a feedback wire. It reaches build as an
# engine-collected summary, so the surviving invariant — "a failing gate's
# detail actually arrives" — is asserted on THAT path. Deleting this rather than
# re-pointing it would have removed the only proof the cycle can still converge.
FB_STATE="$TEST_TEMP_DIR/fb-state"
mkdir -p "$FB_STATE/artifacts"
cat > "$FB_STATE/artifacts/test-failures-summary.md" <<'TFS'
# Gate Aggregator Feedback
## suite
- failures:
    - tests/unit/example-test.sh: assert_eq "[SPEC-3] foo" expected=3 actual=2 FAILED
TFS
cat > "$FB_STATE/pipeline-state.json" <<'TFS'
{"schema_version":1,
 "stage_statuses":{"test":"failed"},
 "stage_verdicts":{"test":"fail"}}
TFS

# shellcheck source=../../core/event-bus/event-bus.sh
source "$REPO_ROOT/core/event-bus/event-bus.sh" 2>/dev/null || true
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh" 2>/dev/null || true
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"

_TPL_STAGES=(test)
_SUMMARY_BLOCK="$(zb_test_previous_work "$FB_STATE/pipeline-state.json" \
    "$REPO_ROOT/plugins" 2>/dev/null || true)"

[[ -n "$_SUMMARY_BLOCK" ]] \
    && assert_pass "[SPEC-1] a failing gate contributes a summary" \
    || assert_fail "[SPEC-1] a failing gate contributes a summary" "block was empty"
assert_contains "[SPEC-1] the failure detail reaches the prompt" \
    "$_SUMMARY_BLOCK" "[SPEC-3] foo"
# #2271: every reader gets the same framing — the failing stage's findings,
# for each stage to answer itself; the engine no longer decides whose they are.
assert_contains "[SPEC-1] and it is framed as findings to answer, not passive context" \
    "$_SUMMARY_BLOCK" "(verdict: fail)"

print_test_section "SPEC-3: empty_diff + gate!=pass ⇒ no verdict stall-break; the round that changed nothing ends the loop no_progress → rc=1, unconverged"
# The run's stages again (SPEC-1 narrowed them): the loop reads its records by
# them (audit C1).
_TPL_STAGES=(); _TPL_CYCLES=(); load_template "$REPO_ROOT/config/templates/simple.yaml" >/dev/null 2>&1
unset ZBUILD_RECORDS_SEEN ZBUILD_RECORDS_MAKERS
_GATE_VERDICT="fail"
_run_cycle "stall"
# #1850 (ADR-054 §4): was rc=2. The loop returns 1 and names the end.
assert_eq "[SPEC-3] cycle rc=1, outcome unconverged (→review)" "1 unconverged" "$_RUN_RC ${_CYCLE_LAST_OUTCOME:-unset}"
# ADR-021 §4: round 2 left the records and the tree as round 1 did, so the next
# round would run on the same input: the loop ends there, no_progress — never
# stalled (the verdict-based stall-break stays gone).
assert_eq "[SPEC-3] terminated reason is no_progress (not stalled — that early break stays removed)" \
    "no_progress" "${_CYCLE_LAST_TERMINATED_REASON:-}"
assert_eq "[SPEC-3] ran 2 iterations: the second changed nothing" "2" "${_CYCLE_LAST_ITERATIONS:-}"
if grep -q 'cycle.stalled' "$ZBUILD_EVENTS_JSONL" 2>/dev/null; then
    assert_fail "[SPEC-3] no cycle.stalled event (stall-break removed)" "cycle.stalled emitted"
else
    assert_pass "[SPEC-3] no cycle.stalled event (stall-break removed)"
fi
# D (decided with the user 2026-12-14): the iterations still all RUN, and a
# member is not run again on a tree build did not change because nothing
# waits on it — not because an earlier round's verdict is copied (#2117/#2170,
# gone). #1840 spent 45 min of tests and 68 min of gate on three identical trees.
_disp() { grep -c '"cycle.member.dispatch.complete".*"member":"'"$1"'"' "$ZBUILD_EVENTS_JSONL" || true; }
_skips() { jq -r --arg m "$1" 'select(.type == "cycle.member.skipped" and .data.stage == $m) | .data.iter' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | tr '\n' ' '; }
assert_eq "[SPEC-3b] the passing test member is dispatched exactly ONCE across the iterations" "1" "$(_disp test)"
assert_eq "[SPEC-3c] iteration 2 skips it: nothing waits on it" "2 " "$(_skips test)"
assert_eq "[SPEC-3c] …no verdict is copied from an earlier round" "0" "$(grep -c '"cycle.iteration.reused"' "$ZBUILD_EVENTS_JSONL" || true)"
assert_eq "[SPEC-3d] the FAILING gate (issue-acceptance) is dispatched once: its finding waits on build" "1" "$(_disp issue-acceptance)"

print_test_section "SPEC-3f: a round in which build changes the code is fully re-verified"
_GATE_VERDICT="fail"
_BUILD_CHANGES=1 _run_cycle "changed"
assert_eq "[SPEC-3f] the test member ran every iteration (3): build's new change waits on it" "3" "$(_disp test)"
assert_eq "[SPEC-3f] …and the gate too" "3" "$(_disp issue-acceptance)"

# #2119: a gate that declares `fault: specification` has said whose problem
# this is. The route_back edge used to be evaluated only at exhaustion (term_rc
# 2/8), so the cycle burned every remaining iteration re-failing the same
# gate before design got the rewind. It now fires at the iteration the fault
# appears, while the edge's budget lasts.
# SPEC-11 (#2119) is retired with route_back (#2271): a finding the build loop
# cannot resolve now runs it out of rounds, and the outer loop goes round.

print_test_section "SPEC-4/SPEC-10: empty_diff + gate=pass ⇒ converged (no false stall)"
_GATE_VERDICT="pass"
_run_cycle "converge"
assert_eq "[SPEC-4] cycle rc=0 (converged)" "0" "$_RUN_RC"
assert_eq "[SPEC-4] terminated reason is converged" "converged" "${_CYCLE_LAST_TERMINATED_REASON:-}"
assert_eq "[SPEC-4] converges at iter 1 (single-pass empty_diff NOT misclassified)" \
    "1" "${_CYCLE_LAST_ITERATIONS:-}"
# [SPEC-10] (#1832, ADR-054 §5): no_committed_changes exemption reads _build_kind (not _build_verdict).
# build stub writes verdict=pass + data.build_kind=empty_diff; old code checked _build_verdict!="empty_diff"
# → "pass" != "empty_diff" → would fire no_committed_changes; new code checks _build_kind → EXEMPT.
# (Guard: this cycle has no intake-baseline-ref.txt, so _cycle_no_commits_ahead fails-soft; the guard
# confirms the converge path reaches rc=0 without interference.)
assert_eq "[SPEC-10] empty_diff via kind field (verdict=pass) converges cleanly — kind-based exemption" \
    "0" "$_RUN_RC"
if grep -q 'cycle.stalled' "$ZBUILD_EVENTS_JSONL" 2>/dev/null; then
    assert_fail "[SPEC-4] no cycle.stalled event on a clean converge" "cycle.stalled emitted"
else
    assert_pass "[SPEC-4] no cycle.stalled event on a clean converge"
fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
