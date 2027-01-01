#!/usr/bin/env bash
# Tests: scripts/run-tests.sh --tier all detects a tier killed before writing its
# rc_file entry and reports ABORTED instead of silently passing (#1662).
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
RUN_TESTS="$REPO_ROOT/scripts/run-tests.sh"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "run-tests.sh killed-tier abort detection (#1662)"
setup_test_env "run-tests-killed-tier"

EMPTY_DIR="$TEST_TEMP_DIR/empty"
EMPTY_MUT="$TEST_TEMP_DIR/empty-mut"
mkdir -p "$EMPTY_DIR" "$EMPTY_MUT"

# Minimal passing fixture: all file-tiers have one instant-pass test.
FAST="$TEST_TEMP_DIR/fast"
for t in unit integration e2e golden; do
  mkdir -p "$FAST/$t"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$FAST/$t/p-test.sh"
  chmod +x "$FAST/$t/p-test.sh"
done

# _all_abort <tier_to_kill> — run `--tier all` with one tier simulated as killed
# before it writes its rc_file entry (_ZBUILD_TEST_ABORT_TIER hook, #1662).
_all_abort() {
  local abort_tier="$1"
  local out_f="$TEST_TEMP_DIR/o.txt" err_f="$TEST_TEMP_DIR/e.txt" rc=0
  env -u ZBUILD_TEST_PARALLEL_JOBS -u ZBUILD_PARALLEL_SAFE_TIERS \
      -u ZBUILD_TIER_CONCURRENCY -u ZBUILD_TIER_BUDGET -u UPDATE_GOLDEN \
      ZBUILD_TESTS_DIR="$FAST" \
      ZBUILD_PLUGINS_DIR="$EMPTY_DIR" \
      ZBUILD_MUTATION_DIR="$EMPTY_MUT" \
      ZBUILD_LINT_CMD=true \
      ZBUILD_PARALLEL_SAFE_TIERS="unit integration e2e golden" \
      _ZBUILD_TEST_ABORT_TIER="$abort_tier" \
      bash "$RUN_TESTS" --tier all \
      >"$out_f" 2>"$err_f" || rc=$?
  _OUT="$(cat "$out_f")"; _ERR="$(cat "$err_f")"; _RC="$rc"
}

# ─── [SPEC-1] CHANGE: file-tier killed before rc_file write → ABORTED ────────
# Unit tier exits 137 via the _ZBUILD_TEST_ABORT_TIER hook before writing its
# rc_file entry. The presence check must catch the missing entry and report ABORTED.
_all_abort "unit"
# #1662 specifies this wording exactly, because the tier name has to be IN the
# `total:` line — that line is what people grep for and what CI surfaces.
case "$_OUT" in
  *"total: ABORTED — tier unit produced no result"*)
    assert_pass "[SPEC-1] killed unit tier → 'total: ABORTED — tier unit produced no result'" ;;
  *) assert_fail "[SPEC-1] killed unit tier must produce the issue's exact abort wording" "stdout: $_OUT" ;;
esac
# The surviving tiers must still report — an abort you cannot diagnose is barely
# better than a silent pass, and buf_dir is deleted on exit.
case "$_OUT" in
  *"integration: "*passed*) assert_pass "[SPEC-1b] surviving tiers still report their summaries on abort" ;;
  *) assert_fail "[SPEC-1b] an abort must not discard the summaries of tiers that finished" "stdout: $_OUT" ;;
esac
assert_eq "[SPEC-1c] killed unit tier → non-zero exit" "1" "$_RC"
# The normal 'total: N/N passed' line must NOT appear when a tier was aborted.
case "$_OUT" in
  *"total: "[0-9]*" passed"*) assert_fail "[SPEC-1d] must not print 'total: N/N passed' on abort" "stdout: $_OUT" ;;
  *) assert_pass "[SPEC-1d] no 'total: N/N passed' line on abort" ;;
esac

# ─── [SPEC-2] CHANGE: non-file-tier (mutation) killed → manifest covers all 6 ─
# Mutation is tier #5 in _TIER_ALL_MANIFEST; killing it verifies the presence
# check iterates the full manifest, not just the first four file-tiers.
_all_abort "mutation"
case "$_OUT" in
  *"total: ABORTED — tier mutation produced no result"*)
    assert_pass "[SPEC-2] killed mutation tier → abort names 'mutation' (manifest covers all 6)" ;;
  *) assert_fail "[SPEC-2] killed mutation tier must be named in the abort line" "stdout: $_OUT" ;;
