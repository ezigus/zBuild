#!/usr/bin/env bash
# core/pipeline/strategies/map.sh — a map runs the stages it lists at once
# (ADR-078; was ADR-047's one plugin over a list of values). A map is a
# mechanism, not a stage: each stage it lists runs as itself, through the code
# its stage file names.
# Sourced library: inherits caller's pipefail; do not add set -euo pipefail here.

[[ -n "${_ZBUILD_STRATEGY_MAP_LOADED:-}" ]] && return 0
_ZBUILD_STRATEGY_MAP_LOADED=1

_ZBUILD_STRATEGIES_DIR_MAP="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
source "${_ZBUILD_STRATEGIES_DIR_MAP}/common.sh"

# ─── _strategy_map_resolve_max ───────────────────────────────────────────────
# Resolves the max_parallel concurrency cap for a map group.
# Input: raw max value from template (_TPL_MAP_MAX_<gid>), e.g. "4", "auto", "".
# Mirrors _parallel_resolve_max (parallel-orchestrator.sh) EXACTLY so map and
# parallel groups agree on the cap and its fail-safe:
#   - explicit positive integer  → used as-is (then capped at _PARALLEL_MAX_JOBS_CAP)
#   - "auto" / empty             → ZBUILD_PARALLEL_JOBS env override, else CPU count
#   - ANYTHING else (non-numeric typo, "0", negative) → CLAMPED TO 1 (fail-safe).
# #1312 (Copilot): an invalid template value must NOT silently remove the cap by
# falling through to CPU-count concurrency — that is the opposite of safe. Clamp to 1.
_strategy_map_resolve_max() {
    local raw="${1:-}"
    # #1312 (Copilot): reuse the parallel path's readonly cap so map and parallel
    # stay in sync if it ever changes — don't duplicate the literal. Falls back to 8
    # only when map.sh is sourced standalone (unit tests) without the parallel module.
    local cap="${_PARALLEL_MAX_JOBS_CAP:-8}"
    local max="$raw"
    # "auto" is an explicit request for the CPU-based default (map-specific alias);
    # normalise it to empty so the empty-branch resolves the default.
    [[ "$max" == "auto" ]] && max=""
    if [[ -z "$max" ]]; then
        if [[ "${ZBUILD_PARALLEL_JOBS:-}" =~ ^[1-9][0-9]*$ ]]; then
            max="$ZBUILD_PARALLEL_JOBS"
        else
            max="$( { nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null; } | head -1 )"  # sigpipe-ok: writer emits exactly one line
            [[ "$max" =~ ^[1-9][0-9]*$ ]] || max=4
        fi
    fi
    # Fail-safe clamp: any non-positive-integer (typo, "0", negative) → 1.
    [[ "$max" =~ ^[1-9][0-9]*$ ]] || max=1
    (( max > cap )) && max=$cap
    printf '%s' "$max"
}

# ─── _strategy_run_map ───────────────────────────────────────────────────────
# Usage: _strategy_run_map <pool_id> <gid> <stages> <state_file> <plugins_root> \
#                          [max_parallel] [on_member_error]
#   pool_id          — caller-supplied, already validated. Used as the base for
#                      per-batch sub-pool ids ("<base>-b<N>", truncated to fit the
#                      64-char backend limit); the caller's own pool_id is also
#                      orch_shutdown at the end.
#   gid              — the map's name in the template (not a stage)
#   stages           — newline-delimited stages it lists, each run as itself
#                      through the plugin its stage file names (ADR-078)
#   max_parallel     — concurrency cap (issue #1312): "auto"/empty = CPU-based cap;
#                      integer = explicit cap, enforced by a FIFO-pool batch loop.
#   on_member_error  — "collect" (default) or "continue" (issue #1312).
#                      continue: a failing stage does NOT fail the group (rc 0);
#                      collect: any failure is propagated (rc 1).
#
# rc 0 or 1 (ADR-054 §4); why rides _ZB_STRATEGY_OUTCOME: ok | partial | empty
# | no_plugin | unit_name_conflict | infra_failed | failed. A stage with no stage file, or one whose
# runs: names no plugin, refuses the group before any stage starts (no_plugin).

# _map_write_summary, _map_group_verdict: map-summary.sh (#2611: under 500 lines).
# shellcheck source=map-summary.sh
source "${BASH_SOURCE[0]%/*}/map-summary.sh"


