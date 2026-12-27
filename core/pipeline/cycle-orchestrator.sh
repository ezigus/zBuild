#!/usr/bin/env bash
# core/pipeline/cycle-orchestrator.sh — ADR-021 outer-cycle orchestrator (F1)
#
# F1 = foundational framework + flag-gated stub. NO concrete cycle wired in
# config/templates/standard.yaml (F2/#511 does that). Runner only enters the
# cycle branch when ZBUILD_CYCLES_ENABLED=1 AND a `cycles:` overlay is parsed.
#
# Public surface:
#   cycle_orchestrator_run <cycle_id> <state_dir> <state_file>
#     rc: 0=converged, 1=max_iterations,
#         130=aborted, 4=config_invalid (template error)
#     Sets globals:
#       _CYCLE_LAST_TERMINATED_REASON  string enum
#       _CYCLE_LAST_ITERATIONS         int
#       _CYCLE_LAST_HISTORY_FILE       absolute path
#       _CYCLE_LAST_MEMBER_HALT        "<word>: <reason>" when a member's result
#                                      halted the run (ADR-021 §2), else empty
#
# Internal helpers (prefix `_cycle_`):
#   _cycle_load_template / _cycle_iter_dispatch / _cycle_install_traps /
#   _cycle_clear_traps   / _cycle_on_signal     / _cycle_record_iter_outcome /
#   _cycle_check_max_iterations / (the loop ends by its records: loop-waits.sh) /
#   _cycle_apply_feedback / _cycle_handle_terminal
#
# Sourced library: do not add `set -euo pipefail` here.

[[ -n "${_ZBUILD_CYCLE_ORCH_LOADED:-}" ]] && return 0
_ZBUILD_CYCLE_ORCH_LOADED=1

_CYCLE_ORCH_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
_CYCLE_ORCH_ROOT="$(cd "$_CYCLE_ORCH_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$_CYCLE_ORCH_ROOT/scripts/lib/helpers.sh"
# ADR-021 (Wave 15-B #684) abort-propagation contract helpers.
# shellcheck source=../../scripts/lib/abort-propagation.sh
source "$_CYCLE_ORCH_ROOT/scripts/lib/abort-propagation.sh"
# shellcheck source=../../scripts/lib/stage-stop-word.sh
source "$_CYCLE_ORCH_ROOT/scripts/lib/stage-stop-word.sh"   # #2611: a member's stop, cleaned
# shellcheck source=../state/atomic.sh
source "$_CYCLE_ORCH_ROOT/core/state/atomic.sh"
# shellcheck source=../state/resume.sh
source "$_CYCLE_ORCH_ROOT/core/state/resume.sh"
# shellcheck source=../event-bus/event-bus.sh
source "$_CYCLE_ORCH_ROOT/core/event-bus/event-bus.sh"
# shellcheck source=./template.sh
source "$_CYCLE_ORCH_ROOT/core/pipeline/template.sh"
# shellcheck source=./loop-waits.sh
source "$_CYCLE_ORCH_ROOT/core/pipeline/loop-waits.sh"   # audit C1: a loop ends by its records
# shellcheck source=../../scripts/lib/stage-requires.sh
source "$_CYCLE_ORCH_ROOT/scripts/lib/stage-requires.sh"   # stage_resume_done (D-3)
# shellcheck source=../output/event-banners.sh
# #526: operator-visible WARN banner for HIGH-severity cycle events.
source "$_CYCLE_ORCH_ROOT/core/output/event-banners.sh"
# #833: cycle INPUT/OUTPUT boundary banners go through the stage-io chokepoint
# (kind=cycle). The runner's main process does NOT otherwise source stage-io
# (only plugin subshells do, via route.sh), so source it here. stage-io.sh has
# its own load guard, so this is a no-op when already sourced.
# shellcheck source=../output/stage-io.sh
source "$_CYCLE_ORCH_ROOT/core/output/stage-io.sh"
# #511 F2 Pin 2: resolve feedback source paths via the from-stage manifest's
# outputs[id==<X>].path entry (so the orchestrator stops assuming the legacy
# `artifacts/<stage>/<output>` layout that real plugins do NOT follow).
# shellcheck source=../../scripts/lib/manifest-graph.sh
source "$_CYCLE_ORCH_ROOT/scripts/lib/manifest-graph.sh"
# #1822: the disposition response table, for the dispatch event.
# shellcheck source=./disposition.sh
source "$_CYCLE_ORCH_ROOT/core/pipeline/disposition.sh"

# ─── Constants ────────────────────────────────────────────────────────────────
# HARDCODED ceiling — checked BEFORE the template's max_iterations value (silent-
# failure guard #2). Templates that ask for more get clamped + emit config.invalid.
readonly _CYCLE_ABSOLUTE_MAX=10

# ─── Public globals (set by cycle_orchestrator_run) ──────────────────────────
_CYCLE_LAST_TERMINATED_REASON=""
_CYCLE_LAST_ITERATIONS=0
_CYCLE_LAST_HISTORY_FILE=""
_CYCLE_LAST_MEMBER_HALT=""

