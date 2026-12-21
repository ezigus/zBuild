#!/usr/bin/env bash
# The one place a timeout bound is resolved (#1752, ADR-069 amendment 2026-10-09).
# Every timeout bound in core/, scripts/ and plugins/ is built here; a bare
# `timeout` call or a hand-written probe elsewhere fails scripts/lib/lint-bare-timeout.sh.
#
# Why a helper at all: macOS has no `timeout` — Homebrew's coreutils installs it
# as `gtimeout` only (install.sh). Six sites each hand-copied the "gtimeout, else
# timeout" probe, and a seventh that called `timeout` bare ran its command
# unbounded on macOS (#2113).
#
# Source-only, no side effects on load. Sources nothing, so it can sit in the
# contract-lib closure (acceptance-block.sh loads it) without pulling more in.

[[ -n "${_ZBUILD_TIMEOUT_CMD_LOADED:-}" ]] && return 0
_ZBUILD_TIMEOUT_CMD_LOADED=1

# _acceptance_timeout_prefix <timeout_s> [kill_grace|none]  (#1660, shared #1752)
# Fills the global array _ACCEPTANCE_TOUT with the prefix tokens that bound one
# command: `<bin> [-k <grace>] <timeout_s>`. Always returns 0. rc of the bounded command is untouched: 124 = timed out,
# 137 = killed (ADR-021 R2, ADR-069 "a signal is not a timeout").
#
# kill_grace: the `-k` grace in seconds; omitted → ZBUILD_NEGCTL_KILL_GRACE
# (default 10), the acceptance gates' contract. `none` → TERM-only, no `-k`
# (the router keeps the bound it always had).
#
# Sets a global rather than printing because the probe below is memoized, and a
# `$(...)`/`< <(...)` caller would run it in a subshell where the memo dies.
#
# `-k` is what makes the bound real: plain `timeout` sends TERM only, so a child
# that traps or ignores TERM runs unbounded — the 9h22m hang in #1611.
#
# `-k` is probed, not assumed, once per process (_ACCEPTANCE_TIMEOUT_KILL_OK). A
# `timeout` lacking it exits 125 on the unknown flag, and 125 is not a timeout
# rc — every bounded run would fail for the wrong reason. A binary without it
# degrades to the TERM-only bound instead.
_acceptance_timeout_prefix() {
    local timeout_s="$1"
    local kill_grace="${ZBUILD_NEGCTL_KILL_GRACE:-10}"
    [[ $# -ge 2 ]] && kill_grace="$2"
    _ACCEPTANCE_TOUT=()
    # One of timeout|gtimeout is installed: zbuild checks at start (ADR-023 §3).
    # gtimeout first: where both exist gtimeout is unambiguously GNU, while
    # `timeout` may be a thinner platform build.
    local bin="timeout"
    command -v gtimeout >/dev/null 2>&1 && bin="gtimeout"  # required-software-ok: picks which of timeout|gtimeout is here (ADR-011 §4)
    _ACCEPTANCE_TOUT=("$bin")
    if [[ "$kill_grace" != "none" ]]; then
        if [[ -z "${_ACCEPTANCE_TIMEOUT_KILL_OK:-}" ]]; then
            if "$bin" -k 1 1 true >/dev/null 2>&1; then
                _ACCEPTANCE_TIMEOUT_KILL_OK=yes
            else
                _ACCEPTANCE_TIMEOUT_KILL_OK=no
            fi
        fi
        [[ "$_ACCEPTANCE_TIMEOUT_KILL_OK" == "yes" ]] && _ACCEPTANCE_TOUT+=("-k" "$kill_grace")
    fi
    _ACCEPTANCE_TOUT+=("$timeout_s")
    return 0
}

# zb_timeout_run <prefix-array-name> <cmd...> — #2563 (ADR-059): <cmd> under the
# timeout prefix held in <prefix-array-name> (empty: no timeout), in a process
# group of its own (set -m, #2056), and that group KILLed once it returns — not
# every `timeout` signals more than its direct child (Ubuntu 26.04's does not),
# so a grandchild that ignores TERM would outlive it. Its rc is the command's;
# job control is left as it was found. <cmd> is a program, not a function.
# A TERM/INT while it waits stops the group (TERM, then KILL), then reaches the shell as it would have (ADR-078 §5).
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
    ( eval "${_ztr_term:-trap - TERM}"; eval "${_ztr_int:-trap - INT}"; exec ${_ztr_t[@]+"${_ztr_t[@]}"} "$@" ) &
    _ztr_pg=$!
    [[ -n "$_ztr_m" ]] || set +m
    if [[ -n "${_ZB_TEST_HOLD_BEFORE_WAIT:-}" ]]; then   # tests only: hold before the wait
        : > "$_ZB_TEST_HOLD_BEFORE_WAIT.at"; local _ztr_h=0
        while [[ ! -e "$_ZB_TEST_HOLD_BEFORE_WAIT" ]] && (( _ztr_h++ < 400 )); do sleep 0.05; done
    fi
    while :; do
        [[ -z "$_ztr_sig" ]] || break
        _ztr_rc=0; wait "$_ztr_pg" || _ztr_rc=$?
        [[ -n "$_ztr_sig" ]] || (( _ztr_rc <= 128 )) || ! kill -0 "$_ztr_pg" 2>/dev/null || continue
        break
    done
    # What is left gets TERM first, so a shell in it can stop what it started
    # in groups of its own; then, at most 2 s on, KILL.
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
