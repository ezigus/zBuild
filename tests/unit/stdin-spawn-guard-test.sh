#!/usr/bin/env bash
# tests/unit/stdin-spawn-guard-test.sh — #2108
# Every engine spawn that runs from inside a data-bearing `while read` loop
# (or under `set -m`, which drops bash's implicit </dev/null for `&` jobs)
# must not inherit the caller's stdin. The sites below are the ones #2108
# closed; each is pinned to its fix so a refactor cannot quietly reopen it.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "guard: spawns never inherit a data-bearing stdin (#2108)"

_pin() {  # <label> <file> <grep-pattern-that-must-match>
    if grep -qE -- "$3" "$REPO_ROOT/$2"; then
        assert_pass "[#2108] $1"
    else
        assert_fail "[#2108] $1" "pattern not found in $2: $3"
    fi
}
_pin "the fresh shell closes stdin" scripts/lib/env-scrub.sh '^[[:space:]]*exec </dev/null'
# negctl and reachability run their files through acceptance_spec_run (ADR-078 §5).
_pin "a SPEC run spawns under the fresh shell" scripts/lib/acceptance-run.sh '_zbuild_make_fresh_shell; zb_timeout_run _acc_run_tout bash -c "\$c"'
_pin "negctl spawns through it" scripts/lib/acceptance-negctl.sh '^[[:space:]]*acceptance_spec_run '
_pin "reachability spawns through it" scripts/lib/acceptance-reachability.sh '^[[:space:]]*acceptance_spec_run '
# #2678: test-author's check, as every single model call, goes through the one
# call take, which closes stdin on each path.
_pin "test-author's assertion check closes stdin" scripts/lib/record-takes.sh 'route_to_model "\$\{_ZBC_TIER:-T2\}" "\$1" </dev/null; return; fi'
_pin "test-author's assertion check closes stdin" scripts/lib/record-takes.sh '_out="\$\(route_to_model "\$\{_ZBC_TIER:-T2\}" "\$1" </dev/null\)"'
_pin "build's false-completion guard spawns under the fresh shell" plugins/agent/build/lib/summary.sh '_zbuild_make_fresh_shell; .*bash "\$abs"'
_pin "the test stage's suite closes stdin under set -m" plugins/tool/test/lib/suite.sh 'eval "\$cmd" </dev/null'
_pin "local_engine work units close stdin" core/orch/local_engine.sh 'bash "\$work_unit" </dev/null'

print_test_results
exit $((FAIL > 0))
