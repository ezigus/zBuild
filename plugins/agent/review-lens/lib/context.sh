#!/usr/bin/env bash
# plugins/agent/review-lens/lib/context.sh — what the change was for, as a lens
# is shown it: the issue, the requirements, the design's decisions (#2269, #1654).
# Split from plugin.sh (#2571: under 500 lines); its callers are there.
#
# Sourced library: inherits the caller's pipefail/errexit; do not set them here.

[[ -n "${_ZBUILD_REVIEW_LENS_CONTEXT_LOADED:-}" ]] && return 0
_ZBUILD_REVIEW_LENS_CONTEXT_LOADED=1
# zbuild_engine_tmpdir_v: where an oversized section is written with no scratch.
# shellcheck source=../../../../scripts/lib/helpers.sh
declare -F zbuild_engine_tmpdir_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/helpers.sh"

# _rl_context — what the change was for: the issue, its SPECs, the design's
# decisions, each whole and sanitised like the evidence (_rl_context_section_v).
# Every piece is optional; an absent one is simply left out.
# _rl_requirements_readable <design_records> — design's SPECs as a reviewer
# reads it (#2269): each requirement with what its status means (#2304,
# ADR-069), the evidence a done one names, the file that calls the new code,
# and the test files that check each one.
_rl_requirements_readable() {
    local design="$1" sid txt st kind tfs ev w blk _p
    # #2467: the block read once; each SPEC's words, status and parts from it.
    # #2678: design's records, loaded once here, so every reader below, each in
    # a subshell, finds them loaded.
    blk="$design"; zb_design_load "$design" || true
    # #2508: each SPEC's test files, found by tag, once.
    local -A _rl_files=()
    acceptance_spec_files_v _rl_files "$design"
    while IFS= read -r sid; do
        [[ -n "$sid" ]] || continue
        txt="" st=""
        _acceptance_spec_line "$blk" "$sid" && { txt="$_ACC_SPEC_TEXT"; st="$_ACC_SPEC_STATUS"; }
        case "$st" in
            no-code) kind="work that changes no behaviour" ;;
            doc)     kind="a doc change — no test checks it" ;;
            done)    kind="already done — the code already does this" ;;
            *)       kind="new behaviour" ;;
        esac
        tfs="${_rl_files[$sid]:-}"
        printf -- '- %s (%s): %s\n' "$sid" "$kind" "${txt:-<no text>}"
        local -a _rl_parts=()
        acceptance_parts_shown_v _rl_parts "$_ACC_SPEC_PARTS"
        for _p in ${_rl_parts[@]+"${_rl_parts[@]}"}; do printf '  %s: %s\n' "${_p%%$'\t'*}" "${_p#*$'\t'}"; done
        ev="$(acceptance_spec_evidence_in_block "$blk" "$sid" 2>/dev/null | tr '\n' ' ')"
        [[ -n "${ev// /}" ]] && printf -- '  shown by: %s\n' "${ev% }"
        [[ -n "${tfs// /}" ]] && printf -- '  checked by: %s\n' "${tfs% }"
    done < <(acceptance_list_spec_ids "$design" 2>/dev/null || true)
    w="$(acceptance_list_wiring "$design" 2>/dev/null | tr '\n' ' ')"
    [[ -n "${w// /}" ]] && printf -- '- The existing file that calls the new code: %s\n' "${w% }"
    return 0
}

# The most characters a section of what the change was for is shown inline
# (#2584, ADR-038): a longer one is written whole to a file of its own, for the
# lens to read. No section is ever cut.
_RL_CONTEXT_INLINE_MAX=24000