# Audit C1 (ADR-077): what waits on the loop's stages after its latest round,
# "<id> <stage>…" a line (zb_loop_waits_v); empty when nothing does.
_CYCLE_LAST_WAITS=""
_CYCLE_LAST_WAITS_WHY=""

# #2325 (ADR-021): how many loops this one is nested inside. Only the
# outermost loop (depth 0) publishes ZBUILD_OUTER_ROUND, so a stage knows which
# outer round it runs in even though an inner loop restarts its own counter at
# round 1 each outer round (ADR-021 §2). (The notes label that read it was
# withdrawn, ADR-021 amended 2026-10-12; it stays published for the run's
# own record.)
_CYCLE_NEST_DEPTH=0

# #833: per-iter cycle-banner seq counters, keyed by iter. Holds the reserved
# seq from stage_io_begin so the matching stage_io_end can pair correctly.
declare -gA _CYCLE_IO_SEQ=()

# Internal trap-state (mirrors _route_loop_* convention in route.sh).
_CYCLE_TRAP_CYCLE_ID=""
_CYCLE_TRAP_ITER=0
_CYCLE_TRAP_HISTORY_FILE=""; _CYCLE_BROKE_LAST=""   # audit D: members whose last dispatch broke, run-wide (cycle-run.sh)

# ADR-021 G2 (#810): per-member consecutive router-timeout counter.
# Resets on every cycle_orchestrator_run entry. Incremented when a leaf
# member returns verdict=error reason=router_timeout|router_oom_kill;
# zeroed on any non-timeout dispatch.
declare -gA _CYCLE_TIMEOUT_RUN=()

# ADR-021 G3 (#812): per-member max_turns base captured at the FIRST timeout.
# Stores the original (pre-bump) budget so escalation math stays anchored
# even after the override is in effect. Reset on success.
declare -gA _CYCLE_TURNS_BASE=()

# ADR-021 G2/G3 cross-iteration persistence (#844): keyed by cycle_id:stage_name.
# Survive cycle_orchestrator_run re-entry for nested invocations of the same
# cycle_id so stages that burned timeout budget carry their count forward.
declare -gA _CYCLE_TIMEOUT_RUN_PERSIST=()
declare -gA _CYCLE_TURNS_BASE_PERSIST=()

# ─── Per-iter start-wall-clock cache (#524) ──────────────────────────────────
# Populated by the iter-begin hook (orchestrator) and read by the iter-complete
# hook to compute elapsed_s for the operator-visible iter-complete trailer.
# Keyed by iter number; values are ms epochs.
declare -gA _CYCLE_ITER_START_MS=()

# Groups of this file's functions live in the files below, moved whole (no behaviour
# change, 2026-12-13) so each file stays under 500 lines (ADR-065).
# shellcheck source=./cycle-events.sh
source "$_CYCLE_ORCH_DIR/cycle-events.sh"
# shellcheck source=./cycle-progress.sh
source "$_CYCLE_ORCH_DIR/cycle-progress.sh"
# shellcheck source=./cycle-state.sh
source "$_CYCLE_ORCH_DIR/cycle-state.sh"
# shellcheck source=./cycle-run.sh
source "$_CYCLE_ORCH_DIR/cycle-run.sh"
# shellcheck source=./cycle-member.sh
source "$_CYCLE_ORCH_DIR/cycle-member.sh"
# shellcheck source=./cycle-member-run.sh
source "$_CYCLE_ORCH_DIR/cycle-member-run.sh"

_cycle_failed() { zb_stage_failed "${ZBUILD_PLUGINS_ROOT:-$_CYCLE_ORCH_ROOT/plugins}" "${state_dir:-${ZBUILD_STATE_DIR:-.}}" "$@"; }   # <status> <verdict> <stage>, this loop's run

