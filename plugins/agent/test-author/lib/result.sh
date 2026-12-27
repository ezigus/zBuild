#!/usr/bin/env bash
# plugins/agent/test-author/lib/result.sh — test-author's result and summary:
# the test files it owns, each one's hash, and what it did about its findings
# (ADR-054 §5, #2189, #2186). Split from plugin.sh (#2571: under 500 lines);
# its callers are there.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_TEST_AUTHOR_RESULT_LOADED:-}" ]] && return 0
_ZBUILD_TEST_AUTHOR_RESULT_LOADED=1

# _ta_write_result <dir> <outcome> <reason> <n_specs>
# ADR-054 §5 (#2366): one outcome from the engine's list — `pass` when the
# author finished, otherwise how it stopped. A router timeout is not a poor
# authoring pass, it is no authoring pass at all.
# _ta_spec_files_v <assoc-var> <design> <repo> — acceptance_spec_files_v's map
# (each SPEC's test files), found once a try for that contract and repo and
# kept: the records write and the result both read it (#2677, performance).
_ta_spec_files_v() {
    local -n _tsf="$1"; local _k="$2|$3" _i
    if [[ "${_TA_SPEC_KEY:-}" != "$_k" ]]; then
        declare -gA _TA_SPEC_MAP=(); acceptance_spec_files_v _TA_SPEC_MAP "$2" "$3"; _TA_SPEC_KEY="$_k"
    fi
    _tsf=(); for _i in "${!_TA_SPEC_MAP[@]}"; do _tsf[$_i]="${_TA_SPEC_MAP[$_i]}"; done
}

_ta_write_result() {
    local dir="$1" o="$2" r="$3" n="${4:-0}" ends="${5:-}" note="${6:-}"
    # Work that could not be committed is lost: no outcome stands over it.
    [[ -z "${_TA_COMMIT_ERR:-}" ]] || { o=broken; r="$_TA_COMMIT_ERR"; ends=""; _TA_COMMIT_ERR=""; }
    # What its take left out, its quote not there, said with the outcome (F14).
    [[ -z "${_TA_TAKE_NOTES:-}" ]] || r+="; notes: ${_TA_TAKE_NOTES//$'\n'/; }"
    mkdir -p "$dir" 2>/dev/null || true
    # #2189: the author REPORTS the testfiles it owns; the engine denies every
    # other stage edits to them from this report (never from design.md by path).
    local _owned="[]" _design _repo="${ZBUILD_REPO_ROOT:-$_TA_ROOT}"
    # The contract the records write found this try, else found here.
    if [[ "${_TA_CONTRACT_DIR:-}" == "$dir" ]]; then _design="$_TA_CONTRACT"
    else _design="$(earlier_acceptance_contract "$dir" 2>/dev/null || true)"; fi
    local -A _tf_by=()
    if [[ -s "$_design" ]] && declare -F acceptance_spec_files_v >/dev/null 2>&1; then
        local _ol="" _oi _of
        _ta_spec_files_v _tf_by "$_design" "$_repo"
        for _oi in "${!_tf_by[@]}"; do for _of in ${_tf_by[$_oi]}; do _ol+="$_of"$'\n'; done; done
        _owned="$(jq -Rnc '[inputs | select(length > 0)] | unique' <<< "$_ol" 2>/dev/null || true)"
        [[ -n "$_owned" ]] || _owned="[]"
    fi
    # The author's work lands in the repo, not in this file — so the result
    # carries each testfile's content hash as it stands now. An attempt that
    # wrote changes this artifact; one that wrote nothing leaves it identical,
    # which is what the engine's per-attempt progress check compares (#2186).
    local _tfh="{}" _tf _h _tfn=0 _tfl=""
    if [[ "$_owned" != "[]" ]]; then
        local _tf_pairs=""
        while IFS= read -r _tf; do
            [[ -n "$_tf" && -f "$_repo/$_tf" ]] || continue
            _h="$(git hash-object "$_repo/$_tf" 2>/dev/null || true)"
            [[ -n "$_h" ]] && _tf_pairs+="$_tf"$'\t'"$_h"$'\n' && _tfn=$(( _tfn + 1 )) && _tfl+="${_tfl:+, }$_tf"
        done < <(jq -r '.[]' <<< "$_owned" 2>/dev/null)
        _tfh="$(jq -Rnc '[inputs | select(length > 0) | split("\t") | {(.[0]): .[1]}] | add // {}' <<< "$_tf_pairs" 2>/dev/null || true)"
        [[ -n "$_tfh" ]] || _tfh="{}"
    fi
    # Its reason says the whole and this try: the test files that hold its
    # assertions, and how many of them this try changed (ADR-069 §4).
    # Put in by cutting around the token, never as a replacement: a file name
    # holding & stays as it is on every bash (5.2 reads & there as the match).
    local _tfw="$_tfn test file(s) hold its assertions${_tfl:+ ($_tfl)}, ${_TA_CHANGED:-0} changed this try"
    [[ "$r" != *@files@* ]] || r="${r%%@files@*}$_tfw${r#*@files@}"
    local _data
    # #2678: its answers are its records (reply.sh), not its result.
    _data="$(jq -nc --argjson n "${n:-0}" --argjson o "${_owned:-[]}" --argjson t "$_tfh" --arg e "$ends" \
        '{specs_covered: $n, owned_files: $o, testfiles: $t}
         + (if $e == "ends_round" then {ends_round: true} else {} end)')"
    if ! stage_result_write "$dir/test-author-output.json" "$o" "$r" "$_data"; then
        _ta_emit "test_author.result.write_failed" "dir=$dir"
    fi
    # The test files and what each covers, for the stages after this one: build
    # starts from them instead of running them to find them (#1801 run 40390919951).
    local _tf_lines="" _tf_ids=""
    if [[ -s "$_design" ]] && declare -F acceptance_list_spec_ids >/dev/null 2>&1; then
        local -A _tf_specs=()
        local -a _tf_order=()
        local _sid _f
        while IFS= read -r _sid; do
            [[ -n "$_sid" ]] || continue
            _tf_ids+="${_tf_ids:+, }$_sid"
            for _f in ${_tf_by[$_sid]:-}; do
                [[ -n "${_tf_specs[$_f]+x}" ]] || _tf_order+=("$_f")
                _tf_specs[$_f]+="${_tf_specs[$_f]:+, }$_sid"
            done
        done < <(acceptance_list_spec_ids "$_design" 2>/dev/null || true)
        for _f in ${_tf_order[@]+"${_tf_order[@]}"}; do _tf_lines+=$'\n'"- ${_f} — ${_tf_specs[$_f]}"; done
    fi
    # #2476 (ADR-064 §3): a passing try's line names the SPECs it wrote tests
    # for; one that did not pass says why (its findings reach the row).
    local _sum_body="" _sum_head="$r"
    [[ "$o" == pass && -n "$_tf_ids" ]] && _sum_head="tests for ${_tf_ids}"
    # #2640: what a cut-off try kept, for its row and the next try.
    [[ -n "$note" ]] && _sum_head+=" — $note"
    if [[ -n "$_tf_lines" ]]; then
        _sum_body="- the test files, and the requirements each covers:${_tf_lines}"
        _sum_body+=$'\n'"- Each [code] requirement's test must fail on the code from before this change, and pass with the change."
    fi
    stage_summary_write "$dir/test-author-summary.md" "test-author" "$o" "$_sum_head" "$_sum_body"
}
