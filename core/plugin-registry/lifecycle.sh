#!/usr/bin/env bash
# ╔═══════════════════════════════════════════════════════════════════════════╗
# ║  plugin-registry — lifecycle hook dispatch + fail-closed output scanner    ║
# ╚═══════════════════════════════════════════════════════════════════════════╝
#
# Split from registry.sh (#364). Owns the runtime dispatch path:
# `plugin_hook_call` (sources plugin.sh in an isolated subshell, applies
# pre-source tamper checks, calls the hook function, then verifies declared
# outputs) and `scan_plugin_outputs` (ADR-001 fail-closed artifact-presence
# scanner). Depends on yaml_get / verify_plugin_for_source from the other two
# split modules — sourced together via the registry.sh facade.
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZBUILD_REGISTRY_LIFECYCLE_LOADED:-}" ]] && return 0
_ZBUILD_REGISTRY_LIFECYCLE_LOADED=1
# A stage's file and the plugin it runs (ADR-078).
# shellcheck source=/dev/null
declare -F _inputs_stage_manifest_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/manifest-index.sh"

# #1809 (ADR-058 C9): declared-output path resolution is shared with
# core/pipeline/write-boundary.sh so the artifact scanner and the write-boundary
# classifier can never disagree about where a declared output lives.
# shellcheck source=output-paths.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/output-paths.sh"
# shellcheck source=write-ownership.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/write-ownership.sh"
# shellcheck source=attempt-archive.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/attempt-archive.sh"
# shellcheck source=../../scripts/lib/stage-dispatch-mark.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/scripts/lib/stage-dispatch-mark.sh"
# shellcheck source=../../scripts/lib/stage-summary.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/scripts/lib/stage-summary.sh"
# shellcheck source=../../scripts/lib/stage-time-limit.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/scripts/lib/stage-time-limit.sh"
# shellcheck source=../../scripts/lib/stage-retry.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/scripts/lib/stage-retry.sh"

# shellcheck source=./output-format.sh
source "${BASH_SOURCE[0]%/*}/output-format.sh"

