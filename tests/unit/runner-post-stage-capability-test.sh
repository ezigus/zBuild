#!/usr/bin/env bash
# tests/unit/runner-post-stage-capability-test.sh — EPIC #1277 / issue #1283.
#
# The runner names no stage (ADR-067 §3): the missing/empty-template fallback,
# formerly a hardcoded `active_stages=(intake security-lens output)` roster, is
# FAIL-CLOSED, and nothing in it is keyed on a stage name. (The post-intake --scope
# merge this file also guarded, SPEC-2a-c, is gone with --scope: ADR-069 §2.)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
RUNNER="$REPO_ROOT/core/pipeline/runner.sh"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/engine-parts.sh
source "$REPO_ROOT/tests/lib/engine-parts.sh"

print_test_header "runner post-stage hook + derived fallback — stage-agnostic (#1283)"
setup_test_env "runner-post-stage-capability"

# #1921 follow-up: reserved test identity (zb_test_issue). These were real
# issue numbers; a run keyed to one writes fabricated prior work onto that
# issue's state branch. Only identity positions and the strings DERIVED from
# them are swept — a bare number elsewhere is not an identity.
_ZB_ID="$(zb_test_issue)"

# ─── SPEC-1: the mechanic names no stage for these behaviors ─────────────────
mapfile -t _rn_parts < <(zb_test_engine_parts "$REPO_ROOT" core/pipeline/runner.sh)
if grep -qE '"\$stage"[[:space:]]*==[[:space:]]*"intake"' "${_rn_parts[@]}"; then
    assert_fail "SPEC-1a: the runner keys nothing on the stage name 'intake'" "found == \"intake\""
else
    assert_pass "SPEC-1a: the runner keys nothing on the stage name 'intake'"
fi
if grep -qE 'active_stages=\(intake' "${_rn_parts[@]}"; then
    assert_fail "SPEC-1b: runner.sh has no hardcoded built-in stage roster" "found active_stages=(intake ...)"
else
    assert_pass "SPEC-1b: no hardcoded built-in stage roster (fail-closed fallback)"
fi

# ─── SPEC-3: missing template fails closed (no bogus built-in roster) ─────────
set +e
out="$(bash "$RUNNER" --issue "$_ZB_ID" --dry-run --template no_such_template_xyz 2>&1)"; _rc=$?
set +e
# #1850 (ADR-054 §4): the refusal exits 1 (was 2); the message names the cause.
assert_eq "SPEC-3: missing template → fail-closed (rc=1)" "1" "$_rc"
assert_contains "SPEC-3: error names the missing template / not found" "$out" "not found"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
