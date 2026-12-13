#!/usr/bin/env bash
# core/pipeline/cycle-events.sh — a loop's events, signal traps and template
# Part of: core/pipeline/cycle-orchestrator.sh — moved out of it whole (no behaviour change), sourced by it.
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

# ─── _cycle_emit — wrapper around eb_emit_event with cycle envelope ──────────
# Adds cycle_id automatically; payload is flat k=v per zbuild convention.
# #526: also dispatches to the HIGH-event banner emitter so the 5 high-severity
# cycle.* events fire both a JSONL record (durable) AND a stderr WARN banner
# (operator-visible). Banner is a no-op for non-HIGH event types — see
# core/output/event-banners.sh::_HIGH_EVENT_TYPES.
_cycle_emit() {
    local type="$1"; shift
    eb_emit_event "$type" "cycle_id=${_CYCLE_TRAP_CYCLE_ID:-unknown}" "$@" \
        2>/dev/null || true
    # Banner intentionally writes to stderr — do NOT redirect 2>/dev/null here.
    # The helper itself wraps its body in best-effort guards.
    _emit_high_event_banner "$type" "$@" || true
}

# Wave 19-D-1 (#731): per-member dispatch instrumentation. Emitted by
# _cycle_iter_dispatch at the start of each member's dispatch (BEFORE the
# nested-cycle recursion or leaf cycle_dispatch_stage call) and at the
# complete boundary (AFTER rc is captured and verdict is mapped). Answers
# "did the for-loop reach member X?" deterministically from events.jsonl —
# without these, the dogfood 20260605140602-80831 forensics required
# code-reading to deduce that review was never dispatched.
_cycle_emit_member_dispatch_start() {
    local position="$1" member="$2" kind="$3"
    eb_emit_event "cycle.member.dispatch.start" \
        "cycle_id=${_CYCLE_TRAP_CYCLE_ID:-unknown}" \
        "iter=${_CYCLE_TRAP_ITER:-0}" \
        "position=$position" "member=$member" "kind=$kind" \
        2>/dev/null || true
}

# #1822 (ADR-054 §6): the dispatch event carries the resolved `disposition` and the
# engine's response to it, so an operator can see WHY a stage was treated as
# recoverable — or why it was not — without inferring it from an rc.
#
# Read off the _CYCLE_DISPATCH_DISPOSITION channel rather than taken as a sixth
# positional arg: this function has nine call sites, most of them abort paths
# that have no disposition to pass, and the channel is how cycle_id/iter already
# reach here. An empty value is reported as empty — a v1 stage declares no
# disposition, and the event must not invent one.
_cycle_emit_member_dispatch_complete() {
    local position="$1" member="$2" rc="$3" verdict="$4" status="$5"
    local _disp="${_CYCLE_DISPATCH_DISPOSITION:-}" _disp_resp=""
    # Spelled as an `if` rather than `[[ ... ]] && ...`: under errexit a failing
    # && list is only safe because another command follows it, which is a
    # property of the surrounding code rather than of this line.
    if [[ -n "$_disp" ]]; then
        _disp_resp="$(disposition_response "$_disp" 2>/dev/null || true)"
    fi
    eb_emit_event "cycle.member.dispatch.complete" \
        "cycle_id=${_CYCLE_TRAP_CYCLE_ID:-unknown}" \
        "iter=${_CYCLE_TRAP_ITER:-0}" \
        "position=$position" "member=$member" \
        "rc=$rc" "verdict=$verdict" "status=$status" \
        "disposition=$_disp" "disposition_response=$_disp_resp" \
        2>/dev/null || true

    # ADR-050 (#1878): a cycle member is a stage boundary, and this is the single
    # funnel every member completion passes through. The snapshot used to live
    # only on the LEAF path in runner.sh, so `design`, `build` and `test` — most
    # of a real run's output under simple.yaml — were never persisted at all.
    #
    # Every member, whatever its rc (#2187): a failed or timed-out member's
    # outputs are what the next session needs most — #1849's test-author ran
    # twice, failed, and was never snapshotted. The abort paths (6/130/143)
    # route through here too, and saving their work on the way out is the point.
    : "$rc"
    if declare -F _runner_snapshot_artifacts >/dev/null 2>&1; then
        _runner_snapshot_artifacts "" "$member"
    fi
}

# ─── Trap composition (silent-failure findings #5, #6) ───────────────────────
# Cycle owns ONLY INT/TERM. Runner owns EXIT. On signal: record the abort word
# (ADR-025 — the next dispatch boundary sees it), emit cycle.aborted, clear
# traps. Must be re-installed after each stage dispatch because
# route.sh::_route_loop_install_traps clobbers without saving.
_cycle_install_traps() {
    trap '_cycle_on_signal SIGINT' INT
    trap '_cycle_on_signal SIGTERM' TERM
}

_cycle_clear_traps() {
    trap - INT TERM
}

_cycle_on_signal() {
    # ADR-054 §7 (#2493): a repeat signal is ignored while this runs, never
    # handled inside it (on bash 5.2 that broke this handler off part-way).
    trap '' INT TERM
    local sig="$1" word="sigint"
    [[ "$sig" == "SIGTERM" ]] && word="sigterm"
    _zbuild_arm_abort_sentinel "$word"
    # ADR-054 §7: the member running now is stopped, not waited out.
    declare -F plugin_stop_running >/dev/null 2>&1 && plugin_stop_running
    _CYCLE_LAST_TERMINATED_REASON="aborted"
    eb_emit_event "cycle.aborted" \
        "cycle_id=${_CYCLE_TRAP_CYCLE_ID:-unknown}" \
        "iter=${_CYCLE_TRAP_ITER}" \
        "signal=$sig" 2>/dev/null || true
    _cycle_clear_traps
    _CYCLE_TRAP_CYCLE_ID=''
}