# map_group_run <gid> <state_file> <plugins_root> — one map's run: each stage
# it lists dispatched at once, then the map summed up by _map_write_summary
# (_ZB_MAP_UNFINISHED, _ZB_MAP_HALTED). The runner calls it for a map in the
# top-level flow, the loop for a map among its members (#2433). rc 1, with
# _ZB_MAP_ERROR saying why, when the map could not run.
map_group_run() {
    local gid="$1" state_file="$2" plugins_root="$3" safe="${1//-/_}" v
    local elems max onerr
    _ZB_MAP_ERROR=""
    v="_TPL_MAP_ELEMENTS_${safe}"; elems="${!v:-}"
    v="_TPL_MAP_MAX_${safe}";      max="${!v:-auto}"
    v="_TPL_MAP_ON_ERR_${safe}";   onerr="${!v:-continue}"
    local pool_id="map-${gid}-$$" rc=0
    if ! orch_spawn "$pool_id"; then
        _ZB_MAP_ERROR="orch_spawn failed"; return 1
    fi
    _strategy_run_map "$pool_id" "$gid" "${elems//,/$'\n'}" "$state_file" "$plugins_root" \
        "$max" "$onerr" || rc=$?
    [[ $rc -eq 0 ]] || _ZB_MAP_ERROR="${_ZB_STRATEGY_OUTCOME:-failed}"
    return "$rc"
}


# _map_summary_raw <stage_file> — the unresolved path of the output a stage
# marks `summary: true`, or nothing.
_map_summary_raw() {
    local rec id
    declare -F manifest_graph_get_outputs >/dev/null 2>&1 || return 0
    while IFS= read -r rec; do
        id="${rec%%|*}"
        [[ -n "$id" && "$(manifest_graph_output_summary "$1" "$id")" == true ]] || continue
        printf '%s' "${rec##*|}"; return 0
    done < <(manifest_graph_get_outputs "$1" 2>/dev/null)
}