esac
assert_eq "[SPEC-2b] killed mutation tier → non-zero exit" "1" "$_RC"
case "$_OUT" in
  *"total: "[0-9]*" passed"*) assert_fail "[SPEC-2c] must not print 'total: N/N passed' when mutation aborted" "stdout: $_OUT" ;;
  *) assert_pass "[SPEC-2c] no 'total: N/N passed' line when mutation tier aborted" ;;
esac

# ─── [SPEC-3] CHANGE: SIGTERM mid-flight → 'ABORTED — interrupted', rc 143 ───
# #1662's third fix component (the INT/TERM trap) shipped with no coverage at all
# in the first pass. It is the subtlest code in the change — handler, PID tracking,
# re-raise, idempotency — so it gets a real signal, not a cooperative hook.
SLOW="$TEST_TEMP_DIR/slow"
mkdir -p "$SLOW/unit" "$SLOW/integration" "$SLOW/e2e" "$SLOW/golden"
export _ZB_SIG_MARKER="$TEST_TEMP_DIR/started.marker"
# Marker-then-sleep: the test waits for proof the tier is actually running before
# signalling, so this cannot flake on a slow machine the way a fixed sleep would.
printf '#!/usr/bin/env bash\ntouch "$_ZB_SIG_MARKER"\nsleep 30\nexit 0\n' > "$SLOW/unit/slow-test.sh"
for t in integration e2e golden; do
  printf '#!/usr/bin/env bash\nexit 0\n' > "$SLOW/$t/p-test.sh"
