#!/usr/bin/env bash
# core/pipeline/cycle-orchestrator.sh — ADR-021 outer-cycle orchestrator (F1)
#
# F1 = foundational framework + flag-gated stub. NO concrete cycle wired in
# config/templates/standard.yaml (F2/#511 does that). Runner only enters the
# cycle branch when ZBUILD_CYCLES_ENABLED=1 AND a `cycles:` overlay is parsed.
#
# Public surface:
#   cycle_orchestrator_run <cycle_id> <state_dir> <state_file>
#     rc: 0=converged, 1=max_iterations, 2=plateau, 3=divergence,
#         130=aborted, 4=config_invalid (template error)
#     Sets globals:
#       _CYCLE_LAST_TERMINATED_REASON  string enum
#       _CYCLE_LAST_ITERATIONS         int
#       _CYCLE_LAST_HISTORY_FILE       absolute path
#       _CYCLE_LAST_MEMBER_HALT        "<word>: <reason>" when a member's result
#                                      halted the run (ADR-068 §3), else empty
#
# Internal helpers (prefix `_cycle_`):
#   _cycle_load_template / _cycle_iter_dispatch / _cycle_install_traps /
#   _cycle_clear_traps   / _cycle_on_signal     / _cycle_record_iter_outcome /
#   _cycle_check_max_iterations / (the loop ends by its records: loop-waits.sh) /
#   _cycle_detect_plateau / _cycle_detect_divergence /
#   _cycle_apply_feedback / _cycle_handle_terminal
#
# Sourced library: do not add `set -euo pipefail` here.

[[ -n "${_ZBUILD_CYCLE_ORCH_LOADED:-}" ]] && return 0
_ZBUILD_CYCLE_ORCH_LOADED=1

_CYCLE_ORCH_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
_CYCLE_ORCH_ROOT="$(cd "$_CYCLE_ORCH_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$_CYCLE_ORCH_ROOT/scripts/lib/helpers.sh"
# ADR-025 (Wave 15-B #684) abort-propagation contract helpers.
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
# ADR-039 (#1132): a cycle member may be a `type: parallel` group — dispatch it
# via the A2 parallel orchestrator. Load guard makes this a no-op when already
# sourced; parallel-orchestrator.sh does NOT source us back (no cycle).
# shellcheck source=./parallel-orchestrator.sh
source "$_CYCLE_ORCH_ROOT/core/pipeline/parallel-orchestrator.sh"
# #1822: the disposition response table, for the dispatch event.
# shellcheck source=./disposition.sh
source "$_CYCLE_ORCH_ROOT/core/pipeline/disposition.sh"

# ─── Constants ────────────────────────────────────────────────────────────────
# HARDCODED ceiling — checked BEFORE the template's max_iterations value (silent-
# failure guard #2). Templates that ask for more get clamped + emit config.invalid.
readonly _CYCLE_ABSOLUTE_MAX=10

# Default convergence-detection windows (overridable per cycle in template).
readonly _CYCLE_DEFAULT_PLATEAU_WINDOW=3
readonly _CYCLE_DEFAULT_DIVERGENCE_WINDOW=2

# ─── Public globals (set by cycle_orchestrator_run) ──────────────────────────
_CYCLE_LAST_TERMINATED_REASON=""
_CYCLE_LAST_ITERATIONS=0
_CYCLE_LAST_HISTORY_FILE=""
_CYCLE_LAST_MEMBER_HALT=""
_CYCLE_VELOCITY_PLATEAU_WINDOW=0  # 0 = disabled until template sets velocity_plateau.window
_CYCLE_LAST_PLATEAU_EVIDENCE=""

# Audit C1 (ADR-077): what waits on the loop's stages after its latest round,
# "<id> <stage>…" a line (zb_loop_waits_v); empty when nothing does.
_CYCLE_LAST_WAITS=""
_CYCLE_LAST_WAITS_WHY=""

# #2325 (ADR-063 §5): how many loops this one is nested inside. Only the
# outermost loop (depth 0) publishes ZBUILD_OUTER_ROUND, so a stage knows which
# outer round it runs in even though an inner loop restarts its own counter at
# round 1 each outer round (ADR-068 §2). (The notes label that read it was
# withdrawn, ADR-063 §5 amended 2026-10-12; it stays published for the run's
# own record.)
_CYCLE_NEST_DEPTH=0

# #833: per-iter cycle-banner seq counters, keyed by iter. Holds the reserved
# seq from stage_io_begin so the matching stage_io_end can pair correctly.
declare -gA _CYCLE_IO_SEQ=()

# Internal trap-state (mirrors _route_loop_* convention in route.sh).
_CYCLE_TRAP_CYCLE_ID=""
_CYCLE_TRAP_ITER=0
_CYCLE_TRAP_HISTORY_FILE=""

# ADR-029 G2 (#810): per-member consecutive router-timeout counter.
# Resets on every cycle_orchestrator_run entry. Incremented when a leaf
# member returns verdict=error reason=router_timeout|router_oom_kill;
# zeroed on any non-timeout dispatch.
declare -gA _CYCLE_TIMEOUT_RUN=()

# ADR-029 G3 (#812): per-member max_turns base captured at the FIRST timeout.
# Stores the original (pre-bump) budget so escalation math stays anchored
# even after the override is in effect. Reset on success.
declare -gA _CYCLE_TURNS_BASE=()

# ADR-029 G2/G3 cross-iteration persistence (#844): keyed by cycle_id:stage_name.
# Survive cycle_orchestrator_run re-entry for nested invocations of the same
# cycle_id so stages that burned timeout budget carry their count forward.
declare -gA _CYCLE_TIMEOUT_RUN_PERSIST=()
declare -gA _CYCLE_TURNS_BASE_PERSIST=()

# ─── Per-iter start-wall-clock cache (#524) ──────────────────────────────────
# Populated by the iter-begin hook (orchestrator) and read by the iter-complete
# hook to compute elapsed_s for the operator-visible iter-complete trailer.
# Keyed by iter number; values are ms epochs.
declare -gA _CYCLE_ITER_START_MS=()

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

# ─── _cycle_record_iter_outcome ──────────────────────────────────────────────
# Appends a JSONL row to the per-cycle history file. Schema:
#   {"n":N,"verdict":..,"status":..,"failure_count":N,"ts":"..."}
# Failure to write is HIGH severity — emit cycle.history.lost and propagate.
_cycle_record_iter_outcome() {
    local history_file="$1" n="$2" verdict="$3" status="$4" failure_count="$5"
    local ts; TZ=UTC0 printf -v ts '%(%Y-%m-%dT%H:%M:%SZ)T' -1
    local line
    line="$(jq -nc \
        --argjson n "$n" \
        --arg verdict "$verdict" \
        --arg status "$status" \
        --argjson fc "$failure_count" \
        --arg ts "$ts" \
        '{n:$n, verdict:$verdict, status:$status, failure_count:$fc, ts:$ts}' \
        2>/dev/null)" || {
        _cycle_emit "cycle.history.lost" "iter=$n" "reason=jq_render_failed"
        return 1
    }
    local _hd; zb_dirname_v _hd "$history_file"
    [[ -d "$_hd" ]] || mkdir -p "$_hd" 2>/dev/null || true
    if ! printf '%s\n' "$line" >> "$history_file" 2>/dev/null; then
        _cycle_emit "cycle.history.lost" "iter=$n" "reason=append_failed" \
            "history_file=$history_file"
        return 1
    fi
    return 0
}