# Returns 0 when every member ran (the round's verdicts are in the blob), else 1
# with _CYCLE_ITER_OUTCOME naming why: failed | interrupted | aborted | error
# (#1850, ADR-054 §4 — the word, never an rc).
# shellcheck disable=SC2034  # its locals are set and read by the steps in cycle-member*.sh
_cycle_iter_dispatch() {
    local iter="$1" state_file="$2" _resume_first_iter="${3:-false}" _from_stage_start="${4:-false}"
    _CYCLE_LAST_VERDICTS_BLOB="{}"
    _CYCLE_LAST_FAILURE_COUNT=0
    _CYCLE_ITER_OUTCOME="error"
    _CYCLE_STOP_RUN_MEMBER=""; _CYCLE_STOP_RUN_REASON=""; _CYCLE_STOP_RUN_END=""
    # #2543 (ADR-021 §2): set when a member ends this round for an earlier one.
    _CYCLE_ITER_ENDED_FOR_EARLIER=0
    # #2640: members that ran this round unbroken; one held back (`<member>:<names>`).
    _CYCLE_ROUND_PASSED=" "; _CYCLE_ROUND_BROKE=""; _CYCLE_ITER_NOT_RUN=""; _CYCLE_ROUND_SKIPPED=""
    # ADR-021 §4 §5: whether a member ran this round, and whether one made progress.
    _CYCLE_ROUND_RAN=0; _CYCLE_ROUND_MOVED=0

    if ! declare -F cycle_dispatch_stage >/dev/null 2>&1; then
        error "cycle_orchestrator: no cycle_dispatch_stage hook registered (F2 wires this)"
        _cycle_emit "cycle.config.invalid" "iter=$iter" \
            "reason=no_dispatch_hook"
        return 1
    fi

    # A member's output is never deleted before it runs again: a result its run
    # did not rewrite is read as absent (_verdict_read_result, ADR-068 §4).
    local _state_dir; zb_dirname_v _state_dir "$state_file"

    local s rc verdict status
    local blob="{}"
    local fail=0
    # Capture caller's errexit state — we MUST NOT alter it after returning
    # (silent-failure: leaking `set -e` ON breaks set-e-naive callers).
    local _had_e=0; case $- in *e*) _had_e=1 ;; esac
    # #566: snapshot caller's ZBUILD_CURRENT_STAGE so we can restore it after
    # the dispatch loop (mirrors the linear-stage path at runner.sh:1057-1059).
    # Without this export, route.sh:679's _iter_stage_id resolves to "" and the
    # per-iteration [llm] banner is silently skipped for every stage in a cycle.
    local _prior_stage_set=0 _prior_stage=""
    if [[ -n "${ZBUILD_CURRENT_STAGE+x}" ]]; then
        _prior_stage_set=1
        _prior_stage="$ZBUILD_CURRENT_STAGE"
    fi
    # #682 (Wave 15-D): track 1-based position within _CYCLE_STAGES[] so each
    # member dispatch publishes a hierarchical `<iter>.<position>` seq label
    # via ZBUILD_STAGE_IO_SEQ_LABEL. The stage-io banner picks this up and
    # renders e.g. `seq=1.2` instead of the per-stage cardinal. Empty label
    # means cardinal fallback (back-compat).
    local _cyc_pos=0
    # DSCMBR-1 (#1805): every member saved complete is either (A) this round done
    # before the stop (its iter entry exists: the guard below passes over each
    # member) or (B) a round not started (statuses are the last round's: all run).
    _cycle_iter_resume_scan
    local _member_label _member_type _ci_next
    # ADR-027 (Wave 17-B #703): cycle-as-member support. For each cycle
    # member, check `_TPL_STAGE_TYPE_<member>` — if it's `cycle`, recurse
    # into cycle_orchestrator_run for that nested cycle and map how it ended
    # onto the verdict blob (converged→pass, others→fail). An abort (e.g.
    # cycle_abort) propagates outward unchanged, its word recorded.
    for s in "${_CYCLE_STAGES[@]}"; do
        _ci_next=""
        _cycle_member_start
        case "$_ci_next" in continue) continue ;; break) break ;; return:*) return "${_ci_next#return:}" ;; esac
        if [[ "$_member_type" == "cycle" ]]; then
            _cycle_member_nested
        elif [[ "$_member_type" == "map" ]]; then
            _cycle_member_map
        else
            _cycle_member_leaf
        fi
        case "$_ci_next" in continue) continue ;; break) break ;; return:*) return "${_ci_next#return:}" ;; esac
    done
    unset ZBUILD_CYCLE_ITER ZBUILD_CYCLE_ID ZBUILD_STAGE_IO_SEQ_LABEL
    # ZBUILD_OUTER_ROUND: cleared by the cycle_orchestrator_run wrapper (#2325).
    # #566: the caller's ZBUILD_CURRENT_STAGE back (unset when it had none).
    if [[ $_prior_stage_set -eq 1 ]]; then
        export ZBUILD_CURRENT_STAGE="$_prior_stage"
    else
        unset ZBUILD_CURRENT_STAGE
    fi
    _cycle_write_round_summary "$state_file" "$iter" "$blob"
    _CYCLE_LAST_VERDICTS_BLOB="$blob"
    _CYCLE_LAST_FAILURE_COUNT="$fail"
    _cycle_iter_failure_count
    return 0
}

# ─── _cycle_handle_terminal <cycle_id> (cycle-run.sh) — runner-facing helper ─
# The loop's reason → (a) cycle.complete event (durable, fd-event) and
# (b) operator-fd-2 exit banner via registered `cycle_exit_hook`.
# Silent-failure mitigation #8: this is the SINGLE choke point for cycle exit
# banner emission. All inline `cycle.complete` emit sites (max_iterations,
# aborted) route through here OR explicitly invoke the
# hook themselves; the runner calls it once after cycle_orchestrator_run as a
# backstop for paths the orchestrator didn't already cover (defensive — the
# event is idempotent at this layer since it carries reason; duplicate fd-2
# banners are guarded via _CYCLE_EXIT_BANNER_EMITTED).
_CYCLE_EXIT_BANNER_EMITTED=0
# cycle.complete once per loop run: the loop's own way out emits it and the
# runner's backstop call must not emit it again (#1850 review). Keyed by loop
# id, so an inner loop's event never silences its outer loop's.
declare -gA _CYCLE_COMPLETE_EMITTED=()