# ─── scan_plugin_outputs — fail-closed artifact-presence scanner (#288) ─────
# ADR-001 §Fail-closed scanner contract:
#   "If a plugin declares an output but no artifact exists at outputs[].path
#    after run completes with exit 0, the engine emits a synthetic blocking
#    finding."
# #1906 retired provides.artifact_type, which the original wording keyed on;
# outputs[].required is the single declaration the scan now honours.
#
# Arguments:
#   $1 — plugin_dir
#   $2 — state_file (so $state_dir / $artifacts_dir can substitute into paths)
#
# Returns:
#   0 if all declared outputs are present (or no outputs declared).
#   1 if any declared output is missing — and emits one
#      `plugin.artifact.missing` event per missing path.
#
# Path-template substitution (Phase 0.5): supports ${state_dir} and
# ${artifact_dir} / ${artifacts_dir}. Any other ${VAR} resolves from the work
# unit's exported environment (#1803). A var that is unset stays literal and
# fails the check.
scan_plugin_outputs() {
    local plugin_dir="$1"
    local state_file="${2:-}"
    local stage="${3:-}"
    # #2252: `probe` answers present-or-not with no events, findings or marker.
    local probe="${4:-}"
    local code="$plugin_dir/manifest.yaml" manifest=""
    # ADR-078: the outputs are the stage's, in its stage file; none, nothing to scan.
    _inputs_stage_manifest_v manifest "$stage" || return 0

    local plugin_id; yaml_get_v plugin_id "$code" "id" 2>/dev/null || true
    local kind; yaml_get_v kind "$code" "kind" 2>/dev/null || true
    # ADR-047 §4 capability flag: build legitimately writes a zero-byte diff.patch
    # when a turn changed no code. The exemption is deliberately narrow — it never
    # covers a `primary: true` output, so a stage cannot mask an empty verdict
    # artifact (e.g. build-summary.json) by declaring the flag in its own manifest.
    local empty_diff_ok; yaml_get_v empty_diff_ok "$code" "capabilities.empty_diff_legitimate" 2>/dev/null || true

    # Compute substitution roots from state_file.
    local state_dir="" artifact_dir=""
    if [[ -n "$state_file" ]]; then
        zb_dirname_v state_dir "$state_file"
        artifact_dir="${state_dir}/artifacts"
    fi

    # Pull outputs[].path entries from the manifest. yaml_get/yaml_get_list
    # don't model lists of objects, so grep the YAML directly. Format we
    # support (per ADR-001):
    #   outputs:
    #     - name: foo
    #       path: ${artifact_dir}/foo.json
    #       type: foo.json
    # #511 F2: respect `required: false` on outputs. Without this, the scanner
    # would flag a legitimately optional artifact as a fail-closed contract
    # violation. (test_failures_summary was the original example; ADR-055 §9
    # since made it `required: true` — a summary is published on every terminal
    # verdict, so its absence IS a violation now.)
    local paths
    paths="$(_registry_output_path_rows "$manifest")"

    local missing=0
    local raw_path raw_primary resolved _violation _event
    while IFS=$'\t' read -r raw_path raw_primary; do
        [[ -z "$raw_path" ]] && continue
        _registry_resolve_output_path_v resolved "$raw_path" "$state_dir" "$artifact_dir"

        # An absent output always violates; a zero-byte one violates unless the
        # plugin declared the empty-diff capability AND this is not its primary.
        _violation=""
        if [[ ! -e "$resolved" ]]; then
            _violation="absent"
            _event="plugin.artifact.missing"
        elif [[ ! -s "$resolved" ]] &&
             ! { [[ "$empty_diff_ok" == "true" ]] && [[ "$raw_primary" != "true" ]]; }; then
            _violation="empty"
            _event="plugin.artifact.empty"
        fi

        if [[ -n "$_violation" && "$probe" == "probe" ]]; then
            return 1
        fi
        if [[ -n "$_violation" ]]; then
            if [[ "$_violation" == "absent" ]]; then
                error "scan_plugin_outputs: plugin=$plugin_id declared output missing: $resolved (template: $raw_path)"
            else
                error "scan_plugin_outputs: plugin=$plugin_id declared output is empty (zero bytes): $resolved (template: $raw_path)"
            fi
            emit_event "$_event" \
                "plugin=$plugin_id" \
                "kind=$kind" \
                "expected_path=$resolved" \
                "template=$raw_path"
            _lc_contract_violated "${stage:-${plugin_id}}" "$plugin_id" "$resolved" "$_violation" "$state_dir"
            missing=$((missing + 1))
        fi
    done <<< "$paths"

    # Every output of a standard type meets its standard (decided with the user
    # 2026-12-07; ADR-077): one that does not is a violation like a missing one.
    if [[ "$probe" != "probe" ]]; then
        local _ofp_out="" _ofp_l _ofp_path _ofp_type
        # Records files: zb_records_guard, after every try.
        output_format_problems_v _ofp_out "$manifest" "$state_dir" "$artifact_dir" other
        while IFS=$'\t' read -r _ofp_path _ofp_type; do
            [[ -n "$_ofp_path" ]] || continue
            error "scan_plugin_outputs: plugin=$plugin_id output ${_ofp_path##*/} is not in the standard format ($_ofp_type): $_ofp_path"
            emit_event "plugin.artifact.malformed" "plugin=$plugin_id" "kind=$kind" "expected_path=$_ofp_path" "template=$_ofp_type"
            _lc_contract_violated "${stage:-${plugin_id}}" "$plugin_id" "$_ofp_path" "not_standard_format" "$state_dir"
            missing=$((missing + 1))
        done <<< "$_ofp_out"
    elif [[ $missing -eq 0 ]]; then
        local _ofp_probe=""; output_format_problems_v _ofp_probe "$manifest" "$state_dir" "$artifact_dir" other
        [[ -z "$_ofp_probe" ]] || return 1
    fi

    return $((missing > 0))
}