# ─── _cycle_write_round_summary <state_file> <iter> <blob> (#2368) ──────────
# The loop's summary of what happened this round: every member, its outcome and
# its one-line reason, in artifacts/<loop>-summary.md. Rewritten each round, so
# it always says what the latest round did. Fail-open.
_cycle_write_round_summary() {
    local art; zb_dirname_v art "$1"; art+="/artifacts"
    local cid="${_CYCLE_TRAP_CYCLE_ID:-}" m line body=""
    [[ -n "$cid" ]] || return 0
    for m in "${_CYCLE_STAGES[@]}"; do
        line="$(jq -r --arg s "$m" '.[$s] // empty | "- \($s): \(.verdict // "missing")\(if (.reason // "") != "" then " — " + (.reason | gsub("[\r\n]+"; " ")) else "" end)"' <<< "$3" 2>/dev/null)"
        body+="${line:-- $m: missing}"$'\n'
    done
    mkdir -p "$art" 2>/dev/null || true
    printf '## %s — round %s\n\n%s' "$cid" "$2" "$body" > "$art/${cid//[^A-Za-z0-9_.-]/_}-summary.md" 2>/dev/null || true
    return 0
}

# ─── _cycle_render_feedback_digest <iter> <state_dir> (#833) ─────────────────
# The cycle INPUT-banner body. iter==1 → "(no feedback — first iteration)";
# later iterations → how many stage summaries the next stage's Previous work
# carries (#2124). Read-only, never trips errexit.
_cycle_render_feedback_digest() {
    local iter="$1" state_dir="$2"
    if [[ "$iter" == "1" ]]; then
        printf '(no feedback — first iteration)'
        return 0
    fi
    _cycle_render_summaries_digest "$state_dir"
}

# _cycle_render_summaries_digest <state_dir> (#2124) — how many stage summaries
# the next stage's Previous work carries, and how many of those stages failed.
_cycle_render_summaries_digest() {
    local state_dir="$1" counts n r
    if ! declare -F stage_summaries_count >/dev/null 2>&1; then
        # shellcheck source=./input-resolve.sh
        source "$_CYCLE_ORCH_ROOT/core/pipeline/input-resolve.sh" 2>/dev/null || true
    fi
    counts="$(stage_summaries_count "$state_dir/pipeline-state.json" 2>/dev/null || true)"
    n="${counts% *}"; r="${counts##* }"
    [[ "$n" =~ ^[0-9]+$ ]] || n=0
    [[ "$r" =~ ^[0-9]+$ ]] || r=0
    if [[ "$n" -eq 0 ]]; then
        printf '(no stage summaries)'
    else
        printf 'summaries(%s stage summaries, %s failing)' "$n" "$r"
    fi
    return 0
}

# ─── _cycle_read_progress <state_dir> (#1243) ────────────────────────────────
# Code-change PROGRESS axis for the cycle health score: the changes the members
# of ONE iteration reported (#2189 — the verdicts blob, not a stage's file),
# echoed as "<files_changed> <lines_added> <lines_removed>". No report, or a
# cycle whose members change nothing, reads as "0 0 0" (→ "no progress").
_cycle_read_progress() {
    local blob="${1:-}"
    [[ -n "$blob" ]] || blob='{}'
    local out
    out="$(jq -r '
        [ .[]? | (.report.changes // empty) ] as $cs
        | ([ $cs[] | (.files // [])[] ] | unique | length) as $f
        | ([ $cs[] | (.added // 0) ] | add // 0) as $a
        | ([ $cs[] | (.removed // 0) ] | add // 0) as $r
        | "\($f) \($a) \($r)"' <<< "$blob" 2>/dev/null || true)"
    local files add del
    read -r files add del <<< "$out"
    [[ "$files" =~ ^[0-9]+$ ]] || files=0
    [[ "$add"   =~ ^[0-9]+$ ]] || add=0
    [[ "$del"   =~ ^[0-9]+$ ]] || del=0
    printf '%s %s %s' "$files" "$add" "$del"
    return 0
}

# ─── _cycle_commit_member (#2189) ────────────────────────────────────────────
# The cycle member whose manifest declares capabilities.produces_commits — found
# by declaration (ADR-047 §4), never by the stage name `build`. Empty if none.
_cycle_commit_member() {
    local _root="${ZBUILD_PLUGINS_ROOT:-$_CYCLE_ORCH_ROOT/plugins}" _m _mf
    _manifest_graph_ensure_yaml_get 2>/dev/null || true
    for _m in "${_CYCLE_STAGES[@]}"; do
        _mf="$(manifest_graph_resolve_member "$_root" "$_m" 2>/dev/null)" || continue
        if [[ "$(yaml_get "$_mf" "capabilities.produces_commits" 2>/dev/null || true)" == "true" ]]; then
            printf '%s' "$_m"; return 0
        fi
    done
    return 0
}

# ─── _cycle_reported_changed_files <blob> (#2189) ────────────────────────────
# Comma-separated union of the files the members of one iteration reported
# changing. Empty when none did.
_cycle_reported_changed_files() {
    jq -r '[ .[]? | (.report.changes.files // [])[] | tostring ] | unique | join(",")' \
        <<< "${1:-\{\}}" 2>/dev/null || true
}

# ─── _cycle_render_predicate_result <iter> [state_dir] (#833, #1243) ────────
# The cycle OUTPUT-banner body. Line 1 (audit C1): what the loop's end reads —
# "nothing waits on this loop's stages", or each open record still waiting and
# the stages it waits on (_CYCLE_LAST_WAITS). Line 2 (#1243): the health score,
# the code-change progress this round less its defects, with the arithmetic
# shown. Pure/read-only; no errexit hazard.
_cycle_render_predicate_result() {
    local fc="${_CYCLE_LAST_FAILURE_COUNT:-0}" files add del progress score w
    [[ "$fc" =~ ^[0-9]+$ ]] || fc=0
    read -r files add del <<< "$(_cycle_read_progress "${_CYCLE_LAST_VERDICTS_BLOB:-}")"
    progress=$(( add + del )); score=$(( progress - fc ))
    if [[ -n "${_CYCLE_LAST_WAITS_WHY:-}" ]]; then
        printf 'the records cannot be read: %s\n' "$_CYCLE_LAST_WAITS_WHY"
    elif [[ -z "${_CYCLE_LAST_WAITS:-}" ]]; then
        printf "nothing waits on this loop's stages\n"
    else
        printf 'waiting:'
        while IFS= read -r w; do [[ -n "$w" ]] && printf ' %s (waits on %s);' "${w%% *}" "${w#* }"; done <<< "$_CYCLE_LAST_WAITS"
        printf '\n'
    fi
    if [[ "$progress" -eq 0 ]]; then
        printf 'health: progress=0 (no progress) - defects=%s → score=%s' "$fc" "$score"
    else
        printf 'health: progress=%s (%s files, +%s/-%s) - defects=%s → score=%s' \
            "$progress" "$files" "$add" "$del" "$fc" "$score"
    fi
    return 0
}

# ─── _cycle_check_max_iterations <iter> <max> ────────────────────────────────
# Strict `iter >= max` → terminate. NO auto-extend.
_cycle_check_max_iterations() {
    local iter="$1" max="$2"
    if ! [[ "$iter" =~ ^[0-9]+$ && "$max" =~ ^[0-9]+$ ]]; then
        _cycle_emit "cycle.metric.invalid" "iter=$iter" "max=$max" \
            "reason=non_numeric"
        return 0  # treat as terminate-now, fail-closed
    fi
    [[ "$iter" -ge "$max" ]]
}

# ─── _cycle_detect_plateau <history_file> <window> ───────────────────────────
# N consecutive iterations with identical verdict tuple → plateau.
# Skip + emit cycle.plateau.skipped when iter<2 OR history_lines<N.
_cycle_detect_plateau() {
    local history_file="$1" window="$2"
    if ! [[ "$window" =~ ^[0-9]+$ ]] || [[ "$window" -lt 2 ]]; then
        _cycle_emit "cycle.metric.invalid" "metric=plateau_window" "value=$window"
        return 1
    fi
    if [[ "$_CYCLE_TRAP_ITER" -lt 2 ]]; then
        _cycle_emit "cycle.plateau.skipped" "iter=$_CYCLE_TRAP_ITER" \
            "reason=insufficient_history"
        return 1
    fi
    local lines=0
    [[ -f "$history_file" ]] && lines="$(wc -l 2>/dev/null < "$history_file" | tr -d ' ')"
    if ! [[ "$lines" =~ ^[0-9]+$ ]] || [[ "$lines" -lt "$window" ]]; then
        _cycle_emit "cycle.plateau.skipped" "iter=$_CYCLE_TRAP_ITER" \
            "reason=insufficient_history" "have=$lines" "need=$window"
        return 1
    fi
    # Examine last `window` rows. Plateau if all verdict tuples are identical.
    local tail_rows; tail_rows="$(tail -n "$window" "$history_file" 2>/dev/null)"
    local distinct
    distinct="$(printf '%s\n' "$tail_rows" | jq -r '"\(.verdict)|\(.status)|\(.failure_count)"' 2>/dev/null | sort -u | wc -l | tr -d ' ')"
    if [[ "$distinct" == "1" ]]; then
        _CYCLE_LAST_PLATEAU_EVIDENCE="verdict_tuple_identical"
        return 0
    fi
    return 1
}

# ─── _cycle_detect_velocity_plateau <history_file> <window> ──────────────────
# No consecutive pair in the last <window> failure_counts shows a decrease →
# velocity plateau (flat or worsening). Fires BEFORE max_iterations (priority
# 1.5) so a stalled cycle exits early without consuming all iterations.
# Skip + emit cycle.plateau.skipped when iter<2 OR history_lines<window.
_cycle_detect_velocity_plateau() {
    local history_file="$1" window="$2"
    # window=0 means the feature is disabled (no velocity_plateau.window in template).
    [[ "$window" -eq 0 ]] 2>/dev/null && return 1
    if ! [[ "$window" =~ ^[0-9]+$ ]] || [[ "$window" -lt 2 ]]; then
        _cycle_emit "cycle.metric.invalid" "metric=velocity_plateau_window" "value=$window"
        return 1
    fi
    if [[ "$_CYCLE_TRAP_ITER" -lt 2 ]]; then
        _cycle_emit "cycle.plateau.skipped" "iter=$_CYCLE_TRAP_ITER" \
            "reason=insufficient_history"
        return 1
    fi
    local lines=0
    [[ -f "$history_file" ]] && lines="$(wc -l 2>/dev/null < "$history_file" | tr -d ' ')"
    if ! [[ "$lines" =~ ^[0-9]+$ ]] || [[ "$lines" -lt "$window" ]]; then
        _cycle_emit "cycle.plateau.skipped" "iter=$_CYCLE_TRAP_ITER" \
            "reason=insufficient_history" "have=$lines" "need=$window"
        return 1
    fi
    # Tail the last <window> rows; extract failure_count values.
    local tail_rows; tail_rows="$(tail -n "$window" "$history_file" 2>/dev/null)"
    local -a fcs=()
    local row
    while IFS= read -r row; do
        local fc; fc="$(jq -r '.failure_count // 0' <<< "$row" 2>/dev/null || echo "0")"
        fcs+=("$fc")
    done <<< "$tail_rows"
    # Plateau if no consecutive pair shows a strict decrease (fc[i] > fc[i+1]).
    local i
    for (( i=0; i < ${#fcs[@]} - 1; i++ )); do
        if (( ${fcs[$i]} > ${fcs[$(( i + 1 ))]} )) 2>/dev/null; then
            return 1  # found a decrease → not a velocity plateau
        fi
    done
    _CYCLE_LAST_PLATEAU_EVIDENCE="velocity_flat"
    return 0
}

# _cycle_stage_max_turns_v <var> <stage> — the turn limit <stage>'s calls run
# under, resolved as the router resolves it, without any escalation in force;
# 0 when it has none (#2458).
_cycle_stage_max_turns_v() {
    local -n _csmt="$1"; local _st="$2" _pd=""
    _csmt=0
    if ! declare -F _route_resolve_max_turns >/dev/null 2>&1; then
        local _csl="${BASH_SOURCE[0]%/*}/../../scripts/lib/stage-limits.sh"
        # shellcheck source=../../scripts/lib/stage-limits.sh
        [[ -f "$_csl" ]] && source "$_csl" 2>/dev/null
    fi
    declare -F _route_resolve_max_turns >/dev/null 2>&1 || return 0
    declare -F resolve_stage_plugin >/dev/null 2>&1 \
        && _pd="$(resolve_stage_plugin "$_st" 2>/dev/null || true)"
    _csmt="$(unset ZBUILD_ROUTER_MAX_TURNS_OVERRIDE; ZBUILD_CURRENT_STAGE="$_st" ZBUILD_PLUGIN_DIR="$_pd" \
        _route_resolve_max_turns 2>/dev/null || true)"
    [[ "$_csmt" =~ ^[0-9]+$ ]] || _csmt=0
}

# ─── _cycle_detect_divergence <history_file> <K> ─────────────────────────────
# K consecutive POSITIVE failure_count deltas → divergence.
# Skip when iter<K+1.
_cycle_detect_divergence() {
    local history_file="$1" k="$2"
    if ! [[ "$k" =~ ^[0-9]+$ ]] || [[ "$k" -lt 1 ]]; then
        _cycle_emit "cycle.metric.invalid" "metric=divergence_window" "value=$k"
        return 1
    fi
    if [[ "$_CYCLE_TRAP_ITER" -lt $(( k + 1 )) ]]; then
        return 1
    fi
    local lines=0
    [[ -f "$history_file" ]] && lines="$(wc -l 2>/dev/null < "$history_file" | tr -d ' ')"
    if ! [[ "$lines" =~ ^[0-9]+$ ]] || [[ "$lines" -lt $(( k + 1 )) ]]; then
        return 1
    fi
    # Tail K+1 failure_counts; check K consecutive positive deltas.
    local tail_rows; tail_rows="$(tail -n $(( k + 1 )) "$history_file" 2>/dev/null)"
    local -a fcs=()
    local row
    while IFS= read -r row; do
        local v; v="$(jq -r '.failure_count // 0' <<< "$row" 2>/dev/null)"
        if ! [[ "$v" =~ ^[0-9]+$ ]]; then
            _cycle_emit "cycle.metric.invalid" "metric=failure_count" "value=$v"
            return 1
        fi
        fcs+=("$v")
    done <<< "$tail_rows"
    [[ ${#fcs[@]} -lt $(( k + 1 )) ]] && return 1
    local i
    for (( i=1; i<${#fcs[@]}; i++ )); do
        local prev="${fcs[$(( i - 1 ))]}" cur="${fcs[$i]}"
        if (( cur - prev <= 0 )); then
            return 1
        fi
    done
    return 0
}

# ─── _cycle_apply_feedback <iter_next> <state_dir> ──────────────────────────
# Before the next iteration: the targeted-test hand-offs for the test stage.
# (Template feedback wires are retired, ADR-055 §4: every stage reads every
# stage's latest output under Previous work.)
_cycle_apply_feedback() {
    local state_dir="$2"   # $1 (the next iteration) is kept in the call shape

    # ADR-034 / #846: wire targeted-test artifacts for the next iter's test stage.
    # ZBUILD_TEST_RED_SET  → path to test-red-set.json from the just-completed run.
    # ZBUILD_TEST_CHANGED_FILES → comma-separated files_changed[] from build-summary.json.
    # Both are exported (or unset when absent) so _test_run_inner on iter N+1 can
    # build the targeted set without querying the state dir itself.
    local _tr_red_set="$state_dir/artifacts/test-red-set.json"
    if [[ -f "$_tr_red_set" ]]; then
        export ZBUILD_TEST_RED_SET="$_tr_red_set"
    else
        unset ZBUILD_TEST_RED_SET 2>/dev/null || true
    fi
    # #2189: the files the members of the iteration just finished reported
    # changing — not a stage's file read by name.
    local _changed_csv
    _changed_csv="$(_cycle_reported_changed_files "${_CYCLE_LAST_VERDICTS_BLOB:-}")"
    if [[ -n "$_changed_csv" ]]; then
        export ZBUILD_TEST_CHANGED_FILES="$_changed_csv"
    else
        unset ZBUILD_TEST_CHANGED_FILES 2>/dev/null || true
    fi

    return 0
}

# ─── _cycle_state_init <state_file> ──────────────────────────────────────────
# Schema-additive: ensure .cycle_iterations[<cycle_id>] exists. Defensive init
# guards against older state files crashing on `.cycle_iterations` access
# (silent-failure finding #7).
_cycle_state_jq_init() {
    local _now; TZ=UTC0 printf -v _now '%(%Y-%m-%dT%H:%M:%SZ)T' -1
    jq --arg id "$_ZB_CYCLE_ID" \
       --arg history "$_ZB_CYCLE_HISTORY" \
       --argjson max "$_ZB_CYCLE_MAX" \
       --arg now "$_now" \
       '(.cycle_iterations //= {})
        | (.cycle_iterations[$id] //= {
            status: "in_progress",
            current_iter: 0,
            max_iterations: $max,
            history_file: $history,
            iter: []
          })
        | .updated_at = $now'
}

_cycle_state_init() {
    local state_file="$1" cycle_id="$2" history_file="$3" max_iter="$4"
    export _ZB_CYCLE_ID="$cycle_id" _ZB_CYCLE_HISTORY="$history_file" \
           _ZB_CYCLE_MAX="$max_iter"
    locked_state_update "$state_file" "_cycle_state_jq_init" || return 1
    unset _ZB_CYCLE_ID _ZB_CYCLE_HISTORY _ZB_CYCLE_MAX
}

# ─── _cycle_state_write_iter_atomic ──────────────────────────────────────────
# Single atomic write per iter boundary (silent-failure finding #12).
# Updates: current_iter, iter[] append, status. NEVER split.
_cycle_state_jq_write_iter() {
    local _now; TZ=UTC0 printf -v _now '%(%Y-%m-%dT%H:%M:%SZ)T' -1
    jq --arg id "$_ZB_CYCLE_ID" \
       --argjson n "$_ZB_CYCLE_N" \
       --arg verdict "$_ZB_CYCLE_VERDICT" \
       --arg status "$_ZB_CYCLE_ITER_STATUS" \
       --argjson fc "$_ZB_CYCLE_FC" \
       --arg overall "$_ZB_CYCLE_OVERALL" \
       --arg now "$_now" \
       '(.cycle_iterations //= {})
        | (.cycle_iterations[$id] //= {iter:[]})
        | .cycle_iterations[$id].current_iter = $n
        | .cycle_iterations[$id].status = $overall
        | .cycle_iterations[$id].iter += [{
              n: $n,
              status: $status,
              verdict: $verdict,
              failure_count: $fc,
              ended_at: $now
          }]
        | .updated_at = $now'
}

_cycle_state_write_iter_atomic() {
    local state_file="$1" cycle_id="$2" n="$3" verdict="$4" iter_status="$5" \
          failure_count="$6" overall_status="$7"
    export _ZB_CYCLE_ID="$cycle_id" _ZB_CYCLE_N="$n" \
           _ZB_CYCLE_VERDICT="$verdict" _ZB_CYCLE_ITER_STATUS="$iter_status" \
           _ZB_CYCLE_FC="$failure_count" _ZB_CYCLE_OVERALL="$overall_status"
    locked_state_update "$state_file" "_cycle_state_jq_write_iter" || return 1
    unset _ZB_CYCLE_ID _ZB_CYCLE_N _ZB_CYCLE_VERDICT _ZB_CYCLE_ITER_STATUS \
          _ZB_CYCLE_FC _ZB_CYCLE_OVERALL
}

# ─── _cycle_state_write_iter_start ───────────────────────────────────────────
# Writes current_iter = N at the START of iteration N, before dispatch runs.
# This ensures that if the run is interrupted mid-iter, the state records the
# interrupted iteration number (not the last COMPLETED iteration number).
# A resume reading current_iter then starts from the correct iteration (#1805).
_cycle_state_jq_write_iter_start() {
    local _now; TZ=UTC0 printf -v _now '%(%Y-%m-%dT%H:%M:%SZ)T' -1
    jq --arg id "$_ZB_CYCLE_ID" \
       --argjson n "$_ZB_CYCLE_N" \
       --arg now "$_now" \
       '(.cycle_iterations //= {})
        | .cycle_iterations[$id].current_iter = $n
        | .updated_at = $now'
}

_cycle_state_write_iter_start() {
    local state_file="$1" cycle_id="$2" n="$3"
    export _ZB_CYCLE_ID="$cycle_id" _ZB_CYCLE_N="$n"
    locked_state_update "$state_file" "_cycle_state_jq_write_iter_start" || return 1
    unset _ZB_CYCLE_ID _ZB_CYCLE_N
}

# _cycle_holds_stage <cycle> <stage> — rc 0 when <stage> is a member of
# <cycle> at any depth (#1805: --from-stage may name a stage inside a cycle).
_cycle_holds_stage() {
    local _chs_v="_TPL_CYCLE_STAGES_${1//-/_}" _chs_m
    local -a _chs_ms
    IFS=',' read -ra _chs_ms <<< "${!_chs_v:-}"
    for _chs_m in "${_chs_ms[@]}"; do
        [[ "$_chs_m" == "$2" ]] && return 0
        _cycle_holds_stage "$_chs_m" "$2" && return 0
    done
    return 1
}

# _cycle_first_leaf_v <var> <id> — <id> itself when it is a leaf, else its
# cycle's first leaf at any depth.
_cycle_first_leaf_v() {
    local -n _cfl="$1"; _cfl="$2"
    local _cfl_v="_TPL_CYCLE_STAGES_${2//-/_}"
    [[ -n "${!_cfl_v:-}" ]] && _cycle_first_leaf_v "$1" "${!_cfl_v%%,*}"
    return 0
}

# _cycle_member_from_state <s> <state_file> — a member not dispatched this
# round counts with its verdict from the run's state, added to the caller's
# `blob` (the round's summary and requires: read it).
_cycle_member_from_state() {
    local _cms_v=pass _cms_st=complete _cms_new
    IFS=$'\x1f' read -r _cms_v _cms_st < <(jq -r --arg s "$1" '"\(.stage_verdicts[$s] // "pass")\u001f\(.stage_statuses[$s] // "complete")"' "$2" 2>/dev/null || printf 'pass\x1fcomplete\n')
    _cms_new="$(jq -c --arg s "$1" --arg v "$_cms_v" --arg st "$_cms_st" \
        '. + {($s): {verdict: $v, status: $st}}' <<< "$blob" 2>/dev/null)" \
        && blob="$_cms_new" \
        || warn "cycle-orchestrator: failed to update verdict blob for skipped member '$1'; the round's summary may name it wrongly"
    _cycle_round_note "$1" "$_cms_v" "$_cms_st"
}

# _cycle_round_note <member> <verdict> [status] — #2640 (ADR-068 §3): one that ran
# unbroken (C2: its pass/fail not read); one that broke and blocks: round not done.
_cycle_round_note() {
    if [[ "${3:-complete}" == complete && "$2" != error ]]; then _CYCLE_ROUND_PASSED+="$1 "
    else local _b="_TPL_STAGE_BLOCKING_${1//-/_}"; [[ "${!_b:-}" == false ]] || _CYCLE_ROUND_BROKE+="$1 "; fi
    return 0
}
_cycle_failed() { zb_stage_failed "${ZBUILD_PLUGINS_ROOT:-$_CYCLE_ORCH_ROOT/plugins}" "${state_dir:-${ZBUILD_STATE_DIR:-.}}" "$@"; }   # <status> <verdict> <stage>, this loop's run

# _cycle_requires_unmet_v <var> <member> — members <member> requires that failed
# this round (broke, or something open waits on them — C2), ", "-joined.
_cycle_requires_unmet_v() {
    local -n _cru="$1"; local _v="_TPL_STAGE_REQUIRES_${2//-/_}" _n _fl="" _r; local -a _q=(); _cru=""
    for _n in ${!_v:-}; do [[ "$_CYCLE_ROUND_PASSED" == *" $_n "* ]] && _q+=("$_n" complete pass); done
    (( ${#_q[@]} == 0 )) || zb_stages_failed_v _fl "${ZBUILD_PLUGINS_ROOT:-$_CYCLE_ORCH_ROOT/plugins}" "${state_dir:-${ZBUILD_STATE_DIR:-.}}" "${_q[@]}"
    _r=$'\n'"$_fl"
    for _n in ${!_v:-}; do   # the records read once for all of them (RQ13)
        [[ "$_CYCLE_ROUND_PASSED" == *" $_n "* && "$_r" != *$'\n'"$_n "* ]] || _cru+="${_cru:+, }$_n"
    done
}

# ─── _cycle_state_write_member_atomic ────────────────────────────────────────
# Persists a cycle member's terminal status and classified verdict into the
# top-level stage_statuses / stage_verdicts maps of pipeline-state.json.
# Uses locked_state_update (same pattern as _cycle_state_write_iter_atomic).
# All call sites use || true — a lock failure must never abort a cycle iter.
_cycle_state_jq_write_member() {
    local _now; TZ=UTC0 printf -v _now '%(%Y-%m-%dT%H:%M:%SZ)T' -1
    jq --arg s "$_ZB_CYCLE_MEMBER" \
       --arg st "$_ZB_CYCLE_MEMBER_STATUS" \
       --arg v "$_ZB_CYCLE_MEMBER_VERDICT" \
       --arg now "$_now" \
       '(.stage_statuses //= {}) | .stage_statuses[$s] = $st
        | (.stage_verdicts //= {}) | .stage_verdicts[$s] = $v
        | .updated_at = $now'
}

_cycle_state_write_member_atomic() {
    local state_file="$1" member="$2" status="$3" verdict="$4"
    export _ZB_CYCLE_MEMBER="$member" \
           _ZB_CYCLE_MEMBER_STATUS="$status" \
           _ZB_CYCLE_MEMBER_VERDICT="$verdict"
    locked_state_update "$state_file" "_cycle_state_jq_write_member" || return 1
    unset _ZB_CYCLE_MEMBER _ZB_CYCLE_MEMBER_STATUS _ZB_CYCLE_MEMBER_VERDICT
}

# ─── _cycle_iter_dispatch <iter> <state_file> ────────────────────────────────
# Dispatches each stage in _CYCLE_STAGES[] via the runner's existing per-stage
# dispatch helper. F1 ships a HOOK-BASED stub: if the function
# `cycle_dispatch_stage` is declared (test harness OR runner), call it; else
# emit cycle.config.invalid and fail. Returns aggregate failure_count.
# Sets globals: _CYCLE_LAST_VERDICTS_BLOB (JSON), _CYCLE_LAST_FAILURE_COUNT.
# ─── #2117: an unchanged tree is not re-verified ────────────────────────────
# _cycle_tree_fingerprint — HEAD plus a digest of `git status --porcelain`
# (tracked edits AND untracked files); empty when not in a git tree, which
# means "never reuse". Overridable by tests.
_cycle_tree_fingerprint() {
    local h st
    h="$(git rev-parse HEAD 2>/dev/null || true)"
    [[ -n "$h" ]] || return 0
    st="$(git status --porcelain 2>/dev/null | LC_ALL=C sort | cksum)"
    printf '%s-%s' "$h" "${st%% *}"
}
# _cycle_member_reusable <member> — the previous verified iteration's entry
# for <member> was a completed verdict the same tree would give again. A
# PASS is always reusable (#2117). A FAILURE is reusable too (#2170) — the
# members after build are deterministic given the tree, and re-running a
# 25-minute suite to fail identically bought nothing on #1841 — EXCEPT for a
# member whose manifest declares `capabilities.iteration_aware: true`: its
# answer depends on ZBUILD_CYCLE_ITER (spec-acceptance escalates a tautology
# or an inert wiring at iter >= 2, #2097/#2157) and must see the iteration
# advance. Broken/error/missing (infrastructure) outcomes always re-run.
_cycle_member_reusable() {
    local s="$1" e st v
    e="$(jq -c --arg s "$s" '.[$s] // empty' <<< "${_CYCLE_VERIFIED_BLOB:-{}}" 2>/dev/null || true)"
    [[ -n "$e" ]] || return 1
    st="$(jq -r '.status // ""' <<< "$e" 2>/dev/null || true)"
    v="$(jq -r '.verdict // ""' <<< "$e" 2>/dev/null || true)"
    [[ "$st" == "complete" ]] || return 1
    case "$v" in
        pass|complete|skip|approve) return 0 ;;
        fail|failed|request_changes)
            _cycle_member_iteration_aware "$s" && return 1
            # #2183: …and a FAILING member whose finding a later member reported
            # as NOT REPRODUCING is re-run, on the same tree, deliberately. That
            # is the only way to tell a real intermittent failure from a stale
            # one — #1841 run 35802918016 had the suite fail, then pass, on a
            # tree nothing had touched. Reusing the stale failure there would
            # have hidden the only evidence that it was not the branch.
            _cycle_member_not_reproduced "$s" && return 1
            return 0 ;;
        *) return 1 ;;
    esac
}

# _cycle_member_not_reproduced <member> — a member of THIS cycle reported that
# it re-checked this member's finding and it did not reproduce (#2183). The
# report names paths; the engine does not read them, it only re-verifies the
# member that raised the finding. Emits once per decision so the log says why a
# member ran again on an unchanged tree.
# The flag does NOT carry which member raised the finding, and deliberately: it
# re-runs the FIRST failing member the next reuse scan reaches (review #2184).
# A member that passed has no finding to re-check, and the failing member IS the
# one that raised it — in a build→test flow that is `test`. Naming the member
# would make the engine read a path out of a plugin's report to match it against
# a member id, which is exactly the coupling the report avoids.
_cycle_member_not_reproduced() {
    local s="$1"
    [[ "${_CYCLE_NOT_REPRODUCED:-0}" == "1" ]] || return 1
    # Consumed once. The member that raised the finding re-runs; a second
    # iteration of forcing it would be the engine disbelieving its own re-run.
    _CYCLE_NOT_REPRODUCED=0
    _cycle_emit "cycle.member.not_reproduced" "member=$s"
    return 0
}
# _cycle_member_iteration_aware <member> — the member's manifest declares
# capabilities.iteration_aware: true (its verdict depends on the iteration).
_cycle_member_iteration_aware() {
    local s="$1" plugins_root="${ZBUILD_PLUGINS_ROOT:-$_CYCLE_ORCH_ROOT/plugins}" manifest v
    declare -F manifest_graph_resolve_member >/dev/null 2>&1 || return 1
    # id match first, then the template's role binding (acceptance-gate → spec-acceptance).
    manifest="$(manifest_graph_resolve_member "$plugins_root" "$s" 2>/dev/null || true)"
    [[ -n "$manifest" && -f "$manifest" ]] || return 1
    # Served from the manifest index (0 forks); yaml_get only under the cache
    # kill switch (ADR-065 §4).
    declare -F manifest_index_load >/dev/null 2>&1 && manifest_index_load "$plugins_root" 2>/dev/null || true
    v="$(manifest_index_get "$manifest" capabilities.iteration_aware 2>/dev/null)" \
        || yaml_get_v v "$manifest" "capabilities.iteration_aware" 2>/dev/null || true
    [[ "${v%$'\n'}" == "true" ]]
}
# #2183: set when a member reported a finding that did not reproduce; consumed
# by the next iteration's reuse decision, which re-runs the member that raised it.
_CYCLE_NOT_REPRODUCED=0
_CYCLE_VERIFIED_FP=""
_CYCLE_VERIFIED_ITER=""
_CYCLE_VERIFIED_BLOB=""

# Returns 0 when every member ran (the round's verdicts are in the blob), else 1
# with _CYCLE_ITER_OUTCOME naming why: failed | interrupted | aborted | error
# (#1850, ADR-054 §4 — the word, never an rc).
_cycle_iter_dispatch() {
    local iter="$1" state_file="$2" _resume_first_iter="${3:-false}" _from_stage_start="${4:-false}"
    _CYCLE_LAST_VERDICTS_BLOB="{}"
    _CYCLE_LAST_FAILURE_COUNT=0
    _CYCLE_ITER_OUTCOME="error"
    _CYCLE_STOP_RUN_MEMBER=""; _CYCLE_STOP_RUN_REASON=""; _CYCLE_STOP_RUN_END=""
    # #2543 (ADR-068 §3): set when a member ends this round for an earlier one.
    _CYCLE_ITER_ENDED_FOR_EARLIER=0
    # #2640: members that ran this round unbroken; one held back (`<member>:<names>`).
    _CYCLE_ROUND_PASSED=" "; _CYCLE_ROUND_BROKE=""; _CYCLE_ITER_NOT_RUN=""

    if ! declare -F cycle_dispatch_stage >/dev/null 2>&1; then
        error "cycle_orchestrator: no cycle_dispatch_stage hook registered (F2 wires this)"
        _cycle_emit "cycle.config.invalid" "iter=$iter" \
            "reason=no_dispatch_hook"
        return 1
    fi

    # A member's output is never deleted before it runs again: a result its run
    # did not rewrite is read as absent (_verdict_read_result, ADR-068 §6).
    local _state_dir; zb_dirname_v _state_dir "$state_file"
    local _reuse_rest=0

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
    # DSCMBR-1 edge case (#1805): if _resume_first_iter is true but ALL members
    # show "complete" in stage_statuses, there are two distinct scenarios:
    # (A) This iteration FULLY COMPLETED before the interruption (iter entry exists
    #     in cycle_iterations[$id].iter). Keep _resume_first_iter=true so the
    #     DSCMBR-1 guard skips every member and populates the blob from persisted
    #     verdicts. The function returns 0 and the outer loop advances to iter+1.
    # (B) This iteration was NOT yet started (all statuses are from the prior
    #     iteration). Treat as a fresh iteration start: run all members with
    #     stage.start for the first.
    if [[ "$_resume_first_iter" == "true" ]]; then
        local _cid_nc=0 _cid_s
        for _cid_s in "${_CYCLE_STAGES[@]}"; do
            local _cid_st
            _cid_st="$(jq -r --arg s "$_cid_s" '.stage_statuses[$s] // "pending"' \
                "$state_file" 2>/dev/null || echo "pending")"
            [[ "$_cid_st" != "complete" ]] && _cid_nc=$(( _cid_nc + 1 ))
        done
        if [[ "$_cid_nc" -eq 0 ]]; then
            # All members complete — distinguish scenarios A and B by checking
            # whether this iteration has an entry in the state's iter array.
            local _cid_iter_done
            _cid_iter_done="$(jq -r \
                --arg id "${_CYCLE_TRAP_CYCLE_ID:-}" \
                --argjson n "$iter" \
                '(.cycle_iterations[$id].iter // []) | map(select(.n == $n)) | length' \
                "$state_file" 2>/dev/null || echo 0)"
            if [[ "$_cid_iter_done" -eq 0 ]]; then
                # Scenario B: iteration not started yet (statuses from prior iter).
                # Run all members fresh, emit stage.start for the first.
                _resume_first_iter=false
                _from_stage_start=true
            fi
            # else: Scenario A — iteration completed. Keep _resume_first_iter=true;
            # DSCMBR-1 guard will skip each member, populate blob from persisted
            # verdicts, and return 0 for the outer loop to advance to iter+1.
        fi
    fi
    # ADR-027 (Wave 17-B #703): cycle-as-member support. For each cycle
    # member, check `_TPL_STAGE_TYPE_<member>` — if it's `cycle`, recurse
    # into cycle_orchestrator_run for that nested cycle and map how it ended
    # onto the verdict blob (converged→pass, others→fail). An abort (e.g.
    # cycle_abort) propagates outward unchanged, its word recorded.
    for s in "${_CYCLE_STAGES[@]}"; do
        # Wave 19-C-2 (#726) defensive clear. Every member dispatch starts
        # from a known-empty RAW baseline. The runner's cycle_dispatch_stage
        # always re-publishes _CYCLE_DISPATCH_VERDICT_RAW (runner.sh:1144)
        # for leaf stages; the nested-cycle branch below also sets it
        # explicitly. Clearing here is belt-and-suspenders for any future
        # dispatch path that forgets to set RAW — empty is preferable to a
        # stale prior-member value bleeding into this member's predicate
        # blob entry at line 870+ below. Mirrors `cycle_dispatch_stage`'s
        # own line 1111-1113 pattern.
        _CYCLE_DISPATCH_VERDICT=""
        _CYCLE_DISPATCH_VERDICT_RAW=""
        _CYCLE_DISPATCH_STATUS=""
        _CYCLE_DISPATCH_REASON=""
        # #1822: same defensive clear. A stale disposition bleeding into the
        # next member's dispatch event would misreport why THAT member stopped.
        _CYCLE_DISPATCH_DISPOSITION=""
        _CYCLE_DISPATCH_REPORT="{}"
        _CYCLE_DISPATCH_DATA_KIND=""
        # ADR-025 (Wave 15-B #684) pre-flight: the sentinel may have been
        # armed by the runner's SIGINT trap between this stage and the last.
        # Bail before spawning the next child so the abort observes at the
        # earliest possible dispatch boundary. THIS is the dogfood-bug fix:
        # Wave 15 dogfood saw a Ctrl-C swallowed because the previous shape
        # treated every non-zero rc as a generic stage failure (fail++) and
        # kept iterating after Ctrl-C.
        if ! _zbuild_check_abort; then
            [[ $_had_e -eq 1 ]] && set -e
            _CYCLE_ITER_OUTCOME="aborted"
            return 1
        fi
        _cyc_pos=$(( _cyc_pos + 1 ))
        # #2640 (ADR-068 §3): a member runs only when no member it requires
        # failed this round (C2); else the round ends, as ends_round does.
        local _rq_unmet
        _cycle_requires_unmet_v _rq_unmet "$s"
        if [[ -n "$_rq_unmet" ]]; then
            _CYCLE_ITER_NOT_RUN="$s:$_rq_unmet"
            _CYCLE_ITER_ENDED_FOR_EARLIER=1
            _cycle_emit "cycle.member.not_run" "iter=$iter" "stage=$s" \
                "requires=$_rq_unmet" "reason=$s not run — $_rq_unmet failed"
            break
        fi
        # Wave 19-D-1 (#731): emit start event BEFORE dispatching this member.
        # Kind is derived from the type discriminator below — compute it now so
        # the start event records it. Same `_TPL_STAGE_TYPE_<safe>` indirection.
        local _member_type_var_pre="_TPL_STAGE_TYPE_${s//-/_}"
        local _member_kind_pre="${!_member_type_var_pre:-leaf}"
        # #2117: build reported empty_diff on a tree the previous iteration
        # already verified — every member whose verdict the same tree would
        # give again (a pass, or a failure from a member that is not
        # iteration-aware, #2170) is reused from that iteration (blob entry
        # copied, artifact kept, no dispatch). #1840 ran 45 min of tests and
        # a 68-min gate on each of three identical trees. Once a member is
        # NOT reusable it is dispatched, and so is everything after it: its
        # verdict or fault may differ from the reused iteration's.
        local _ru_ok=0
        if [[ $_reuse_rest -eq 1 && "$_member_kind_pre" != "cycle" ]]; then
            if _cycle_member_reusable "$s"; then _ru_ok=1; else _reuse_rest=0; fi
        fi
        if [[ $_ru_ok -eq 1 ]]; then
            local _ru_entry
            _ru_entry="$(jq -c --arg s "$s" '.[$s]' <<< "$_CYCLE_VERIFIED_BLOB" 2>/dev/null || echo '{}')"
            local _ru_blob
            _ru_blob="$(jq -c --arg s "$s" --argjson e "$_ru_entry" '. + {($s): $e}' <<< "$blob" 2>/dev/null)" && blob="$_ru_blob"
            _cycle_emit "cycle.iteration.reused" "iter=$iter" "member=$s" \
                "from_iter=${_CYCLE_VERIFIED_ITER:-}" "reason=empty_diff"
            local _ru_v=pass _ru_st=complete
            IFS=$'\x1f' read -r _ru_v _ru_st < <(jq -r '"\(.verdict // "pass")\u001f\(.status // "complete")"' <<< "$_ru_entry")
            _cycle_state_write_member_atomic "$state_file" "$s" "$_ru_st" "$_ru_v" || true
            _cycle_round_note "$s" "$_ru_v" "$_ru_st"
            continue
        fi
        # #1805 (ADR-021): --from-stage <s> inside this cycle. In this round
        # the members before <s> are not dispatched and count with their
        # verdicts from the run's state; <s> and every member after it run. A
        # member that is <s>'s cycle, or holds <s>, runs and starts there itself.
        if [[ -n "${_ZBUILD_FROM_STAGE_TARGET:-}" ]]; then
            if [[ "$s" == "$_ZBUILD_FROM_STAGE_TARGET" && "$_member_kind_pre" != "cycle" ]]; then
                export _ZBUILD_FROM_STAGE_TARGET=""
                _from_stage_start=true
            elif [[ "$s" != "$_ZBUILD_FROM_STAGE_TARGET" ]] \
                 && ! _cycle_holds_stage "$s" "$_ZBUILD_FROM_STAGE_TARGET"; then
                _cycle_member_from_state "$s" "$state_file"
                continue
            fi
        fi
        # DSFSTG-1 / finding-3 (#1805): emit stage.start for the FIRST member when
        # --from-stage targets this cycle, or when all prior-iter members completed
        # (interrupted-before-any-dispatch edge case). No skip guard: all members run.
        if [[ "$_from_stage_start" == "true" ]]; then
            eb_emit_event "stage.start" "stage=$s" \
                || { local _fss_r=$?; warn "eb_emit_event stage.start failed for from-stage member '$s' (rc=$_fss_r, continuing — disk/perm/lock?)"; true; }
            _from_stage_start=false
        fi
        # ADR-006 §3.6 / #1805 (DSCMBR-1): on the first resumed iteration, skip members
        # already complete in persisted state so dispatch begins at the interrupted member.
        if [[ "$_resume_first_iter" == "true" ]]; then
            local _cmbr_status
            _cmbr_status="$(jq -r --arg s "$s" '.stage_statuses[$s] // "pending"' \
                "$state_file" 2>/dev/null || echo "pending")"
            if [[ "$_cmbr_status" == "complete" ]]; then
                _cycle_member_from_state "$s" "$state_file"
                continue
            fi
            # Non-complete (interrupted) member: emit stage.start before dispatch.
            # DSDSPK-1 / DSFSTG-1 (#1805): stage.start for the interrupted cycle member
            # is emitted here, not unconditionally. Only the FIRST non-complete member
            # gets stage.start; subsequent non-complete members (never ran this iter)
            # are dispatched normally without stage.start, preserving fresh-run behavior.
            # Fresh runs and later resumed iterations receive no stage.start for cycle
            # members via this path (preserving pre-branch behavior and golden file
            # event sequences).
            eb_emit_event "stage.start" "stage=$s" \
                || { local _cmbr_r=$?; warn "eb_emit_event stage.start failed (rc=$_cmbr_r, continuing — disk/perm/lock?)"; true; }
            # Turn off the resume-first-iter flag: subsequent members in this iteration
            # are dispatched without stage.start (they never ran; treat like fresh run).
            _resume_first_iter=false
        fi
        _cycle_emit_member_dispatch_start "$_cyc_pos" "$s" "$_member_kind_pre"
        export ZBUILD_CYCLE_ITER="$iter"
        # #2574 (ADR-072 §5): a member knows its loop's last round — a part
        # handed to another stage does not wait then.
        export ZBUILD_CYCLE_MAX_ITER="${_CYCLE_MAX_ITER:-}"
        export ZBUILD_CYCLE_ID="${_CYCLE_TRAP_CYCLE_ID}"
        [[ "${_CYCLE_NEST_DEPTH:-0}" -eq 0 ]] && export ZBUILD_OUTER_ROUND="$iter"
        # Wave 19-B (#718): N-level recursive seq label via prefix accumulation.
        # Each cycle entry appends `.<iter>.<position>` to the inherited prefix
        # in ZBUILD_SEQ_PREFIX. Bottoms out at any depth — single-cycle templates
        # get 3-segment labels (prefix=cardinal, e.g. "3.1.1"), nested cycles get
        # 5/7/... segments (prefix="3.1.1" for the inner cycle's children, so
        # build = "3.1.1.1.1"). Back-compat path: when ZBUILD_SEQ_PREFIX is
        # unset (orchestrator invoked standalone in a unit/integration test),
        # the label is the 2-level "<iter>.<position>".
        local _member_label
        if [[ -n "${ZBUILD_SEQ_PREFIX:-}" ]]; then
            _member_label="${ZBUILD_SEQ_PREFIX}.${iter}.${_cyc_pos}"
        else
            _member_label="${iter}.${_cyc_pos}"
        fi
        export ZBUILD_STAGE_IO_SEQ_LABEL="$_member_label"
        # #682: 1 blank line BEFORE every member-stage banner (within-iter gap).
        # Mirrors Wave 11B's linear-runner blank line — keeps consecutive stage
        # banners from rendering flush. Best-effort; never aborts on bad fd.
        printf '\n' >&2 2>/dev/null || true
        # #566: stage identity must propagate to subshells so router/stage-io,
        # per-stage timeouts, redaction scope, and cost-ledger events all
        # resolve `${ZBUILD_CURRENT_STAGE}` correctly inside cycles.
        export ZBUILD_CURRENT_STAGE="$s"
        # Re-install traps — silent-failure finding #6: nested route loops
        # clobber INT/TERM. Reassert ownership after each stage.
        _cycle_install_traps
        # ADR-027: cycle-as-member branch. Check the stage type discriminator
        # the loader set. If this member is itself a cycle, recurse into the
        # orchestrator with its own state — recursion depth is bounded by
        # max_iterations at each level + the load-time acyclicity check in
        # _tpl_validate_flow_acyclic. Otherwise fall through to leaf dispatch.
        local _member_type_var="_TPL_STAGE_TYPE_${s//-/_}"
        local _member_type="${!_member_type_var:-leaf}"
        if [[ "$_member_type" == "cycle" ]]; then
            set +e
            # Wave 19-B (#718): set ZBUILD_SEQ_PREFIX to this member's label so
            # the nested cycle's children inherit the full path
            # ("<outer_prefix>.<outer_iter>.<outer_pos>"). Save the prior prefix
            # and restore it on return so sibling members of THIS cycle keep
            # using the outer prefix.
            local _prior_seq_prefix_set=0 _prior_seq_prefix=""
            if [[ -n "${ZBUILD_SEQ_PREFIX+x}" ]]; then
                _prior_seq_prefix_set=1
                _prior_seq_prefix="$ZBUILD_SEQ_PREFIX"
            fi
            export ZBUILD_SEQ_PREFIX="$_member_label"
            # Save outer cycle's state — recursion clobbers _CYCLE_* globals.
            local _outer_cid="$_CYCLE_TRAP_CYCLE_ID"
            local _outer_iter="$_CYCLE_TRAP_ITER"
            local _outer_max="$_CYCLE_MAX_ITER"
            local _outer_on_max="$_CYCLE_ON_MAX"
            local -a _outer_stages=( "${_CYCLE_STAGES[@]}" )
            # #845: the termination-window globals are per-cycle config and the
            # nested run reloads them from the INNER cycle's template. They must
            # be restored too, or the inner window leaks into the outer cycle's
            # termination eval. This is benign for plateau/divergence (both
            # default to the same window, so inner==outer in practice) but NOT
            # for velocity_plateau: it defaults to 0 (disabled) and the live
            # build_test_cycle sets window=2, so an unrestored value would make
            # the outer build_review_cycle abandon via velocity-plateau BEFORE its
            # max_iterations check ever runs (regression caught by
            # review-remediation-max-iter-test). Restore all three for the class.
            local _outer_plateau_w="$_CYCLE_PLATEAU_WINDOW"
            local _outer_diverg_w="$_CYCLE_DIVERGENCE_WINDOW"
            local _outer_velopl_w="$_CYCLE_VELOCITY_PLATEAU_WINDOW"
            # #2271 (ADR-068): what the inner loop does when it runs out of
            # rounds decides whether this outer round may carry on past it.
            local _inner_on_max_var="_TPL_CYCLE_ON_MAX_${s//-/_}"
            local _inner_on_max="${!_inner_on_max_var:-continue}"
            # #2640: this outer round's passed members, and the member it held
            # back (none yet) — the inner loop keeps its own rounds' records.
            local _outer_passed="$_CYCLE_ROUND_PASSED" _outer_broke="${_CYCLE_ROUND_BROKE:-}" _outer_not_run="${_CYCLE_ITER_NOT_RUN:-}"
            _CYCLE_NEST_DEPTH=$(( ${_CYCLE_NEST_DEPTH:-0} + 1 ))
            cycle_orchestrator_run "$s" "$state_dir" "$state_file"
            rc=$?
            _CYCLE_ROUND_PASSED="$_outer_passed"; _CYCLE_ROUND_BROKE="$_outer_broke"; _CYCLE_ITER_NOT_RUN="$_outer_not_run"
            local _inner_outcome="${_CYCLE_LAST_OUTCOME:-}" _inner_halt="${_CYCLE_LAST_MEMBER_HALT:-}"
            # #2543: whether the inner loop's last round was ended for an
            # earlier member; this outer round has ended no round yet.
            local _inner_ended_earlier="${_CYCLE_ITER_ENDED_FOR_EARLIER:-0}"
            _CYCLE_ITER_ENDED_FOR_EARLIER=0
            _CYCLE_NEST_DEPTH=$(( _CYCLE_NEST_DEPTH - 1 ))
            # Wave 19-B (#718): restore prior seq prefix BEFORE any return path
            # (verdict normal, or an inner loop that stops the run). Prefix must
            # not leak to sibling members of THIS cycle or to callers above.
            if [[ $_prior_seq_prefix_set -eq 1 ]]; then
                export ZBUILD_SEQ_PREFIX="$_prior_seq_prefix"
            else
                unset ZBUILD_SEQ_PREFIX
            fi
            # Restore outer state for verdict bookkeeping and outer feedback
            # wiring (so the outer's _cycle_apply_feedback at iter end sees
            # its own edges, not the inner cycle's).
            _CYCLE_TRAP_CYCLE_ID="$_outer_cid"
            _CYCLE_TRAP_ITER="$_outer_iter"
            _CYCLE_MAX_ITER="$_outer_max"
            _CYCLE_ON_MAX="$_outer_on_max"
            _CYCLE_STAGES=( "${_outer_stages[@]}" )
            _CYCLE_PLATEAU_WINDOW="$_outer_plateau_w"
            _CYCLE_DIVERGENCE_WINDOW="$_outer_diverg_w"
            _CYCLE_VELOCITY_PLATEAU_WINDOW="$_outer_velopl_w"
            local _inner_reason="${_CYCLE_LAST_TERMINATED_REASON:-}"
            # #2271 (ADR-068): an inner loop that ends without converging ends
            # this outer round when it may not be carried past — it declares
            # `on_max: halt`, or it ran out with tests failing (`failed`). The
            # outer loop then goes round from the top, each inner loop with a
            # fresh counter. With no outer rounds left, `failed` still stops the
            # run.
            # #1850: which inner endings stop the run is read from the inner
            # loop's outcome and reason, not an rc: an abort; `failed` on the
            # last round.
            local _end_round=0 _inner_stops=""
            case "$_inner_outcome" in
                converged) ;;
                aborted) _inner_stops="aborted" ;;
                interrupted) [[ "$_inner_on_max" == "halt" ]] && _end_round=1 ;;
                failed)
                    # A member that halts the run (broken, misconfigured) stops
                    # it here: going round would only repeat it, and the next
                    # stage would be blamed (#1801 run 40390919951).
                    if [[ -n "$_inner_halt" ]]; then _inner_stops="failed"
                    elif (( iter < _CYCLE_MAX_ITER )); then _end_round=1
                    else _inner_stops="failed"; fi ;;
                *) [[ "$_inner_on_max" == "halt" ]] && _end_round=1 ;;
            esac
            # #1822: the same leak Wave 19-C-2 (#726) fixed for the verdict
            # channel, one channel over. The inner run dispatches its own leaf
            # members, each publishing _CYCLE_DISPATCH_DISPOSITION; on return the
            # outer would emit this nested-cycle member's dispatch event carrying
            # the INNER cycle's last leaf disposition. A nested cycle is not a
            # plugin and declares no disposition — empty is the honest value.
            _CYCLE_DISPATCH_DISPOSITION=""
            _CYCLE_DISPATCH_DATA_KIND=""
            [[ $_had_e -eq 1 ]] && set -e
            # Map how the nested cycle ended → outer verdict/status.
            # Wave 19-C-2 (#726): set RAW symmetrically with the classified
            # VERDICT so the outer's blob entry for this nested-cycle member
            # has both channels populated. Without this, _CYCLE_DISPATCH_VERDICT_RAW
            # would carry whatever the inner cycle's LAST stage published,
            # leaking inner state into the outer cycle's blob. The outer's
            # predicate (line 870+) reads RAW first, so a leaked inner value
            # would corrupt the outer's verdict accumulation. The nested
            # cycle's own predicates already terminated correctly; the
            # outer's perspective on this member is "converged pass" or
            # "failed fail" (otherwise).
            # Wave 19-D-1 (#731/#734 Copilot review): emit
            # cycle.member.dispatch.complete BEFORE returning on an inner ending
            # that stops the run, so the documented start+complete pairing
            # holds on those paths too. Without this, forensics see a start
            # with no matching complete and cannot reconstruct the
            # dispatched-but-aborted sequence.
            case "$_inner_stops" in
                aborted)
                   # An abort (cycle_abort, a signal, an unavailable model)
                   # propagates outward immediately; its word stays recorded.
                   local _ab_word; _ab_word="$(_zbuild_abort_reason)"
                   [[ -n "$_ab_word" ]] || _zbuild_abort cycle_abort || true
                   case "$_inner_reason" in
                       cycle_abort|aborted) _CYCLE_LAST_TERMINATED_REASON="$_inner_reason"
                           _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "$_inner_reason" "aborted"
                           _cycle_state_write_member_atomic "$state_file" "$s" "aborted" "$_inner_reason" || true ;;
                       *)  # #2271: an unavailable or rate-limited model call stops
                           # the run — going round would only repeat it.
                           _CYCLE_LAST_TERMINATED_REASON="${_inner_reason:-}"
                           _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "${_inner_reason:-aborted}" "failed"
                           _cycle_state_write_member_atomic "$state_file" "$s" "failed" "${_inner_reason:-aborted}" || true ;;
                   esac
                   _cycle_clear_traps
                   _CYCLE_ITER_OUTCOME="aborted"
                   return 1 ;;
                failed)
                   # blocking_member_failure propagates outward; a member's halt
                   # keeps its own words, so the run says what stopped it.
                   _CYCLE_LAST_TERMINATED_REASON="${_inner_halt:-blocking_member_failure}"
                   _CYCLE_LAST_MEMBER_HALT="$_inner_halt"
                   _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "${_inner_halt:-blocking_member_failure}" "failed"
                   _cycle_state_write_member_atomic "$state_file" "$s" "failed" "${_inner_halt:-blocking_member_failure}" || true
                   _cycle_clear_traps
                   _CYCLE_ITER_OUTCOME="failed"
                   return 1 ;;
                blocked)
                   # #2271: a nested loop that is blocked stops the run — going
                   # round would only repeat it. Its reason travels with it.
                   _CYCLE_LAST_TERMINATED_REASON="${_inner_reason:-blocked}"
                   _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "${_inner_reason:-blocked}" "failed"
                   _cycle_state_write_member_atomic "$state_file" "$s" "failed" "${_inner_reason:-blocked}" || true
                   _cycle_clear_traps
                   _CYCLE_ITER_OUTCOME="interrupted"
                   return 1 ;;
            esac
            if [[ "$_inner_outcome" == "converged" ]]; then
                _CYCLE_DISPATCH_VERDICT="pass"
                _CYCLE_DISPATCH_VERDICT_RAW="pass"
                _CYCLE_DISPATCH_STATUS="complete"
            else
                _CYCLE_DISPATCH_VERDICT="fail"
                _CYCLE_DISPATCH_VERDICT_RAW="fail"
                _CYCLE_DISPATCH_STATUS="failed"
            fi
            verdict="$_CYCLE_DISPATCH_VERDICT"
            status="$_CYCLE_DISPATCH_STATUS"
            blob="$(jq -c --arg s "$s" --arg v "$verdict" --arg st "$status" \
                '. + {($s): {verdict:$v, status:$st}}' <<< "$blob" 2>/dev/null)" || blob="{}"
            _cycle_round_note "$s" "$verdict" "$status"
            if [[ $rc -ne 0 ]]; then
                fail=$(( fail + 1 ))
            fi
            # Wave 19-D-1 (#731): nested-cycle dispatch.complete with verdict
            # mapped from how the nested cycle ended.
            _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "$verdict" "$status"
            _cycle_state_write_member_atomic "$state_file" "$s" "$_CYCLE_DISPATCH_STATUS" "$_CYCLE_DISPATCH_VERDICT" || true
            # ADR-068 §3: a member the template names ends the run when it does
            # not pass — an inner loop as much as a stage. An inner loop that
            # itself stopped on a member it names keeps that member's name.
            local _sr_nvar="_TPL_CYCLE_STOP_RUN_${_CYCLE_TRAP_CYCLE_ID//-/_}"
            if [[ " ${!_sr_nvar:-} " == *" $s "* ]] && _cycle_failed "$status" "$verdict" "$s"; then   # C2; the inner loop's own end reason kept
                # #2543 (ADR-068 §3): an inner loop out of rounds on a round a
                # member ended for an earlier member has a finding only a stage
                # before it can fix, and its rounds could not reach it. While
                # this loop has rounds, it goes round instead of ending the run.
                if [[ "$_inner_ended_earlier" == 1 && "$_inner_reason" != out_of_tries:?* ]] \
                    && (( iter < _CYCLE_MAX_ITER )); then
                    _cycle_emit "cycle.round.ended_early" "iter=$iter" "stage=$s" \
                        "reason=inner_loop_ended_for_earlier" 2>/dev/null || true
                    break
                fi
                _CYCLE_STOP_RUN_MEMBER="$s"
                [[ "$_inner_reason" == out_of_tries:?* ]] && _CYCLE_STOP_RUN_MEMBER="${_inner_reason#out_of_tries:}"
                break
            fi
            if [[ $_end_round -eq 1 ]]; then
                _cycle_emit "cycle.round.ended_early" "iter=$iter" "stage=$s" \
                    "reason=inner_loop_unconverged" 2>/dev/null || true
                break
            fi
            continue
        fi
        # ADR-039 (#1132, amends ADR-021): parallel-group-as-member branch.
        # If this member is a `type: parallel` group, run it concurrently via
        # A2's parallel_group_run and map the group's aggregate rc onto this
        # member's verdict blob EXACTLY like the nested-cycle branch above —
        # the group id keys the blob.
        if [[ "$_member_type" == "parallel" ]]; then
            if ! declare -F parallel_group_run >/dev/null 2>&1; then
                error "cycle_orchestrator: parallel member '$s' but parallel-orchestrator not loaded"
                _cycle_emit "cycle.config.invalid" "iter=$iter" "stage=$s" \
                    "reason=no_parallel_orchestrator"
                [[ $_had_e -eq 1 ]] && set -e
                _CYCLE_ITER_OUTCOME="error"
                return 1
            fi
            set +e
            # The group's members inherit "<member_label>.<slot>" seq labels —
            # export the prefix for the group, save/restore like nested-cycle.
            local _prior_seq_prefix_set=0 _prior_seq_prefix=""
            if [[ -n "${ZBUILD_SEQ_PREFIX+x}" ]]; then
                _prior_seq_prefix_set=1
                _prior_seq_prefix="$ZBUILD_SEQ_PREFIX"
            fi
            export ZBUILD_SEQ_PREFIX="$_member_label"
            parallel_group_run "$s" "$_state_dir" "$state_file"
            rc=$?
            if [[ $_prior_seq_prefix_set -eq 1 ]]; then
                export ZBUILD_SEQ_PREFIX="$_prior_seq_prefix"
            else
                unset ZBUILD_SEQ_PREFIX
            fi
            # The group owned its own INT/TERM traps and cleared them on return;
            # reassert the cycle's ownership for the rest of this iter.
            _cycle_install_traps
            [[ $_had_e -eq 1 ]] && set -e
            # Map the group's end → outer verdict/status. rc=0 (all members
            # passed, or on_member_error=continue) → pass; a recorded abort (a
            # signal mid-group) propagates outward; anything else (collect
            # failure / config) → fail.
            if ! _zbuild_propagate_abort "$rc"; then
                _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "aborted" "aborted"
                _cycle_state_write_member_atomic "$state_file" "$s" "aborted" "aborted" || true
                _cycle_clear_traps
                _CYCLE_ITER_OUTCOME="aborted"
                return 1
            fi
            if [[ $rc -eq 0 ]]; then
                _CYCLE_DISPATCH_VERDICT="pass"
                _CYCLE_DISPATCH_VERDICT_RAW="pass"
                _CYCLE_DISPATCH_STATUS="complete"
            else
                _CYCLE_DISPATCH_VERDICT="fail"
                _CYCLE_DISPATCH_VERDICT_RAW="fail"
                _CYCLE_DISPATCH_STATUS="failed"
            fi
            verdict="$_CYCLE_DISPATCH_VERDICT"
            status="$_CYCLE_DISPATCH_STATUS"
            blob="$(jq -c --arg s "$s" --arg v "$verdict" --arg st "$status" \
                '. + {($s): {verdict:$v, status:$st}}' <<< "$blob" 2>/dev/null)" || blob="{}"
            _cycle_round_note "$s" "$verdict" "$status"
            if [[ $rc -ne 0 ]]; then
                fail=$(( fail + 1 ))
            fi
            _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "$verdict" "$status"
            _cycle_state_write_member_atomic "$state_file" "$s" "$_CYCLE_DISPATCH_STATUS" "$_CYCLE_DISPATCH_VERDICT" || true
            continue
        fi
        # #2433 (ADR-040): map-group-as-member — the review lenses inside the
        # loop. Every element runs (map_group_run); the group passes when every
        # element passed. An element that failed or did not finish sends the
        # loop round again (#2611, ADR-068 §3: only a member the template names
        # ends the run); one whose result halts the run stops it at once.
        if [[ "$_member_type" == "map" ]]; then
            if ! declare -F map_group_run >/dev/null 2>&1; then
                error "cycle_orchestrator: map member '$s' but the map strategy is not loaded"
                _cycle_emit "cycle.config.invalid" "iter=$iter" "stage=$s" \
                    "reason=no_map_strategy"
                [[ $_had_e -eq 1 ]] && set -e
                _CYCLE_ITER_OUTCOME="error"
                return 1
            fi
            set +e
            local _prior_seq_prefix_set=0 _prior_seq_prefix=""
            if [[ -n "${ZBUILD_SEQ_PREFIX+x}" ]]; then
                _prior_seq_prefix_set=1
                _prior_seq_prefix="$ZBUILD_SEQ_PREFIX"
            fi
            export ZBUILD_SEQ_PREFIX="$_member_label"
            eb_emit_event "parallel.group.start" "group=$s" 2>/dev/null || true
            map_group_run "$s" "$state_file" "${ZBUILD_PLUGINS_ROOT:-${_ZBUILD_ROOT:-}/plugins}"
            rc=$?
            if [[ $_prior_seq_prefix_set -eq 1 ]]; then
                export ZBUILD_SEQ_PREFIX="$_prior_seq_prefix"
            else
                unset ZBUILD_SEQ_PREFIX
            fi
            _cycle_install_traps
            [[ $_had_e -eq 1 ]] && set -e
            eb_emit_event "parallel.group.complete" "group=$s" \
                "verdict=$(_map_group_verdict 2>/dev/null || printf 'fail')" 2>/dev/null || true
            if ! _zbuild_propagate_abort "$rc"; then
                _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "aborted" "aborted"
                _cycle_state_write_member_atomic "$state_file" "$s" "aborted" "aborted" || true
                _cycle_clear_traps
                _CYCLE_ITER_OUTCOME="aborted"
                return 1
            fi
            local _mg_stop=""
            if [[ $rc -ne 0 ]]; then
                _mg_stop="the group could not run (${_ZB_MAP_ERROR:-failed})"
            elif [[ -n "${_ZB_MAP_HALTED:-}" ]]; then
                _mg_stop="$_ZB_MAP_HALTED"
            fi
            # Audit C2: the group failed only when a lens broke (did not finish);
            # what the lenses found is records, which keep the loop going.
            _CYCLE_DISPATCH_VERDICT="pass"; _CYCLE_DISPATCH_STATUS="complete"
            [[ -n "${_ZB_MAP_NOT_PASSED:-}" ]] && _CYCLE_DISPATCH_VERDICT="fail"
            if [[ -n "$_mg_stop" || -n "${_ZB_MAP_UNFINISHED:-}" ]]; then
                _CYCLE_DISPATCH_VERDICT="error"; _CYCLE_DISPATCH_STATUS="failed"; fail=$(( fail + 1 ))
            fi
            _CYCLE_DISPATCH_VERDICT_RAW="$_CYCLE_DISPATCH_VERDICT"
            verdict="$_CYCLE_DISPATCH_VERDICT"
            status="$_CYCLE_DISPATCH_STATUS"
            blob="$(jq -c --arg s "$s" --arg v "$verdict" --arg st "$status" \
                '. + {($s): {verdict:$v, status:$st}}' <<< "$blob" 2>/dev/null)" || blob="{}"
            _cycle_round_note "$s" "$verdict" "$status"
            _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "$verdict" "$status"
            _cycle_state_write_member_atomic "$state_file" "$s" "$_CYCLE_DISPATCH_STATUS" "$_CYCLE_DISPATCH_VERDICT" || true
            if [[ -n "$_mg_stop" ]]; then
                error "cycle_orchestrator: '$s': run stopped — $_mg_stop"
                _CYCLE_STOP_RUN_MEMBER="$s"; _CYCLE_STOP_RUN_REASON="$_mg_stop"
                break
            fi
            [[ -n "${_ZB_MAP_UNFINISHED:-}" ]] && warn "cycle_orchestrator: '$s': $_ZB_MAP_UNFINISHED"
            continue
        fi
        # ─── ADR-029 G3: per-stage max_turns escalation (#812) ───────────
        # If a previous iter recorded a router timeout for this stage,
        # capture the original (pre-bump) budget so escalation math stays
        # anchored. Then export ZBUILD_ROUTER_MAX_TURNS_OVERRIDE = round
        # (base * 1.5), capped at base * 2. The router's resolver checks
        # this OVERRIDE first (route.sh _route_resolve_max_turns). We
        # unset the override after dispatch so it doesn't leak to sibling
        # members of THIS iter.
        local _g3_prior_override_set=0 _g3_prior_override=""
        if [[ -n "${ZBUILD_ROUTER_MAX_TURNS_OVERRIDE+x}" ]]; then
            _g3_prior_override_set=1
            _g3_prior_override="$ZBUILD_ROUTER_MAX_TURNS_OVERRIDE"
        fi
        if [[ "${_CYCLE_TIMEOUT_RUN[$s]:-0}" -ge 1 ]] \
            && [[ -n "${_CYCLE_TURNS_BASE[$s]:-}" ]]; then
            local _g3_base="${_CYCLE_TURNS_BASE[$s]}"
            # Escalate +50% rounded, cap at 2× base. base is >0: a stage with
            # no limit (0, the resolver's default, #2458) records no base.
            local _g3_bumped=$(( _g3_base + (_g3_base / 2) ))
            local _g3_cap=$(( _g3_base * 2 ))
            [[ $_g3_bumped -gt $_g3_cap ]] && _g3_bumped=$_g3_cap
            [[ $_g3_bumped -lt 1 ]] && _g3_bumped=1
            export ZBUILD_ROUTER_MAX_TURNS_OVERRIDE="$_g3_bumped"
            eb_emit_event "cycle.member.max_turns.escalated" \
                "cycle_id=${_CYCLE_TRAP_CYCLE_ID:-unknown}" \
                "iter=$iter" "stage=$s" \
                "base=$_g3_base" "bumped=$_g3_bumped" "cap=$_g3_cap" 2>/dev/null || true
        fi

        set +e
        cycle_dispatch_stage "$s" "$iter" "$state_file"
        rc=$?
        # Restore caller's errexit if they had it on
        [[ $_had_e -eq 1 ]] && set -e

        # Restore the prior G3 override state (if any) so this stage's
        # bump doesn't bleed into the next sibling member's dispatch.
        if [[ $_g3_prior_override_set -eq 1 ]]; then
            export ZBUILD_ROUTER_MAX_TURNS_OVERRIDE="$_g3_prior_override"
        else
            unset ZBUILD_ROUTER_MAX_TURNS_OVERRIDE
        fi
        # ADR-025 (Wave 15-B #684) post-flight: a failed child with an abort
        # recorded (a signal, an unavailable model — the word, #1850) ends this
        # iteration; the runner reads the word and ends the run.
        # Copilot P1 on #693: called in an `if`, never as a bare command after
        # the `set -e` restore above, which could end the function under
        # errexit before the explicit `return` ran.
        # Wave 19-D-1 (#731/#734 Copilot review): emit dispatch.complete
        # BEFORE propagating the abort so the start+complete pairing holds.
        # The RAW verdict isn't yet read (predicate-blob update happens
        # BELOW), so report "aborted" as both verdict and status.
        if ! _zbuild_propagate_abort "$rc"; then
            _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "aborted" "aborted"
            # #1800: the leaf branch's own abort propagation. Pairs the state
            # write with the event on the same terms as the nested-cycle and
            # parallel-group propagate-outward paths.
            _cycle_state_write_member_atomic "$state_file" "$s" "aborted" "aborted" || true
            _CYCLE_ITER_OUTCOME="aborted"
            return 1
        fi
        # Wave 19-A (#717): the round's blob holds the RAW verdict, else the
        # classified one (a dispatch that publishes no raw channel); the
        # classified value stays what .stage_verdicts and stage.complete carry.
        verdict="${_CYCLE_DISPATCH_VERDICT_RAW:-${_CYCLE_DISPATCH_VERDICT:-}}"
        status="${_CYCLE_DISPATCH_STATUS:-}"
        if [[ -z "$verdict" ]]; then
            verdict="missing"
        fi
        if [[ -z "$status" ]]; then
            status="missing"
        fi
        blob="$(jq -c --arg s "$s" --arg v "$verdict" --arg st "$status" \
            --arg d "${_CYCLE_DISPATCH_DISPOSITION:-}" --arg k "${_CYCLE_DISPATCH_DATA_KIND:-}" \
            --arg r "${_CYCLE_DISPATCH_REASON:-}" \
            --argjson rp "$(jq -c 'if type == "object" then . else {} end' <<< "${_CYCLE_DISPATCH_REPORT:-{\}}" 2>/dev/null || printf '{}')" \
            '. + {($s): {verdict:$v, status:$st, disposition:$d, kind:$k, reason:$r, report:$rp}}' <<< "$blob" 2>/dev/null)" || blob="{}"
        _cycle_round_note "$s" "$verdict" "$status"
        # #2183: a member reported that it re-checked a finding and it did not
        # reproduce. Captured HERE, right after the dispatch that wrote it: the
        # reuse decision this feeds is at the NEXT iteration, by which time the
        # per-iteration cleanup has removed the file.
        # #2189: read off the member just dispatched, not a stage's file.
        local _nr_n
        _nr_n="$(jq -r '((.not_reproduced // []) | length)' <<< "${_CYCLE_DISPATCH_REPORT:-{\}}" 2>/dev/null || echo 0)"
        [[ "$_nr_n" =~ ^[0-9]+$ && "$_nr_n" -gt 0 ]] && _CYCLE_NOT_REPRODUCED=1
        # #2117: nothing changed and the previous iteration verified this exact
        # tree → reuse what passed. (A test pass is always full-suite confirmed
        # by the stage itself since #2144, so nothing here reads a run mode.)
        if [[ "${_CYCLE_DISPATCH_DATA_KIND:-}" == "empty_diff" && "$iter" -ge 2 && -n "${_CYCLE_VERIFIED_FP:-}" ]]; then
            local _fp_now; _fp_now="$(_cycle_tree_fingerprint 2>/dev/null || true)"
            if [[ -n "$_fp_now" && "$_fp_now" == "$_CYCLE_VERIFIED_FP" ]]; then
                _reuse_rest=1
            fi
        fi
        if [[ $rc -ne 0 ]]; then
            fail=$(( fail + 1 ))
        fi
        # Wave 19-D-1 (#731): leaf-dispatch complete event. Mirrors the
        # nested-cycle path above. Reports the RAW verdict (the value
        # already used in the predicate-evaluation blob), the rc the
        # dispatch returned, and the status string.
        _cycle_emit_member_dispatch_complete "$_cyc_pos" "$s" "$rc" "$verdict" "$status"
        # Persist classified verdict+status to the top-level stage maps so all
        # dispatched cycle members appear in stage_statuses / stage_verdicts.
        # Uses _CYCLE_DISPATCH_VERDICT (classified) not the raw `verdict` local.
        # Falls back to "missing" on the same terms as the predicate blob above:
        # a hook that publishes only the raw channel would otherwise write an
        # empty string here while the blob reads "missing", and the two records
        # of the same dispatch would disagree.
        _cycle_state_write_member_atomic "$state_file" "$s" \
            "${_CYCLE_DISPATCH_STATUS:-missing}" "${_CYCLE_DISPATCH_VERDICT:-missing}" || true

        # ADR-068 §3 (#2474): a member that failed on a finding only an earlier
        # member can fix ends this round; the later members do not run and the
        # loop goes round from the top. Nothing jumps backwards.
        # The report is JSON, read however it is spaced (review #2475).
        if [[ "${_CYCLE_DISPATCH_REPORT:-}" =~ \"ends_round\"[[:space:]]*:[[:space:]]*true ]]; then   # its word not read (C2)
            _CYCLE_ITER_ENDED_FOR_EARLIER=1
            _cycle_emit "cycle.member.ends_round" "iter=$iter" "stage=$s" \
                "reason=${_CYCLE_DISPATCH_REASON:-}"
            break
        fi

        # CQ-3 / ADR-013 (#863): blocking member enforcement. If the member
        # is in the ADR-013 blocking table and returned non-zero, halt the
        # cycle immediately (`failed`) so the pipeline can emit status=failed.
        # #2187: a member whose disposition halts the run stops the cycle here,
        # through the same terminal path, naming the word and the reason.
        local _halt_why=""
        _halt_why="$(_cycle_member_halt_reason 2>/dev/null)" || _halt_why=""
        # #2607 (ADR-054 §6): a member's stop leaves the runner as a leaf
        # stage's does — named and cleaned, never its raw reason.
        if [[ -n "$_halt_why" ]] && declare -F _runner_stage_stop_word_v >/dev/null 2>&1; then
            _runner_stage_stop_word_v _halt_why "$s" "${_CYCLE_DISPATCH_REASON:-}"
        fi
        if [[ -n "$_halt_why" ]] || { [[ $rc -ne 0 ]] && _cycle_member_is_blocking "$s"; }; then
            _cycle_emit "cycle.member.blocking_failure" \
                "iter=$iter" "stage=$s" "rc=$rc" "reason=${_halt_why:-blocking_member}"
            _CYCLE_LAST_TERMINATED_REASON="${_halt_why:-blocking_member_failure}"
            # ADR-068 §3 (amended 2026-10-26): a member whose result halts the
            # run stops the loops around this one too; they read it here.
            _CYCLE_LAST_MEMBER_HALT="$_halt_why"
            _CYCLE_LAST_VERDICTS_BLOB="$blob"
            _CYCLE_LAST_FAILURE_COUNT="$fail"
            [[ $_had_e -eq 1 ]] && set -e
            _CYCLE_ITER_OUTCOME="failed"
            return 1
        fi

        # ─── ADR-029 G2 abandon REMOVED (#1208); G3 escalation retained ──
        # ADR-029 G2 used to ABANDON the cycle (return 4) on the 2nd consecutive
        # router_timeout/oom member dispatch. Issue #1208 reverses that: a timeout
        # is NEVER fatal — the ONLY fatal condition is the cycle exhausting
        # max_iterations without a clean, passing convergence. So the fast-abandon
        # is gone; a timed-out attempt simply consumes an iteration and the cycle
        # retries (each attempt is cheap — the build self-yields on an empty diff).
        # We KEEP the per-member timeout counter + G3 max_turns base capture (a
        # "needs more turns" escalation is still helpful and non-fatal) and the
        # cycle.member.timeout event for forensics. NB: with #1208 Changes 1-2 a
        # build timeout now surfaces as verdict=did_not_finish (not verdict=error
        # reason=router_timeout), so for the build/test cycle this branch is
        # largely dormant; it stays intact for any member that still reports an
        # error-class router_timeout/oom so G3 escalation continues to work.
        local _g2_reason="${_CYCLE_DISPATCH_REASON:-}"
        # #2458: running out of turns is a budget running out, as a timeout is —
        # it is counted as one.
        if [[ "$verdict" == "error" ]] && \
           [[ "$_g2_reason" == "router_timeout" || "$_g2_reason" == "router_oom_kill" \
              || "$_g2_reason" == "router_out_of_turns" ]]; then
            _CYCLE_TIMEOUT_RUN["$s"]=$(( ${_CYCLE_TIMEOUT_RUN["$s"]:-0} + 1 ))
            # Sync to persist map so the incremented count survives re-entry.
            _CYCLE_TIMEOUT_RUN_PERSIST["${_CYCLE_TRAP_CYCLE_ID}:$s"]="${_CYCLE_TIMEOUT_RUN[$s]}"
            # ADR-029 G3: capture max_turns base on FIRST timeout so the
            # next iter dispatches with an escalated budget. If a per-stage
            # template override exists, use it; otherwise fall back to env;
            # otherwise the compile-time default (25). Calling the template
            # helper directly (mirrors _route_resolve_max_turns logic) so the
            # captured base is the actual budget that was just exhausted.
            # #2458: the base is the stage's real limit, from the router's own
            # resolver (template > env > plugin > none). A stage with no limit
            # (0) has none to raise and keeps none — #1805 run 41489923219 read
            # build's "no limit" as 25 and ran its next round on 37 turns.
            if [[ -z "${_CYCLE_TURNS_BASE[$s]:-}" ]]; then
                local _g3_capture=""
                _cycle_stage_max_turns_v _g3_capture "$s"
                if [[ "$_g3_capture" =~ ^[0-9]+$ && "$_g3_capture" -gt 0 ]]; then
                    _CYCLE_TURNS_BASE["$s"]="$_g3_capture"
                    _CYCLE_TURNS_BASE_PERSIST["${_CYCLE_TRAP_CYCLE_ID}:$s"]="$_g3_capture"
                fi
            fi
            eb_emit_event "cycle.member.timeout" \
                "cycle_id=${_CYCLE_TRAP_CYCLE_ID:-unknown}" \
                "iter=$iter" "stage=$s" \
                "reason=$_g2_reason" \
                "consecutive=${_CYCLE_TIMEOUT_RUN[$s]}" 2>/dev/null || true
            # #1208: NO abandon here — the timeout is non-fatal; the cycle
            # iterates (or, at exhaustion, the by-severity cascade routes the
            # outcome). Only max_iterations-without-convergence is fatal.
        else
            # Reset the per-member counter on any successful (or non-timeout)
            # dispatch — only CONSECUTIVE timeouts trigger fast-abandon.
            _CYCLE_TIMEOUT_RUN["$s"]=0
            _CYCLE_TIMEOUT_RUN_PERSIST["${_CYCLE_TRAP_CYCLE_ID}:$s"]=0
            # ADR-029 G3: also clear the captured base so a future timeout
            # re-anchors from the (possibly re-tuned) current budget.
            unset "_CYCLE_TURNS_BASE[$s]"
            unset "_CYCLE_TURNS_BASE_PERSIST[${_CYCLE_TRAP_CYCLE_ID}:$s]"
        fi
        # ADR-068 §3, §8: a named member that failed (C2) ends the run; it has had
        # its re-runs, so later members do not run and the loop does not go round.
        local _sr_var="_TPL_CYCLE_STOP_RUN_${_CYCLE_TRAP_CYCLE_ID//-/_}" _sr_st="${_CYCLE_DISPATCH_STATUS:-}"; (( rc == 0 )) || _sr_st=failed
        if [[ " ${!_sr_var:-} " == *" $s "* ]] && _cycle_failed "$_sr_st" "${_CYCLE_DISPATCH_VERDICT:-}" "$s"; then
            _CYCLE_STOP_RUN_MEMBER="$s"   # it did not break: say what it left open, or why the records failed
            [[ "$_sr_st" == complete && "${_CYCLE_DISPATCH_VERDICT:-}" != error ]] && _CYCLE_STOP_RUN_END="stage_open:$s" \
                && [[ "$_ZB_STAGE_FAILED_WHY" != "still waiting on it: "* ]] && _CYCLE_STOP_RUN_END="records_unreadable: $_ZB_STAGE_FAILED_WHY"
            break
        fi
    done
    # #2117: this tree, after every member ran, is what the next round reuses against.
    _CYCLE_VERIFIED_FP="$(_cycle_tree_fingerprint 2>/dev/null || true)"
    _CYCLE_VERIFIED_ITER="$iter"
    _CYCLE_VERIFIED_BLOB="$blob"
    unset ZBUILD_CYCLE_ITER ZBUILD_CYCLE_ID ZBUILD_STAGE_IO_SEQ_LABEL
    # ZBUILD_OUTER_ROUND is cleared by the cycle_orchestrator_run wrapper, on
    # every way out of the outer loop (#2325); each round re-sets it.
    # #566: restore caller's ZBUILD_CURRENT_STAGE — preserves prior value if
    # set, or unsets (we own the var only within this loop).
    if [[ $_prior_stage_set -eq 1 ]]; then
        export ZBUILD_CURRENT_STAGE="$_prior_stage"
    else
        unset ZBUILD_CURRENT_STAGE
    fi
    _cycle_write_round_summary "$state_file" "$iter" "$blob"
    _CYCLE_LAST_VERDICTS_BLOB="$blob"
    _CYCLE_LAST_FAILURE_COUNT="$fail"
    # #511 Pin 10 / ADR-047 §4: failure_count fidelity. The orchestrator's
    # default is the count of stages with rc!=0 (always 0..|stages|). For a
    # build/test cycle that under-reports actual progress — a test run that
    # drops from 17 failing tests to 3 looks identical (fc=1 either way),
    # masking convergence and starving the divergence detector. Scan members
    # for one declaring capabilities.detailed_failure_count; read the artifact
    # + field it specifies (no literal stage name or filename).
    local _dfc_plugins_root="${ZBUILD_PLUGINS_ROOT:-$_CYCLE_ORCH_ROOT/plugins}"
    local _dfc_ts _dfc_manifest _dfc_artifact _dfc_field
    for _dfc_ts in "${_CYCLE_STAGES[@]}"; do
        _dfc_manifest="$(manifest_graph_resolve_member "$_dfc_plugins_root" "$_dfc_ts" 2>/dev/null)" || continue
        _dfc_artifact="$(manifest_graph_capability_field "$_dfc_manifest" \
            "detailed_failure_count" "artifact" 2>/dev/null)" || continue
        _dfc_field="$(manifest_graph_capability_field "$_dfc_manifest" \
            "detailed_failure_count" "field" 2>/dev/null)" || continue
        [[ -n "$_dfc_artifact" && -n "$_dfc_field" ]] || continue
        # Defense-in-depth: the manifest-declared artifact name is interpolated
        # into a filesystem path. Reject anything but a plain filename so a
        # manifest value with '/' or '..' can never read outside artifacts/.
        [[ "$_dfc_artifact" =~ ^[A-Za-z0-9._-]+$ ]] || continue
        local _tr="$_state_dir/artifacts/$_dfc_artifact"
        if [[ -s "$_tr" ]]; then
            local _failed_n
            _failed_n="$(jq -r --arg f "$_dfc_field" '(.data[$f] // .[$f]) // 0' "$_tr" 2>/dev/null || echo 0)"
            if [[ "$_failed_n" =~ ^[0-9]+$ ]]; then
                _CYCLE_LAST_FAILURE_COUNT="$_failed_n"
            fi
        fi
        break
    done
    return 0
}

# ─── _cycle_member_halt_reason (#2187) ───────────────────────────────────────
# The member just dispatched declared a disposition whose action is to halt the
# run. Prints "<word>: <reason>" and returns 0; returns 1 otherwise. Decided from
# the WORD, never from an exit code. `unavailable`/`rate_limited` are not here:
# the dispatch boundary already ends those runs resumable.
_cycle_member_halt_reason() {
    local d="${_CYCLE_DISPATCH_DISPOSITION:-}"
    [[ -n "$d" ]] || return 1
    # A word off the list is a contract violation, read as a failing verdict
    # (verdict.sh) — not a halt decided here; the runner's announcement uses the
    # same guard (#1850 review).
    disposition_is_valid "$d" 2>/dev/null || return 1
    disposition_halts "$d" 2>/dev/null || return 1
    case "$(disposition_response "$d" 2>/dev/null)" in
        halt_misconfigured|halt_broken) ;;
        *) return 1 ;;
    esac
    printf '%s: %s' "$d" "${_CYCLE_DISPATCH_REASON:-no reason given}"
}

# ─── _cycle_handle_terminal <cycle_id> — runner-facing helper ────────────────
# The loop's reason → (a) cycle.complete event (durable, fd-event) and
# (b) operator-fd-2 exit banner via registered `cycle_exit_hook`.
# Silent-failure mitigation #8: this is the SINGLE choke point for cycle exit
# banner emission. All inline `cycle.complete` emit sites (max_iterations,
# plateau, divergence, aborted) route through here OR explicitly invoke the
# hook themselves; the runner calls it once after cycle_orchestrator_run as a
# backstop for paths the orchestrator didn't already cover (defensive — the
# event is idempotent at this layer since it carries reason; duplicate fd-2
# banners are guarded via _CYCLE_EXIT_BANNER_EMITTED).
_CYCLE_EXIT_BANNER_EMITTED=0
# cycle.complete once per loop run: the loop's own way out emits it and the
# runner's backstop call must not emit it again (#1850 review). Keyed by loop
# id, so an inner loop's event never silences its outer loop's.
declare -gA _CYCLE_COMPLETE_EMITTED=()
_cycle_handle_terminal() {
    local cycle_id="$1"
    # #1850 (ADR-054 §4): the reason every way out of the loop already set —
    # converged, max_iterations, blocked, cycle_abort, aborted, … — not a number
    # read back through a table. A way out that set none reports `error`.
    local reason="${_CYCLE_LAST_TERMINATED_REASON:-error}"
    if [[ -z "${_CYCLE_COMPLETE_EMITTED[$cycle_id]:-}" ]]; then
        eb_emit_event "cycle.complete" \
            "cycle_id=$cycle_id" "iter=${_CYCLE_LAST_ITERATIONS}" \
            "reason=$reason" 2>/dev/null || true
        _CYCLE_COMPLETE_EMITTED[$cycle_id]=1
    fi
    # Exit banner via registered hook — event emitted FIRST (durable above),
    # banner SECOND (best-effort). Idempotency guard: emit at most once per
    # cycle_orchestrator_run terminal fan-in. Reset by the next cycle
    # entry hook invocation.
    if [[ "${_CYCLE_EXIT_BANNER_EMITTED:-0}" != "1" ]]; then
        if declare -F cycle_exit_hook >/dev/null 2>&1; then
            cycle_exit_hook "$cycle_id" "$reason" \
                "${_CYCLE_LAST_ITERATIONS:-0}" "${_CYCLE_MAX_ITER:-0}" || true
        fi
        _CYCLE_EXIT_BANNER_EMITTED=1
    fi
}

# The reason a loop records for a recorded abort: a signal reads `aborted`
# (what cycle.complete always said for Ctrl-C / kill); any other word is itself
# the reason (cycle_abort, llm_unavailable, llm_rate_limited, scope_too_large).
_cycle_abort_reason_word() {
    local w; w="$(_zbuild_abort_reason)"
    case "$w" in
        ""|sigint|sigterm) printf 'aborted' ;;
        *) printf '%s' "$w" ;;
    esac
}

# ─── cycle_orchestrator_run <cycle_id> <state_dir> <state_file> ──────────────
# Returns 0 when the loop converged, else 1 (#1850, ADR-054 §4). How it ended is
# in words: _CYCLE_LAST_OUTCOME — converged | unconverged (out of rounds, the
# run may carry on, what still waits in _CYCLE_LAST_WAITS) | interrupted (it
# could not go on: config, scope) | failed (it must not go on: a member that
# stops the run, records that cannot be read) |
# aborted (an abort word is recorded, ADR-025) — and _CYCLE_LAST_TERMINATED_REASON.
# #2325: the outermost loop's round (ZBUILD_OUTER_ROUND) is cleared on EVERY way
# out, not only the normal end, so no stage after the loop sees a stale round.
# Called without `||` (bash ignores errexit inside a function called from an
# `||` or `if` list): errexit is saved, the body runs, errexit is restored. The
# body runs with `set +e` itself, so this changes nothing about how it runs.
cycle_orchestrator_run() {
    local _cor_had_e=0 _cor_rc=0
    [[ $- == *e* ]] && _cor_had_e=1
    set +e
    _CYCLE_LAST_OUTCOME=""; _CYCLE_LAST_MEMBER_HALT=""
    _cycle_orchestrator_run_body "$@"
    _cor_rc=$?
    # A way out that named no outcome is read from its rc: success converged,
    # anything else could not go on.
    if [[ -z "$_CYCLE_LAST_OUTCOME" ]]; then
        if [[ $_cor_rc -eq 0 ]]; then _CYCLE_LAST_OUTCOME="converged"
        else _CYCLE_LAST_OUTCOME="interrupted"; fi
    fi
    [[ "${_CYCLE_NEST_DEPTH:-0}" -eq 0 ]] && unset ZBUILD_OUTER_ROUND
    [[ $_cor_had_e -eq 1 ]] && set -e
    [[ "$_CYCLE_LAST_OUTCOME" == "converged" ]]
}

_cycle_orchestrator_run_body() {
    local cycle_id="$1" state_dir="$2" state_file="$3"
    # Capture caller's errexit FIRST — orchestrator runs with set +e internally
    # so a stage failure doesn't yank the rug out from a set-e-active caller.
    # Restored before every return path via the { ...; return N; } idiom.
    local _ORCH_HAD_E=0; case $- in *e*) _ORCH_HAD_E=1 ;; esac
    set +e
    if [[ -z "$cycle_id" || -z "$state_dir" || -z "$state_file" ]]; then
        error "cycle_orchestrator_run: cycle_id, state_dir, state_file required"
        _CYCLE_LAST_TERMINATED_REASON="config_invalid"; _CYCLE_LAST_OUTCOME="interrupted"
        { [[ $_ORCH_HAD_E -eq 1 ]] && set -e; return 1; }
    fi

    # ADR-029 G2/G3 cross-iteration persistence (#844): capture the outer cycle's
    # ID before overwriting so we can detect nested re-entry below.
    local _parent_cid="${_CYCLE_TRAP_CYCLE_ID:-}"
    _CYCLE_TRAP_CYCLE_ID="$cycle_id"
    _CYCLE_TRAP_ITER=0
    _CYCLE_LAST_TERMINATED_REASON=""
    _CYCLE_LAST_ITERATIONS=0
    # #2117: a reusable verification belongs to THIS cycle run only.
    _CYCLE_VERIFIED_FP=""; _CYCLE_VERIFIED_ITER=""; _CYCLE_VERIFIED_BLOB=""
    _CYCLE_NOT_REPRODUCED=0   # #2183: per-cycle, never inherited from the last one
    # #524: reset exit-banner idempotency flag for this cycle run.
    _CYCLE_EXIT_BANNER_EMITTED=0
    _CYCLE_COMPLETE_EMITTED[$cycle_id]=""
    _CYCLE_ITER_START_MS=()
    # #833: reset per-iter cycle-banner seq counters for this run.
    _CYCLE_IO_SEQ=()
    # ADR-029 G2 (#810): reset baseline — may be overwritten immediately below
    # if this is a nested re-entry (same cycle_id dispatched by outer iteration).
    _CYCLE_TIMEOUT_RUN=()
    # ADR-029 G3 (#812): per-member max_turns base. Same lifecycle.
    _CYCLE_TURNS_BASE=()
    # ADR-029 G2/G3 cross-iteration persistence (#844): nested re-entry restores
    # accumulated counters so G2/G3 thresholds carry across outer-cycle iters.
    # Top-level entry clears stale persist state to prevent cross-run bleed.
    if [[ -n "$_parent_cid" && "$_parent_cid" != "$cycle_id" ]]; then
        local _pk _pfx="${cycle_id}:"
        for _pk in "${!_CYCLE_TIMEOUT_RUN_PERSIST[@]}"; do
            [[ "$_pk" == "${_pfx}"* ]] && \
                _CYCLE_TIMEOUT_RUN["${_pk#"$_pfx"}"]="${_CYCLE_TIMEOUT_RUN_PERSIST[$_pk]}"
        done
        for _pk in "${!_CYCLE_TURNS_BASE_PERSIST[@]}"; do
            [[ "$_pk" == "${_pfx}"* ]] && \
                _CYCLE_TURNS_BASE["${_pk#"$_pfx"}"]="${_CYCLE_TURNS_BASE_PERSIST[$_pk]}"
        done
    else
        local _pk _pfx="${cycle_id}:"
        for _pk in "${!_CYCLE_TIMEOUT_RUN_PERSIST[@]}"; do
            [[ "$_pk" == "${_pfx}"* ]] && unset "_CYCLE_TIMEOUT_RUN_PERSIST[$_pk]"
        done
        for _pk in "${!_CYCLE_TURNS_BASE_PERSIST[@]}"; do
            [[ "$_pk" == "${_pfx}"* ]] && unset "_CYCLE_TURNS_BASE_PERSIST[$_pk]"
        done
    fi
    if ! _cycle_load_template "$cycle_id"; then
        _CYCLE_LAST_TERMINATED_REASON="config_invalid"; _CYCLE_LAST_OUTCOME="interrupted"
        { _CYCLE_TRAP_CYCLE_ID=''; [[ $_ORCH_HAD_E -eq 1 ]] && set -e; return 1; }
    fi

    local history_file="$state_dir/cycle-${cycle_id}-history.jsonl"
    _CYCLE_LAST_HISTORY_FILE="$history_file"
    _CYCLE_TRAP_HISTORY_FILE="$history_file"
    : > "$history_file" 2>/dev/null || true

    _cycle_state_init "$state_file" "$cycle_id" "$history_file" "$_CYCLE_MAX_ITER" || {
        error "cycle_orchestrator_run: state init failed for $cycle_id"
        _CYCLE_LAST_TERMINATED_REASON="error"; _CYCLE_LAST_OUTCOME="interrupted"
        { _CYCLE_TRAP_CYCLE_ID=''; [[ $_ORCH_HAD_E -eq 1 ]] && set -e; return 1; }
    }

    # ADR-006 §3.6 / #1805 (SPEC-7): on resume (_ZBUILD_RESUME_ACTIVE=true),
    # read the persisted current_iter so the cycle restarts the interrupted
    # iteration. Consume the flag immediately so nested cycles and subsequent
    # re-entries always start at 1. On a fresh run or nested-loop re-entry,
    # always start at 1 so inner cycles reset correctly on each outer iteration.
    # _is_resume tracks whether THIS cycle entry is a resume (for DSCMBR-1 guard
    # below); it is NOT cleared by the flag consumption so the first-iter guard
    # can use it even after _ZBUILD_RESUME_ACTIVE=false is consumed.
    local _start_iter
    local _is_resume=false
    if [[ "${_ZBUILD_RESUME_ACTIVE:-false}" == "true" ]]; then
        _is_resume=true
        local _persisted_iter
        # Use jq --arg to pass cycle_id safely (matches the write path's --arg id,
        # so dots or other special chars in cycle_id resolve to the same key).
        _persisted_iter="$(jq -r --arg id "$cycle_id" \
            '.cycle_iterations[$id].current_iter // 0' \
            "$state_file" 2>/dev/null || echo 0)"
        [[ "$_persisted_iter" =~ ^[0-9]+$ ]] || _persisted_iter=0
        # Consume the flag: nested cycles and subsequent re-entries start at 1.
        _ZBUILD_RESUME_ACTIVE=false
        # Start at the persisted iter (re-run the interrupted iteration); fall
        # back to 1 when no iteration has been recorded yet.
        _start_iter=$(( _persisted_iter > 0 ? _persisted_iter : 1 ))
        # Red-team guard: a corrupt persisted iter > _CYCLE_MAX_ITER would cause
        # the loop to execute zero times and fall through to unconverged. Cap so
        # resume always runs at least one iteration (#1805).
        (( _CYCLE_MAX_ITER > 0 && _start_iter > _CYCLE_MAX_ITER )) \
            && _start_iter=$_CYCLE_MAX_ITER
    else
        _start_iter=1
    fi
    # DSFSTG-1 (#1805): --from-stage names this cycle — its round 1 (a
    # --from-stage run never restores a round) starts with its first member,
    # which emits stage.start. A separate flag, so _is_resume stays false: the
    # DSCMBR-1 skip guard must not run for from-stage. Consumed here, so later
    # rounds and other cycles are not affected.
    local _from_stage_cycle_start=false
    if [[ -n "${_ZBUILD_FROM_STAGE_TARGET:-}" && "$_ZBUILD_FROM_STAGE_TARGET" == "$cycle_id" ]]; then
        _from_stage_cycle_start=true
        export _ZBUILD_FROM_STAGE_TARGET=""
    fi

    _cycle_install_traps

    eb_emit_event "cycle.start" \
        "cycle_id=$cycle_id" "iter=$_start_iter" \
        "max=$_CYCLE_MAX_ITER" \
        "stages=${_CYCLE_STAGES[*]}" 2>/dev/null || true

    # Audit C1 (ADR-077): the loop's leaf stages, what its records may wait on.
    local -a _lw_leaves=(); _tpl_flow_leaves_v _lw_leaves "$cycle_id"
    (( ${#_lw_leaves[@]} )) || _lw_leaves=("${_CYCLE_STAGES[@]}")
    _CYCLE_LAST_WAITS=""

    local iter
    for (( iter=_start_iter; iter <= _CYCLE_MAX_ITER; iter++ )); do
        _CYCLE_TRAP_ITER="$iter"
        _CYCLE_LAST_ITERATIONS="$iter"

        # #682: 2 blank lines BEFORE each iter separator (inter-iter gap),
        # except before the very first iter where 1 blank is enough — the
        # divider function already prints its own leading `\n`, so emit ONE
        # extra blank here for iter>=2 (giving the operator a clear visual
        # break between iters distinct from within-iter stage gaps).
        if [[ "$iter" -ge 2 ]]; then
            printf '\n' >&2 2>/dev/null || true
        fi
        # #524 iter-begin hook — operator-visible iter divider. Runner registers
        # `cycle_iter_begin_hook` to call _render_cycle_iter_divider. Best-effort
        # (never aborts cycle on hook failure). Records wall clock for elapsed.
        if declare -F cycle_iter_begin_hook >/dev/null 2>&1; then
            # Don't redirect stderr here — the hook's renderer writes to fd 2
            # by design (operator chrome). Helper-internal redirects already
            # handle broken-fd tolerance. `|| true` keeps a hook failure from
            # aborting the cycle.
            cycle_iter_begin_hook "$cycle_id" "$iter" "$_CYCLE_MAX_ITER" || true
        fi

        # #833: cycle INPUT banner — digest of feedback edges consumed this
        # iter. Build the digest into a var FIRST (command-sub in a var is
        # fine — it's pure), then call stage_io_begin DIRECTLY so its
        # assoc-array seq-reservation side effects persist (we read the
        # reserved seq from _STAGE_IO_LAST_SEQ, the capture_stage_io idiom).
        # kind=cycle forces dests=stdout-only (fd-2) inside stage_io_begin.
        if declare -F stage_io_begin >/dev/null 2>&1; then
            local _cycle_in_digest
            _cycle_in_digest="$(_cycle_render_feedback_digest "$iter" "$state_dir")"
            # Suppress ONLY stdout: stage_io_begin prints the reserved seq on
            # fd 1 (read here from _STAGE_IO_LAST_SEQ), which must NOT leak into
            # the runner stream. Do NOT redirect fd 2 — the banner writes to
            # ${ZBUILD_STAGE_IO_FD:-2}, and a `2>&1` here would swallow it into
            # /dev/null in production (ZBUILD_STAGE_IO_FD unset → fd 2),
            # defeating the entire operator-visible banner (#833 / PR #1039).
            stage_io_begin --kind cycle --stage "$cycle_id" --seq-label "$iter" \
                --input "$_cycle_in_digest" >/dev/null || true
            _CYCLE_IO_SEQ[$iter]="${_STAGE_IO_LAST_SEQ:-}"
        fi

        # ADR-025 (Wave 15-B #684) pre-flight: check the sentinel before
        # starting each new cycle iteration so a SIGINT between iterations
        # is honored at the iter boundary (not buried until the next stage
        # boundary inside _cycle_iter_dispatch).
        if ! _zbuild_check_abort; then
            _CYCLE_LAST_TERMINATED_REASON="$(_cycle_abort_reason_word)"; _CYCLE_LAST_OUTCOME="aborted"
            _cycle_clear_traps
            { _CYCLE_TRAP_CYCLE_ID=''; [[ $_ORCH_HAD_E -eq 1 ]] && set -e; return 1; }
        fi

        # Persist current_iter=N before dispatch so an interruption mid-iter leaves
        # the state recording the interrupted iteration number, not the last completed
        # one. The end-of-iter write (_cycle_state_write_iter_atomic) also updates
        # current_iter; this start write is what makes the resume formula correct for
        # a run interrupted before the first iter completes (#1805, correctness).
        _cycle_state_write_iter_start "$state_file" "$cycle_id" "$iter" \
            || warn "cycle-orchestrator: failed to write iter-start state for cycle=$cycle_id iter=$iter (a resume may start at the wrong iteration)"

        # Dispatch the cycle's stages in order.
        # DSCMBR-1 (#1805): signal resume_first_iter for the first resumed iteration
        # so _cycle_iter_dispatch skips members already complete in persisted state.
        # Use _is_resume (not _start_iter > 1) so iter=1 interruptions are also
        # covered — _start_iter can be 1 when interrupted before any iter completed.
        local _cid_resume_first_iter=false
        if [[ "$_is_resume" == "true" && "$iter" -eq "$_start_iter" ]]; then
            _cid_resume_first_iter=true
        fi
        # DSFSTG-1 (#1805): when --from-stage targets this cycle, signal the first
        # iteration to emit stage.start for its first member (no skip guard runs).
        # Consumed after first iter so subsequent iters are not affected.
        local _cid_from_stage_start=false
        if [[ "$_from_stage_cycle_start" == "true" && "$iter" -eq "$_start_iter" ]]; then
            _cid_from_stage_start=true
            _from_stage_cycle_start=false
        fi
        set +e
        _cycle_iter_dispatch "$iter" "$state_file" "$_cid_resume_first_iter" "$_cid_from_stage_start"
        local _iter_rc=$?
        [[ $_ORCH_HAD_E -eq 1 ]] && set -e
        # The round stopped before every member ran (#1850: the word, not an rc).
        #   failed      — ADR-013 blocking member: the runner
        #                 emits pipeline.end status=failed. Reason already set.
        #   aborted     — ADR-025: an abort word is recorded (a signal, a
        #                 cycle_abort from a nested loop, an unavailable model).
        #                 Never collapsed into config_invalid (#1860, #2111).
        #   interrupted — a nested loop that is blocked (#2271): structural, so
        #                 going round would only repeat it. Its reason is kept.
        #   error       — anything else (no dispatch hook, …).
        if [[ $_iter_rc -ne 0 ]]; then
            case "${_CYCLE_ITER_OUTCOME:-error}" in
                failed)      _CYCLE_LAST_OUTCOME="failed" ;;
                aborted)     _CYCLE_LAST_OUTCOME="aborted"
                             [[ "${_CYCLE_LAST_TERMINATED_REASON:-}" == cycle_abort ]] \
                                 || _CYCLE_LAST_TERMINATED_REASON="$(_cycle_abort_reason_word)" ;;
                interrupted) _CYCLE_LAST_OUTCOME="interrupted"
                             _CYCLE_LAST_TERMINATED_REASON="${_CYCLE_LAST_TERMINATED_REASON:-blocked}" ;;
                *)           _CYCLE_LAST_OUTCOME="interrupted"
                             # #1208: the ADR-029 G2 abandon was removed, so this
                             # path is the only writer of the reason here.
                             _CYCLE_LAST_TERMINATED_REASON="error" ;;
            esac
            _cycle_clear_traps
            _CYCLE_TRAP_CYCLE_ID=''
            return 1
        fi
        # Re-install (defensive — _cycle_iter_dispatch re-installs inside the
        # per-stage loop but a stage might have left them cleared on the path
        # out).
        _cycle_install_traps

        local verdicts_blob="$_CYCLE_LAST_VERDICTS_BLOB"
        local failure_count="$_CYCLE_LAST_FAILURE_COUNT"
        # Audit C1 (ADR-077; decided with the user 2026-12-12): the loop ends
        # when nothing open waits on a stage in it — read from the records
        # (zb_loop_waits_v), never from a verdict or a stage's own words. The
        # history row says which: done, or waiting.
        local h_verdict="waiting" h_status="complete" converged=1 _lw_ok=1
        _CYCLE_LAST_WAITS_WHY=""
        if ! zb_loop_waits_v _CYCLE_LAST_WAITS "${ZBUILD_PLUGINS_ROOT:-$_CYCLE_ORCH_ROOT/plugins}" "$state_dir" ${_lw_leaves[@]+"${_lw_leaves[@]}"}; then
            _lw_ok=0; h_verdict="unreadable"
            _CYCLE_LAST_WAITS_WHY="${_ZB_LOOP_WAITS_WHY:-the records cannot be read}"
        else
            # A member that broke this round waits on itself: the round is not done.
            local _bk; for _bk in ${_CYCLE_ROUND_BROKE:-}; do _CYCLE_LAST_WAITS+="${_CYCLE_LAST_WAITS:+$'\n'}broke:$_bk $_bk"; done
            [[ -n "$_CYCLE_LAST_WAITS" ]] || { converged=0; h_verdict="done"; }
        fi
        # Record the history row FIRST — termination checks need durable data.
        _cycle_record_iter_outcome "$history_file" "$iter" \
            "$h_verdict" "$h_status" "$failure_count" || true
        # Decide overall status for the SINGLE atomic write (ADR-021: never
        # split state writes within an iter boundary).
        local overall_status="in_progress"
        local term_outcome=""
        if [[ -n "${_CYCLE_STOP_RUN_MEMBER:-}" ]]; then
            _CYCLE_LAST_TERMINATED_REASON="out_of_tries:$_CYCLE_STOP_RUN_MEMBER"
            # #2611 (ADR-064 §4): a member that stopped the run with its own
            # reason is named with it; only a member out of its tries is that.
            if [[ -n "${_CYCLE_STOP_RUN_REASON:-}" ]]; then
                _runner_stage_stop_word_v _CYCLE_LAST_TERMINATED_REASON "$_CYCLE_STOP_RUN_MEMBER" "$_CYCLE_STOP_RUN_REASON"
            fi
            [[ -z "${_CYCLE_STOP_RUN_END:-}" ]] || _CYCLE_LAST_TERMINATED_REASON="$_CYCLE_STOP_RUN_END"   # audit C2
            overall_status="stopped_on_fail"; term_outcome="failed"
            _cycle_emit "cycle.run.stopped_on_fail" "iter=$iter" \
                "stage=$_CYCLE_STOP_RUN_MEMBER" "reason=member_failed" 2>/dev/null || true
        elif [[ "$_lw_ok" -eq 0 ]]; then
            # The records cannot be read: never taken as nothing waiting.
            _CYCLE_LAST_TERMINATED_REASON="records_unreadable: $_CYCLE_LAST_WAITS_WHY"
            overall_status="records_unreadable"; term_outcome="failed"
        elif [[ "$converged" -eq 0 ]]; then
            _CYCLE_LAST_TERMINATED_REASON="converged"
            overall_status="complete"; term_outcome="converged"
        elif _cycle_check_max_iterations "$iter" "$_CYCLE_MAX_ITER"; then
            # Out of rounds with something still waiting: unconverged, naming
            # what waits (_CYCLE_LAST_WAITS); on_max is honoured by the runner.
            # #2640: the last round ended on a member one it requires held back.
            if [[ -n "${_CYCLE_ITER_NOT_RUN:-}" ]]; then
                _CYCLE_LAST_TERMINATED_REASON="not_run:${_CYCLE_ITER_NOT_RUN}"
                overall_status="max_iterations"; term_outcome="failed"
            else
                _CYCLE_LAST_TERMINATED_REASON="max_iterations"
                overall_status="max_iterations"; term_outcome="unconverged"
            fi
        fi
        # Single atomic state write per iter boundary.
        _cycle_state_write_iter_atomic "$state_file" "$cycle_id" "$iter" \
            "$h_verdict" "$h_status" "$failure_count" "$overall_status" || true

        # #1243/#1254: multi-axis health — code-change PROGRESS (this iter's
        # applied diff) combined with the DEFECT count into a single durable
        # SCORE. #1254 finished the rename: the misleading single-axis `velocity`
        # attribute is gone (no consumer read it); `progress`/`score` are the
        # multi-axis fields and the human-readable OUTPUT banner below shows the
        # calculation.
        local _ci_files _ci_add _ci_del
        read -r _ci_files _ci_add _ci_del <<< "$(_cycle_read_progress "$verdicts_blob")"
        local _ci_progress=$(( _ci_add + _ci_del ))
        local _ci_score=$(( _ci_progress - failure_count ))
        eb_emit_event "cycle.iteration.complete" \
            "cycle_id=$cycle_id" "iter=$iter" "verdict=$h_verdict" \
            "failure_count=$failure_count" \
            "progress=$_ci_progress" \
            "score=$_ci_score" 2>/dev/null || true

        # #524 iter-complete hook — operator-visible iter trailer. Event emit
        # is durable above; the hook is best-effort (silent-failure mitigation
        # #1: event FIRST, banner SECOND). Runner registers this to call
        # _render_cycle_iter_complete with verdict / score / fc / elapsed.
        if declare -F cycle_iter_complete_hook >/dev/null 2>&1; then
            cycle_iter_complete_hook "$cycle_id" "$iter" "$h_verdict" \
                "$_ci_score" "$failure_count" || true
        fi

        # #833: cycle OUTPUT banner — termination-predicate eval + health score.
        # Event-FIRST (cycle.iteration.complete above), banner-SECOND ordering
        # is preserved. Pairs with the INPUT banner via _CYCLE_IO_SEQ[$iter].
        # kind=cycle keeps it fd-2 / stdout-only.
        if [[ -n "${_CYCLE_IO_SEQ[$iter]:-}" ]] && declare -F stage_io_end >/dev/null 2>&1; then
            local _cycle_out_body
            # #1243/#1241: plumb state_dir so the banner can compute the
            # multi-axis health score (artifacts/build-summary.json) and name
            # the failing gate(s).
            _cycle_out_body="$(_cycle_render_predicate_result "$iter" "$state_dir")"
            # Suppress stdout only (stage_io_end prints nothing useful on fd 1);
            # do NOT redirect fd 2 — a `2>&1` here would swallow the OUTPUT
            # banner into /dev/null in production (#833 / PR #1039).
            stage_io_end --stage "$cycle_id" --kind cycle --seq "${_CYCLE_IO_SEQ[$iter]}" \
                --output "$_cycle_out_body" >/dev/null || true
        fi

        if [[ -n "$term_outcome" ]]; then
            # #524 Pin 8: route ALL terminal paths through
            # _cycle_handle_terminal — single fan-in for cycle.complete
            # event + operator exit banner. The blocked diagnostic (cycle.blocked)
            # stays inline since it carries termination-specific evidence the
            # central helper doesn't know about.
            # `unconverged` means only out of rounds with something still
            # waiting (reason max_iterations, the waits in _CYCLE_LAST_WAITS).
            _cycle_handle_terminal "$cycle_id" "$state_file"
            _cycle_clear_traps
            # The wrapper returns 0 or 1 from the outcome; a test here would trip
            # the errexit just restored.
            _CYCLE_LAST_OUTCOME="$term_outcome"
            { _CYCLE_TRAP_CYCLE_ID=''; [[ $_ORCH_HAD_E -eq 1 ]] && set -e; return 0; }
        fi

        # Not terminating — wire feedback for next iter.
        if ! _cycle_apply_feedback "$(( iter + 1 ))" "$state_dir"; then
            # An infrastructure failure, not an abort: no abort word exists, so
            # the reason is `error` (#1850 review — it said `aborted`).
            _CYCLE_LAST_TERMINATED_REASON="error"
            _cycle_state_write_iter_atomic "$state_file" "$cycle_id" "$iter" \
                "$h_verdict" "$h_status" "$failure_count" "aborted" || true
            # #524 Pin 8: route through central helper (emits cycle.complete
            # + exit banner) with reason=error.
            _cycle_handle_terminal "$cycle_id" "$state_file"
            _cycle_clear_traps
            _CYCLE_LAST_OUTCOME="interrupted"
            { _CYCLE_TRAP_CYCLE_ID=''; [[ $_ORCH_HAD_E -eq 1 ]] && set -e; return 1; }
        fi
    done

    # Loop fell through without hitting max_iterations in the body — defensive
    _CYCLE_LAST_TERMINATED_REASON="max_iterations"; _CYCLE_LAST_OUTCOME="unconverged"
    _cycle_clear_traps
    { _CYCLE_TRAP_CYCLE_ID=''; [[ $_ORCH_HAD_E -eq 1 ]] && set -e; return 1; }
}
