#!/usr/bin/env bash
# core/pipeline/strategies/sequential.sh — serialized per-platform dispatch (issue #200/#222)
# ADR-009: platforms run one at a time; always halts on the first collect failure.
# Depends on core/orch/contract.sh being sourced first by the caller (runner.sh).
# Sourced library: inherits caller's pipefail; do not add set -euo pipefail here.

[[ -n "${_ZBUILD_STRATEGY_SEQUENTIAL_LOADED:-}" ]] && return 0
_ZBUILD_STRATEGY_SEQUENTIAL_LOADED=1

_ZBUILD_STRATEGIES_DIR_SEQ="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
source "${_ZBUILD_STRATEGIES_DIR_SEQ}/common.sh"

# ─── _strategy_run_sequential ────────────────────────────────────────────────
# Usage: _strategy_run_sequential <pool_id> <stage> <plugin_dirs> <state_file> <plugins_root>
#   pool_id    — caller-supplied, already validated
#   stage      — stage name
#   plugin_dirs — newline-delimited plugin folders: the one the stage file
#                names (runs:, ADR-078)
#   state_file — path to pipeline state file
#   plugins_root — path to plugins directory
#
# Dispatches one work unit at a time via orch_dispatch + orch_collect.
# Halts on first failure (does not continue to next platform/role).
# Always calls orch_shutdown on exit (success or failure).
# Artifact enforcement happens per work unit inside plugin_hook_call (#1906).
#
# Returns:
#   0 — all succeeded
#   1 — any collect/dispatch failure
#   4 — no plugin folder given
_strategy_run_sequential() {
    # #1850 (ADR-054 §4): rc is 0 or 1; WHY rides this word, which the caller
    # reads in the same shell — ok | partial | empty | no_plugin | bad_dimension
    # | infra_failed | failed.
    _ZB_STRATEGY_OUTCOME="failed"
    local pool_id="$1" stage="$2" plugin_dirs="$3" state_file="$4"
    local any_plugin_found=false

    local platform plugin_dir wu prc
    while IFS= read -r plugin_dir; do
        [[ -z "$plugin_dir" ]] && continue
        for platform in "${_DETECTED_PLATFORMS[@]}"; do
            any_plugin_found=true

            wu="$(_strategy_make_work_unit "$plugin_dir" "$stage" "$state_file" "$platform")" || {
                warn "sequential: failed to create work unit for plugin=${plugin_dir##*/} platform=$platform" || true
                orch_shutdown "$pool_id" 2>/dev/null || true
                return 1
            }

            orch_dispatch "$pool_id" "$wu" >/dev/null || {
                warn "sequential: orch_dispatch failed for plugin=${plugin_dir##*/} platform=$platform" || true
                rm -f "$wu" 2>/dev/null || true
                orch_shutdown "$pool_id" 2>/dev/null || true
                return 1
            }

            prc=0
            orch_collect "$pool_id" --timeout "$(template_stage_time_limit "$stage")" || prc=$?
            rm -f "$wu" 2>/dev/null || true

            if [[ $prc -ne 0 ]]; then
                if [[ "${_ORCH_COLLECT_OUTCOME:-}" == "timed_out" ]]; then
                    local _seq_limit; _seq_limit="$(template_stage_time_limit "$stage")"
                    warn "sequential: stage '${stage}' timed out after ${_seq_limit}s" || true
                    orch_shutdown "$pool_id" 2>/dev/null || true
                    _ZB_STRATEGY_OUTCOME="timed_out"
                else
                    warn "sequential: stage=$stage plugin=${plugin_dir##*/} platform=$platform failed (rc=$prc)" || true
                    orch_shutdown "$pool_id" 2>/dev/null || true
                fi
                return 1
            fi

        done
    done <<< "$plugin_dirs"

    orch_shutdown "$pool_id" 2>/dev/null || true
    $any_plugin_found || { _ZB_STRATEGY_OUTCOME="no_plugin"; return 1; }
    _ZB_STRATEGY_OUTCOME="ok"
    return 0
}
