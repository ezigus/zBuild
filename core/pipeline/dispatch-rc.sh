#!/usr/bin/env bash
# core/pipeline/dispatch-rc.sh — the binary exit-code vocabulary, the fallback
# classification for a dispatch that explained nothing, and the one place a
# legacy engine rc becomes a word (issue #1823, ADR-054 §4).
#
# rc carries exactly TWO facts:
#
#   0  my result file is on disk, read it
#   1  I failed — read my result if present; if it is absent I died
#
# Everything anything needs to say beyond those two belongs in the result file
# (ADR-054 §5), on `disposition` (§6), or on the routing state that already
# carries it. ADR-001's rc=1 → `kind: recovery` routing is deleted: no recovery
# plugin was ever registered and the path was never implemented. The KIND itself
# is gone too as of #1900 — `disposition` answers every verb it would have
# returned, so there is nothing left for such a plugin to decide.
#
# ─── Why an integer channel had to go ───────────────────────────────────────
#
# The engine grew a private rc vocabulary one caller at a time — 5 blocked,
# 6 cycle_abort, 8 blocking_member_failure, 9 llm_unavailable, 10 scope_too_large,
# 11 route_back (retired by #2271), 130/143 signal — and every reader mapped it
# differently.
# `cycle_orchestrator_run` special-cases 8, 11 and 130 and collapses every other
# abort rc to 4 (config_invalid), so a cycle_abort and a SIGTERM both surface to
# an operator as a configuration error. An integer channel with no declared
# vocabulary cannot be enforced, which is the defect ADR-054 exists to remove;
# exempting the engine from its own contract would reproduce it one layer down.
#
# ─── What this file does NOT do ─────────────────────────────────────────────
#
# It has no table translating a stage's exit number into a word any more.
# #1850 deleted `dispatch_rc_legacy_reason` / `dispatch_rc_legacy_disposition`
# together with the v1 result reader: every stage declares its own disposition,
# and a stage that died leaving none is classified from what the dispatch
# boundary OBSERVED about its death (dispatch_rc_observation), never from the
# number it chose.

[[ -n "${_ZBUILD_DISPATCH_RC_SH_LOADED:-}" ]] && return 0
_ZBUILD_DISPATCH_RC_SH_LOADED=1

# The whole vocabulary. Named so callers stop writing bare integers.
ZBUILD_RC_OK=0
ZBUILD_RC_FAIL=1

# ─── dispatch_rc_narrow <raw_rc> ────────────────────────────────────────────
# Collapse any raw wait status to the binary contract. Non-zero is non-zero;
# the engine never re-derives meaning from HOW non-zero it was.
#
# Call `dispatch_rc_observation` on the RAW status BEFORE narrowing when the
# distinction matters — narrowing is lossy by design, and that loss is the whole
# point. A non-numeric status is a failure, not a 0: a caller holding something
# that is not a number has already lost the status.
dispatch_rc_narrow() { local _drn; dispatch_rc_narrow_v _drn "${1-}"; printf '%s' "$_drn"; }
dispatch_rc_narrow_v() {
    local -n _drno="$1"
    local rc="${2-}"
    if [[ "$rc" =~ ^[0-9]+$ && "$rc" -eq 0 ]]; then _drno="$ZBUILD_RC_OK"; else _drno="$ZBUILD_RC_FAIL"; fi
}

# ─── dispatch_rc_observation <raw_rc> ───────────────────────────────────────
# What the raw wait status OBSERVED about how the dispatch ended, captured at
# the boundary before the status is narrowed away. Prints one of:
#
#   signal   the process was killed (SIGINT 130, SIGKILL 137, SIGTERM 143, …)
#   timeout  timeout(1)/gtimeout(1) fired — rc 124
#   <empty>  nothing observable; it just returned non-zero
#
# This is an OBSERVATION, not a conclusion. It says what happened to the
# process, and `dispatch_rc_failure_disposition` decides what that means. The
# two are separate because only the first is knowable at the dispatch boundary
# and only the second belongs to ADR-054 §6's closed set.
#
# The signal test is `> 128` rather than a list of the three named codes: any
# 128+N is a death by signal N, and enumerating three of them would silently
# classify the rest as `broken` — a defect report for a stage that was killed.
# 192 is the ceiling because signals stop there; anything above it is a plugin
# returning a large number, which is not a signal death.
dispatch_rc_observation() { local _dro; dispatch_rc_observation_v _dro "${1-}"; printf '%s' "$_dro"; }
dispatch_rc_observation_v() {
    local -n _droo="$1"
    local rc="${2-}"
    _droo=""
    [[ "$rc" =~ ^[0-9]+$ ]] || return 0
    if [[ "$rc" -eq 124 ]]; then _droo="timeout"; return 0; fi
    if [[ "$rc" -gt 128 && "$rc" -le 192 ]]; then _droo=signal; fi
    return 0
}

# ─── dispatch_rc_signal_word <raw_rc> (#1850) ────────────────────────────────
# The ADR-025 abort word for a stage that died of Ctrl-C or kill: sigint (130),
# sigterm (143); nothing otherwise. Read from the raw status, before narrowing,
# like the observation above — the one place a raw rc is read.
dispatch_rc_signal_word() {
    case "${1-}" in
        130) printf 'sigint' ;;
        143) printf 'sigterm' ;;
    esac
    return 0
}

# ─── dispatch_rc_failure_disposition <observation> [rate_limited] ───────────
# ADR-054 §4's fallback table: the ONE place the engine is permitted to infer,
# and it infers a DISPOSITION, not a verdict.
#
#   rate-limit envelope detected  → throttled
#   killed by signal, or rc=124   → interrupted
#   anything else                 → broken
#
# `rate_limited` is passed as "1" by a caller that ran the router's rate-limit
# detector (#1237) over the response envelope. It is a separate argument rather
# than a fourth observation value because it is evidence from the RESPONSE, not
# from the wait status — the process exited perfectly normally while carrying a
# 429.
#
# Rate-limit wins over signal deliberately. The two responses are not equally
# safe when the evidence is ambiguous: `interrupted` retries immediately, which
# for a throttled stage is simply throttled again — the zero-output loop that
# burns max_iterations that #1723 reports. `throttled` waits first, which costs
# a genuine interruption one bounded wait and nothing else. Where the engine
# must guess, it guesses toward the response that cannot spin.
#
# Everything else is `broken` and NOT something softer: a dispatch that
# explained nothing cannot be distinguished from a defective one, and guessing
# "probably transient" is how a real defect retries forever.
dispatch_rc_failure_disposition() {
    local observation="${1-}" rate_limited="${2:-0}"
    # #2111: a rate limit ENDS the run. `throttled` waited 30s and retried into
    # the same limit, then the cycle re-verified an unchanged tree for five
    # iterations (#1840/#1841, 2h+ of runner time each). `unavailable` halts
    # as aborted/llm_rate_limited; ADR-050 resume is the retry.
    if [[ "$rate_limited" == "1" ]]; then printf 'unavailable'; return 0; fi
    case "$observation" in
        signal|timeout) printf 'interrupted' ;;
        *)              printf 'broken' ;;
    esac
}

