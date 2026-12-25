#!/usr/bin/env bash
# core/plugin-registry/output-format.sh — after a stage, every output it hands
# on of one of the engine's standard types (config/output-types.json) meets that
# type's standard (decided with the user 2026-12-07; ADR-077): a stage's one
# output file its verdict first, then its records the record standard whole
# (#2754); a pull request address one GitHub pull request URL. The check asks
# only "is this the standard format?"; it names no stage and looks for no old
# form. Every output file of a dispatch is checked in one jq; the address with
# no process (ADR-065).
#
# Sourced by lifecycle.sh. Sourced library: inherits the caller's shell options.

[[ -n "${_ZB_OUTPUT_FORMAT_LOADED:-}" ]] && return 0
_ZB_OUTPUT_FORMAT_LOADED=1
_ZB_OF_DIR="${BASH_SOURCE[0]%/*}"

# shellcheck source=../../scripts/lib/pr-url.sh
source "$_ZB_OF_DIR/../../scripts/lib/pr-url.sh"
# shellcheck source=./output-paths.sh
declare -F _registry_output_rows_v >/dev/null 2>&1 || source "$_ZB_OF_DIR/output-paths.sh"

# output_format_problems_v <var> <manifest> <state_dir> <artifact_dir> [records|other]
# — one line, "<path>\t<type>", for each present output of a standard type that
# does not meet its standard; empty when every one does. Present means anything
# at its path: an empty file, a link or a folder there is not in the standard
# format either. A stage's one output file (stage-output.json@1, #2754): its
# verdict first and sound, its records part, when it has one, the record
# standard whole. <only>: `records` checks the records part alone (zb_records_guard,
# after every try — a try that died leaves no verdict; a file that is not one
# JSON object is left to the verdict reader, which names it); `other` the verdict and
# every other type. When the check cannot run (jq, the record rules), it says so
# on stderr and names each output it could not check.
output_format_problems_v() {
    local -n _ofp="$1"; local _m="$2" _sd="${3:-}" _ad="${4:-}" _only="${5:-}" _rows="" _id _p _t _rq _pr _r _c _d
    local -a _out=() _args=()
    _ofp=""
    _registry_output_rows_v _rows "$_m" || return 0
    while IFS=$'\x1f' read -r _id _p _t _rq _pr _; do
        case "$_t" in stage-output.json@1) ;;
            pr-url.txt@1) [[ "$_only" != records ]] || continue ;; *) continue ;; esac
        [[ -n "$_p" ]] || continue
        _registry_resolve_output_path_v _r "$_p" "$_sd" "$_ad"
        [[ -e "$_r" || -L "$_r" ]] || continue            # absent: the presence check's
        if [[ -L "$_r" || ! -f "$_r" || ! -s "$_r" ]]; then
            _ofp+="$_r"$'\t'"$_t"$'\n'; continue
        fi
        case "$_t" in
            stage-output.json@1)
                # No process for what the text settles (ADR-065, #2754); a
                # quote inside a string is escaped, so the text is a key's, and
                # a file not as its writer makes it (another line, an escape
                # that could spell a key) goes to the parse. The records part
                # alone: a file with no records key has nothing to judge. The
                # verdict: the reader judges its version, outcome and reason; a
                # writer's file whose only "data" key opens an object has its
                # data an object.
                _c=""; IFS= read -r -d '' _c < "$_r" || true
                if [[ "$_only" == records ]]; then
                    [[ "$_c" == *'"by"'* || "$_c" == *'"records"'* || "$_c" == *'"next"'* || "$_c" == *'"answers"'* || "$_c" == *'\u'* ]] || continue
                else
                    _d="${_c%"${_c##*[![:space:]]}"}"
                    if [[ "$_d" == '{"output":1,"outcome":"'*'}' && "$_d" != *$'\n'* && "$_d" != *'\u'* ]]; then
                        _d="${_c#*\"data\"}"
                        [[ "$_d" == "$_c" ]] && continue
                        [[ "$_d" == ':{'* && "$_d" != *'"data"'* ]] && continue
                    fi
                fi
                _out+=("$_r") ;;
            pr-url.txt@1)
                # read stops at a NUL and then returns 0: no address holds one.
                _c=""
                if IFS= read -r -d '' _c < "$_r" || [[ "$_c" != *$'\n' ]] || ! zb_pr_url_ok "${_c%$'\n'}"; then
                    _ofp+="$_r"$'\t'"$_t"$'\n'
                fi ;;
        esac
    done <<< "$_rows"
    (( ${#_out[@]} > 0 )) || return 0
    declare -p _ZB_REC_JQ_CHECK >/dev/null 2>&1 || source "$_ZB_OF_DIR/../../scripts/lib/record-file.sh"
    local _i=0 _f _bad _rules=("${ZB_REC_RULES_FILES[@]}")
    for _f in ${_out[@]+"${_out[@]}"}; do _args+=(--rawfile "r$_i" "$_f" --arg "rp$_i" "$_f"); _i=$((_i + 1)); done
    # One jq for every file of the dispatch (ADR-065).
    if [[ -f "${_rules[0]:-}" ]] && _bad="$(jq -n -r --argjson nr "$_i" --arg only "$_only" "${_args[@]}" "$_ZB_REC_JQ_RULES $_ZB_REC_JQ_BASE $_ZB_REC_JQ_CHECK $_ZB_VRD_JQ_CHECK"'
        $ARGS.named as $a
        | range(0; $nr) | . as $k | ($a["r\($k)"] | parsed(.)) as $p
            # A file that is not one object has no records part to judge:
            # the verdict reader names it (malformed_json, #2754).
            | select(($only != "records" and (($p | length) != 1 or ($p[0] | type) != "object"))
                or (($p | length) == 1 and ($p[0] | type) == "object" and (false
                or ($only != "records" and ([$p[0] | vrd_problems] | length) > 0)
                or ($only != "other" and ($p[0] | has("records")) and ([$p[0] | rec_problems] | length) > 0)
                or ($only != "other" and ($p[0] | has("records") | not) and ($p[0] | has("by") or has("next") or has("answers"))))))
            | "\($a["rp\($k)"])\tstage-output.json@1"' "${_rules[@]}" 2>/dev/null)"; then
        [[ -n "$_bad" ]] && _ofp+="$_bad"$'\n'
        return 0
    fi
    printf 'output-format: the standard-format check could not run (jq, or the record rules in %s): each output it would check is named\n' "$_ZB_REC_RULES" >&2
    for _f in ${_out[@]+"${_out[@]}"}; do _ofp+="$_f"$'\t'"stage-output.json@1"$'\n'; done
    return 0
}
