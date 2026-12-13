#!/usr/bin/env bash
# scripts/lib/runner-final-status.sh — the run's final status (audit C1,
# ADR-077; decided with the user 2026-12-12): the run succeeds when every
# record is done, and otherwise fails listing what is open and which stage each
# waits on (zb_run_open_v). A loop that ran out of rounds is no failure by
# itself: what decides is what is still open at the run's end.
if [[ "${_ZBUILD_RUNNER_FINAL_STATUS_LOADED:-}" == "1" ]]; then
    return 0
fi
_ZBUILD_RUNNER_FINAL_STATUS_LOADED=1

# _runner_compute_final_status <open> <out_var> — complete when <open> (what
# is open at the run's end, a line each) is empty, failed otherwise.
_runner_compute_final_status() {
    local _open="${1:-}" _out="$2"
    if [[ -n "$_open" ]]; then printf -v "$_out" '%s' failed; else printf -v "$_out" '%s' complete; fi
    return 0
}

# _runner_end_open_reason_v <var> <open> — person_needed:<stage> when a line of
# <open> (zb_run_open_v's) waits on a stage whose manifest says stops_run (audit
# C3, ADR-077): only the issue's author can fix it; else empty.
_runner_end_open_reason_v() {
    local -n _reo="$1"; local _l _s; local -a _ws
    _reo=""
    while IFS= read -r _l; do
        [[ "$_l" == *" waits on "* ]] || continue
        read -ra _ws <<< "${_l#* waits on }"   # words, never globbed
        for _s in "${_ws[@]}"; do
            _s="${_s%,}"; zb_stops_run_id "$_s" && { _reo="person_needed:$_s"; return 0; }
        done
    done <<< "${2:-}"
    return 0
}

# _runner_unconverged_msg <cycle_id> <rc> <reason> <on_max> → message on stdout:
# the mid-run line when a loop runs out of rounds and the runner goes on. Names
# no stage (ADR-047).
_runner_unconverged_msg() {
    local _cyc="${1:-}" _rc="${2:-}" _reason="${3:-}" _on_max="${4:-}"
    if [[ "$_on_max" == "continue" ]]; then
        printf "Cycle %s terminated rc=%s reason=%s — continuing to next dispatch unit (on_max=continue); the run's outcome is what is still open at the run's end" \
            "$_cyc" "$_rc" "$_reason"
    else
        printf "Cycle %s terminated rc=%s reason=%s — out of rounds with on_max=halt: the run fails" \
            "$_cyc" "$_rc" "$_reason"
    fi
}
