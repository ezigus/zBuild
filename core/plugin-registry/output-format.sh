#!/usr/bin/env bash
# core/plugin-registry/output-format.sh — after a stage, every output it hands
# on of one of the engine's standard types (config/output-types.json) meets that
# type's standard (decided with the user 2026-12-07; ADR-077): a records file
# the record standard whole, a pull request address one GitHub pull request
# URL, a deploy result data.deployed true or false. The check asks only "is
# this the standard format?"; it names no stage and looks for no old form.
# Every records file and deploy result of a dispatch is checked in one jq; the
# address with no process (ADR-065).
#
# Sourced by lifecycle.sh. Sourced library: inherits the caller's shell options.

[[ -n "${_ZB_OUTPUT_FORMAT_LOADED:-}" ]] && return 0
_ZB_OUTPUT_FORMAT_LOADED=1
_ZB_OF_DIR="${BASH_SOURCE[0]%/*}"

# output_format_problems_v <var> <manifest> <state_dir> <artifact_dir> — one
# line, "<path>\t<type>", for each output of a standard type that is present
# and does not meet its standard; empty when every one does.
output_format_problems_v() {
    local -n _ofp="$1"; local _m="$2" _sd="${3:-}" _ad="${4:-}" _l _in=0 _p="" _t="" _r _c
    local -a _rec=() _dep=() _args=()
    _ofp=""
    [[ -r "$_m" ]] || return 0
    _of_take() {   # the output read so far, if it is of a standard type and present
        [[ -n "$_p" && -n "$_t" ]] || return 0
        case "$_t" in records.json@2|pr-url.txt@1|deploy-result.json@1) ;; *) return 0 ;; esac
        _registry_resolve_output_path_v _r "$_p" "$_sd" "$_ad"
        [[ -f "$_r" && -s "$_r" ]] || return 0   # absent or empty: the presence check's
        case "$_t" in
            records.json@2) _rec+=("$_r") ;;
            deploy-result.json@1) _dep+=("$_r") ;;
            pr-url.txt@1)
                _c=""; IFS= read -r -d '' _c < "$_r" || true
                [[ "$_c" =~ ^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[0-9]+$'\n'?$ ]] \
                    || _ofp+="$_r"$'\t'"$_t"$'\n' ;;
        esac
    }
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        if [[ "$_l" =~ ^outputs:[[:space:]]*$ ]]; then _in=1; continue; fi
        (( _in )) || continue
        if [[ "$_l" =~ ^[a-zA-Z_] || "$_l" =~ ^[[:space:]]*-[[:space:]] ]]; then
            _of_take; _p=""; _t=""
            [[ "$_l" =~ ^[a-zA-Z_] ]] && break
        fi
        if [[ "$_l" =~ ^[[:space:]]+path:[[:space:]]*\"?([^\"#[:space:]]+) ]]; then _p="${BASH_REMATCH[1]}"; fi
        if [[ "$_l" =~ ^[[:space:]]+type:[[:space:]]*\"?([^\"#[:space:]]+) ]]; then _t="${BASH_REMATCH[1]}"; fi
    done < "$_m"
    _of_take
    unset -f _of_take
    (( ${#_rec[@]} + ${#_dep[@]} > 0 )) || return 0
    declare -p _ZB_REC_JQ_CHECK >/dev/null 2>&1 || source "$_ZB_OF_DIR/../../scripts/lib/record-file.sh"
    local _i=0 _f
    for _f in ${_rec[@]+"${_rec[@]}"}; do _args+=(--rawfile "r$_i" "$_f" --arg "rp$_i" "$_f"); _i=$((_i + 1)); done
    local _j=0
    for _f in ${_dep[@]+"${_dep[@]}"}; do _args+=(--rawfile "d$_j" "$_f" --arg "dp$_j" "$_f"); _j=$((_j + 1)); done
    local _bad
    _bad="$(jq -n -r --argjson nr "$_i" --argjson nd "$_j" "${_args[@]}" "$_ZB_REC_JQ_RULES $_ZB_REC_JQ_BASE $_ZB_REC_JQ_CHECK"'
        $ARGS.named as $a
        | ([range(0; $nr) | . as $k | ($a["r\($k)"] | parsed(.)) as $p
            | select(($p | length) != 1 or ($p[0] | type) != "object" or ([$p[0] | rec_problems] | length) > 0)
            | "\($a["rp\($k)"])\trecords.json@2"]
          + [range(0; $nd) | . as $k | ($a["d\($k)"] | parsed(.)) as $p
            | select(($p | length) != 1 or ($p[0] | type) != "object" or (($p[0].data.deployed | type) != "boolean"))
            | "\($a["dp\($k)"])\tdeploy-result.json@1"])[]' "$_ZB_REC_RULES"/*.json 2>/dev/null)" \
        || _bad="$(printf '%s\trecords.json@2\n' ${_rec[@]+"${_rec[@]}"}; printf '%s\tdeploy-result.json@1\n' ${_dep[@]+"${_dep[@]}"})"
    [[ -n "$_bad" ]] && _ofp+="$_bad"$'\n'
    return 0
}