done
chmod +x "$SLOW"/*/*.sh
rm -f "$_ZB_SIG_MARKER"

env -u ZBUILD_TEST_PARALLEL_JOBS -u ZBUILD_TIER_CONCURRENCY -u ZBUILD_TIER_BUDGET \
    -u UPDATE_GOLDEN \
    ZBUILD_TESTS_DIR="$SLOW" ZBUILD_PLUGINS_DIR="$EMPTY_DIR" \
    ZBUILD_MUTATION_DIR="$EMPTY_MUT" ZBUILD_LINT_CMD=true \
    ZBUILD_PARALLEL_SAFE_TIERS="unit integration e2e golden" \
    bash "$RUN_TESTS" --tier all >"$TEST_TEMP_DIR/sig.out" 2>"$TEST_TEMP_DIR/sig.err" &
_sig_pid=$!
_waited=0
while [[ ! -e "$_ZB_SIG_MARKER" && "$_waited" -lt 200 ]]; do sleep 0.1; _waited=$((_waited + 1)); done
# #2639: a slow test that never started is a failure, not a reason to signal
# anyway; and the runner is waited for with a limit, so one that ignores the
# signal fails here, saying so, instead of hanging until CI kills the job.
_sig_rc=0
if [[ ! -e "$_ZB_SIG_MARKER" ]]; then
    zb_test_kill_tree "$_sig_pid"; wait "$_sig_pid" 2>/dev/null || true
    assert_fail "[SPEC-3] the slow tier test started before the signal" "no start marker after 20 s"
    _sig_rc="not started"
else
    kill -TERM "$_sig_pid" 2>/dev/null
    # 10 s, well short of the slow test's 30 s: a runner that ignores the signal
    # is still running when the limit passes, rather than finishing on its own.
    wait_for_exit "$_sig_pid" 200 0.05 || _sig_rc=$?
    [[ "$_sig_rc" == 124 ]] && assert_fail "[SPEC-3] the runner ends on SIGTERM" \
        "the runner ignored SIGTERM: still running 10 s later, killed"
fi
_SIG_ERR="$(cat "$TEST_TEMP_DIR/sig.err" 2>/dev/null)"

assert_eq "[SPEC-3] SIGTERM mid-flight → rc 143 (128+SIGTERM)" "143" "$_sig_rc"
case "$_SIG_ERR" in
  *"total: ABORTED — interrupted"*)
    assert_pass "[SPEC-3b] SIGTERM mid-flight → 'total: ABORTED — interrupted'" ;;
  *) assert_fail "[SPEC-3b] SIGTERM must report 'total: ABORTED — interrupted'" "stderr: $_SIG_ERR" ;;
esac

# ─── [SPEC-4] CHANGE: a signal between a tier's start and its record ─────────
# CI run 47511809643 (ubuntu): SIGTERM landed after the runner started the unit
# tier but before it recorded the tier's process, so the handler never signalled
# it and waited out its 30 s test. The hook holds the runner in that moment
# (after the unit tier starts) until the test has signalled it, so the signal is
# handled there, every time: the runner must still end at once, as SPEC-3.
_REL="$TEST_TEMP_DIR/released"; rm -f "$_ZB_SIG_MARKER" "$_REL"
env -u ZBUILD_TEST_PARALLEL_JOBS -u ZBUILD_TIER_CONCURRENCY -u ZBUILD_TIER_BUDGET \
    -u UPDATE_GOLDEN \
    ZBUILD_TESTS_DIR="$SLOW" ZBUILD_PLUGINS_DIR="$EMPTY_DIR" \
    ZBUILD_MUTATION_DIR="$EMPTY_MUT" ZBUILD_LINT_CMD=true \
    ZBUILD_PARALLEL_SAFE_TIERS="unit integration e2e golden" \
    _ZBUILD_TEST_HOLD_AFTER_START="unit:$_REL" \
    bash "$RUN_TESTS" --tier all >"$TEST_TEMP_DIR/sig4.out" 2>"$TEST_TEMP_DIR/sig4.err" &
_sig4_pid=$!
_waited=0
while [[ ! -e "$_ZB_SIG_MARKER" && "$_waited" -lt 200 ]]; do sleep 0.1; _waited=$((_waited + 1)); done
_sig4_rc=0
if [[ ! -e "$_ZB_SIG_MARKER" ]]; then
    : > "$_REL"; zb_test_kill_tree "$_sig4_pid"; wait "$_sig4_pid" 2>/dev/null || true
    assert_fail "[SPEC-4] the slow tier test started before the signal" "no start marker after 20 s"
    _sig4_rc="not started"
else
    kill -TERM "$_sig4_pid" 2>/dev/null
    : > "$_REL"
    wait_for_exit "$_sig4_pid" 200 0.05 || _sig4_rc=$?
    [[ "$_sig4_rc" == 124 ]] && zb_test_kill_tree "$_sig4_pid"
fi
assert_eq "[SPEC-4] a signal as a tier starts: the runner still ends at once, rc 143" "143" "$_sig4_rc"
assert_contains "[SPEC-4] ...saying it was interrupted" "$(cat "$TEST_TEMP_DIR/sig4.err" 2>/dev/null)" "total: ABORTED — interrupted"

# ─── [#2910/SPEC-K1] the stop is said at once ─────────────────────────────────
# The runner says it was interrupted as soon as it is told to stop, before it
# waits for its parts, so a runner that then hangs still shows the stop routine
# ran. The hook holds the runner after it has signalled its parts and before
# it waits for them, until the test has looked.
HOLD="$TEST_TEMP_DIR/hold"; mkdir -p "$HOLD/unit" "$HOLD/integration" "$HOLD/e2e" "$HOLD/golden"
_K1_REL="$TEST_TEMP_DIR/k1.hold"; mkdir -p "$_K1_REL"; rm -f "$_ZB_SIG_MARKER"
printf '#!/usr/bin/env bash\ntouch "$_ZB_SIG_MARKER"\nsleep 30\nexit 0\n' > "$HOLD/unit/hold-test.sh"
for t in integration e2e golden; do printf '#!/usr/bin/env bash\nexit 0\n' > "$HOLD/$t/p-test.sh"; done
chmod +x "$HOLD"/*/*.sh
env -u ZBUILD_TEST_PARALLEL_JOBS -u ZBUILD_TIER_CONCURRENCY -u ZBUILD_TIER_BUDGET -u UPDATE_GOLDEN \
    ZBUILD_TESTS_DIR="$HOLD" ZBUILD_PLUGINS_DIR="$EMPTY_DIR" ZBUILD_MUTATION_DIR="$EMPTY_MUT" ZBUILD_LINT_CMD=true \
    ZBUILD_PARALLEL_SAFE_TIERS="unit integration e2e golden" _ZBUILD_TEST_HOLD_IN_STOP="$_K1_REL" \
    bash "$RUN_TESTS" --tier all >"$TEST_TEMP_DIR/k1.out" 2>"$TEST_TEMP_DIR/k1.err" &