# zb_records_guard <plugin_dir> <state_file> <stage> — audit C3 (F32, ADR-077
# §9): after every try of a stage, whatever it exited or said, a records file
# not in the standard never reaches the saved copy. Each is replaced by its
# saved copy (none yet: moved aside, <path>.unusable) and the try's marker makes
# it unusable — run again. As write-boundary's (ADR-058 C12), the first offence
# in a run is retried; a second broke. rc 1 when one was put back.
zb_records_guard() {
    local _m="" _sd="${2%/*}" _zrg_bad="" _p _t _id="" _last=""
    [[ "${2:-}" == /* ]] && _inputs_stage_manifest_v _m "${3:-}" || return 0
    # Keyed by stage, as write-boundary's: a map member is a stage of its own (ADR-078).
    local _mk="$_sd/runtime/records-put-back.${3//[^A-Za-z0-9._-]/_}"
    [[ -e "$_mk" ]] && rm -f "$_mk"   # this try's alone
    output_format_problems_v _zrg_bad "$_m" "$_sd" "$_sd/artifacts" records
    [[ -n "$_zrg_bad" ]] || return 0
    yaml_get_v _id "$1/manifest.yaml" id 2>/dev/null || true
    while IFS=$'\t' read -r _p _t; do
        [[ -n "$_p" ]] || continue
        error "zb_records_guard: plugin=$_id output ${_p##*/} is not in the standard format ($_t): $_p"
        emit_event "plugin.artifact.malformed" "plugin=$_id" "expected_path=$_p" "template=$_t"
        _lc_records_put_back "$_p" "$_sd" "$_mk" "$_id"; _last="$_p"
    done <<< "$_zrg_bad"
    [[ -f "$_mk.offences" ]] && _lc_contract_violated "${3:-$_id}" "$_id" "$_last" not_standard_format "$_sd"
    : > "$_mk.offences"
    return 1
}

_lc_records_put_back() {
    local _p="$1" _sv="$2/saved/${1##*/}" _how="moved aside"
    rm -rf "$_p.tmp"   # never through a link left there
    if [[ -f "$_sv" && ! -L "$_sv" ]] && cp "$_sv" "$_p.tmp" 2>/dev/null; then rm -rf "$_p"; mv -f "$_p.tmp" "$_p"; _how="its saved copy put back"
    else rm -rf "$_p.unusable" "$_p.tmp"; mv -f "$_p" "$_p.unusable" 2>/dev/null || rm -rf "$_p"; fi
    mkdir -p "$2/runtime"; printf '%s: %s\n' "${_p##*/}" "$_how" >> "$3"
    emit_event "plugin.records.put_back" "plugin=$4" "path=${_p##*/}" "how=$_how"
}

# _lc_contract_violated <stage> <plugin> <path> <absent|empty|not_standard_format> <state_dir>
# ADR-001 §Fail-closed contract: emit plugin.contract.violated, write a
# synthetic blocking finding so the output stage can surface the violation, and
# the file marker runner_read_stage_disposition reads (#1809) to return broken.
_lc_contract_violated() {
    local _stage_id="$1" plugin_id="$2" resolved="$3" _violation="$4" state_dir="${5:-}" _why=artifact_missing_or_empty
    [[ "$_violation" == not_standard_format ]] && _why=not_standard_format
    emit_event "plugin.contract.violated" \
        "stage=$_stage_id" \
        "plugin=$plugin_id" \
        "expected_path=$resolved" \
        "reason=$_why"
    [[ -n "$state_dir" ]] || return 0
    mkdir -p "${state_dir}/artifacts"
    local _findings_file="${state_dir}/artifacts/${_stage_id}-${plugin_id}-contract-violated-findings.json"
    jq -n \
        --arg stage "$_stage_id" \
        --arg plugin "$plugin_id" \
        --arg path "$resolved" \
        --arg violation "$_violation" \
        '{
            schema_version: 1,
            findings: [{
                id: "artifact-contract-violated",
                title: ("Plugin contract violated: " + $plugin +
                        (if $violation == "empty"
                         then " wrote an empty (zero-byte) required output"
                         elif $violation == "not_standard_format"
                         then " wrote an output not in the standard format"
                         else " declared a required output but wrote no artifact" end)),
                severity: "blocking",
                stage: $stage,
                plugin: $plugin,
                detail: ("Expected artifact at: " + $path)
            }]
        }' > "$_findings_file" 2>/dev/null || true
    [[ -d "${state_dir}/runtime" ]] || mkdir -p "${state_dir}/runtime"
    touch "${state_dir}/runtime/artifact-contract-violated" 2>/dev/null || true
}

