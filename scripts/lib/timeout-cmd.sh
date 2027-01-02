#!/usr/bin/env bash
# The one place a timeout bound is resolved (#1752, ADR-069 amendment 2026-10-09).
# Every timeout bound in core/, scripts/ and plugins/ is built here; a bare
# `timeout` call or a hand-written probe elsewhere fails scripts/lib/lint-bare-timeout.sh.
#
# Why a helper at all: six sites each hand-copied a "gtimeout, else timeout"
# probe, and a seventh that called `timeout` bare ran its command unbounded on
# macOS (#2113). Every bound is now the engine's own timer, below: no program.
#
# Source-only, no side effects on load. Sources nothing, so it can sit in the
# contract-lib closure (acceptance-block.sh loads it) without pulling more in.

[[ -n "${_ZBUILD_TIMEOUT_CMD_LOADED:-}" ]] && return 0
_ZBUILD_TIMEOUT_CMD_LOADED=1

# ─── The engine's one timer (ADR-012 §3) ────────────────────────────────────
# Every limit waits on these, in one of three forms: zb_timer_wait blocks until
# the limit; zb_timer_start runs it as a process of its own, to wait on beside a
# command; zb_timer_deadline_v + zb_timer_due test it, with no process, in a
# loop that polls anyway. Each limit has a name. A test sets
# _ZB_TEST_TIMER_DIR: a limit then marks <dir>/<name>.armed and is reached as
# soon as <dir>/<name> exists — or at the limit, if the test never fires it.
# The armed mark holds the pid of the shell that waits on the limit and its seconds.
# A fire is used up by the limit it reaches.
# A fresh shell's scrub stops exporting every _ZB_* name, this one too: a model call's own
# commands never see it (the engine arms and waits on the call's limit outside it).
# A limit runs on real time: `command -p` takes the system's sleep, never a
# stand-in first on PATH (one that moves a simulated clock).
# The armed mark is written aside and moved into place, so it is never seen empty:
# a limit ended the moment after it is marked leaves its mark whole.
# <pid>: the waiter's, when another shell marks it for the waiter.
# Clock-free (_ZB_TEST_NO_CLOCK, the folder the test runner gives each file it
# runs, and the timer folder when a test sets none): a limit is reached only when
# fired, never by the clock; a wait also ends once its folder is gone, so none
# outlives the file it ran for.
_zb_timer_mark() {
    printf '%s %s' "${3:-$BASHPID}" "$2" > "$1.$BASHPID" 2>/dev/null && mv -f "$1.$BASHPID" "$1" 2>/dev/null || true
}
zb_timer_wait() {
    local d="${_ZB_TEST_TIMER_DIR:-${_ZB_TEST_NO_CLOCK:-}}" n="${2:-limit}" i=0 max
    [[ -n "$d" ]] || { command -p sleep "$1"; return; }
    max=$(( ${1%%.*} * 20 ))
    [[ -n "${_zb_timer_marked:-}" ]] || _zb_timer_mark "$d/$n.armed" "$1"
    if [[ -n "${_ZB_TEST_NO_CLOCK:-}" ]]; then
        while [[ ! -e "$d/$n" && -d "$d" ]]; do sleep 0.05; done
    else
        while [[ ! -e "$d/$n" ]] && (( i++ < max )); do sleep 0.05; done
    fi
    # A fire is used up by the limit it reaches: the next of that name waits.
    [[ ! -e "$d/$n" ]] || rm -f "$d/$n" "$d/$n.armed"
    return 0
}
zb_timer_start() {
    local -n _zts="$1"
    # Holding none of the caller's fds: a `$(...)` around the caller never waits on it.
    # shellcheck disable=SC2217  # the redirects close the caller's fds, not feed sleep
    # A test's limit is marked armed here, before it returns: never left to a
    # waiter a loaded host has not run yet, which its caller may stop first.
    local d="${_ZB_TEST_TIMER_DIR:-${_ZB_TEST_NO_CLOCK:-}}"
    if [[ -n "$d" ]]; then
        _zb_timer_marked=1 zb_timer_wait "$2" "${3:-limit}" </dev/null >/dev/null 2>&1 &
        _zb_timer_mark "$d/${3:-limit}.armed" "$2" "$!"
    else command -p sleep "$2" </dev/null >/dev/null 2>&1 & fi
    _zts=$!
}
zb_timer_deadline_v() {
    local -n _ztd="$1"
    local d="${_ZB_TEST_TIMER_DIR:-${_ZB_TEST_NO_CLOCK:-}}"
    [[ -z "$d" ]] || _zb_timer_mark "$d/${3:-limit}.armed" "$2"
    _ztd=$(( EPOCHSECONDS + ${2%%.*} + (${2%%.*} > 0) ))   # whole seconds: one more, so never shorter
}
# zb_timer_due <deadline-var> [name] — a fire is used up here too: it sets the
# deadline to 0, so the limit stays reached for every later check.
zb_timer_due() {
    local -n _ztu="$1"
    local d="${_ZB_TEST_TIMER_DIR:-${_ZB_TEST_NO_CLOCK:-}}"
    if [[ -n "$d" && -e "$d/${2:-limit}" ]]; then
        rm -f "$d/${2:-limit}" "$d/${2:-limit}.armed"; _ztu=0
    fi
    # Clock-free, only a fire makes it reached, or its folder gone (the file it ran for has ended).
    if [[ -n "${_ZB_TEST_NO_CLOCK:-}" ]]; then (( _ztu == 0 )) || [[ ! -d "$d" ]]; return; fi
    (( EPOCHSECONDS >= _ztu ))
}

