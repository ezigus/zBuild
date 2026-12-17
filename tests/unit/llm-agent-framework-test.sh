#!/usr/bin/env bash
# Tests: scripts/lib/llm-agent.sh — the router rc classifier and the CLI
# fail-fast counter (#798, #1024). (#2681: the JSON reply envelope — contract,
# parser, validator, recovery [#944/SPEC-1] — is removed: no stage replies in JSON.)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

# Stub emit_event since the framework calls it.
emit_event() { return 0; }

# shellcheck source=../../scripts/lib/llm-agent.sh
source "$REPO_ROOT/scripts/lib/llm-agent.sh"

print_test_header "LLM-agent framework foundation (#798)"

# ─── _llm_router_classify ────────────────────────────────────────────────────
# R1: re-export of _router_rc_classify works
verdict="" reason=""
_llm_router_classify 124 verdict reason
assert_eq "R1: rc=124 → verdict=error" "error" "$verdict"
assert_eq "R1: rc=124 → reason=router_timeout" "router_timeout" "$reason"

verdict="" reason=""
_llm_router_classify 137 verdict reason
assert_eq "R2: rc=137 → verdict=error" "error" "$verdict"

verdict="" reason=""
_llm_router_classify 0 verdict reason
assert_eq "R3: rc=0 → verdict empty" "" "$verdict"

# ─── CLI failure fast-fail helpers (#1024) ───────────────────────────────────
# Use an isolated temp dir as ZBUILD_STATE_DIR so counter files don't bleed.
_FF_STATE_DIR="$(mktemp -d)"
export ZBUILD_STATE_DIR="$_FF_STATE_DIR"

# Reset helper before each group.
_ff_reset() { _zbuild_reset_cli_fail; }

# FF1 [SPEC-7]: below threshold → _llm_check_cli_fail_abort returns 0 (no abort).
# This is a GUARD: single failure must not trip fast-fail.
_ff_reset
export ZBUILD_LLM_FAIL_THRESHOLD=2
_zbuild_record_cli_fail
set +e; _llm_check_cli_fail_abort; rc=$?; set -e
assert_eq "[SPEC-7] one failure (below threshold=2) → no abort (rc=0)" "0" "$rc"

# FF2 [SPEC-2]: at threshold → _llm_check_cli_fail_abort returns 9 (abort).
# This is a CHANGE: new fast-fail behavior; fails at baseline (function absent).
_ff_reset
_zbuild_record_cli_fail
_zbuild_record_cli_fail
set +e; _llm_check_cli_fail_abort; rc=$?; set -e
assert_eq "[SPEC-2] two failures (at threshold=2) → abort rc=1 (#1850: was 9; the word is llm_unavailable)" "1" "$rc"

# FF3: custom threshold via ZBUILD_LLM_FAIL_THRESHOLD.
_ff_reset
export ZBUILD_LLM_FAIL_THRESHOLD=3
_zbuild_record_cli_fail
_zbuild_record_cli_fail
set +e; _llm_check_cli_fail_abort; rc=$?; set -e
assert_eq "FF3: two failures below threshold=3 → no abort" "0" "$rc"
_zbuild_record_cli_fail
set +e; _llm_check_cli_fail_abort; rc=$?; set -e
assert_eq "FF3: three failures at threshold=3 → abort rc=1" "1" "$rc"
export ZBUILD_LLM_FAIL_THRESHOLD=2

# FF4 [SPEC-5]: abort message includes run_id.
# This is a CHANGE: new terminal message behavior; fails at baseline (function absent).
_ff_reset
export ZBUILD_RUN_ID="test-run-ff4"
_zbuild_record_cli_fail; _zbuild_record_cli_fail
msg="$(_llm_check_cli_fail_abort 2>&1 || true)"
assert_contains "[SPEC-5] abort message contains run_id" "$msg" "test-run-ff4"
assert_contains "[SPEC-5] abort message contains failure count" "$msg" "2"
unset ZBUILD_RUN_ID

# FF5: _zbuild_reset_cli_fail clears counter.
_ff_reset
_zbuild_record_cli_fail; _zbuild_record_cli_fail
_zbuild_reset_cli_fail
set +e; _llm_check_cli_fail_abort; rc=$?; set -e
assert_eq "FF5: reset clears counter — no abort after reset" "0" "$rc"

# Cleanup temp dir.
rm -rf "$_FF_STATE_DIR"
unset ZBUILD_STATE_DIR ZBUILD_LLM_FAIL_THRESHOLD

print_test_results
exit $((FAIL > 0))
