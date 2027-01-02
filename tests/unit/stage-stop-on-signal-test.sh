#!/usr/bin/env bash
# tests/unit/stage-stop-on-signal-test.sh — a signal stops the running stage,
# not after it (ADR-054 §7).
#
# Bash runs a trap only once the foreground command returns. A stage run in the
# foreground therefore kept a SIGTERM to the engine waiting until the stage
# chose to end — up to its time limit, 15 minutes by default.
#
# S1 [change] the cycle's TERM trap stops the member running now: the shell
#             returns at once and the member's process is gone
# S2 [guard]  a shell that only catches a signal (a repeat TERM during
#             teardown) keeps waiting: the stage finishes and its rc stands
# S3 [guard]  plugin_stop_running with no stage running is a no-op
# S8 [change] a stop that lands while a dispatch is starting — the stage is
#             forked but its pid not yet recorded — stops the stage as soon as
#             the pid is recorded (it was waited out: S1 failed so under load)
# S9 [guard]  …and a stop outside a dispatch leaves the next dispatch alone
# S10 [change] a stop in the same window by a trap that then exits (the
#             runner's) stops the forked stage itself — there is no later
#             recording for it to wait for
# S4 [change] a trap that stops the stage and exits (the runner's) stops the
#             stage's time-limit watchdog too: it was left sleeping out the
#             limit (15 min by default), then signalled a pid that may belong
#             to another process by then
# S5 [change] …including a watchdog stopped before its own trap is set (the
#             stop lands in its first lines): its sleep goes too, not only it
# S6 [guard]  a stage that ends at once leaves no watchdog sleep behind either
#             (plugin_hook_call's own stop had the same gap), whether its
#             watchdog was stopped before, while or after starting its timer: on
#             the real timer, every one started is found by its command line
# S13 [guard] a stage that ends just after its watchdog armed leaves none: each
#             of 5 waits for its watchdog's armed mark, so each is the same case
#             and counts: a few are enough, not 40
# S7 [change] …even when the sleep does not act on TERM: a TERM that reaches it
#             between its fork and its exec is lost (it left 1 in 16 runs under
#             load); a sleep that ignores TERM stands in for that, every time
# S11 [change] a TERM to the run's group, whose trap stops a bounded stage and
#             exits, ends while a TERM-proof child still holds, 20 times in a row: on Ubuntu's bash a
#             `wait` in that trap on a child it had just KILLed blocked until
#             another child changed state (#2489; the run stalled ~10s, until
#             its watchdog's KILL)
# S12 [change] a stage's time limit (one whose stage file lists model calls) gains the call grace: its watchdog sleeps the
#             stage's limit plus ZBUILD_CALL_GRACE_S, so a last call finishing in
#             its grace is not stopped by the stage's limit first (#2517)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/event-bus/event-bus.sh
source "$REPO_ROOT/core/event-bus/event-bus.sh"
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
# shellcheck source=../../core/pipeline/cycle-orchestrator.sh
source "$REPO_ROOT/core/pipeline/cycle-orchestrator.sh"

print_test_header "a signal stops the running stage (ADR-054 §7)"
# The watchdogs below are found by their limit: no call grace is added to it,
# except in S12, which checks that it is.
export ZBUILD_CALL_GRACE_S=0
setup_test_env "stage-stop-on-signal"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"; mkdir -p "$ZBUILD_STATE_DIR"
STATE_FILE="$ZBUILD_STATE_DIR/pipeline-state.json"
jq -n '{schema_version:1, stage_statuses:{}}' > "$STATE_FILE"

# A stage that names itself, holds for $SLOW_SECS, then exits $SLOW_RC.
mock_plugin_factory "slow" tool 0 >/dev/null
PLUGIN_DIR="$TEST_TEMP_DIR/plugins/tool/slow"
cat > "$PLUGIN_DIR/plugin.sh" <<'EOF'
slow_run() {
    printf '%s\n' "$BASHPID" > "$SLOW_PID_FILE"
    [[ -z "${SLOW_WAIT_FOR:-}" ]] || wait_for_file "$SLOW_WAIT_FOR" 400 || return 9
    sleep "$SLOW_SECS"
    : > "$SLOW_DONE_FILE"
    return "$SLOW_RC"
}
EOF
export SLOW_PID_FILE="$TEST_TEMP_DIR/slow.pid" SLOW_DONE_FILE="$TEST_TEMP_DIR/slow.done"