# ─── _cycle_member_is_blocking <stage_id> ────────────────────────────────────
# ADR-013 blocking table (CQ-3 / issue #863). Reads the template-parsed
# _TPL_STAGE_BLOCKING_<safe_id> export set by template.sh from the `blocking:`
# YAML attribute. Returns 0 when the member halts the cycle on failure.
_cycle_member_is_blocking() {
    local _blk_safe="${1//-/_}"
    local _blk_var="_TPL_STAGE_BLOCKING_${_blk_safe}"
    [[ "${!_blk_var:-}" == "true" ]]
}

# ─── _cycle_load_template <cycle_id> ─────────────────────────────────────────
# Reads template-parser cycle vars set by template.sh::_tpl_parse_cycle_data.
# Validates max_iterations bounds + required fields. Populates:
#   _CYCLE_STAGES[]     (contiguous subsequence of canonical stages)
#   _CYCLE_MAX_ITER     (integer 1.._CYCLE_ABSOLUTE_MAX)
#   _CYCLE_ON_MAX       (continue|halt)
#   _CYCLE_PLATEAU_WINDOW / _CYCLE_DIVERGENCE_WINDOW / _CYCLE_VELOCITY_PLATEAU_WINDOW
# Returns: 0 valid; 1 invalid (emits cycle.config.invalid).
_cycle_load_template() {
    local cycle_id="$1"
    local safe="${cycle_id//-/_}"

    _CYCLE_STAGES=()
    _CYCLE_MAX_ITER=""
    _CYCLE_ON_MAX="continue"
    _CYCLE_PLATEAU_WINDOW="$_CYCLE_DEFAULT_PLATEAU_WINDOW"
    _CYCLE_DIVERGENCE_WINDOW="$_CYCLE_DEFAULT_DIVERGENCE_WINDOW"
    _CYCLE_VELOCITY_PLATEAU_WINDOW=0  # 0 = disabled; only set when template has velocity_plateau.window

    # Pull from template-parser side-channel vars.
    local stages_var="_TPL_CYCLE_STAGES_${safe}"
    local max_var="_TPL_CYCLE_MAX_${safe}"
    local on_max_var="_TPL_CYCLE_ON_MAX_${safe}"
    local pw_var="_TPL_CYCLE_PLATEAU_W_${safe}"
    local dw_var="_TPL_CYCLE_DIVERGENCE_W_${safe}"

    local stages_csv="${!stages_var:-}"
    if [[ -z "$stages_csv" ]]; then
        error "cycle '$cycle_id': no stages declared"
        _cycle_emit "cycle.config.invalid" "reason=no_stages"
        return 1
    fi
    local IFS_save="$IFS"; IFS=','
    # shellcheck disable=SC2206
    _CYCLE_STAGES=($stages_csv)
    IFS="$IFS_save"

    _CYCLE_MAX_ITER="${!max_var:-}"
    if [[ -z "$_CYCLE_MAX_ITER" ]] || ! [[ "$_CYCLE_MAX_ITER" =~ ^[0-9]+$ ]]; then
        error "cycle '$cycle_id': max_iterations required (integer 1..${_CYCLE_ABSOLUTE_MAX})"
        _cycle_emit "cycle.config.invalid" "reason=max_iterations_missing_or_nonint" \
            "value=${_CYCLE_MAX_ITER:-<unset>}"
        return 1
    fi
    if [[ "$_CYCLE_MAX_ITER" -lt 1 || "$_CYCLE_MAX_ITER" -gt "$_CYCLE_ABSOLUTE_MAX" ]]; then
        error "cycle '$cycle_id': max_iterations must be 1..${_CYCLE_ABSOLUTE_MAX}, got: $_CYCLE_MAX_ITER"
        _cycle_emit "cycle.config.invalid" "reason=max_iterations_out_of_range" \
            "value=$_CYCLE_MAX_ITER" "absolute_max=$_CYCLE_ABSOLUTE_MAX"
        return 1
    fi

    _CYCLE_ON_MAX="${!on_max_var:-continue}"
    if [[ "$_CYCLE_ON_MAX" != "continue" && "$_CYCLE_ON_MAX" != "halt" ]]; then
        error "cycle '$cycle_id': on_max must be continue|halt, got: $_CYCLE_ON_MAX"
        _cycle_emit "cycle.config.invalid" "reason=on_max_invalid" \
            "value=$_CYCLE_ON_MAX"
        return 1
    fi

    local pw="${!pw_var:-}"; [[ -n "$pw" && "$pw" =~ ^[0-9]+$ ]] && _CYCLE_PLATEAU_WINDOW="$pw"
    local dw="${!dw_var:-}"; [[ -n "$dw" && "$dw" =~ ^[0-9]+$ ]] && _CYCLE_DIVERGENCE_WINDOW="$dw"
    local vpw_var="_TPL_CYCLE_VELOCITY_PLATEAU_W_${safe}"
    local vpw="${!vpw_var:-}"; [[ -n "$vpw" && "$vpw" =~ ^[0-9]+$ ]] && _CYCLE_VELOCITY_PLATEAU_WINDOW="$vpw"

    return 0
}
