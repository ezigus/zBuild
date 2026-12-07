#!/usr/bin/env bash
# plugins/agent/design/lib/run.sh — one design try (#2678, ADR-077: design
# keeps its design as records; ADR-068 §8: one writing call a try).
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

# _design_ask <prompt> — the writing call; its reply printed: the take's ask.
# The reply is what the call wrote to its working copy (reply_copy) when that
# holds one — saved as it went, it counts when the call is cut off — else the
# call's own answer. A call that failed with nothing saved fails.
_design_ask() {
    local _rc=0 _out="" _copy=""
    : > "$reply_copy" 2>/dev/null || true
    _out="$(route_to_model "${_DESIGN_TIER:-T2}" "$1" </dev/null)" || _rc=$?
    [[ -s "$reply_copy" ]] && { IFS= read -r -d '' _copy < "$reply_copy" || true; }
    printf '%s' "$_rc" > "$reply_copy.rc" 2>/dev/null || true
    # Answers to findings of stages that keep no records yet go to design's result (#2679).
    if [[ -n "${_copy//[[:space:]]/}" ]]; then zb_stage_judge_answers_take "$_copy" "${_DESIGN_JUDGE_IDS:-}" "$_DESIGN_JUDGE_FILE"; return 0; fi
    (( _rc == 0 )) || return "$_rc"
    zb_stage_judge_answers_take "$_out" "${_DESIGN_JUDGE_IDS:-}" "$_DESIGN_JUDGE_FILE"
}

