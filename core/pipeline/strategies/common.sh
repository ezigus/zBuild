#!/usr/bin/env bash
# core/pipeline/strategies/common.sh — shared helpers for strategy modules (issue #222)
# ADR-009 (platform-aware modularity), ADR-011 (pluggable orch backend)
# Sourced library: inherits caller's pipefail; do not add set -euo pipefail here.

[[ -n "${_ZBUILD_STRATEGY_COMMON_LOADED:-}" ]] && return 0
_ZBUILD_STRATEGY_COMMON_LOADED=1

_ZBUILD_STRATEGIES_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
_ZBUILD_ROOT="${_ZBUILD_ROOT:-$(cd "${_ZBUILD_STRATEGIES_DIR}/../../.." && pwd)}"

# ─── _strategy_validate_stage ────────────────────────────────────────────────
# Allowlist: non-empty, no path-traversal sequences, no shell metacharacters.
# exit 0: valid; exit 1: invalid (#1850, ADR-054 §4 — was 2; the warning names why).
_strategy_validate_stage() {
    local stage="$1"
    [[ -z "$stage" ]] && return 1
    # Strict allowlist — identical to platform: prevents ' injection in the
    # heredoc literal and path-traversal in scratch dir names.
    if [[ ! "$stage" =~ ^[a-zA-Z0-9_-]{1,64}$ ]]; then
        warn "strategy: invalid stage name: ${stage}" || true
        return 1
    fi
    return 0
}

# ─── _strategy_validate_platform ─────────────────────────────────────────────
# Allowlist: non-empty, ^[a-zA-Z0-9_-]{1,64}$.
# exit 0: valid; exit 1: invalid.
_strategy_validate_platform() {
    local platform="$1"
    [[ -z "$platform" ]] && return 1
    if [[ ! "$platform" =~ ^[a-zA-Z0-9_-]{1,64}$ ]]; then
        warn "strategy: invalid platform name: ${platform}" || true
        return 1
    fi
    return 0
}

# ─── _strategy_orch_scratch_dir ──────────────────────────────────────────────
# #898: resolve the orch scratch dir. Default → per-run isolation under
# ~/.zbuild/state/runs/<run_id>/orch (the orchestrator analog of #889 state
# isolation) so concurrent runs never share scratch. An explicit
# ZBUILD_ORCH_SCRATCH overrides. ZBUILD_RUN_ID is exported by the runner before
# any stage dispatch (falls back to "default" only if somehow unset).
_strategy_orch_scratch_dir() {
    if [[ -n "${ZBUILD_ORCH_SCRATCH:-}" ]]; then
        printf '%s' "$ZBUILD_ORCH_SCRATCH"
    else
        printf '%s' "${ZBUILD_STATE_ROOT:-${HOME}/.zbuild/state}/runs/${ZBUILD_RUN_ID:-default}/orch"
    fi
}

# ─── _strategy_make_work_unit ────────────────────────────────────────────────
# Creates a self-contained executable shell script that calls plugin_hook_call.
# Validates stage and platform before baking into the script body.
# Prints the path of the temp file; caller is responsible for cleanup (rm -f).
# exit 0: success; exit 1: a validation failure or the temp file could not be
# created — the warning says which (#1850: validation was exit 2).
#
# Usage: _strategy_make_work_unit <plugin_dir> <stage> <state_file> [platform] [seq_label]
#   platform   — the platform a fanout member builds for; its unit is
#                <stage>.<platform> (#1706). A map member is a stage of its own
#                (ADR-078) and runs as "generic", named by its stage.
#   seq_label  — the member's place in the run (<group cardinal>.<n>).
_strategy_make_work_unit() {
    local plugin_dir="$1" stage="$2" state_file="$3" platform="${4:-generic}" seq_label="${5:-}"

    _strategy_validate_stage "$stage"   || return 1
    _strategy_validate_platform "$platform" || return 1
    [[ -z "$plugin_dir" ]] && { warn "strategy: _strategy_make_work_unit: empty plugin_dir" || true; return 1; }
    # Baked into the work-unit script as a single-quoted literal: validated.
    if [[ -n "$seq_label" && ! "$seq_label" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
        warn "strategy: invalid seq label: ${seq_label}" || true
        return 1
    fi

    local scratch_dir; scratch_dir="$(_strategy_orch_scratch_dir)"
    mkdir -p "$scratch_dir" 2>/dev/null && chmod 700 "$scratch_dir" 2>/dev/null || {
        warn "strategy: cannot create orch scratch dir: ${scratch_dir}" || true
        return 1
    }

    local wu
    # Note: no .sh suffix — macOS mktemp does not randomize names when a suffix follows XXXXXX.
    wu="$(mktemp "${scratch_dir}/wu-XXXXXX")" || {
        warn "strategy: mktemp failed for work unit" || true
        return 1
    }

    # Bake in fully-qualified, immutable paths at construction time.
    # Values are embedded as single-quoted literals to prevent re-expansion.
    # event-bus.sh is sourced so plugin_hook_call emits events to the shared
    # ZBUILD_EVENTS_JSONL (inherited env var from runner).
    #
    # Issue #307: ZBUILD_PLATFORM carries the target project platform this work
    # unit builds for — not the host OS. ADR-001's hook-context table lists the
    # older name ZBUILD_TARGET_PLATFORM for the same value. We export both so
    # plugins can rely on either; the canonical name is ZBUILD_PLATFORM.
    # #1706 (ADR-054 §3.1): a member over platforms is named <stage>.<platform>;
    # plugin_hook_call turns it into ZBUILD_UNIT for exactly one dispatch.
    local _map_env_lines=""
    [[ "$platform" != "generic" ]] && _map_env_lines="export ZBUILD_UNIT_ELEMENT='${platform}'"
    # The member's own place in the run (<group cardinal>.<n>), so its events
    # open its own row on the status comment (ADR-064 §4).
    [[ -n "$seq_label" ]] && _map_env_lines="${_map_env_lines:+${_map_env_lines}
}export ZBUILD_STAGE_IO_SEQ_LABEL='${seq_label}'"

    cat > "$wu" <<WORKUNIT
#!/usr/bin/env bash
set -euo pipefail
source '${_ZBUILD_ROOT}/scripts/lib/helpers.sh'
source '${_ZBUILD_ROOT}/core/event-bus/event-bus.sh'
source '${_ZBUILD_ROOT}/core/plugin-registry/registry.sh'
export ZBUILD_PLATFORM='${platform}'
export ZBUILD_TARGET_PLATFORM='${platform}'
export ZBUILD_ROOT='${_ZBUILD_ROOT}'
${_map_env_lines}
plugin_hook_call '${plugin_dir}' run '${stage}' '${state_file}'
WORKUNIT

    chmod 700 "$wu"
    printf '%s\n' "$wu"
    return 0
}

# ─── _strategy_cleanup_work_units (every strategy) ─────────────────────────────
_strategy_cleanup_work_units() {
    [[ $# -eq 0 ]] && return 0
    rm -f "$@" 2>/dev/null || true
}
