#!/usr/bin/env bash
# scripts/lib/stage-result.sh — the one writer of a stage's verdict (#2366,
# ADR-054 §5; #2754: the verdict is the first part of the stage's one output
# file, its records the second).
#
# Every stage gives the engine the same interface: one `outcome` from the
# engine's closed list (outcome_vocabulary), a `reason` an operator can read,
# and anything stage-specific under `data`. Stages and tests make verdicts with
# this writer, so a verdict is always what the engine reads.
#
# Sourced library: no `set -euo pipefail`.

[[ -n "${_ZBUILD_STAGE_RESULT_LOADED:-}" ]] && return 0
_ZBUILD_STAGE_RESULT_LOADED=1

# Stage stubs source this on every dispatch: the shell finds the repo root
# (ADR-065 §5), no dirname.
_zb_sr_d="${BASH_SOURCE[0]%/*}"; [[ "$_zb_sr_d" == "${BASH_SOURCE[0]}" ]] && _zb_sr_d="."
_zb_sr_root="$(cd "$_zb_sr_d/../.." && pwd)"
# shellcheck source=../../core/pipeline/disposition.sh
source "$_zb_sr_root/core/pipeline/disposition.sh"
# shellcheck source=../../core/contract/version.sh
source "$_zb_sr_root/core/contract/version.sh"
unset _zb_sr_d _zb_sr_root

# _stage_result_json <outcome> <reason> [data-json] [file] — the result object,
# or rc 1 for an outcome off the list, an empty reason or data that is not an
# object. With <file>, that verdict ahead of the rest of the file (its records),
# in the same jq (ADR-065): rc not 0 when the file is not one JSON object.
_stage_result_json() {
    local outcome="${1-}" reason="${2-}" data="${3:-}" _srj_f=()
    [[ -n "${4:-}" ]] && _srj_f=(--slurpfile f "$4")
    if ! outcome_is_valid "$outcome"; then
        printf 'stage_result: "%s" is not an outcome (%s)\n' "$outcome" "$(outcome_vocabulary)" >&2
        return 1
    fi
    [[ -n "$reason" ]] || { printf 'stage_result: a result needs a reason\n' >&2; return 1; }
    [[ -n "$data" ]] || data='{}'
    # #2592 (ADR-054): the data reaches jq on stdin, never as one argument — a
    # stage's data can hold a whole issue, past Linux's 128 KiB per argument.
    # Slurped, so the data must be exactly one JSON object, as --argjson made it.
    jq -sc --argjson c "$_ZBUILD_OUTPUT_V1" --arg o "$outcome" --arg r "$reason" "${_srj_f[@]}" \
        'if length != 1 or (.[0] | type) != "object" then error("data must be one object") else .[0] end
         | . as $d
         | {output: $c, outcome: $o, reason: $r}
         + (if $d == {} then {} else {data: $d} end)
         | if $ARGS.named.f == null then . else $ARGS.named.f as $f
             | if ($f | length) != 1 or ($f[0] | type) != "object" then error("not one object")
               else . + ($f[0] | del(.output, .outcome, .reason, .data)) end end' 2>/dev/null <<< "$data"
}

# stage_result_write <path> <outcome> <reason> [data-json]
# Writes the stage's verdict to <path>, its one output file: the verdict first,
# then the records already there, kept as they are (#2754). rc 1 (nothing
# written) when the outcome is off the list, the reason is empty, the data is
# not a JSON object, or the file there is not one JSON object.
stage_result_write() {
    local path="${1-}" json outcome="${2-}" reason="${3-}"
    [[ -n "$path" ]] || { printf 'stage_result_write: no path\n' >&2; return 1; }
    # #2754: the file there is read (its records are kept): never through a link.
    [[ -L "$path" ]] && { printf 'stage_result_write: %s is a link: a stage writes its one output file as a plain file; nothing written\n' "$path" >&2; return 1; }
    local _srw_f=""; [[ -s "$path" ]] && _srw_f="$path"
    json="$(_stage_result_json "$outcome" "$reason" "${4:-}" "$_srw_f")"
    if [[ -z "$json" ]]; then
        # The outcome and the reason say what is wrong with them themselves;
        # else the data or the file there, asked only on failure.
        outcome_is_valid "$outcome" && [[ -n "$reason" ]] || return 1
        if [[ -n "$_srw_f" ]] && _stage_result_json "$outcome" "$reason" "${4:-}" > /dev/null; then
            printf 'stage_result_write: %s is not one JSON object; nothing written\n' "$path" >&2
        else
            printf 'stage_result_write: data is not a JSON object\n' >&2
        fi
        return 1
    fi
    if declare -F atomic_write >/dev/null 2>&1; then
        atomic_write "$path" <<< "$json"
    else
        printf '%s\n' "$json" > "$path"
    fi
}

# stage_result_add <path> <outcome> <reason>
# Sets the verdict of the stage's one output file already at <path>, keeping its
# data and its records (#2754): for a stage that writes its data before it
# knows its verdict. rc 1 when there is no file there or it is not one JSON
# object.
stage_result_add() {
    local path="${1-}" head merged
    [[ -s "$path" ]] || { printf 'stage_result_add: nothing at %s\n' "$path" >&2; return 1; }
    head="$(_stage_result_json "${2-}" "${3-}")" || return 1
    merged="$(jq -c --argjson h "$head" \
        'if type != "object" then error("not an object") else $h + (if has("data") then {data} else {} end) + del(.output, .outcome, .reason, .data, .verdict, .disposition) end' "$path" 2>/dev/null)" \
        || { printf 'stage_result_add: %s is not a JSON object\n' "$path" >&2; return 1; }
    if declare -F atomic_write >/dev/null 2>&1; then
        atomic_write "$path" <<< "$merged"
    else
        printf '%s\n' "$merged" > "$path"
    fi
}

# zb_output_holds_work <file> — rc 0 when a stage's output holds earlier work: a
# verdict or a record. A fresh start leaves one holding only its record
# numbering, which is neither (ADR-021 §6).
zb_output_holds_work() {
    local c=""
    [[ -f "$1" && -s "$1" ]] || return 1
    # Either comes first in the file: the verdict leads, else the records part.
    IFS= read -r -d '' -N 65536 c < "$1" || true
    [[ "$c" == *'"outcome"'* || "$c" == *'"records":[{'* ]]
}
