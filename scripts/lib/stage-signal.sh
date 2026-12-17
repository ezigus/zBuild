#!/usr/bin/env bash
# scripts/lib/stage-signal.sh — how a stage records being stopped by a signal
# (#2225 §2, ADR-054 §6a).
#
# One word for it, chosen here: `interrupted` (reason `signal_interrupt`) — an
# outside signal stopped the stage, and the engine retries. Plugins used to pick
# their own: #1837's intake wrote `broken` on SIGTERM, which halts the whole run.
# And each carried its own TERM/INT trap, some resetting the caller's handlers
# to the default instead of putting them back.
#
#   stage_signal_begin <callback>   around the work a signal may interrupt:
#                                   a TERM/INT runs <callback> "$STAGE_SIGNAL_DISPOSITION" "$STAGE_SIGNAL_REASON"
#   stage_signal_end                the caller's own TERM/INT handlers are back
#
# scripts/lib/lint-stage-signals.sh refuses a raw TERM/INT trap in plugins/.
[[ -n "${_ZBUILD_STAGE_SIGNAL_LOADED:-}" ]] && return 0
_ZBUILD_STAGE_SIGNAL_LOADED=1

STAGE_SIGNAL_DISPOSITION="interrupted"
STAGE_SIGNAL_REASON="signal_interrupt"
_ZB_SIGNAL_PREV=""
_ZB_SIGNAL_CB=""
_ZB_SIGNAL_FIRED=0

stage_signal_begin() {
    # One guard at a time: a second begin would save THIS guard's handler as the
    # "caller's" and lose the real one (review #2229). Refused, not stacked.
    if [[ -n "$_ZB_SIGNAL_CB" ]]; then
        printf 'stage_signal_begin: already guarding (%s) — end it first\n' "$_ZB_SIGNAL_CB" >&2
        return 1
    fi
    _ZB_SIGNAL_CB="${1:?stage_signal_begin needs a callback}"; _ZB_SIGNAL_FIRED=0
    _ZB_SIGNAL_PREV="$(trap -p TERM INT)"
    trap '_stage_signal_fire' TERM INT
}

_stage_signal_fire() {
    # ADR-054 §7 (#2493): a repeat signal is ignored while this runs, never
    # handled inside it (on bash 5.2 that broke this handler off part-way).
    trap '' INT TERM
    # Seen by the record take, which then asks the model no more (#2679).
    _ZB_SIGNAL_FIRED=1
    "$_ZB_SIGNAL_CB" "$STAGE_SIGNAL_DISPOSITION" "$STAGE_SIGNAL_REASON"
}

stage_signal_end() {
    # #2754: a callback that fired runs once more, its signals ignored: a TERM
    # is handled between commands, so a write under way when it came (a
    # records write to the one output file) lands after the callback's verdict,
    # from a copy made before it. Its verdict is the stage's last word.
    if [[ "$_ZB_SIGNAL_FIRED" == 1 && -n "$_ZB_SIGNAL_CB" ]]; then
        trap '' INT TERM
        "$_ZB_SIGNAL_CB" "$STAGE_SIGNAL_DISPOSITION" "$STAGE_SIGNAL_REASON"
    fi
    trap - TERM INT
    [[ -n "$_ZB_SIGNAL_PREV" ]] && eval "$_ZB_SIGNAL_PREV"
    _ZB_SIGNAL_PREV=""; _ZB_SIGNAL_CB=""; _ZB_SIGNAL_FIRED=0
    return 0
}
