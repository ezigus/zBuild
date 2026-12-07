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

# The kinds of earlier work stages ask for, each named for what it is. Each
# takes the caller's own directories to search when there is no index.
# The acceptance contract: design's records (its SPECs).
earlier_acceptance_contract() { earlier_design_records "$@"; }
# Design's records (#2678): a records file holding design-part records — its
# SPECs, steps, wiring and the checks it supersedes, read by their fields
# (design-records.sh). The acceptance contract and the work plan are both it.
# Found by the line its writer writes (record-file.sh: one compact line, its
# keys in order, a record opening {"id":…,"kind":…, an answer {"by":…): one grep
# for every output, as a text output is found (ADR-065).
earlier_design_records() {
    local f out; local -a _edr_all=() _edr_js=()
    _eo_candidates_v _edr_all "$@"
    for f in ${_edr_all[@]+"${_edr_all[@]}"}; do [[ "$f" == *.json && -f "$f" && -s "$f" ]] && _edr_js+=("$f"); done
    [[ ${#_edr_js[@]} -gt 0 ]] || return 1
    out="$(grep -lE '^\{"schema":2,.*\{"id":"[A-Z][A-Z0-9]*-[0-9]+","kind":"design-part"' "${_edr_js[@]}" 2>/dev/null)" || true
    [[ -n "$out" ]] || return 1
    printf '%s\n' "${out%%$'\n'*}"
}
earlier_work_plan() { earlier_design_records "$@"; }
# earlier_requirements_pair_v <records-var> <issue-var> [dir...] — in one look,
# the requirement records and the result carrying the issue text (#2678). A
# result that says its pass wrote no list (data.no_requirements, a goal run)
# leaves no list, though an earlier run's records stay (ADR-077 §5).
earlier_requirements_pair_v() {
    local -n _erp_r="$1" _erp_i="$2"; shift 2; local _f _c _rf="" _none=""
    _erp_r=""; _erp_i=""
    while IFS= read -r _f; do
        [[ -n "$_f" ]] || continue; _c=""; IFS= read -r -d '' _c < "$_f" || true
        if [[ "$_c" == *'"records":'* ]]; then [[ -n "$_rf" ]] || _rf="$_f"
        elif [[ -z "$_erp_i" ]]; then _erp_i="$_f"; [[ "$_c" == *'"no_requirements":true'* ]] && _none=1; fi
    done <<< "$(earlier_outputs_with_json '((.schema == 2) and ((.records // []) | any(.kind == "requirement"))) or ((.data.issue_text | type) == "string" and (.data.issue_text | length) > 0)' "$@")"
    [[ -n "$_none" ]] || _erp_r="$_rf"
    return 0
}
# The issue's requirements: the records file (intake's), unless this run's pass wrote none.
earlier_requirements() { local _r="" _i=""; earlier_requirements_pair_v _r _i "$@"; [[ -n "$_r" ]] || return 1; printf '%s\n' "$_r"; }
# The scope manifest: lines of "+ <dir>/".
earlier_scope_manifest() { earlier_output_with_text '^\+ .*/$' "$@"; }
# The issue text, as written: the result that carries it (data.issue_text). An
# empty one is no issue text.
earlier_issue_text() {
    local f; f="$(earlier_issue_file "$@")" || return 1
    jq -r '.data.issue_text' "$f" 2>/dev/null
}
# The file that holds the issue text (.data.issue_text): a lens is pointed at it
# when the issue is too long to show whole (#2584).
earlier_issue_file() { earlier_output_with_json '(.data.issue_text | type) == "string" and (.data.issue_text | length) > 0' "$@"; }
# A test run's per-file timing: lines of "file <ms> <path>".
earlier_test_timing() { earlier_output_with_text '^file [0-9]+ ' "$@"; }
# A test run's result: JSON with the run's exit code.
earlier_test_run() { earlier_output_with_json '(.data // {}) | has("exit_code") and has("passed")' "$@"; }
# A test run's report: the markdown a test run writes about itself.
earlier_test_report() { earlier_output_with_text '^# Test stage summary$' "$@"; }
# A deploy's result: JSON saying whether anything was deployed (true or false).
earlier_deploy_result() { earlier_output_with_json '(.data.deployed | type) == "boolean"' "$@"; }
# A pull request's address: a one-line GitHub pull request URL.
earlier_pr_url_file() { earlier_output_with_text '^https://[^ ]+/pull/[0-9]+$' "$@"; }
# The change as a patch: a unified diff.
earlier_change_patch() { earlier_output_with_text '^diff --git ' "$@"; }
# Every review lens's result: its findings, each graded and saying whether the
# change introduced it (#2433).
earlier_review_findings() {
    earlier_outputs_with_json '(.name | type) == "string" and (.findings | type) == "array"
        and all(.findings[]; type == "object" and has("severity") and has("introduced"))' "$@"
}
