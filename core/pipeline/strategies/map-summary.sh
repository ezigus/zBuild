#!/usr/bin/env bash
# core/pipeline/strategies/map-summary.sh — a map group summed up after it ran
# (#2368, #1753, #2611, ADR-069): each element's outcome, the elements that did
# not pass or halt the run, and the group's verdict. Moved from map.sh (#2611).
#
# Sourced library: no set -euo pipefail.
[[ -n "${_ZBUILD_MAP_SUMMARY_LOADED:-}" ]] && return 0
_ZBUILD_MAP_SUMMARY_LOADED=1
# A stage's file and the plugin it runs (ADR-054).
# shellcheck source=/dev/null
declare -F _inputs_stage_manifest_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../plugin-registry/manifest-index.sh"

# _map_write_summary <gid> <state_file> <n> <stage…>
# #2368: the engine sums up a map — every stage it lists, its outcome and its
# one-line reason, read from the stage's own primary result (its stage file's
# outputs, ADR-054) — into artifacts/<gid>-summary.md, and tells later stages whether any element
# did not finish (_ZB_MAP_UNFINISHED; audit C2: one that judged fail finished). Fail-open: a diagnostic never fails the group.
# Its first line says whether every element finished — a pass or a fail is a
# finish; anything else (timed_out, an error, no result) is not — and
# _ZB_MAP_UNFINISHED keeps that line, naming each, for the run's stop message
# (#1753), and _ZB_MAP_HALTED each whose result halts the run (#2611,
# ADR-054 §5: rate_limited, unavailable, misconfigured, broken), with its reason.
# A member the group's wait stopped (_ZB_MAP_WAIT_TIMED_OUT), or the stage's own
# limit (its marker), and that recorded only a signal or nothing, is timed_out.
# Each member's row on the status comment is closed with its own outcome and
# what it reported (map.member.dispatch.complete under its seq), and the run's
# log has one line for it.
_map_write_summary() {
    local stage="$1" state_file="$2" n="$3"; shift 3
    local -a elems=("${@:1:$n}")
    local state_dir art i raw res line body="" outcome reason sum _sf
    local -a unfinished=() halted=() failed=()
    local _resp _tl_hit=0
    _ZB_MAP_UNFINISHED=""; _ZB_MAP_HALTED=""; _ZB_MAP_FAILED=""
    declare -F disposition_response_v >/dev/null 2>&1 \
        || source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd ".." && pwd)/disposition.sh" 2>/dev/null || true
    state_dir="$(dirname "$state_file")"; art="${ZBUILD_ARTIFACT_DIR:-$state_dir/artifacts}"
    # #2611 (ADR-021): stopped by the group's wait, or by the element's own limit.
    [[ -n "${_ZB_MAP_WAIT_TIMED_OUT:-}" ]] && _tl_hit=1
    declare -F stage_time_limit_marker_path_v >/dev/null 2>&1 \
        || source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../../../scripts/lib" && pwd)/stage-time-limit.sh" 2>/dev/null || true
    local _el_tl _el_mk
    declare -F _registry_output_path_rows >/dev/null 2>&1 \
        || source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../../plugin-registry" && pwd)/output-paths.sh" 2>/dev/null || true
    declare -F manifest_graph_get_outputs >/dev/null 2>&1 \
        || source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../../../scripts/lib" && pwd)/manifest-graph.sh" 2>/dev/null || true
    for (( i = 0; i < n; i++ )); do
        # Captured whole, then read here (no early-exiting reader on a pipe: CLAUDE.md).
        _sf=""; _inputs_stage_manifest_v _sf "${elems[$i]}" 2>/dev/null || true
        local _rows="" _rp _rpr; [[ -n "$_sf" ]] && { _rows="$(_registry_output_path_rows "$_sf" 2>/dev/null)" || true; }
        raw=""
        while IFS=$'\t' read -r _rp _rpr _; do [[ "$_rpr" == true ]] && { raw="$_rp"; break; }; done <<< "$_rows"
        res=""; [[ -n "$raw" ]] && _registry_resolve_output_path_v res "$raw" "$state_dir" "$art"
        outcome="missing"; reason=""
        if [[ -n "$res" && -s "$res" ]]; then
            outcome="$(jq -r '.outcome // "missing"' "$res" 2>/dev/null || echo missing)"
            reason="$(jq -r '(.reason // "") | gsub("[\r\n]+"; " ")' "$res" 2>/dev/null || true)"
            # Its setup fields reach the run's stage reports, as a loop member's
            # do (engine-stage-reports SPEC-8); only a result naming them costs a jq.
            local _rtxt=""; IFS= read -r -d '' _rtxt < "$res" || true
            if [[ "$_rtxt" == *'"owned_files"'* || "$_rtxt" == *'"wiring_files"'* ]] \
                && declare -F _runner_record_report >/dev/null && declare -F _verdict_report_from_file >/dev/null; then
                _runner_record_report "$state_dir" "${elems[$i]}" "$(_verdict_report_from_file "$res")"
            fi
        fi
        _el_tl=0
        stage_time_limit_marker_path_v _el_mk "$state_file" "${elems[$i]}"
        [[ -f "$_el_mk" ]] && _el_tl=1
        if (( _tl_hit || _el_tl )) && [[ "$outcome" == interrupted || "$outcome" == missing ]]; then
            if (( _el_tl )); then reason="its stage time limit stopped it${reason:+ ($reason)}"
            else reason="the group's wait for its members ran out${reason:+ ($reason)}"; fi
            outcome=timed_out
        fi
        disposition_response_v _resp "$outcome" 2>/dev/null || _resp=""
        [[ "$_resp" == halt_* ]] && halted+=("${elems[$i]} (${outcome})${reason:+: $reason}")
        [[ "$outcome" == pass || "$outcome" == fail ]] || unfinished+=("${elems[$i]} (${outcome})")
        line="- ${elems[$i]}: $outcome${reason:+ — $reason}"
        body+="$line"$'\n'
        # One line per member on the run's log, in the status row's words
        # (audit C4): finished, failed by the one rule when something open waits
        # on it (audit C5 of D-2), or its own word and why (ADR-021 §1).
        local _ml
        if [[ "$outcome" == pass || "$outcome" == fail ]]; then
            _ml="✓ ${elems[$i]} — finished"
            declare -F zb_stage_failed >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../loop-waits.sh" 2>/dev/null || true
            if declare -F zb_stage_failed >/dev/null 2>&1 \
                && zb_stage_failed "${ZBUILD_PLUGINS_ROOT:-${BASH_SOURCE[0]%/*}/../../../plugins}" "$state_dir" complete "$outcome" "${elems[$i]}"; then
                _ml="✗ ${elems[$i]} — failed — $_ZB_STAGE_FAILED_WHY"; failed+=("${elems[$i]}")
            fi
        else _ml="✗ ${elems[$i]} — $outcome${reason:+: $reason}"; fi
        printf '%s\n' "$_ml" >&"${ZBUILD_STAGE_IO_FD:-2}" || true
        if [[ -n "${ZBUILD_SEQ_PREFIX:-}" ]]; then
            sum=""; [[ -n "$_sf" ]] && _registry_resolve_output_path_v sum "$(_map_summary_raw "$_sf")" "$state_dir" "$art"
            ZBUILD_STAGE_IO_SEQ_LABEL="${ZBUILD_SEQ_PREFIX}.$(( i + 1 ))" \
                eb_emit_event "map.member.dispatch.complete" "group=$stage" \
                "member=${elems[$i]}" "verdict=$outcome" "reason=$reason" \
                "summary_path=$sum" "result_path=$res" 2>/dev/null || true
        fi
    done
    local noun="stages" head
    if [[ ${#unfinished[@]} -gt 0 ]]; then
        local u list=""
        for u in "${unfinished[@]}"; do list+="${list:+, }$u"; done
        head="${#unfinished[@]} of $n $noun did not finish: $list"
        _ZB_MAP_UNFINISHED="$head"
    else
        head="all $n $noun finished"
    fi
    _ZB_MAP_FAILED="${failed[*]}"
    if [[ ${#halted[@]} -gt 0 ]]; then
        local hl="" p; for p in "${halted[@]}"; do hl+="${hl:+; }$p"; done
        _ZB_MAP_HALTED="$hl"
    fi
    mkdir -p "$art" 2>/dev/null || true
    printf '## %s\n\n%s\n\n%s' "$stage" "$head" "$body" > "$art/${stage//[^A-Za-z0-9_.-]/_}-summary.md" 2>/dev/null || true
    return 0
}

# _map_group_verdict — the group's word on its complete event, after
# _map_write_summary: incomplete when a member did not finish, failed when one
# failed by the one rule its log line uses (ADR-021 §3: something open waits
# on it), else pass. A member's own pass or fail is never read (audit C2).
_map_group_verdict() {
    if [[ -n "${_ZB_MAP_UNFINISHED:-}" ]]; then printf 'incomplete'
    elif [[ -n "${_ZB_MAP_FAILED:-}" ]]; then printf 'failed'
    else printf 'pass'; fi
}