# _design_stage_run_inner <scope_manifest> <artifact_dir> — one try.
_design_stage_run_inner() {
    local scope_manifest="$1" artifact_dir="${2:-}"
    : "$scope_manifest"   # #2508: design names no files; the argument is kept for callers
    if [[ -z "$artifact_dir" ]]; then
        error "_design_stage_run_inner: requires <scope_manifest> <artifact_dir>"
        return 1
    fi
    mkdir -p "$artifact_dir"
    local rec="$artifact_dir/design-records.json"
    local reply_copy="${ZBUILD_STAGE_SCRATCH:-$artifact_dir}/design-reply.txt"
    local repo_root="${ZBUILD_REPO_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
    local tier; tier="$(resolve_tier design "$_DESIGN_DIR")" || return 1
    _DESIGN_TIER="$tier"

    # #2306, #2678: intake's records and its result (the terms, the issue's ids).
    local _req_f="" _ir_f="" _lims="" _terms="" _issue=""
    earlier_requirements_pair_v _req_f _ir_f "$artifact_dir" "${state_dir:-}" 2>/dev/null
    _lims="$(acceptance_limits_list "$_req_f")"
    acceptance_terms_v _terms "$_ir_f"
    _issue="$(earlier_issue_text "$artifact_dir" "${state_dir:-}" 2>/dev/null || true)"
    # #2482 (ADR-069 §2): the code a done claim is checked on (ADR-072 §2).
    local _base_dir=""
    judge_base_dir_v _base_dir "$repo_root" 2>/dev/null || _base_dir=""
    local _DESIGN_BASE_DIR="$_base_dir"

    # What the writing call is shown: the issue's requirements and limits, and
    # design's own records (its parts, its open findings) with the findings
    # other stages raised for it.
    local msg="" view="" reqv=""
    if ! _design_view_v msg view "$rec" "$artifact_dir" "$_req_f"; then
        _design_write_outcome "$artifact_dir" broken "design could not read its own records ($rec)"
        return 1
    fi
    if [[ -n "$_req_f" && -s "$_req_f" ]]; then
        local _rids; _rids="$(jq -r '[.records[]? | select(.kind == "requirement" and (.state == "open" or .state == "rejudge")) | .id] | join(" ")' "$_req_f" 2>/dev/null)"
        [[ -n "$_rids" ]] && reqv="$(zb_rec_render_prompt "$(zb_rec_message engine design "$_rids" "" "$_req_f" 2>/dev/null)" "$_req_f" 2>/dev/null)"
    fi
    local _start _framing="" _judged _triage
    if [[ -s "$rec" ]]; then
        _start="Your design so far is shown under YOUR DESIGN, with the findings of your own checks. Refine it: check every part against the code as it is now and the issue's requirements as they are now, change what no longer holds, and fix what each finding names. Keep what still holds; do not start over. If a finding says a code SPEC's test already passes on the code from before this change, rewrite that SPEC so its test fails on the old code and passes after — or, if the code already does it, make it a done SPEC and name its evidence (evidence: <a file> | <one of its lines>, or an existing test file). The evidence is checked. The tests cannot be changed later in this run, so this is where it is fixed."
    else
        _start="There is no design yet. Write a first version early, saving it to the file above as you go, then improve it."
    fi
    _design_judged_rules_v _judged  # #2668 (ADR-073 §5): the check's rules, in its words
    _triage="A finding is yours only if changing the design would fix it. Leave the others — a bug in the code, a test that does not run, a lint failure — and do not investigate them; answer each: not-mine, saying which kind must change."
    local _data="" _p
    [[ -n "$_base_dir" ]] && _data+=$'\n'"### The code from before this change"$'\n'"The commit this branch started from is a copy at $_base_dir. A done SPEC is checked there: to see whether the code from before your change already does something, open the file there, not in the working copy."$'\n'
    [[ -n "$_issue" ]] && _data+=$'\n'"### The issue, in its own words"$'\n'"$_issue"$'\n'
    [[ -n "$reqv" ]] && _data+=$'\n'"### Requirements from the issue (intake's records)"$'\n'"$reqv"$'\n\n'"Every requirement above must be covered by at least one SPEC (its requirements: names it). A requirement the code already meets is covered by a done SPEC with evidence."$'\n'
    [[ -n "$_terms" ]] && _data+=$'\n'"### Terms from the issue — each means this, and only this"$'\n'"$_terms"$'\n'
    [[ -n "$_lims" ]] && _data+=$'\n'"### Limits from the issue — what this change must not do"$'\n'"$_lims"$'\n\n'"Write no SPEC for a limit, and no step that does what one forbids."$'\n'
    [[ -n "$view" ]] && _data+=$'\n'"### YOUR DESIGN, AND FINDINGS FOR YOU"$'\n'"$view"$'\n'
    local prompt_input_file="$artifact_dir/design-prompt.txt" _composed
    _p="$(_design_prompt_text)"
    if ! _composed="$(stage_prompt_compose_parts "$_p
$_data

## What you must not do
- Do not write any file other than the file above and your notes file.
  Do not change the code: the design says what changes, it does not make the
  change.")"; then
        error "_design_stage_run_inner: the prompt could not be composed — the engine's blocks are missing"
        _design_write_outcome "$artifact_dir" broken "prompt_not_composed"
        return 1
    fi
    printf '%s\n' "$_composed" > "$prompt_input_file"

    # 1. The writing call, through the one take.
    local rc=0 _DESIGN_JUDGE_IDS="" _DESIGN_JUDGE_FILE="$artifact_dir/design-judge-answers.txt"
    zb_stage_judge_ids_v _DESIGN_JUDGE_IDS "$artifact_dir"
    : > "$_DESIGN_JUDGE_FILE" 2>/dev/null || true
    _DESIGN_ISSUE="$_issue" _DESIGN_RECF="$rec"
    printf '0' > "$reply_copy.rc" 2>/dev/null || true
    zb_rec_reply_take "$rec" "$msg" "$(_design_stage_json)" _design_ask "$_composed" _design_hold > /dev/null 2> "${ZBUILD_STAGE_SCRATCH:-$artifact_dir}/design-take.err" || rc=$?
    if (( rc == 4 )); then
        (( _ZB_REC_TAKE_ASK_RC == 130 )) && { warn "_design_stage_run_inner: the model call was interrupted (SIGINT) — propagating abort"; return 130; }
        _design_no_design "$artifact_dir" "$_ZB_REC_TAKE_ASK_RC"
        return 1
    elif (( rc == 2 )); then
        _design_write_outcome "$artifact_dir" unusable "design's reply could not be used, even when asked again: ${_ZB_REC_TAKE_WHY#unusable: }"
        stage_summary_write "$artifact_dir/design-summary.md" "design" "fail" "design's reply could not be used" "- ${_ZB_REC_TAKE_WHY#unusable: }"
        emit_event "plugin.result" "outcome=unusable" "plugin=design" "reason=reply_unusable"
        return 1
    elif (( rc != 0 )); then
        _design_write_outcome "$artifact_dir" broken "design could not write its records: ${_ZB_REC_TAKE_WHY:-the write failed}"
        return 1
    fi
    local _cut="" _crc=0; IFS= read -r _crc 2>/dev/null < "$reply_copy.rc" || _crc=0
    [[ "$_crc" == 0 ]] || _cut=" — its call was cut off before it ended"

    _design_show "$rec" "$artifact_dir"

    # 2. The script check, on the records.
    _design_checks "$rec" "$repo_root" "$_req_f" "" "$_ir_f"
    local _items="" _i
    for _i in "${!_DESIGN_VIOLATIONS[@]}"; do
        _items+="${_DESIGN_VIOLATION_ABOUT[_i]:-}"$'\x1f'"$(_dck_plain "${_DESIGN_VIOLATIONS[_i]}")"$'\n'
    done
    if ! _design_findings_set "$rec" design-check "$_items"; then
        _design_write_outcome "$artifact_dir" broken "design could not write its records"
        return 1
    fi

    # 3. The validator, every try (#2550, ADR-069): a script finding never hides
    # what it would find. When it cannot judge, the script's findings still
    # stand, and the try says coverage was not checked.
    if [[ -n "$_req_f" || -n "$_lims" ]]; then
        if ! _design_validate "$rec" "$_req_f" "$_issue" "$_lims" "$_terms" "$tier" && [[ ${#_DESIGN_VIOLATIONS[@]} -gt 0 ]]; then
            _design_write_outcome "$artifact_dir" unusable "the design fails ${#_DESIGN_VIOLATIONS[@]} of its checks; coverage was not checked ($_DESIGN_VAL_OUTCOME)${_cut}"
            stage_summary_write "$artifact_dir/design-summary.md" "design" "fail" \
                "the design fails ${#_DESIGN_VIOLATIONS[@]} check(s); coverage was not checked" "The findings are design's open records; the next try is shown them."
            emit_event "plugin.result" "outcome=unusable" "plugin=design" "reason=checks_failed"
            return 1
        elif [[ -n "$_DESIGN_VAL_OUTCOME" ]]; then
            error "_design_stage_run_inner: the validator could not judge the design ($_DESIGN_VAL_OUTCOME)"
            _design_write_outcome "$artifact_dir" "$_DESIGN_VAL_OUTCOME" "coverage_check_failed${_cut}${_DESIGN_VAL_WHY:+: $_DESIGN_VAL_WHY}"
            stage_summary_write "$artifact_dir/design-summary.md" "design" "error" \
                "the check that the design covers the issue could not be run ($_DESIGN_VAL_OUTCOME)" \
                "Design's records hold this try's design, unchecked by its validator."
            emit_event "plugin.result" "outcome=$_DESIGN_VAL_OUTCOME" "plugin=design" "reason=coverage_check_failed"
            return 1
        fi
    fi

    # The result, from design's open findings.
    local _open="" _none=""
    _design_open_findings_v _open "$rec"
    # Each requirement no test could observe, with why (the validator's words).
    _none="$(jq -r '[.records[]? | select(.kind == "finding" and (.state == "open" or .state == "confirmed") and .fields.check == "validator:none") | "\(.fields.about[0] // ""): \(.text)"] | join("; ")' "$rec" 2>/dev/null)"
    if [[ -n "$_none" ]]; then
        # #2565 (ADR-073 §5): a requirement no test could observe is the issue's
        # to fix, not design's: the run stops for the issue's owner.
        _design_write_outcome "$artifact_dir" misconfigured "no test could observe the issue's requirement — fix the issue: $_none"
        stage_summary_write "$artifact_dir/design-summary.md" "design" "error" \
            "no test could observe a requirement of the issue: $_none" "The issue's owner must make the requirement something a test can observe."
        emit_event "plugin.result" "outcome=misconfigured" "plugin=design" "reason=requirement_unobservable"
        return 1
    fi
    if [[ -n "$_open" ]]; then
        local _n; _n="$(grep -c . <<< "$_open")"
        emit_event "design.checks.failed" "plugin=design" "findings=$_n"
        _design_write_outcome "$artifact_dir" unusable "the design fails $_n of its checks${_cut}"
        stage_summary_write "$artifact_dir/design-summary.md" "design" "fail" \
            "the design fails $_n check(s)" "The findings are design's open records; the next try is shown them."
        emit_event "plugin.result" "outcome=unusable" "plugin=design" "reason=checks_failed"
        return 1
    fi
    _design_write_outcome "$artifact_dir" pass "design_produced"
    _design_pass_summary_write "$artifact_dir" "$rec"
    emit_event "plugin.result" "stage=design" "plugin=design" "artifact=design-records.json"
    return 0
}