# _drive <trap-setup> — run the stage in a shell with that trap, TERM the shell
# once the stage is running, and leave rc in $TEST_TEMP_DIR/out. RETURNED is 1
# when the shell exited while the stage still held: the stage holds far longer
# than the 60s waited for the shell, so a shell that waited for the stage is
# told apart by an order, not by how fast the machine is (#2510).
_drive() {
    rm -f "$SLOW_PID_FILE" "$SLOW_DONE_FILE" "$TEST_TEMP_DIR/out"
    (
        eval "$1"
        _rc=0; plugin_hook_call "$PLUGIN_DIR" run slow "$STATE_FILE" >/dev/null 2>&1 || _rc=$?
        printf '%s\n' "$_rc" > "$TEST_TEMP_DIR/out"
    ) &
    local sh=$!
    for _ in $(seq 1 100); do [[ -s "$SLOW_PID_FILE" ]] && break; sleep 0.05; done
    kill -TERM "$sh" 2>/dev/null || true
    RETURNED=0
    for _ in $(seq 1 600); do kill -0 "$sh" 2>/dev/null || { RETURNED=1; break; }; sleep 0.1; done
    [[ "$RETURNED" == 1 ]] || kill -KILL "$sh" 2>/dev/null
    wait "$sh" 2>/dev/null || true
    STAGE_PID="$(cat "$SLOW_PID_FILE" 2>/dev/null || true)"
}

print_test_section "S1: the cycle's trap stops the member running now"
export SLOW_SECS=600 SLOW_RC=0
_drive '_CYCLE_TRAP_CYCLE_ID=s1; _CYCLE_TRAP_ITER=1; _cycle_install_traps'
assert_eq "[S1] the shell returns without waiting for the member (which holds 600s)" "1" "$RETURNED"
if [[ -n "$STAGE_PID" ]] && kill -0 "$STAGE_PID" 2>/dev/null; then
    assert_fail "[S1] the member does not outlive the stop" "pid $STAGE_PID still alive"
    kill -KILL "$STAGE_PID" 2>/dev/null || true
else
    assert_pass "[S1] the member does not outlive the stop"
fi
assert_file_not_exists "[S1] the member did not run to its end" "$SLOW_DONE_FILE"

print_test_section "S2: a signal that is only caught does not stop the stage"
export SLOW_SECS=1 SLOW_RC=7
_drive "trap ':' INT TERM"
assert_file_exists "[S2] the stage ran to its end" "$SLOW_DONE_FILE"
assert_eq "[S2] …and its rc is what plugin_hook_call returns" "7" "$(cat "$TEST_TEMP_DIR/out" 2>/dev/null)"

print_test_section "S4: the time-limit watchdog stops with the stage"
# Each watchdog limit is made for this run, so its sleep is told from any other
# on the machine — another suite's included — and only this run's sleeps are
# ever looked for or signalled (#2510).
_WD=$(( 700000 + ($$ % 90000) * 4 ))
_WD4=$_WD _WD5=$(( _WD + 1 )) _WD6=$(( _WD + 2 )) _WD7=$(( _WD + 3 ))
TPL="$TEST_TEMP_DIR/tpl.yaml"
printf 'stages:\n  - slow\nslow:\n  timeout_s: %s\n' "$_WD4" > "$TPL"
export _TPL_SOURCE_FILE="$TPL" SLOW_SECS=30 SLOW_RC=0
rm -f "$SLOW_PID_FILE"
export _ZB_TEST_TIMER_DIR="$TEST_TEMP_DIR/timer-s4"; mkdir -p "$_ZB_TEST_TIMER_DIR"
(
    trap 'plugin_stop_running; exit 143' TERM
    ZBUILD_CURRENT_STAGE=slow plugin_hook_call "$PLUGIN_DIR" run slow "$STATE_FILE" >/dev/null 2>&1
) &
_s4=$!
for _ in $(seq 1 100); do [[ -s "$SLOW_PID_FILE" ]] && break; sleep 0.05; done
# The watchdog's limit, as its armed mark holds it: the waiter's pid, then its seconds.
wait_for_file "$_ZB_TEST_TIMER_DIR/time-limit.armed" 100 || true
_m4="$(cat "$_ZB_TEST_TIMER_DIR/time-limit.armed" 2>/dev/null)"
assert_eq "[S4] the stage is bounded: its watchdog is armed with its limit" "$_WD4" "${_m4#* }"
kill -TERM "$_s4" 2>/dev/null || true
wait "$_s4" 2>/dev/null || true
_wd="${_m4%% *}"
if [[ -n "$_wd" ]] && ! wait_for_gone "$_wd" 40; then
    assert_fail "[S4] no watchdog outlives the stopped stage" "its waiter is still running (pid $_wd)"
    kill -KILL "$_wd" 2>/dev/null || true