# _rl_context_section_v <var> <heading> <text> <slug> — the section, its text
# whole and sanitised; over _RL_CONTEXT_INLINE_MAX, the path of a file in the
# stage's scratch (lens-<id>-context-<slug>.md) that holds it whole, sanitised
# and redacted as the prompt is (review of #2584: the file reaches the model
# too). Empty when <text> is blank.
_rl_context_section_v() {
    local -n _rcs="$1"; local _rcs_t="$3" _rcs_d _rcs_f _rcs_raw
    _rcs=""
    [[ -n "${_rcs_t//[[:space:]]/}" ]] || return 0
    _rcs_t="$(printf '%s' "$_rcs_t" | _zbuild_sanitize_for_llm)"
    if (( ${#_rcs_t} > _RL_CONTEXT_INLINE_MAX )); then
        _rcs_d="${ZBUILD_STAGE_SCRATCH:-}"; [[ -n "$_rcs_d" ]] || zbuild_engine_tmpdir_v _rcs_d
        _rcs_f="$_rcs_d/lens-${ZBUILD_REVIEW_LENS_ID:-${lens:-lens}}-context-$4.md" _rcs_raw="$_rcs_d/.lens-context-$4.raw"
        if printf '%s\n' "$_rcs_t" > "$_rcs_raw" 2>/dev/null \
            && apply_scope_redaction "$_rcs_raw" "$_rcs_f" "" "" 0 >/dev/null 2>&1; then
            rm -f "$_rcs_raw" 2>/dev/null
            _rcs="## $2"$'\n'"It is too long to show here (${#_rcs_t} characters). Read it whole, as you need it, in the file:"$'\n'"$_rcs_f"$'\n\n'
            return 0
        fi
        rm -f "$_rcs_raw" 2>/dev/null
    fi
    _rcs="## $2"$'\n'"$_rcs_t"$'\n\n'
}

_rl_context() { local _rlo; _rl_context_v _rlo; printf '%s' "$_rlo"; }
# _rl_context_v <var> — the same into <var>, in this shell: _RL_ISSUE is set to
# the issue's words, which a question of the lens quotes (#2679).
_rl_context_v() {
    local -n _rlcv="$1"; local f out="" _txt _sec _dir="${artifact_dir:-${artifacts_dir:-${art:-}}}" _if
    # #2364: the issue text and the acceptance contract, found by what they are.
    _if="$(earlier_issue_file "$_dir" "${state_dir:-}" 2>/dev/null || true)"
    _txt=""; [[ -n "$_if" ]] && _txt="$(earlier_issue_text_in "$_if" || true)"
    _RL_ISSUE="$_txt"
    _rl_context_section_v _sec "THE ISSUE (what was asked for)" "$_txt" issue; out+="$_sec"
    f="$(earlier_acceptance_contract "$_dir" "${state_dir:-}" 2>/dev/null || true)"
    if [[ -n "$f" && -s "$f" ]] && declare -F acceptance_list_spec_ids >/dev/null 2>&1; then
        # #2269: the requirements as sentences, not the raw block's keys and tags.
        _txt="$(_rl_requirements_readable "$f")"
        _rl_context_section_v _sec "THE REQUIREMENTS (what the change had to meet)" "$_txt" requirements; out+="$_sec"
    fi
    # #1654: what the design DECIDED — so "this is odd" and "this was chosen"
    # can be told apart. Same extractor build honours, every line of it (#2584).
    if [[ -n "$f" && -s "$f" ]] && declare -F design_decisions_prose_v >/dev/null 2>&1; then
        design_decisions_prose_v _txt "$f" 0
        _rl_context_section_v _sec "THE DESIGN DECISIONS (what the design chose, and why)" "$_txt" decisions; out+="$_sec"
    fi
    # #2567 (ADR-038): the design steps build answered not needed, its check
    # accepting the reason — not undone work, unless a lens shows the reason
    # wrong. Read from build's own steps lines (.data.steps, summary.sh: each
    # `<step id>: not needed: <why>`, #2678), its kept mark aside: one jq over
    # the earlier JSON outputs, and only when one names a not-needed step.
    local -a _rl_c=() _rl_j=(); local _rl_b
    _eo_candidates_v _rl_c "$_dir" "${state_dir:-}"
    # Kept for the reply's hook: the records files a finding may be about.
    _RL_CANDS=(${_rl_c[@]+"${_rl_c[@]}"})
    for f in ${_rl_c[@]+"${_rl_c[@]}"}; do
        [[ "$f" == *.json && -s "$f" ]] || continue
        _rl_b=""; IFS= read -r -d '' _rl_b < "$f" || true
        [[ "$_rl_b" == *'"steps"'* && "$_rl_b" == *'not needed'* ]] && _rl_j+=("$f")
    done
    if [[ ${#_rl_j[@]} -gt 0 ]]; then
        _txt="$(jq -r '(.data.steps // empty) | arrays | .[] | strings
            | select(test("^[A-Z][A-Z0-9]*-[0-9]+: not needed: ")) | sub(" [(]holds[)]$"; "")' \
            "${_rl_j[@]}" 2>/dev/null | awk '!seen[$0]++')"
        _rl_context_section_v _sec "THE DESIGN STEPS BUILD FOUND NOT NEEDED (its check accepted each reason)" "$_txt" not-needed; out+="$_sec"
    fi
    # #2302's planned scope is gone: design names no files (#2508, ADR-069 §11).
    _rlcv="$out"
}
