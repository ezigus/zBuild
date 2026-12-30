#!/usr/bin/env bash
# plugins/agent/design/lib/run.sh — one design try (#2678, ADR-077: design
# keeps its design as records; ADR-067 §1: one writing call a try).
#
# 1. The writing call replies in the record reply form, through the one take
#    (zb_rec_reply_take): it makes and changes design's parts, raises its
#    questions and answers the findings other stages raised for it.
# 2. Design's script check reads the records (checks.sh); what it finds is a
#    finding of design's, closed when it no longer finds it.
# 3. When the script check finds nothing, the validator judges the records
#    (validate.sh): holds on each requirement, a finding for each problem.
# A try with an open finding of its checks is unusable: the engine runs design
# again, and the next try is shown those findings with its records.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_DESIGN_RUN_LOADED:-}" ]] && return 0
_ZBUILD_DESIGN_RUN_LOADED=1
# shellcheck source=prompt-text.sh
source "${BASH_SOURCE[0]%/*}/prompt-text.sh"
# shellcheck source=records.sh
source "${BASH_SOURCE[0]%/*}/records.sh"
# shellcheck source=validate.sh
source "${BASH_SOURCE[0]%/*}/validate.sh"


# _design_stage_run_inner <scope_manifest> <artifact_dir> — one try.
_design_stage_run_inner() {
    local scope_manifest="$1" artifact_dir="${2:-}"; _DESIGN_TAKE_NOTES=""
    : "$scope_manifest"   # #2508: design names no files; the argument is kept for callers
    if [[ -z "$artifact_dir" ]]; then
        error "_design_stage_run_inner: requires <scope_manifest> <artifact_dir>"
        return 1
    fi
    mkdir -p "$artifact_dir"
    local rec="$artifact_dir/design-output.json"
    local reply_copy="${ZBUILD_STAGE_SCRATCH:-$artifact_dir}/design-reply.txt"
    local repo_root="${ZBUILD_REPO_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
    local tier; tier="$(resolve_tier design "$_DESIGN_DIR")" || return 1
    _DESIGN_TIER="$tier"

    # #2306, #2678: intake's records (the limits), and the issue's words, which
    # a question quotes (read for the reply's check; Records shows the issue).
    local _req_f="" _ir_f="" _lims="" _issue=""
    earlier_requirements_pair_v _req_f _ir_f "$artifact_dir" "${state_dir:-}" 2>/dev/null
    _lims="$(acceptance_limits_list "$_req_f")"
    _issue="$(earlier_issue_text "$artifact_dir" "${state_dir:-}" 2>/dev/null || true)"
    # #2482 (ADR-069 §3): the code a done claim is checked on (ADR-067 §7).
    local _base_dir=""
    judge_base_dir_v _base_dir "$repo_root" 2>/dev/null || _base_dir=""
    local _DESIGN_BASE_DIR="$_base_dir"

    # What the writing call is shown: the issue's requirements and limits, and
    # design's own records (its parts, its open findings) with the findings
    # other stages raised for it.
    # shellcheck disable=SC2034  # view, reqv: read by _design_prompt_whole
    local msg="" view="" reqv=""
    # Whether there are any: Records draws them (ADR-067 §2).
    [[ -n "$_req_f" && -s "$_req_f" ]] && reqv="$(jq -r "$ZB_REQUIREMENT_JQ"'[.records[]? | select(rq_open) | .id] | join(" ")' "$_req_f" 2>/dev/null)"
    _ZB_ABOUT_WHY=""
    # It answers every open requirement and limit, each run (every part covers
    # them), and what its message owes: its own choice (ADR-067 §2).
    if ! _design_view_v msg view "$rec" "$artifact_dir" "$_req_f" "" "$reqv${_lims:+ $_lims}"; then
        _design_write_outcome "$artifact_dir" broken "the records shown could not be read: ${_ZB_ABOUT_WHY:-$rec}"
        return 1
    fi
    local prompt_input_file="$artifact_dir/design-prompt.txt" _composed _p
    _p="$(_design_prompt_whole)"
    local _owed=""; zb_msg_owed_v _owed "$msg"
    if ! _composed="$(stage_prompt_compose_parts --answers "$reqv $_lims $_owed" "$_p")"; then
        error "_design_stage_run_inner: the prompt could not be composed from the engine's blocks"
        _design_write_outcome "$artifact_dir" broken "prompt_not_composed"
        return 1
    fi
    printf '%s\n' "$_composed" > "$prompt_input_file"

    # 1. The writing call, through the one take.
    local rc=0
    _DESIGN_ISSUE="$_issue" _DESIGN_RECF="$rec"; zb_quote_where issue="$_issue"
    printf '0' > "$reply_copy.rc" 2>/dev/null || true
    # The issue's texts as they stand (hydrate's records, audit D2/D3): what a
    # question of design's is about (audit D5/F22). Read in its hook's own jq (ADR-065).
    _DESIGN_TEXTSF="$(earlier_issue_texts_file "$artifact_dir" "${state_dir:-}" 2>/dev/null)" || _DESIGN_TEXTSF=""
    local _h=""; zb_stage_hold_v _h design main || { _design_write_outcome "$artifact_dir" misconfigured "no_hold"; return 1; }   # the hold its stage file names (ADR-054 §1)
    zb_rec_call_take "$rec" "$msg" "$(_design_stage_json)" "$_h" "$_composed" "${_DESIGN_TIER:-T2}" "$reply_copy" > /dev/null 2> "${ZBUILD_STAGE_SCRATCH:-$artifact_dir}/design-take.err" || rc=$?
    # What the reader left out reaches design's result (#2887): the check's take clears these notes.
    _DESIGN_TAKE_NOTES="${_ZB_REC_TAKE_NOTES:-}"
    if (( rc == 4 )); then
        (( _ZB_REC_TAKE_ASK_RC == 130 )) && { warn "_design_stage_run_inner: the model call was interrupted (SIGINT) — propagating abort"; return 130; }
        _design_no_design "$artifact_dir" "$_ZB_REC_TAKE_ASK_RC"
        return 1
    elif (( rc == 2 )); then
        _design_write_outcome "$artifact_dir" unusable "the reply could not be used, even when asked again: ${_ZB_REC_TAKE_WHY#unusable: }"
        stage_summary_write "$artifact_dir/design-summary.md" "design" "fail" "the reply could not be used" "- ${_ZB_REC_TAKE_WHY#unusable: }"
        emit_event "plugin.result" "outcome=unusable" "plugin=design" "reason=reply_unusable"
        return 1
    elif (( rc != 0 )); then
        _design_write_outcome "$artifact_dir" broken "the plan's records could not be written: ${_ZB_REC_TAKE_WHY:-the write failed}"
        return 1
    fi
    local _cut="" _crc=0; IFS= read -r _crc 2>/dev/null < "$reply_copy.rc" || _crc=0
    [[ "$_crc" == 0 ]] || _cut=" — its call was cut off before it ended"

    _design_show "$rec" "$artifact_dir"

    # 2. The script check, on the records.
    _design_checks "$rec" "$repo_root" "$_req_f" "" "$_ir_f"
    local _items="" _i _rqs=""
    # A violation that names no part is about the requirements the design
    # must cover (audit D5/F22, decided with the user 2026-12-10: never none).
    (( ${#_DESIGN_VIOLATIONS[@]} )) && [[ -s "$_req_f" ]] \
        && _rqs="$(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ$ZB_REQUIREMENT_JQ"'[.records[]? | select(rq and .state != "removed") | .id] | join(" ")' "$_req_f" 2>/dev/null)"
    for _i in "${!_DESIGN_VIOLATIONS[@]}"; do
        _items+="${_DESIGN_VIOLATION_ABOUT[_i]:-$_rqs}"$'\x1f'"$(_dck_plain "${_DESIGN_VIOLATIONS[_i]}")"$'\n'
    done
    if ! _design_findings_set "$rec" design-part-check "$_items"; then
        _design_write_outcome "$artifact_dir" broken "the plan's records could not be written"
        return 1
    fi

    # 3. The validator, every try (#2550, ADR-069): a script finding never hides
    # what it would find. When it cannot judge, the script's findings still
    # stand, and the try says coverage was not checked.
    if [[ -n "$_req_f" || -n "$_lims" ]]; then
        if ! _design_validate "$rec" "$_req_f" "$_issue" "$_lims" "" "$tier" && [[ ${#_DESIGN_VIOLATIONS[@]} -gt 0 ]]; then
            _design_write_outcome "$artifact_dir" unusable "the plan fails ${#_DESIGN_VIOLATIONS[@]} of its checks; coverage was not checked ($_DESIGN_VAL_OUTCOME)${_cut}"
            stage_summary_write "$artifact_dir/design-summary.md" "design" "fail" \
                "the plan fails ${#_DESIGN_VIOLATIONS[@]} check(s); coverage was not checked" "The findings are the plan's open records; the next try is shown them."
            emit_event "plugin.result" "outcome=unusable" "plugin=design" "reason=checks_failed"
            return 1
        elif [[ -n "$_DESIGN_VAL_OUTCOME" ]]; then
            error "_design_stage_run_inner: the validator could not judge the design ($_DESIGN_VAL_OUTCOME)"
            _design_write_outcome "$artifact_dir" "$_DESIGN_VAL_OUTCOME" "coverage_check_failed${_cut}${_DESIGN_VAL_WHY:+: $_DESIGN_VAL_WHY}"
            stage_summary_write "$artifact_dir/design-summary.md" "design" "error" \
                "the check that the plan covers the issue could not be run ($_DESIGN_VAL_OUTCOME)" \
                "The plan's records hold this try's plan, unchecked."
            emit_event "plugin.result" "outcome=$_DESIGN_VAL_OUTCOME" "plugin=design" "reason=coverage_check_failed"
            return 1
        fi
    fi

    # The result, from design's open findings.
    local _open="" _none=""
    _design_open_findings_v _open "$rec"
    # Each requirement no test could observe, with why (the validator's words).
    _none="$(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'[.records[]? | select(rec_isfinding and rec_live and .fields.check == "validator:none") | "\(.fields.about // ""): \(.text)"] | join("; ")' "$rec" 2>/dev/null)"
    if [[ -n "$_open" ]]; then
        local _n; _n="$(grep -c . <<< "$_open")"
        emit_event "design.checks.failed" "plugin=design" "findings=$_n"
        _design_write_outcome "$artifact_dir" unusable "the plan fails $_n of its checks${_cut}"
        stage_summary_write "$artifact_dir/design-summary.md" "design" "fail" \
            "the plan fails $_n check(s)" "The findings are the plan's open records; the next try is shown them."
        emit_event "plugin.result" "outcome=unusable" "plugin=design" "reason=checks_failed"
        return 1
    fi
    if [[ -n "$_none" ]]; then
        # #2565 (ADR-069 §3), audit C3: a requirement no test could observe is the
        # issue's to fix: design's finding about it waits on intake (stops_run),
        # and the engine stops the run. Design stops nothing itself.
        _design_write_outcome "$artifact_dir" fail "no test could observe the issue's requirement — the issue must change: $_none"
        stage_summary_write "$artifact_dir/design-summary.md" "design" "fail" \
            "no test could observe a requirement of the issue: $_none" "The issue must make the requirement something a test can observe."
        emit_event "plugin.result" "outcome=fail" "plugin=design" "reason=requirement_unobservable"
        return 0
    fi
    _design_write_outcome "$artifact_dir" pass "design_produced"
    _design_pass_summary_write "$artifact_dir" "$rec"
    emit_event "plugin.result" "stage=design" "plugin=design" "artifact=design-output.json"
    return 0
}