else
    assert_pass "[S4] no watchdog outlives the stopped stage"
fi
unset _TPL_SOURCE_FILE

print_test_section "S12: a stage's limit gains the call grace"
# A stage that makes model calls (its stage file lists them); one that lists
# none gets no grace (tests/integration/stage-time-limit-test.sh S6).
mkdir -p "$TEST_TEMP_DIR/s12-stages"; printf 'id: slow\ncalls:\n  main: [read-files]\n' > "$TEST_TEMP_DIR/s12-stages/slow.yaml"
_WD12=$(( _WD + 4 ))
printf 'stages:\n  - slow\nslow:\n  timeout_s: %s\n' "$_WD12" > "$TPL"
export _TPL_SOURCE_FILE="$TPL" SLOW_SECS=600 SLOW_RC=0
rm -f "$SLOW_PID_FILE"
export _ZB_TEST_TIMER_DIR="$TEST_TEMP_DIR/timer-s12"; mkdir -p "$_ZB_TEST_TIMER_DIR"
( export ZBUILD_CALL_GRACE_S=70 ZBUILD_STAGES_ROOT="$TEST_TEMP_DIR/s12-stages"; trap 'plugin_stop_running; exit 143' TERM
  ZBUILD_CURRENT_STAGE=slow plugin_hook_call "$PLUGIN_DIR" run slow "$STATE_FILE" >/dev/null 2>&1 ) &
_s12=$!
for _ in $(seq 1 100); do [[ -s "$SLOW_PID_FILE" ]] && break; sleep 0.05; done
wait_for_file "$_ZB_TEST_TIMER_DIR/time-limit.armed" 100 || true
_m12="$(cat "$_ZB_TEST_TIMER_DIR/time-limit.armed" 2>/dev/null)"
assert_eq "[S12] the stage's watchdog waits its limit plus the call grace" "$(( _WD12 + 70 ))" "${_m12#* }"
kill -TERM "$_s12" 2>/dev/null || true; wait "$_s12" 2>/dev/null || true
unset _ZB_TEST_TIMER_DIR _TPL_SOURCE_FILE

print_test_section "S11: a trap that stops a bounded stage ends at once, every time"
# As the run's watchdog does: TERM to the run's whole group. The runner's trap
# stops the stage and its time-limit watchdog (which the same TERM is ending),
# then exits. A child that ignores TERM stays, as the run watchdog does; a
# stop that waits on a child already gone was held until that child ended. The
# child holds 600s and each stop is waited for up to 30s, so a held stop is told
# apart by an order, not by a 1s threshold a busy machine can miss (#2510).
export _TPL_SOURCE_FILE="$TPL" SLOW_SECS=30 SLOW_RC=0
_slow11=""
for _i in $(seq 1 20); do
    rm -f "$SLOW_PID_FILE"
    set -m
    (
        trap 'plugin_stop_running; exit 143' TERM
        ( trap '' TERM; : > "$TEST_TEMP_DIR/s11-ign.$_i"; sleep 600 ) &
        ZBUILD_CURRENT_STAGE=slow plugin_hook_call "$PLUGIN_DIR" run slow "$STATE_FILE" >/dev/null 2>&1
    ) &
    _s11=$!
    set +m
    for _ in $(seq 1 100); do [[ -s "$SLOW_PID_FILE" ]] && break; sleep 0.05; done
    # The sibling ignores TERM only once it marks so: a TERM sent before that ends it at once.
    wait_for_file "$TEST_TEMP_DIR/s11-ign.$_i" || true
    kill -TERM -- "-$_s11" 2>/dev/null || true
    _ended=0
    for _ in $(seq 1 300); do kill -0 "$_s11" 2>/dev/null || { _ended=1; break; }; sleep 0.1; done
    [[ "$_ended" == 1 ]] || _slow11+=" #$_i"
    kill -KILL -- "-$_s11" 2>/dev/null || true
    wait "$_s11" 2>/dev/null || true
