#!/usr/bin/env bash
# Tests: scripts/lib/timeout-cmd.sh — the one shared timeout helper (#1752, ADR-069
# amendment 2026-10-09), on the engine's one timer (ADR-012 §3).
#
# H1-H3  the bound holds the limit, its grace (from the argument, else
#        ZBUILD_NEGCTL_KILL_GRACE, else 10) and the limit's name (else `limit`)
# H4     an empty grace argument takes the default, and a name is kept
# H5     `none` asks for no grace
# H7     a host with no timeout program still bounds a command: the limit is
#        the engine's own timer, and when it is reached the command stops
# C1-C2  the contract-lib snapshot carries the helper: the closure lists it, and
#        acceptance-block.sh loaded from a snapshot defines the helper (the first
#        dogfood of #1752 graded itself vacuously when it did not)
# C3     build's summary.sh still loads acceptance-block.sh when the helper alone
#        is already defined (route.sh now loads it)
#
# The no-`timeout` host is a PATH holding every tool on this machine except
# timeout/gtimeout.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "timeout-cmd.sh — one shared timeout helper (#1752)"
setup_test_env "timeout-cmd"
_test_cleanup_hook() { cleanup_test_env; }

HELPER="$REPO_ROOT/scripts/lib/timeout-cmd.sh"

# ─── the host with no timeout program ────────────────────────────────────────
FARM="$TEST_TEMP_DIR/farm"; mkdir -p "$FARM"
IFS=: read -r -a _path_dirs <<< "$PATH"
for _d in "${_path_dirs[@]}"; do
    [[ -d "$_d" ]] || continue
    for _f in "$_d"/*; do
        _n="${_f##*/}"
        [[ "$_n" == timeout || "$_n" == gtimeout ]] && continue
        [[ -x "$_f" && ! -e "$FARM/$_n" ]] && ln -s "$_f" "$FARM/$_n" 2>/dev/null || true
    done
done

# _bound <args...> — source the helper in a fresh shell, call it, print
# `rc=<rc> argv=<_ACCEPTANCE_TOUT>`.
_bound() {
    env -u ZBUILD_NEGCTL_KILL_GRACE "$BASH" -c '
        source "$1" || exit 99; shift
        rc=0; _acceptance_timeout_prefix "$@" || rc=$?
        printf "rc=%s argv=%s\n" "$rc" "${_ACCEPTANCE_TOUT[*]}"' _ "$HELPER" "$@" 2>&1
}

print_test_section "H: the bound"
assert_eq "[H1] the limit, the default grace and the default name" "rc=0 argv=33 10 limit" "$(_bound 33)"
assert_eq "[H2] a grace argument is the grace" "rc=0 argv=33 4 limit" "$(_bound 33 4)"
assert_eq "[H3] with no grace argument ZBUILD_NEGCTL_KILL_GRACE is the grace" "rc=0 argv=33 7 limit" \
    "$("$BASH" -c 'source "$1"; ZBUILD_NEGCTL_KILL_GRACE=7; _acceptance_timeout_prefix 33; printf "rc=%s argv=%s\n" "$?" "${_ACCEPTANCE_TOUT[*]}"' _ "$HELPER" 2>&1)"
assert_eq "[H4] an empty grace argument takes the default, and the name is kept" \
    "rc=0 argv=33 10 acceptance" "$(_bound 33 "" acceptance)"
assert_eq "[H5] 'none' asks for no grace" "rc=0 argv=33 none limit" "$(_bound 33 none)"

_h7=0
PATH="$FARM" zb_test_run_firing "$TEST_TEMP_DIR/h7.go" h7 "$BASH" -c '
    source "$1"; _acceptance_timeout_prefix 600 none h7; rc=0
    zb_timeout_run _ACCEPTANCE_TOUT bash -c ": > \"\$1\"; exec sleep 600" _ "$2" || rc=$?
    printf "%s" "$rc" > "$2.rc"' _ "$HELPER" "$TEST_TEMP_DIR/h7.go" >/dev/null 2>&1 || _h7=$?
assert_eq "[H7] with no timeout program, a command stops once its limit is reached (124)" "0|124" \
    "$_h7|$(cat "$TEST_TEMP_DIR/h7.go.rc" 2>/dev/null)"

print_test_section "C: the contract-lib snapshot carries the helper"
# shellcheck source=/dev/null
source "$REPO_ROOT/core/pipeline/runner.sh" >/dev/null 2>&1 || true
declare -F _runner_contract_lib_closure >/dev/null 2>&1 \
    || _runner_contract_lib_closure() { return 1; }
declare -F _runner_snapshot_contract_libs >/dev/null 2>&1 \
    || _runner_snapshot_contract_libs() { return 1; }
assert_contains "[C1] the contract-lib closure lists timeout-cmd.sh" \
    "$(_runner_contract_lib_closure "$REPO_ROOT/scripts/lib" || true)" "timeout-cmd.sh"

SNAP="$TEST_TEMP_DIR/snap"
_runner_snapshot_contract_libs "$REPO_ROOT/scripts/lib" "$SNAP" >/dev/null 2>&1 || true
# The snapshot is outside the engine: the readers it loads are found by the
# engine's plugins, as a dispatch hands them on (ADR-077, 2026-12-07).
_snap_out="$(ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins" "$BASH" -c '
    source "$1/acceptance-block.sh" 2>&1
    _acceptance_timeout_prefix 9 && declare -F _acceptance_timeout_prefix' _ "$SNAP" 2>&1 || true)"
assert_eq "[C2] acceptance-block.sh loaded from the snapshot defines the helper, with no error" \
    "_acceptance_timeout_prefix" "$_snap_out"

_c3="$("$BASH" -c '
    source "$1/scripts/lib/timeout-cmd.sh"
    source "$1/plugins/agent/build/lib/summary.sh" >/dev/null 2>&1
    declare -F _acceptance_file_timeout || echo missing' _ "$REPO_ROOT" 2>&1 || true)"
assert_eq "[C3] summary.sh loads acceptance-block.sh even when the helper is already defined" \
    "_acceptance_file_timeout" "$_c3"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