# _acceptance_timeout_prefix <timeout_s> [kill_grace|none] [name]
# Fills the global array _ACCEPTANCE_TOUT with the bound zb_timeout_run puts on
# one command: (<timeout_s> <kill_grace|none> <name>). Always returns 0.
# At the limit the command's group gets TERM and the run ends 124; a grace after
# that, KILL, and the run ends 137 (ADR-021 R2, ADR-069 "a signal is not a
# timeout"). kill_grace omitted → ZBUILD_NEGCTL_KILL_GRACE (default 10), the
# acceptance gates' contract; `none` → TERM only (the router's bound). The name
# is the limit's, as a test fires it (ADR-012 §3).
#
# The grace is what makes the bound real: TERM alone leaves a command that
# traps or ignores it running unbounded — the 9h22m hang in #1611.
_acceptance_timeout_prefix() {
    local kill_grace="${ZBUILD_NEGCTL_KILL_GRACE:-10}"
    [[ $# -ge 2 && -n "$2" ]] && kill_grace="$2"
    _ACCEPTANCE_TOUT=("$1" "$kill_grace" "${3:-limit}")
    return 0
}

# zb_bound_wait <prefix-array-name> <pid> — waits for <pid>, the leader of its
# own group, under the bound; sets _ZB_BOUND_RC to its status, or 124 when the
# limit stopped it, 137 when the grace killed it. The limit is a process of its
# own, in a group of its own, waited on beside the command: one process, as the
# `timeout` it replaces was. A caller's signal flag (_ztr_sig) ends the wait.
zb_bound_wait() {
    local -n _zbw_t="$1"; local _zbw_pg="$2" _zbw_tm="" _zbw_w="" _zbw_f="" _zbw_rc=0 _zbw_m=""
    [[ $- == *m* ]] && _zbw_m=1
    _zbw_start() { set -m; zb_timer_start _zbw_tm "$1" "$2"; [[ -n "$_zbw_m" ]] || set +m; }
    # A limit or grace of 0 is none, as `timeout 0` and `-k 0` were.
    [[ "${_zbw_t[0]:-0}" == 0 ]] || _zbw_start "${_zbw_t[0]}" "${_zbw_t[2]:-limit}"
    while :; do
        [[ -z "${_ztr_sig:-}" ]] || break
        _zbw_rc=0
        if [[ -n "$_zbw_tm" ]]; then
            _zbw_w=""; wait -n -p _zbw_w "$_zbw_pg" "$_zbw_tm" 2>/dev/null || _zbw_rc=$?
            if [[ "${_zbw_w:-}" == "$_zbw_tm" ]]; then   # a wait a signal cuts short unsets it
                # The limit is reached: TERM, then the grace's own limit; at that, KILL.
                _zbw_tm=""
                if [[ -z "$_zbw_f" ]]; then
                    _zbw_f=124; kill -TERM -- "-$_zbw_pg" 2>/dev/null || true
                    [[ "${_zbw_t[1]:-none}" == none || "${_zbw_t[1]}" == 0 ]] || _zbw_start "${_zbw_t[1]}" grace
                else
                    _zbw_f=137; kill -KILL -- "-$_zbw_pg" 2>/dev/null || true
                fi
                continue
            fi
        else
            wait "$_zbw_pg" 2>/dev/null || _zbw_rc=$?
        fi
        [[ -n "${_ztr_sig:-}" ]] || (( _zbw_rc <= 128 )) || ! kill -0 "$_zbw_pg" 2>/dev/null || continue
        break
    done
    [[ -z "$_zbw_tm" ]] || { kill -KILL -- "-$_zbw_tm" 2>/dev/null || kill -KILL "$_zbw_tm" 2>/dev/null; wait "$_zbw_tm" 2>/dev/null; } || true
    _ZB_BOUND_RC="${_zbw_f:-$_zbw_rc}"
}

# zb_timeout_run <prefix-array-name> <cmd...> — <cmd> (a program) in a group of its own, the group gone on return, a TERM/INT passed on (ADR-059, ADR-078 §5).
# _ZB_TOUT_PRE=<function> runs it in <cmd>'s own process just before <cmd> starts.
zb_timeout_run() {
    local -n _ztr_t="$1"; shift
    local _ztr_pg="" _ztr_rc=0 _ztr_m="" _ztr_sig="" _ztr_term _ztr_int
    [[ $- == *m* ]] && _ztr_m=1
    # ${ ...; } (Bash 5.3) reads them in this shell: no process.
    _ztr_term=${ trap -p TERM; }; _ztr_int=${ trap -p INT; }
    # In a subshell trap -p shows the parent's handler, which is not set there:
    # only an ignored signal is the subshell's own.
    if [[ "$BASHPID" != "$$" ]]; then
        [[ "$_ztr_term" == "trap -- '' SIGTERM" ]] || _ztr_term=""
        [[ "$_ztr_int" == "trap -- '' SIGINT" ]] || _ztr_int=""
    fi
    # The handler stops the group itself: a signal that lands before the wait
    # never waits on the command (the loop below checks the flag first).
    [[ "$_ztr_term" == "trap -- '' SIGTERM" ]] || trap '_ztr_sig=TERM; [[ -z "$_ztr_pg" ]] || kill -TERM -- "-$_ztr_pg" 2>/dev/null' TERM
    [[ "$_ztr_int" == "trap -- '' SIGINT" ]] || trap '_ztr_sig=INT; [[ -z "$_ztr_pg" ]] || kill -TERM -- "-$_ztr_pg" 2>/dev/null' INT
    set -m
    ( eval "${_ztr_term:-trap - TERM}"; eval "${_ztr_int:-trap - INT}"; ${_ZB_TOUT_PRE:+"$_ZB_TOUT_PRE"}; exec "$@" ) &
    _ztr_pg=$!
    [[ -n "$_ztr_m" ]] || set +m
    if [[ -n "${_ZB_TEST_HOLD_BEFORE_WAIT:-}" ]]; then   # tests only: hold before the wait
        : > "$_ZB_TEST_HOLD_BEFORE_WAIT.at"; local _ztr_h=0
        while [[ ! -e "$_ZB_TEST_HOLD_BEFORE_WAIT" ]] && (( _ztr_h++ < 400 )); do sleep 0.05; done
    fi
    zb_bound_wait _ztr_t "$_ztr_pg"; _ztr_rc="$_ZB_BOUND_RC"
    # What is left of the command's group gets TERM first, so a shell in it can
    # stop what it started in groups of its own; then, at most 2 s on, KILL.
    if kill -TERM -- "-$_ztr_pg" 2>/dev/null; then
        local _ztr_i
        for (( _ztr_i = 0; _ztr_i < 40; _ztr_i++ )); do
            kill -0 -- "-$_ztr_pg" 2>/dev/null || break
            sleep 0.05
        done
    fi
    kill -KILL -- "-$_ztr_pg" 2>/dev/null || true
    eval "${_ztr_term:-trap - TERM}"; eval "${_ztr_int:-trap - INT}"
    [[ -z "$_ztr_sig" ]] || kill -s "$_ztr_sig" "$BASHPID"
    return "$_ztr_rc"
}
