#!/usr/bin/env bash
# core/plugin-registry/stage-stop.sh — stopping the running stage and all it started (ADR-054 §7).
# Moved from lifecycle.sh unchanged (ADR-065: under 500 lines); lifecycle.sh
# sources it where this code stood.
#
# Sourced library: no set -euo pipefail.

# _lc_kill_tree <pid> <signal> — signal a process and everything under it,
# children first, so nothing the stage started outlives it.
_lc_kill_tree() {
    local p="$1" sig="$2" c
    for c in $(pgrep -P "$p" 2>/dev/null); do _lc_kill_tree "$c" "$sig"; done
    kill "-$sig" "$p" 2>/dev/null || true
}

# _lc_tree <pid> — the pid and every process under it, parent first.
_lc_tree() {
    local c
    printf '%s ' "$1"
    for c in $(pgrep -P "$1" 2>/dev/null); do _lc_tree "$c"; done
}

# zb_wait_gone <pid> — return once <pid>, a child, has ended, without `wait`:
# on Ubuntu's bash 5.2 a `wait` in a trap that cut another `wait` short can
# block on a child that has already ended, until some other child changes
# state (#2489). Bash reaps the child itself; this only watches for that.
zb_wait_gone() { while kill -0 "$1" 2>/dev/null; do sleep 0.01; done; }

# plugin_stop_running — stop the stage plugin_hook_call is waiting on, and all
# it started (ADR-054 §7): TERM, then KILL after 2s for what ignores TERM. Its
# rc is left in _ZB_LC_STAGE_RC. A no-op when no stage is running.
_ZB_LC_STAGE_PID=""
_ZB_LC_STAGE_RC=0
_ZB_LC_WATCHDOG_PID=""
# The window between forking the stage and recording its pid (ADR-054 §7): a
# stop that lands there saw no stage and was lost, and the stage was waited
# out. _lc_dispatch_starting opens it, noting $!; _lc_stage_started closes it.
_ZB_LC_STARTING=0
_ZB_LC_STOP_PENDING=0
_ZB_LC_BANG0=""
_lc_dispatch_starting() { _ZB_LC_STARTING=1; _ZB_LC_STOP_PENDING=0; _ZB_LC_BANG0="${!:-}"; }
_lc_stage_started() {
    _ZB_LC_STAGE_PID="${1:-}"; _ZB_LC_STARTING=0
    if (( _ZB_LC_STOP_PENDING )); then _ZB_LC_STOP_PENDING=0; plugin_stop_running; fi
    return 0
}
plugin_stop_running() {
    _lc_stop_stage
    # #2660 (ADR-004): a stopped call never reports its reads, so this does, for
    # every stage of the run: a map's members are not the one stage stopped.
    local d
    declare -F stage_scratch_dir_v >/dev/null 2>&1 \
        || source "${BASH_SOURCE[0]%/*}/../pipeline/stage-scratch.sh"
    stage_scratch_dir_v d "" any && _lc_report_masked_reads "${d%/*}"/*
    return 0
}

# _lc_report_masked_reads <stage scratch>... — report the reads each stage's
# call left in its mask log (.zb-read-mask.log, core/router/permissions.sh).
_lc_report_masked_reads() {
    local d
    for d in "$@"; do
        [[ -s "$d/.zb-read-mask.log" ]] || continue
        declare -F _route_report_masked_reads >/dev/null 2>&1 \
            || source "${BASH_SOURCE[0]%/*}/../router/route-loop-parts.sh"
        local _ROUTE_MASK_LOG="$d/.zb-read-mask.log"
        local -x ZBUILD_CURRENT_STAGE="${d##*/}"
        _route_report_masked_reads
    done
}

_lc_stop_stage() {
    local p="${_ZB_LC_STAGE_PID:-}" tree w
    # Inside the window: once the stage is forked, $! names it (a trap that
    # exits after this has no later recording to wait for); before the fork,
    # the stop is kept and acted on when the pid is recorded.
    if [[ -z "$p" ]] && (( ${_ZB_LC_STARTING:-0} )); then
        if [[ -n "${!:-}" && "${!:-}" != "$_ZB_LC_BANG0" ]]; then
            p="$!"; _ZB_LC_STAGE_PID="$p"; _ZB_LC_STARTING=0
        else
            _ZB_LC_STOP_PENDING=1
        fi
    fi
    # The stage's time-limit watchdog goes with it: a trap that exits after
    # this never reaches the line in plugin_hook_call that stops it, and the
    # watchdog would sleep out the limit, then signal a pid that may be another
    # process's by then.
    # Its whole tree, not only its shell: a stop that lands before the
    # watchdog has set its trap ends the shell and would orphan its sleep.
    if [[ -n "${_ZB_LC_WATCHDOG_PID:-}" ]]; then
        local _wdt; _wdt="$(_lc_tree "$_ZB_LC_WATCHDOG_PID")"
        # KILL: it has nothing to tidy, and a TERM can be lost (see its trap).
        # shellcheck disable=SC2086  # a list of pids
        kill -KILL $_wdt 2>/dev/null; zb_wait_gone "$_ZB_LC_WATCHDOG_PID"
        _ZB_LC_WATCHDOG_PID=""
    fi
    [[ -n "$p" ]] && kill -0 "$p" 2>/dev/null || return 0
    _ZB_LC_STAGE_PID=""
    tree="$(_lc_tree "$p")"
    # shellcheck disable=SC2086  # a list of pids
    kill -TERM $tree 2>/dev/null || true
    # shellcheck disable=SC2086
    ( sleep 2; kill -KILL $tree 2>/dev/null ) >/dev/null 2>&1 &
    w=$!
    # The stage still gets its 2s. Once it is gone, `wait` only reads the rc
    # bash kept for it.
    zb_wait_gone "$p"
    _ZB_LC_STAGE_RC=0; wait "$p" 2>/dev/null || _ZB_LC_STAGE_RC=$?
    # KILL: started inside a signal handler, it ignores TERM (#2493).
    kill -KILL "$w" 2>/dev/null; zb_wait_gone "$w"
    # What ignored TERM and outlived the stage's shell (#2333's lesson).
    # shellcheck disable=SC2086
    kill -KILL $tree 2>/dev/null || true
    return 0
}