done
unset _TPL_SOURCE_FILE
assert_eq "[S11] each of 20 stops ends while a TERM-proof child still holds" "" "${_slow11# }"

print_test_section "S5: a watchdog with no trap yet loses its sleep too"
# The watchdog's first lines start its sleep and set its trap; a stop landing
# between them must not orphan the sleep. A stand-in with no trap at all:
( sleep "$_WD5" & wait ) &
_ZB_LC_WATCHDOG_PID=$!
for _ in $(seq 1 50); do pgrep -f "^sleep $_WD5\$" >/dev/null 2>&1 && break; sleep 0.05; done
_ZB_LC_STAGE_PID=""
plugin_stop_running
_left=""
for _ in $(seq 1 20); do _left="$(pgrep -f "^sleep $_WD5\$" 2>/dev/null || true)"; [[ -z "$_left" ]] && break; sleep 0.1; done
if [[ -n "$_left" ]]; then
    assert_fail "[S5] the watchdog's sleep does not outlive it" "sleep $_WD5 still running (pid $_left)"
    kill -KILL $_left 2>/dev/null || true
else
    assert_pass "[S5] the watchdog's sleep does not outlive it"
fi
assert_eq "[S5] …and the watchdog pid is cleared" "" "${_ZB_LC_WATCHDOG_PID:-}"

print_test_section "S6: instant stages leave no watchdog sleep"
printf 'stages:\n  - slow\nslow:\n  timeout_s: %s\n' "$_WD6" > "$TPL"
export _TPL_SOURCE_FILE="$TPL" SLOW_SECS=0 SLOW_RC=0
# A stage that ends at once may stop its watchdog before, while or after it
# starts its timer. On the real timer every timer any watchdog started, armed
# or not, is the system's `sleep <limit>`, found by its command line.
for _ in $(seq 1 40); do
    _ZB_TEST_TIMER_DIR="" _ZB_TEST_NO_CLOCK="" ZBUILD_CURRENT_STAGE=slow plugin_hook_call "$PLUGIN_DIR" run slow "$STATE_FILE" >/dev/null 2>&1 || true  # determinism-ok: the real sleep is what is looked for; its limit (days) is never reached
done
_left=""
# A pgrep that cannot run finds nothing: that is a failure, not a pass.
for _ in $(seq 1 20); do
    _pg=0; _left="$(pgrep -f "^sleep $_WD6\$" 2>/dev/null)" || _pg=$?
    (( _pg > 1 )) && _left="pgrep could not run (rc $_pg)"
    [[ -z "$_left" ]] && break; sleep 0.1
done
assert_eq "[S6] 40 instant stages leave no watchdog timer running, armed or not" "" "$_left"
# shellcheck disable=SC2086  # several pids, split on purpose
[[ -n "$_left" ]] && kill -KILL $_left 2>/dev/null

print_test_section "S13: stages that end just after their watchdog armed leave none"
# Each watchdog's waiter, as its armed mark names it: the first field.
export _ZB_TEST_TIMER_DIR="$TEST_TEMP_DIR/timer-s13"; mkdir -p "$_ZB_TEST_TIMER_DIR"
export SLOW_WAIT_FOR="$_ZB_TEST_TIMER_DIR/time-limit.armed"
_w13=()
for _ in 1 2 3 4 5; do
    rm -f "$_ZB_TEST_TIMER_DIR/time-limit.armed"
    ZBUILD_CURRENT_STAGE=slow plugin_hook_call "$PLUGIN_DIR" run slow "$STATE_FILE" >/dev/null 2>&1 || true
    # A mark that never came: the count falls short at once, not after 5 waits.
    _m="$(cat "$_ZB_TEST_TIMER_DIR/time-limit.armed" 2>/dev/null)" && _w13+=("${_m%% *}") || break
