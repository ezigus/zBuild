#!/usr/bin/env bash
# tests/lib/test-timer.sh — a test fires the engine's limits at once (ADR-012
# §3), never waits one out. Sourced by test-helpers.sh.

# wait_for_file <path> [max_iters=400] [interval=0.05] — 0 once <path> exists,
# 1 if it never does within the bound: a marker a process writes, never a clock.
wait_for_file() {
    local i
    for (( i = 0; i < ${2:-400}; i++ )); do [[ -e "$1" ]] && return 0; sleep "${3:-0.05}"; done
    return 1
}

# wait_for_gone <pid> [max_iters=600] [interval=0.05] — 0 once <pid> is gone, 1
# if it is still there at the bound. For a process the test did not start (it
# cannot `wait` for it): a kill lands when it lands, so its end is waited for,
# never sampled the instant after.
wait_for_gone() {
    local i
    # 0, 1 or no number names no process: 0 is the caller's own group, always there.
    [[ "${1:-}" =~ ^[0-9]+$ ]] && (( $1 > 1 )) || return 2
    for (( i = 0; i < ${2:-600}; i++ )); do kill -0 "$1" 2>/dev/null || return 0; sleep "${3:-0.05}"; done
    return 1
}

# The engine's one timer (scripts/lib/timeout-cmd.sh, ADR-012 §3): a test sets
# _ZB_TEST_TIMER_DIR, waits for <dir>/<name>.armed, and fires the limit named
# <name> at once. zb_test_timer_fire <name>... fires each.
zb_test_timer_fire() {
    local n
    for n in "$@"; do : > "${_ZB_TEST_TIMER_DIR:?zb_test_timer_fire needs _ZB_TEST_TIMER_DIR}/$n"; done
}

# A fire reaches whichever armed limit of that name sees it first: a test with
# several limits of one name armed at once runs them one at a time.
# zb_test_timer_fire_when <marker> <name> — once <marker> exists (the command
# under the limit has reached the point under test) and the limit <name> is
# armed, fires it. 1 if either never comes within the bound.
zb_test_timer_fire_when() {
    wait_for_file "$1" && wait_for_file "${_ZB_TEST_TIMER_DIR:?}/$2.armed" && zb_test_timer_fire "$2"
}

_zb_test_timer_used() {
    local i
    for (( i = 0; i < 400; i++ )); do [[ -e "$1" ]] || return 0; sleep 0.05; done
    return 1
}

# zb_test_run_firing <marker> <names> <cmd...> — runs <cmd> on a fresh timer
# dir; once <marker> exists, fires the first limit of <names> (comma-separated)
# as soon as it is armed, then each next one as it is armed (a grace, say);
# waits for <cmd> with a bound and returns its status — 124 if the bound gave
# up, 125 if a fire never reached its limit (never armed, or never used up), so
# a run its real limit ended is not taken for one the fire ended. Redirect the
# call to capture <cmd>'s output.
zb_test_run_firing() {
    local mk="$1" names="$2" p rc=0 n first=1 missed=0 old="${_ZB_TEST_TIMER_DIR-}"
    shift 2
    # Its own folder, by a count: a test may mock mktemp.
    _ZB_TEST_TIMER_N=$(( ${_ZB_TEST_TIMER_N:-0} + 1 ))
    _ZB_TEST_TIMER_DIR="${TEST_TEMP_DIR:-${TMPDIR:-/tmp}}/timer-$BASHPID-$_ZB_TEST_TIMER_N"; export _ZB_TEST_TIMER_DIR
    mkdir -p "$_ZB_TEST_TIMER_DIR" || return 1
    rm -f "$mk"
    "$@" & p=$!
    for n in ${names//,/ }; do
        if (( first )); then zb_test_timer_fire_when "$mk" "$n" || { missed=1; break; }; first=0
        else zb_test_timer_fire_when "$_ZB_TEST_TIMER_DIR/$n.armed" "$n" || { missed=1; break; }; fi
        # Used up before the next is fired: two fires of one name never merge.
        _zb_test_timer_used "$_ZB_TEST_TIMER_DIR/$n" || { missed=1; break; }
    done
    wait_for_exit "$p" 1200 || rc=$?
    (( rc == 124 || ! missed )) || rc=125
    if [[ -n "$old" ]]; then _ZB_TEST_TIMER_DIR="$old"; else unset _ZB_TEST_TIMER_DIR; fi
    return "$rc"
}
