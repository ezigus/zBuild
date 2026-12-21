#!/usr/bin/env bash
# tests/unit/run-tests-bash-floor-test.sh
# Tests: the Bash 5.3 floor is enforced at test harness entry points (issue-1693-ci).
#
# SPEC-1 CHANGE  tests/run-all.sh sources compat.sh before test-harness.sh
#                (fails at merge-base: run-all.sh did not source compat.sh)
# SPEC-3 CHANGE  _zbuild_check_bash in compat.sh rejects a Bash below the floor, 5.3
#                (fails at merge-base: this test file did not exist)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "Bash 5.3 floor enforcement in test harness (issue-1693-ci)"
setup_test_env "run-tests-bash-floor"

RUN_ALL="$REPO_ROOT/tests/run-all.sh"
COMPAT="$REPO_ROOT/scripts/lib/compat.sh"

# ── [SPEC-1] CHANGE: tests/run-all.sh sources compat.sh ──────────────────────
# At merge-base run-all.sh did not source compat.sh; after this change it does.
_compat_in_runall=$(grep -c '^source.*compat\.sh' "$RUN_ALL" 2>/dev/null) || _compat_in_runall=0
assert_eq "[SPEC-1] tests/run-all.sh sources compat.sh for the bash floor check" \
    "1" "$_compat_in_runall"

# ── [SPEC-3] CHANGE: _zbuild_check_bash rejects Bash major < 5 ───────────────

# Static: the function must exist in compat.sh.
_floor_fn_count=$(grep -c '_zbuild_check_bash' "$COMPAT" 2>/dev/null) || _floor_fn_count=0
assert_gt "[SPEC-3] _zbuild_check_bash is defined in compat.sh" \
    "$_floor_fn_count" "0"

# The floor is Bash 5.3 (ADR-023 §3), held in one place: compat.sh's check asks it.
_floor_cmp=$(grep -c 'zb_bash_floor_ok "\${BASH_VERSINFO\[0\]}" "\${BASH_VERSINFO\[1\]}"' "$COMPAT" 2>/dev/null || true)
assert_eq "[SPEC-3] compat.sh's check asks the one floor for this shell's version" \
    "1" "$_floor_cmp"

# Dynamic: _zbuild_check_bash must return 0 in the current shell.
# shellcheck source=../../scripts/lib/compat.sh
source "$COMPAT" 2>/dev/null
_check_rc=0
_zbuild_check_bash 2>/dev/null || _check_rc=$?
assert_eq "[SPEC-3] _zbuild_check_bash returns 0 in the current shell" \
    "0" "$_check_rc"

# The floor refuses an older Bash and takes 5.3 or newer.
_floor() { local rc=0; zb_bash_floor_ok "$1" "$2" 2>/dev/null || rc=$?; printf '%s' "$rc"; }
assert_eq "[SPEC-3] Bash 4.4 is below the floor" "1" "$(_floor 4 4)"
assert_eq "[SPEC-3] Bash 5.2 is below the floor" "1" "$(_floor 5 2)"
assert_eq "[SPEC-3] Bash 5.3 meets it" "0" "$(_floor 5 3)"
assert_eq "[SPEC-3] Bash 6.0 meets it" "0" "$(_floor 6 0)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
