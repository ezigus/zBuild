#!/usr/bin/env bash
# scripts/lib/earlier-output.sh — a stage finds earlier work by what it
# contains, never by which stage made it (#2364, ADR-055 §1, ADR-067 §8).
#
# Every stage is handed every earlier stage's latest output: the engine's index
# ($ZBUILD_STAGE_INPUTS, written at dispatch). A stage that needs one of them
# asks for it by its content — an acceptance block, a plan's work items, the
# issue text — and gets the path of the first output that has it. With no index
# (a stage run by hand), the run's artifacts and state directories are searched.
#
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

[[ -n "${_ZBUILD_EARLIER_OUTPUT_LOADED:-}" ]] && return 0
_ZBUILD_EARLIER_OUTPUT_LOADED=1

# _eo_candidates_v <array_var> [dir...] — every output in the index, or, with
# no index, every file in the given directories (the caller's own artifact and
# state directories) and the run's, in the caller's shell (#2472, ADR-065).
_eo_candidates_v() {
    local -n _eoc="$1"; shift
    _eoc=()
    if [[ -n "${ZBUILD_STAGE_INPUTS:-}" && -s "${ZBUILD_STAGE_INPUTS}" ]]; then
        # The dispatch hands the index's inputs on, a path a line: no process.
        if [[ -n "${ZBUILD_STAGE_INPUT_PATHS+x}" ]]; then
            [[ -n "$ZBUILD_STAGE_INPUT_PATHS" ]] && mapfile -t _eoc <<< "$ZBUILD_STAGE_INPUT_PATHS"
            return 0
        fi
        mapfile -t _eoc < <(jq -r '.inputs // {} | .[] | if type == "array" then .[] else . end | select(type == "string")' \
            "$ZBUILD_STAGE_INPUTS" 2>/dev/null)
        return 0
    fi
    local _eoc_d _eoc_f
    for _eoc_d in "$@" "${ZBUILD_ARTIFACT_DIR:-}" "${ZBUILD_STATE_DIR:+$ZBUILD_STATE_DIR/artifacts}" "${ZBUILD_STATE_DIR:-}"; do
        [[ -n "$_eoc_d" && -d "$_eoc_d" ]] || continue
        for _eoc_f in "$_eoc_d"/*; do [[ -f "$_eoc_f" ]] && _eoc+=("$_eoc_f"); done
    done
    return 0
}

# earlier_output_with_text <ERE> [dir...] — the first earlier output with a line
# matching <ERE>. Prints its path; rc 1 when none has. One grep for them all:
# `grep -l` names the files in the order given (#2472, ADR-065).
earlier_output_with_text() {
    local re="$1" f out; shift
    local -a _eot_all=() _eot_txt=()
    _eo_candidates_v _eot_all "$@"
    for f in ${_eot_all[@]+"${_eot_all[@]}"}; do
        [[ -n "$f" && "$f" != *.json && -f "$f" && -s "$f" ]] && _eot_txt+=("$f")
    done
    [[ ${#_eot_txt[@]} -gt 0 ]] || return 1
    out="$(grep -lE -- "$re" "${_eot_txt[@]}" 2>/dev/null)" || true
    [[ -n "$out" ]] || return 1
    printf '%s\n' "${out%%$'\n'*}"
}

# _eo_json_matches_v <var> <first|all> <jq-test> [dir...] — the earlier JSON
# outputs <jq-test> is true of, in index order, one path a line. At most two jq
# (#2569, ADR-065): one jq an output until a match made the cost follow the
# index's order, which follows the outputs' ids. The rest are read as raw lines
# and each file parsed on its own, so one that is not JSON is skipped, never the
# end of the search.
_eo_json_matches_v() {
    local -n _eojm="$1"; local mode="$2" test="$3" f; shift 3
    local -a _eojm_all=() _eojm_js=()
    local -A _eojm_seen=()
    _eojm=""
    _eo_candidates_v _eojm_all "$@"
    # Each file once: jq keys a file's lines by its name, so a file named twice
    # (a directory searched twice) would read as one file holding two documents.
    for f in ${_eojm_all[@]+"${_eojm_all[@]}"}; do
        [[ "$f" == *.json && -s "$f" && -z "${_eojm_seen[$f]:-}" ]] || continue
        _eojm_seen[$f]=1; _eojm_js+=("$f")
    done
    [[ ${#_eojm_js[@]} -gt 0 ]] || return 0
    # The first output is tried on its own, with no subshell: most often it is
    # the one asked for. The rest, if it is not, are read with one jq.
    if jq -e "$test" "${_eojm_js[0]}" >/dev/null 2>&1; then
        _eojm="${_eojm_js[0]}"
        [[ "$mode" == first ]] && return 0
    fi
    _eojm_js=("${_eojm_js[@]:1}")
    [[ ${#_eojm_js[@]} -gt 0 ]] || return 0
    if [[ ${#_eojm_js[@]} -eq 1 ]]; then
        jq -e "$test" "${_eojm_js[0]}" >/dev/null 2>&1 && _eojm+="${_eojm:+$'\n'}${_eojm_js[0]}"
        return 0
    fi
    # Written to a file and read back with a builtin: no subshell (ADR-065).
    # TMPDIR is the stage's scratch directory under a dispatch (ADR-058). The
    # file is made new, as mktemp makes one — noclobber refuses a name that is
    # there — by the shell, with no process. A file that cannot be made, or a
    # jq that fails, is no answer: each output is then read with its own jq,
    # never taken for "no match" (review on #2569).
    local - _eojm_rest="" _eojm_tmp="" _eojm_i _eojm_ok=0
    set -C
    for _eojm_i in 1 2 3; do
        _eojm_tmp="${TMPDIR:-/tmp}"; _eojm_tmp="${_eojm_tmp%/}/zbuild-eo.$BASHPID.$RANDOM$RANDOM"
        { : > "$_eojm_tmp"; } 2>/dev/null && { _eojm_ok=1; break; }
    done
    set +C
    # shellcheck disable=SC2016  # $l, $f, $j are jq's
    if (( _eojm_ok )) && jq -n -R -r --arg mode "$mode" '
        def hit: try ('"$test"') catch false;
        (reduce inputs as $l ({o: [], t: {}}; input_filename as $f
            | if .t[$f] == null then .o += [$f] | .t[$f] = $l else .t[$f] += "\n" + $l end)) as $s
        | [$s.o[] as $f | ($s.t[$f] | try fromjson catch null) as $j
           | select($j != null) | select($j | hit) | $f]
        | if $mode == "first" then .[:1] else . end | .[]' "${_eojm_js[@]}" >| "$_eojm_tmp" 2>/dev/null; then
        [[ -s "$_eojm_tmp" ]] && { IFS= read -r -d '' _eojm_rest < "$_eojm_tmp" || true; }
    else
        _eojm_rest=""
        for f in "${_eojm_js[@]}"; do
            jq -e "$test" "$f" >/dev/null 2>&1 || continue
            _eojm_rest+="$f"$'\n'
            [[ "$mode" == first ]] && break
        done
    fi
    (( _eojm_ok )) && rm -f "$_eojm_tmp"
    _eojm_rest="${_eojm_rest%$'\n'}"
    [[ -n "$_eojm_rest" ]] && _eojm+="${_eojm:+$'\n'}$_eojm_rest"
    return 0
}

# earlier_output_with_json <jq-test> [dir...] — the first earlier JSON output
# <jq-test> is true of. Prints its path; rc 1 when none is.
earlier_output_with_json() {
    local _eoj=""
    _eo_json_matches_v _eoj first "$@"
    [[ -n "$_eoj" ]] || return 1
    printf '%s\n' "$_eoj"
}

# earlier_outputs_with_json <jq-test> [dir...] — every earlier JSON output
# <jq-test> is true of, one path per line. rc 0 always.
earlier_outputs_with_json() {
    local _eos=""
    _eo_json_matches_v _eos all "$@"
    [[ -n "$_eos" ]] && printf '%s\n' "$_eos"
    return 0
}

# _eo_reader <kind> <name> [args] — load the reader of <kind>'s records, which
# defines <name>, then call it (no process). A name it does not define fails,
# never loops.
declare -gA _EO_READER_IN=()
_eo_reader() {
    local _k="$1" _n="$2" _rc=0; shift 2
    if [[ -n "${_EO_READER_IN[$_n]:-}" ]]; then
        printf 'earlier-output: the reader for %s loaded but defines no %s\n' "$_k" "$_n" >&2
        return 1
    fi
    declare -F zb_reader_load >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/stage-readers.sh"
    zb_reader_load "$_k" || return 1
    _EO_READER_IN[$_n]=1; "$_n" "$@" || _rc=$?; unset '_EO_READER_IN[$_n]'
    return "$_rc"
}

# The kinds of earlier work stages ask for, each named for what it is. Each
# takes the caller's own directories to search when there is no index.
# The acceptance contract: design's records (its SPECs).
earlier_acceptance_contract() { earlier_design_records "$@"; }
# Design's records and intake's requirements are found by their stages' own
# readers (decided with the user 2026-12-07): each name below loads its
# reader on first use, which defines it, and is called again.
earlier_design_records() { _eo_reader design-part earlier_design_records "$@"; }
earlier_work_plan() { earlier_design_records "$@"; }
earlier_requirements_pair_v() { _eo_reader requirement earlier_requirements_pair_v "$@"; }
earlier_requirements() { _eo_reader requirement earlier_requirements "$@"; }
# A result one stage writes is found by that stage's reader, handed on by its
# name (decided with the user 2026-12-07); a shape several stages write (a
# deploy's result, a pull request's address) is found here.
earlier_scope_manifest() { _eo_reader scope-manifest earlier_scope_manifest "$@"; }
earlier_issue_text() { _eo_reader issue earlier_issue_text "$@"; }
earlier_issue_file() { _eo_reader issue earlier_issue_file "$@"; }
earlier_issue_text_in() { _eo_reader issue earlier_issue_text_in "$@"; }
# The issue as hydrate read it, and its texts (audit D2/D3): hydrate's reader.
earlier_issue_read_v() { _eo_reader issue-text earlier_issue_read_v "$@"; }
earlier_issue_texts_file() { _eo_reader issue-text earlier_issue_texts_file "$@"; }
earlier_test_timing() { _eo_reader test-timing earlier_test_timing "$@"; }
earlier_test_run() { _eo_reader test-run earlier_test_run "$@"; }
earlier_test_report() { _eo_reader test-report earlier_test_report "$@"; }
earlier_test_lint() { _eo_reader test-lint earlier_test_lint "$@"; }
earlier_test_coverage() { _eo_reader test-coverage earlier_test_coverage "$@"; }
earlier_test_mutation() { _eo_reader test-mutation earlier_test_mutation "$@"; }
earlier_change_patch() { _eo_reader change-patch earlier_change_patch "$@"; }
earlier_review_findings() { _eo_reader review-findings earlier_review_findings "$@"; }
# A deploy's result: JSON saying whether anything was deployed (true or false).
earlier_deploy_result() { earlier_output_with_json '(.data.deployed | type) == "boolean"' "$@"; }
# A pull request's address: a one-line GitHub pull request URL.
earlier_pr_url_file() { earlier_output_with_text '^https://[^ ]+/pull/[0-9]+$' "$@"; }

# The readers the finders above stand in for, loaded now in the stage's own
# shell: a finder called in $( ) then loads nothing, and a reader that does not
# load is seen by the dispatch (_ZB_READER_ERRORS), never read as no records.
declare -F zb_reader_load >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/stage-readers.sh"
for _eo_k in design-part requirement scope-manifest issue issue-text test-timing test-run test-report test-lint test-coverage test-mutation change-patch review-findings; do
    zb_reader_load "$_eo_k" || true
done
unset _eo_k