_strategy_run_map() {
    _ZB_STRATEGY_OUTCOME="failed"
    local pool_id="$1" gid="$2" stages_in="$3" state_file="$4" plugins_root="$5"
    local max_raw="${6:-}" on_member_error="${7:-collect}"
    local success_count=0 fail_count=0 stage="$gid"

    local -a elements=()
    local _elem
    while IFS= read -r _elem; do
        [[ -n "$_elem" ]] && elements+=("$_elem")
    done <<< "$stages_in"
    if [[ ${#elements[@]} -eq 0 ]]; then
        orch_shutdown "$pool_id" 2>/dev/null || true
        _ZB_STRATEGY_OUTCOME="empty"
        return 0
    fi

    # #1312: resolve the concurrency cap (mirrors ADR-039 FIFO pool).
    local max_parallel
    max_parallel="$(_strategy_map_resolve_max "$max_raw")"

    # #1706 (ADR-054 §3.1): a member is named by its stage, so a stage listed
    # twice would run twice under one name: the map is refused before any
    # member starts, and a strategy.unit_name_conflict event says why.
    local -A _unit_seen=()
    local element
    for element in "${elements[@]}"; do
        if [[ -n "${_unit_seen[$element]:-}" ]]; then
            warn "map: $gid lists $element twice — two members would both run as '$element'; refusing the map" || true
            eb_emit_event "strategy.unit_name_conflict" "stage=$gid" "unit=$element" 2>/dev/null || true
            orch_shutdown "$pool_id" 2>/dev/null || true
            _ZB_STRATEGY_OUTCOME="unit_name_conflict"
            return 1
        fi
        _unit_seen[$element]=1
    done

    # Each listed stage runs the plugin its own stage file names (ADR-078); one
    # that cannot is named, and the map does not start.
    local -a wu_list=() plugin_list=() elem_list=()
    local plugin_dir wu _u_label
    declare -F zb_stage_plugin_dir_v >/dev/null 2>&1 \
        || source "${BASH_SOURCE[0]%/*}/../../plugin-registry/manifest-index.sh"
    for element in "${elements[@]}"; do
        if ! zb_stage_plugin_dir_v plugin_dir "$element" "$plugins_root"; then
            warn "map: $gid cannot run: $_ZB_STAGE_WHY" || true
            _strategy_cleanup_work_units "${wu_list[@]+"${wu_list[@]}"}"
            orch_shutdown "$pool_id" 2>/dev/null || true
            _ZB_STRATEGY_OUTCOME="no_plugin"
            return 1
        fi
        # The map's cardinal comes from the runner (ZBUILD_SEQ_PREFIX).
        _u_label="${ZBUILD_SEQ_PREFIX:+${ZBUILD_SEQ_PREFIX}.$(( ${#wu_list[@]} + 1 ))}"
        wu="$(_strategy_make_work_unit "$plugin_dir" "$element" "$state_file" generic "$_u_label")" || {
            warn "map: failed to create work unit for stage $element" || true
            fail_count=$((fail_count + 1))
            continue
        }
        wu_list+=("$wu")
        plugin_list+=("$plugin_dir")
        elem_list+=("$element")
    done

    # #1312: FIFO-pool batch dispatch — respects max_parallel cap (ADR-039 model).
    # Dispatch up to max_parallel work units per batch; collect before advancing.
    # This enforces the concurrency cap via the orch backend's own pool machinery.
    # Each batch uses a sub-pool so collect drains only the in-flight batch.
    # on_member_error=continue: all batches run regardless of prior batch failures.
    local total_wu="${#wu_list[@]}"
    local batch_start=0 batch_seq=0
    # #2611 (ADR-063, #2517): the group waits the stage limit, the call grace
    # plugin_hook_call gives it, and a margin for that watchdog's TERM-then-KILL:
    # each member's own limits stop it first, and it records how it ended.
    local _map_wait _map_grace="${ZBUILD_CALL_GRACE_S:-300}"
    [[ "$_map_grace" =~ ^[0-9]+$ ]] || _map_grace=300
    declare -F template_stage_time_limit_v >/dev/null 2>&1 \
        || source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../../../scripts/lib" && pwd)/stage-time-limit.sh" 2>/dev/null || true
    template_stage_time_limit_v _map_wait "$stage"
    _map_wait=$(( _map_wait + _map_grace + 30 )); _ZB_MAP_WAIT_TIMED_OUT=""
    local infra_failed=false   # #1312: orch_spawn failure = infra error → fail-closed
    local -a batch_plugins=()
    # #1312 (Copilot): backends validate pool_id against ^[a-zA-Z0-9_-]{1,64}$.
    # The per-batch "-b<N>" suffix must not push the id past 64 chars, or orch_spawn
    # fails and the whole batch is silently skipped. Keep the base ≤54 chars so
    # "<base>-b<N>" always fits (reserve 10 for the largest realistic suffix, e.g.
    # "-b99999999").
    #
    # #1312 (Copilot): collision-safe truncation. Real pool_ids put their UNIQUE
    # tail last ("map-<gid>-$$", "zbuild-<stage>-$$-<ns>"), so a plain prefix
    # truncation would drop exactly the disambiguating suffix — two distinct bases
    # sharing a 54-char prefix would collide into the same sub-pool dir. Instead,
    # when over-long, keep a readable 45-char prefix + an 8-char hash of the FULL
    # pool_id (45 + 1 + 8 = 54), so distinct bases yield distinct sub-pool bases.
    local _sub_pool_base="$pool_id"
    if [[ ${#_sub_pool_base} -gt 54 ]]; then
        local _pid_hash
        _pid_hash="$(printf '%s' "$pool_id" | shasum -a 256 2>/dev/null | cut -c1-8)"
        # Fallback if shasum is unavailable: cksum (POSIX) → hex-ish digits.
        [[ -n "$_pid_hash" ]] || _pid_hash="$(printf '%s' "$pool_id" | cksum | cut -c1-8)"
        _sub_pool_base="${pool_id:0:45}-${_pid_hash}"
    fi
    while [[ $batch_start -lt $total_wu ]]; do
        batch_seq=$(( batch_seq + 1 ))
        local sub_pool_id="${_sub_pool_base}-b${batch_seq}"

        # #1312 (Copilot): orch_spawn failure is an INFRASTRUCTURE failure, NOT a
        # member failure — silently skipping a batch's work units (and possibly
        # still returning 0 under on_member_error=continue) hides real breakage.
        # Fail closed: stop dispatching and propagate a non-zero rc regardless of
        # on_member_error.
        if ! orch_spawn "$sub_pool_id" 2>/dev/null; then
            warn "map: orch_spawn failed for sub-pool ${sub_pool_id} (infra failure — aborting)" || true
            infra_failed=true
            break
        fi

        batch_plugins=()
        # #1312 (Copilot): advance batch_start to the next UNPROCESSED index (i),
        # NOT by a fixed max_parallel stride. When orch_dispatch fails, batch_dispatched
        # does not increment, so the inner loop consumes more than max_parallel indices;
        # a fixed stride would then re-process or skip units. `batch_start=i` after the
        # loop guarantees every unit is dispatched exactly once.
        local batch_dispatched=0 i
        for (( i = batch_start; i < total_wu && batch_dispatched < max_parallel; i++ )); do
            wu="${wu_list[$i]}"
            orch_dispatch "$sub_pool_id" "$wu" >/dev/null || {
                warn "map: orch_dispatch failed for work unit at index $i" || true
                fail_count=$(( fail_count + 1 ))
                continue
            }
            batch_dispatched=$(( batch_dispatched + 1 ))
            batch_plugins+=("${plugin_list[$i]}")
        done
        batch_start=$i

        if [[ $batch_dispatched -gt 0 ]]; then
            local collect_rc=0
            _ORCH_COLLECT_OUTCOME=""
            orch_collect "$sub_pool_id" --timeout "$_map_wait" || collect_rc=$?

            if [[ $collect_rc -eq 0 ]]; then
                success_count=$(( success_count + 1 ))
                # #1906: artifact enforcement already ran per work unit inside
                # plugin_hook_call (scan_plugin_outputs).
            elif [[ "${_ORCH_COLLECT_OUTCOME:-}" == "timed_out" ]]; then
                _ZB_MAP_WAIT_TIMED_OUT=1
                warn "map: stage '${stage}' timed out after ${_map_wait}s" || true
                fail_count=$(( fail_count + 1 ))
            elif [[ "${_ORCH_COLLECT_OUTCOME:-}" == "partial" ]]; then
                success_count=$(( success_count + 1 ))
                fail_count=$(( fail_count + 1 ))
            else
                fail_count=$(( fail_count + 1 ))
            fi
        fi

        orch_shutdown "$sub_pool_id" 2>/dev/null || true
    done

    _strategy_cleanup_work_units "${wu_list[@]+"${wu_list[@]}"}"
    _map_write_summary "$gid" "$state_file" "${#elem_list[@]}" "${elem_list[@]+"${elem_list[@]}"}"
    # Shut down the original pool_id (caller spawned it; we use sub-pools per batch
    # but the caller's pool must still be closed via orch_shutdown for contract compliance).
    orch_shutdown "$pool_id" 2>/dev/null || true

    # #1312 (Copilot): infra failure (orch_spawn) fails closed — non-zero rc, NOT
    # subject to on_member_error. rc=6 is distinct from member outcomes (0/1/2) so
    # the runner surfaces it as a real failure even under on_member_error=continue.
    if $infra_failed; then
        _ZB_STRATEGY_OUTCOME="infra_failed"
        return 1
    fi

    # #1312: on_member_error=collect (default) — propagate failure outward (group
    # fails if any element failed). runner.sh's strategy: map/map:* call sites rely
    # on this default. on_member_error=continue mirrors parallel_group_run: all
    # elements run regardless of failures; group returns 0 even on partial/all-fail.
    #
    # #1312 (Copilot): unknown on_member_error values are NOT validated — they fall
    # through to the collect branch below (the more CONSERVATIVE default). This
    # matches parallel_group_run, which also does not validate: it only special-cases
    # its recognised enum (`== "collect"`) and treats anything else as its own safe
    # default (parallel-orchestrator.sh:317). Neither path fails loud on a typo. Map
    # deliberately picks collect (not continue) as the fall-through so a typo cannot
    # accidentally make a group non-blocking — safer to over-report than to swallow
    # a failure. (parallel defaults empty→continue; map defaults empty→collect per
    # its strategy: call-site contract, but both fall through to their safe default.)
    if [[ "$on_member_error" == "continue" ]]; then
        _ZB_STRATEGY_OUTCOME="ok"
        return 0
    fi

    if   [[ $fail_count -eq 0 ]];    then _ZB_STRATEGY_OUTCOME="ok"; return 0
    elif [[ $success_count -gt 0 ]]; then _ZB_STRATEGY_OUTCOME="partial"; return 1
    else                                  _ZB_STRATEGY_OUTCOME="failed"; return 1
    fi
}