# ─── _lc_owned_by_others_deny <state_dir> <stage> (#2189) ────────────────────
# One absolute path per line: every file a stage OTHER than <stage> reported
# owning (artifacts/stage-reports.json). Empty when nothing is owned.
_lc_owned_by_others_deny() { local _lod; _lc_owned_by_others_deny_v _lod "$@"; [[ -z "$_lod" ]] || printf '%s\n' "$_lod"; }
# _lc_owned_by_others_deny_v <var> <state_dir> <stage> — the same lines into
# <var>, in the dispatching shell.
_lc_owned_by_others_deny_v() {
    local -n _lodo="$1"
    local rec="${2:-}/artifacts/stage-reports.json" me="${3:-}"
    _lodo=""
    [[ -s "$rec" ]] || return 0
    # Read without a fork: nothing owned (most runs) needs no jq at all.
    local _body; _body="$(<"$rec")"
    [[ "$_body" == *'"owned_files"'* ]] || return 0
    _lodo="$(jq -r --arg me "$me" --arg root "${ZBUILD_REPO_ROOT:-.}" '
        [(.owned_files // {}) | to_entries[] | select(.key != $me) | .value[] | "\($root)/\(.)"]
        | unique[]' <<< "$_body" 2>/dev/null)"
}

# This file's folder without a subshell (ADR-065), "." when it was loaded by a
# bare name: the files split from it are sourced from there.
_ZB_LC_DIR="${BASH_SOURCE[0]%/*}"; [[ "$_ZB_LC_DIR" == "${BASH_SOURCE[0]}" ]] && _ZB_LC_DIR=.
# shellcheck source=./stage-stop.sh
source "$_ZB_LC_DIR/stage-stop.sh"

# ─── plugin_hook_call ───────────────────────────────────────────────────────
# Source the plugin's plugin.sh and call a lifecycle hook by name.
# Plugin functions are isolated by sub-shell to prevent namespace pollution.
#
# #2439 (ADR-054 §6a): a flow stage's run — one with a stage name and a job
# folder — is run again while its outcome says retry and the template's
# `retry:` allows (stage_retry_next). Every dispatch arm ends here, the map
# arm's generated script included, so every stage gets the same retry. A stage
# dispatched from inside a stage runs once: the outer stage's retry covers it.
plugin_hook_call() {
    if [[ "${2:-}" != "run" || -z "${3:-}" || "${4:-}" != /* || -n "${_ZB_LC_RETRYING:-}" ]]; then
        _plugin_hook_call_once "$@"
        return
    fi
    # The mark is not exported (#2476): the stage's own shell sees it, so a stage
    # it dispatches runs once; a program it starts, such as the test suite, does not.
    local _ZB_LC_RETRYING=1
    local -x ZBUILD_STAGE_TRY=1
    local _ph_budget _ph_tries=0 _ph_rc
    stage_retry_budget_v _ph_budget "$3"
    while :; do
        # #2443: each try knows its number, so its records are its own.
        ZBUILD_STAGE_TRY=$(( _ph_tries + 1 ))
        # A try that ends before its outputs are archived leaves no record of
        # its own: an earlier try's (or stage's) must not stand for it.
        _ATTEMPT_LAST_PROGRESS=""
        _ph_rc=0; _plugin_hook_call_once "$@" || _ph_rc=$?
        _ph_tries=$(( _ph_tries + 1 ))
        stage_retry_next "$1" "$3" "$4" "$_ph_rc" "$_ph_tries" "$_ph_budget" || break
    done
    return "$_ph_rc"
}

# shellcheck source=./hook-call-once.sh
source "$_ZB_LC_DIR/hook-call-once.sh"
