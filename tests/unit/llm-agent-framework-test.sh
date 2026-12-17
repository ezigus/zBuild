#!/usr/bin/env bash
# Tests: scripts/lib/llm-agent.sh — the router rc classifier (#798). (#2681: the JSON reply envelope — contract,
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

# ─── No CLI fail-fast counter ───────────────────────────────────────────────
# #2681: the counter (#1024) was never called outside tests; a run stops on an
# unavailable model through the router and the runner (llm_unavailable,
# runner-main-arm.sh). Its [SPEC-2], [SPEC-5] and [SPEC-7] assertions are retired
# with it: the outcome they tested never ran.
_ff_left=""
for _ff in _llm_check_cli_fail_abort _zbuild_record_cli_fail _zbuild_reset_cli_fail _zbuild_cli_fail_counter_path; do
    declare -F "$_ff" >/dev/null && _ff_left+="$_ff "
done
assert_eq "FF: no CLI fail-fast counter is defined" "" "$_ff_left"

print_test_results
exit $((FAIL > 0))