_k1_pid=$!
_waited=0
while [[ ! -e "$_ZB_SIG_MARKER" && "$_waited" -lt 200 ]]; do sleep 0.1; _waited=$((_waited + 1)); done
if [[ ! -e "$_ZB_SIG_MARKER" ]]; then
    : > "$_K1_REL/hold-in-stop"; zb_test_kill_tree "$_k1_pid"; wait "$_k1_pid" 2>/dev/null || true
    assert_fail "[#2910/SPEC-K1] the holding tier test started before the signal" "no start marker after 20 s"
else
    kill -TERM "$_k1_pid" 2>/dev/null
    _k1_said=no; wait_for_event "$TEST_TEMP_DIR/k1.err" "total: ABORTED — interrupted" 200 0.05 && _k1_said=yes
    : > "$_K1_REL/hold-in-stop"
    wait_for_exit "$_k1_pid" 200 0.05 >/dev/null 2>&1 || true
    assert_eq "[#2910/SPEC-K1] told to stop, the runner says so while its parts are still running" "yes" "$_k1_said"
fi

# ─── [#2910/SPEC-K2] the parts are stopped before anything is said ──────────
# The runner's error output may be a pipe nobody reads any more: saying it was
# interrupted then ends the runner at once, so it signals its parts first.
# The tier that runs the test is the test's grandparent (the runner's child).
K2="$TEST_TEMP_DIR/k2"; mkdir -p "$K2/unit" "$K2/integration" "$K2/e2e" "$K2/golden"
_K2_START="$TEST_TEMP_DIR/k2.started"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$(ps -o ppid= -p "$PPID")" > %q\nsleep 30\n' "$_K2_START" > "$K2/unit/k2-test.sh"
for t in integration e2e golden; do printf '#!/usr/bin/env bash\nexit 0\n' > "$K2/$t/p-test.sh"; done
chmod +x "$K2"/*/*.sh
exec {_k2_fd}> >(exec true); _k2_reader=$!; wait "$_k2_reader" 2>/dev/null || true
env -u ZBUILD_TEST_PARALLEL_JOBS -u ZBUILD_TIER_CONCURRENCY -u ZBUILD_TIER_BUDGET -u UPDATE_GOLDEN \
    ZBUILD_TESTS_DIR="$K2" ZBUILD_PLUGINS_DIR="$EMPTY_DIR" ZBUILD_MUTATION_DIR="$EMPTY_MUT" ZBUILD_LINT_CMD=true \
    ZBUILD_PARALLEL_SAFE_TIERS="unit integration e2e golden" \
    bash "$RUN_TESTS" --tier all >"$TEST_TEMP_DIR/k2.out" 2>&"$_k2_fd" &
_k2_pid=$!
exec {_k2_fd}>&-
_waited=0
while [[ ! -s "$_K2_START" && "$_waited" -lt 200 ]]; do sleep 0.1; _waited=$((_waited + 1)); done
if [[ ! -s "$_K2_START" ]]; then
    zb_test_kill_tree "$_k2_pid"; wait "$_k2_pid" 2>/dev/null || true
    assert_fail "[#2910/SPEC-K2] the tier test started before the signal" "no start marker after 20 s"
else
    _k2_tier=""; read -r _k2_tier < "$_K2_START"
    kill -TERM "$_k2_pid" 2>/dev/null
    wait_for_exit "$_k2_pid" 200 0.05 >/dev/null 2>&1 || true
    _waited=0
    while kill -0 "$_k2_tier" 2>/dev/null && [[ "$_waited" -lt 100 ]]; do sleep 0.1; _waited=$((_waited + 1)); done
    _k2_left=no; kill -0 "$_k2_tier" 2>/dev/null && { _k2_left=yes; zb_test_kill_tree "$_k2_tier"; }
    assert_eq "[#2910/SPEC-K2] with its error output closed, the runner still stops its tiers" "no" "$_k2_left"
fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