done
unset SLOW_WAIT_FOR _TPL_SOURCE_FILE
_left=""
for _p in "${_w13[@]}"; do wait_for_gone "$_p" 40 || _left+=" $_p"; done
assert_eq "[S13] 5 stages each armed a watchdog, and none is left running" "5|" "${#_w13[@]}|$_left"
# shellcheck disable=SC2086  # several pids, split on purpose
[[ -n "$_left" ]] && kill -KILL $_left 2>/dev/null

print_test_section "S7: the watchdog's sleep goes even if it does not act on TERM"
BIN="$TEST_TEMP_DIR/bin"; mkdir -p "$BIN"
printf '#!/bin/bash\ntrap "" TERM\nexec /bin/sleep "$@"\n' > "$BIN/sleep"; chmod +x "$BIN/sleep"
printf 'stages:\n  - slow\nslow:\n  timeout_s: %s\n' "$_WD7" > "$TPL"
export _TPL_SOURCE_FILE="$TPL" SLOW_SECS=0 SLOW_RC=0
export _ZB_TEST_TIMER_DIR="$TEST_TEMP_DIR/timer-s7"; mkdir -p "$_ZB_TEST_TIMER_DIR"
PATH="$BIN:$PATH" ZBUILD_CURRENT_STAGE=slow plugin_hook_call "$PLUGIN_DIR" run slow "$STATE_FILE" >/dev/null 2>&1 || true
unset _TPL_SOURCE_FILE
_m7="$(cat "$_ZB_TEST_TIMER_DIR/time-limit.armed" 2>/dev/null)"; _left=""
[[ -n "$_m7" ]] && { wait_for_gone "${_m7%% *}" 40 || _left="${_m7%% *}"; }
# Its folder is its own, so the mark is this stage's watchdog's.
assert_eq "[S7] a stage that ended armed a watchdog and leaves none running, its sleep TERM-proof or not" "armed|" "${_m7:+armed}|$_left"
[[ -n "$_left" ]] && kill -KILL $_left 2>/dev/null

print_test_section "S8/S9: a stop during a dispatch's start"
# The window: plugin_hook_call has forked the stage but not yet run
# _lc_stage_started. A stop then sees no pid; it must not be lost.
_ZB_LC_STAGE_PID=""
_lc_dispatch_starting
plugin_stop_running
sleep 30 & _s8=$!
_lc_stage_started "$_s8"
_alive=1; for _ in $(seq 1 30); do kill -0 "$_s8" 2>/dev/null || { _alive=0; break; }; sleep 0.1; done
assert_eq "[S8] the stage is stopped once its pid is recorded" "0" "$_alive"
[[ "$_alive" == 1 ]] && kill -KILL "$_s8" 2>/dev/null
wait "$_s8" 2>/dev/null
_ZB_LC_STAGE_PID=""
# S9: a stop with no dispatch starting is a no-op, and nothing is carried over.
plugin_stop_running
_lc_dispatch_starting
sleep 30 & _s9=$!
_lc_stage_started "$_s9"
# No sleep (ADR-012): a stop waits until the stage is gone and reaps it, so
# had one happened, the stage would already be gone here.
assert_eq "[S9] a stop outside a dispatch does not stop the next stage" "1" "$(kill -0 "$_s9" 2>/dev/null && echo 1 || echo 0)"
kill -KILL "$_s9" 2>/dev/null; wait "$_s9" 2>/dev/null
_ZB_LC_STAGE_PID=""

print_test_section "S10: the stage forked, its pid not yet recorded, the trap exits"
_ZB_LC_STAGE_PID=""
_lc_dispatch_starting
sleep 30 & _s10=$!
plugin_stop_running
_alive=1; for _ in $(seq 1 30); do kill -0 "$_s10" 2>/dev/null || { _alive=0; break; }; sleep 0.1; done
assert_eq "[S10] the forked stage is stopped by the stop itself" "0" "$_alive"
[[ "$_alive" == 1 ]] && kill -KILL "$_s10" 2>/dev/null
wait "$_s10" 2>/dev/null
_lc_stage_started ""; _ZB_LC_STAGE_PID=""

print_test_section "S3: nothing running"
_ZB_LC_STAGE_PID=""
plugin_stop_running; _s3=$?
assert_eq "[S3] plugin_stop_running with no stage is a no-op" "0" "$_s3"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
