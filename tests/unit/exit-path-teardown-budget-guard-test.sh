#!/usr/bin/env bash
# Guard: a test that force-kills a runner must not undercut the engine's own
# teardown budget (#2029).
#
# `runner-release-exit-paths-test.sh` SPEC-5 sends SIGTERM, then force-kills the
# runner after a grace period, then asserts every stage wrote its release line.
# The grace was a hardcoded `sleep 3`.
#
# The engine bounds each release hook at ZBUILD_RELEASE_TIMEOUT, default **30s**
# (`core/pipeline/runner.sh:2025`), PER STAGE. Three stages release in that case,
# so teardown is entitled to take far longer than three seconds. When it did, the
# test killed the very thing it was about to assert on, and the marker came back
# EMPTY — both stages missing, not one:
#
#     ✗ [SPEC-5] cleanup dispatched with scope=release for: intake build
#       no release from: intake build | marker=
#
# Reproduced deterministically by shortening the grace to 0.2s: identical
# signature. That is the mechanism — not machine load, though load is what made
# teardown slow enough to hit it.
#
# The durable invariant is not a bigger number. It is that the test never
# force-kills on a clock at all: it signals the runner once and waits for its
# whole exit with wait_for_exit, so teardown takes what it takes (ADR-012 §3).
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "exit-path tests do not undercut the engine's teardown budget (#2029)"
setup_test_env "exit-path-teardown-budget"

T="$REPO_ROOT/tests/integration/runner-release-exit-paths-test.sh"
assert_file_exists "SPEC-0: the integration test exists" "$T"

# ── SPEC-1: the hard-kill case waits for the runner's whole exit ───────────
_spec5_block="$(sed -n '/SPEC-5: exit path = external hard kill/,/SPEC-6/p' "$T")"
if grep -qE 'wait_for_exit[[:space:]]+"\$RUNNER_PID"' <<< "$_spec5_block"; then
    assert_pass "SPEC-1: the hard-kill case waits for the runner's whole exit (wait_for_exit)"
else
    assert_fail "SPEC-1: the hard-kill case waits for the runner's whole exit (wait_for_exit)" \
        "no wait_for_exit on the runner — the test may end or kill before teardown does"
fi

# ── SPEC-2: the force-kill grace is derived, not a literal ─────────────────
# The bug in one line. A literal cannot track the budget it is meant to outlast,
# and this one was 10x too small.
if grep -qE '\(\s*sleep\s+[0-9.]+\s*;\s*kill\s+-KILL' <<< "$_spec5_block"; then
    assert_fail "SPEC-2: the force-kill grace is derived from the release budget" \
        "hardcoded literal in \`( sleep N; kill -KILL ... )\` — cannot track the budget it protects"
else
    assert_pass "SPEC-2: the force-kill grace is derived from the release budget"
fi

# ── SPEC-3: and it never force-kills the runner ──────────────────────────
# A KILL, however its moment is chosen, can land before teardown is done.
if grep -qE 'kill[[:space:]]+-(KILL|9)' <<< "$_spec5_block"; then
    assert_fail "SPEC-3: the hard-kill case never force-kills the runner" "a kill -KILL in SPEC-5"
else
    assert_pass "SPEC-3: the hard-kill case never force-kills the runner"
fi

print_test_results
