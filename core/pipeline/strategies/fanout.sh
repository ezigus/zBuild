#!/usr/bin/env bash
# core/pipeline/strategies/fanout.sh — parallel per-platform dispatch (issue #198/#222)
# ADR-009: all platforms run concurrently; stage succeeds iff all succeed (rc=2 = partial).
# Depends on core/orch/contract.sh being sourced first by the caller (runner.sh).
# Sourced library: inherits caller's pipefail; do not add set -euo pipefail here.

[[ -n "${_ZBUILD_STRATEGY_FANOUT_LOADED:-}" ]] && return 0
_ZBUILD_STRATEGY_FANOUT_LOADED=1

_ZBUILD_STRATEGIES_DIR_FANOUT="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
source "${_ZBUILD_STRATEGIES_DIR_FANOUT}/common.sh"

# ─── _strategy_run_fanout ────────────────────────────────────────────────────
# Usage: _strategy_run_fanout <pool_id> <stage> <plugin_dirs> <state_file> <plugins_root>
#   pool_id    — caller-supplied, already validated (no orch_spawn called here)
#   stage      — stage name (e.g. "intake")
#   plugin_dirs — newline-delimited plugin folders: the one the stage file
#                names (runs:, ADR-078)
#   state_file — path to pipeline state file
#   plugins_root — path to plugins directory
#
# Dispatches one work unit per plugin×platform pair in parallel via orch_dispatch.
# Collects all results with orch_collect.
# Calls orch_shutdown and cleans up work units on both success and failure paths.
#
# Returns:
#   0 — all succeeded
#   1 — all failed (collect failure with no successes)
#   2 — partial (at least one success, at least one fail); callers treat as stage fail
#   4 — no plugin folder given
_strategy_run_fanout() {
    # #1850 (ADR-054 §4): rc is 0 or 1; WHY rides this word, which the caller
    # reads in the same shell — ok | partial | empty | no_plugin | bad_dimension
    # | infra_failed | failed.
    _ZB_STRATEGY_OUTCOME="failed"
    local pool_id="$1" stage="$2" plugin_dirs="$3" state_file="$4"
    local success_count=0 fail_count=0 any_plugin_found=false dispatch_count=0
    local -a work_units=() dispatched_plugins=()

    local platform plugin_dir wu
    while IFS= read -r plugin_dir; do
        [[ -z "$plugin_dir" ]] && continue
        for platform in "${_DETECTED_PLATFORMS[@]}"; do
            any_plugin_found=true

            wu="$(_strategy_make_work_unit "$plugin_dir" "$stage" "$state_file" "$platform")" || {
                warn "fanout: failed to create work unit for plugin=${plugin_dir##*/} platform=$platform" || true
                fail_count=$((fail_count + 1))
                continue
            }
            work_units+=("$wu")

            orch_dispatch "$pool_id" "$wu" >/dev/null || {
                warn "fanout: orch_dispatch failed for plugin=${plugin_dir##*/} platform=$platform" || true
                fail_count=$((fail_count + 1))
                continue
            }
            dispatch_count=$((dispatch_count + 1))
            dispatched_plugins+=("$plugin_dir")
        done
    done <<< "$plugin_dirs"

    if ! $any_plugin_found; then
        _strategy_cleanup_work_units "${work_units[@]+"${work_units[@]}"}"
        orch_shutdown "$pool_id" 2>/dev/null || true
        _ZB_STRATEGY_OUTCOME="no_plugin"
        return 1
    fi

    # Only collect if at least one dispatch succeeded; otherwise pool is empty
    # and orch_collect would return 0 (no results) — misreported as success.
    if [[ "$dispatch_count" -gt 0 ]]; then
        local collect_rc=0
        _ORCH_COLLECT_OUTCOME=""
        orch_collect "$pool_id" --timeout "$(template_stage_time_limit "$stage")" || collect_rc=$?

        # orch_collect: 0 = all passed; 1 otherwise, partial/timed_out named on
        # _ORCH_COLLECT_OUTCOME (#1850 — it was rc 2).
        if [[ $collect_rc -eq 0 ]]; then
            success_count=$((success_count + 1))
            # #1906: no artifact check here. Each work unit calls plugin_hook_call
            # (strategies/common.sh), so scan_plugin_outputs has already enforced
            # every declared output for every dispatched plugin.
        elif [[ "${_ORCH_COLLECT_OUTCOME:-}" == "timed_out" ]]; then
            local _fanout_limit; _fanout_limit="$(template_stage_time_limit "$stage")"
            warn "fanout: stage '${stage}' timed out after ${_fanout_limit}s" || true
            _strategy_cleanup_work_units "${work_units[@]+"${work_units[@]}"}"
            orch_shutdown "$pool_id" 2>/dev/null || true
            _ZB_STRATEGY_OUTCOME="timed_out"
            return 1
        elif [[ "${_ORCH_COLLECT_OUTCOME:-}" == "partial" ]]; then
            success_count=$((success_count + 1))
            fail_count=$((fail_count + 1))
        else
            fail_count=$((fail_count + 1))
        fi
    fi

    _strategy_cleanup_work_units "${work_units[@]+"${work_units[@]}"}"
    orch_shutdown "$pool_id" 2>/dev/null || true

    if   [[ $fail_count -eq 0 ]];    then _ZB_STRATEGY_OUTCOME="ok"; return 0
    elif [[ $success_count -gt 0 ]]; then _ZB_STRATEGY_OUTCOME="partial"; return 1
    else                                  _ZB_STRATEGY_OUTCOME="failed"; return 1
    fi
}
