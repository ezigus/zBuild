#!/usr/bin/env bash
# scripts/lib/llm-agent.sh — what a model stage shares around its call (ADR-028,
# superseded by ADR-077 for the reply): the router rc classifier and the CLI
# fail-fast counter. A model replies in plain lines, read into its stage's
# records (record-reply.sh); there is no JSON envelope to render or parse
# (#2681).

if [[ "${_ZBUILD_LLM_AGENT_LOADED:-}" == "1" ]]; then
    return 0
fi
_ZBUILD_LLM_AGENT_LOADED=1

# Source the rc classifier from PR #788 (idempotent).
_LLM_AGENT_LIB_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
# shellcheck source=./router-rc-classify.sh
source "$_LLM_AGENT_LIB_DIR/router-rc-classify.sh"
# shellcheck source=./abort-propagation.sh
source "$_LLM_AGENT_LIB_DIR/abort-propagation.sh"
# shellcheck source=./helpers.sh
[[ -z "${_ZBUILD_HELPERS_LOADED:-}" ]] && source "$_LLM_AGENT_LIB_DIR/helpers.sh"

# ─── _llm_router_classify ───────────────────────────────────────────────────
# Thin re-export of _router_rc_classify from PR #788 for naming consistency
# with the rest of the framework.
_llm_router_classify() {
    _router_rc_classify "$@"
}

# ─── CLI failure fast-fail (#1024, ADR-028 amendment) ───────────────────────
# File-based counter so consecutive failures accumulate across Pattern 1 plugin
# subshell invocations within the same pipeline run. Counter file lives under
# ${ZBUILD_STATE_DIR}/.llm_cli_fail_count; absent = 0.
#
# Threshold: ZBUILD_LLM_FAIL_THRESHOLD (default 2, matching ADR-029 G2).
# rc=9 is the new pipeline-abort class for llm_unavailable.

_zbuild_cli_fail_counter_path() {
    local _dir="${ZBUILD_STATE_DIR:-}"
    if [[ -n "$_dir" ]]; then
        printf '%s/.llm_cli_fail_count' "$_dir"
    else
        # No state dir: use a per-PID path so parallel test runs don't collide.
        printf '%s/.zbuild_llm_cli_fail_%s' "${TMPDIR:-/tmp}" "$$"
    fi
}

_zbuild_record_cli_fail() {
    local _path; _path="$(_zbuild_cli_fail_counter_path)"
    local _prev=0
    if [[ -f "$_path" ]]; then
        local _raw; _raw="$(cat "$_path" 2>/dev/null || true)"
        [[ "$_raw" =~ ^[0-9]+$ ]] && _prev="$_raw"
    fi
    local _next=$(( _prev + 1 ))
    printf '%s' "$_next" > "$_path" 2>/dev/null || true
    emit_event "llm.cli_fail" \
        "count=$_next" \
        "run_id=${ZBUILD_RUN_ID:-}" 2>/dev/null || true
    return 0
}

_zbuild_reset_cli_fail() {
    local _path; _path="$(_zbuild_cli_fail_counter_path)"
    rm -f "$_path" 2>/dev/null || true
    return 0
}

# _llm_check_cli_fail_abort — returns 1 when the consecutive CLI failure count
# has reached ZBUILD_LLM_FAIL_THRESHOLD (default 2); returns 0 otherwise.
# On abort it records the word llm_unavailable (ADR-025; #1850 — it was rc 9),
# emits pipeline.llm_unavailable and prints a clear terminal message to stderr.
# The runner ends the run on the recorded word.
_llm_check_cli_fail_abort() {
    local _threshold="${ZBUILD_LLM_FAIL_THRESHOLD:-2}"
    local _path; _path="$(_zbuild_cli_fail_counter_path)"
    local _count=0
    if [[ -f "$_path" ]]; then
        local _raw; _raw="$(cat "$_path" 2>/dev/null || true)"
        [[ "$_raw" =~ ^[0-9]+$ ]] && _count="$_raw"
    fi
    if [[ "$_count" -ge "$_threshold" ]]; then
        local _run_id="${ZBUILD_RUN_ID:-unknown}"
        # Emit only the llm_unavailable signal here. The runner is the single
        # authoritative source of pipeline.aborted reason=llm_unavailable when it
        # reads the recorded word (core/pipeline/runner.sh) — emitting it here too would
        # produce duplicate abort events for one run (Copilot review on #1024).
        emit_event "pipeline.llm_unavailable" \
            "reason=llm_unavailable" \
            "count=$_count" \
            "threshold=$_threshold" \
            "run_id=$_run_id" 2>/dev/null || true
        printf '✗ Pipeline aborted: the model CLI failed %s consecutive times (run_id=%s). Check your claude CLI installation and API key.\n' \
            "$_count" "$_run_id" >&2
        _zbuild_abort llm_unavailable
        return 1
    fi
    return 0
}
