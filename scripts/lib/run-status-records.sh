#!/usr/bin/env bash
# scripts/lib/run-status-records.sh — a stage's records as people see them, in
# the status comment and the log (#2677 R6, ADR-077 §9, ADR-064): drawn by
# zb_rec_render_people from the saved copy the run keeps (<state>/saved,
# artifact-persist.sh), so an id is shown only once saved. Only a run's own
# records files (written since it started) are read.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_RSC_RECORDS_LOADED:-}" ]] && return 0
_ZBUILD_RSC_RECORDS_LOADED=1
_RSC_RECORDS_DIR="${BASH_SOURCE[0]%/*}"
# shellcheck source=./json-text.sh
declare -F zb_json_str_v >/dev/null 2>&1 || source "$_RSC_RECORDS_DIR/json-text.sh"

# _rsc_closed_words_v <var> — every kind's closed states, space-padded, read
# from the rules by the shell.
_rsc_closed_words_v() {
    local -n _rcw="$1"; local _f _c
    _rcw=" "
    for _f in "$_RSC_RECORDS_DIR/../../config/records"/*.json; do
        _c=""; IFS= read -r -d '' _c < "$_f" || true
        [[ "$_c" =~ \"closed\"[[:space:]]*:[[:space:]]*\[([^]]*)\] ]] || continue
        _c="${BASH_REMATCH[1]//[\",]/ }"; _rcw+="$_c "
    done
}

# rsc_records_v <var> <state_dir> <stage> <markdown|terminal> — the stage's
# open records, each with its fields, drawn for <where>; empty when it keeps
# none or none is open. One draw (one jq) a records file of the stage's.
rsc_records_v() {
    local -n _rrv="$1"; local sd="$2" st="$3" where="$4" f c out="" l keep=0 w hdr closed
    _rrv=""
    for f in "$sd"/artifacts/*-records.json; do
        [[ -f "$f" ]] || continue
        [[ -e "$sd/runtime/run-start" && "$sd/runtime/run-start" -nt "$f" ]] && continue
        c=""; IFS= read -r -d '' c < "$f" || true
        [[ "$c" =~ \"by\"[[:space:]]*:[[:space:]]*\"${st}\" ]] || continue
        declare -F zb_rec_render_people >/dev/null 2>&1 || {
            # shellcheck source=./record-file.sh
            source "$_RSC_RECORDS_DIR/record-file.sh"
            # shellcheck source=./record-render.sh
            source "$_RSC_RECORDS_DIR/record-render.sh"
        }
        out+="$(zb_rec_render_people "$sd/saved" "$where" "$f" 2>/dev/null)"$'\n'
    done
    [[ -n "${out//$'\n'/}" ]] || return 0
    _rsc_closed_words_v closed
    while IFS= read -r l; do
        [[ -n "$l" ]] || continue
        hdr=0
        if [[ "$where" == markdown ]]; then [[ "$l" == "- **"* ]] && hdr=1
        else [[ "$l" != " "* ]] && hdr=1; fi
        if (( hdr )); then
            keep=1
            for w in $closed; do
                [[ "$l" == *"** ($w):"* || "$l" == *" [$w] "* ]] && { keep=0; break; }
            done
        fi
        (( keep )) && _rrv+="${_rrv:+$'\n'}$l"
    done <<< "$out"
    return 0
}

# rsc_records_items_v <var> <stages-var> <state_dir> — every open record of
# the run's own records files as open items, a JSON list [{ref, opener,
# text}]: its id once saved, else what it is ("new finding"); its text and why
# (its quote). <stages-var>: the stages that gave any, space-padded.
rsc_records_items_v() {
    local -n _rri="$1" _rrs="$2"; local sd="$3" f c st lines l ref txt q items="" j1 j2 j3
    _rri="[]"; _rrs=" "
    for f in "$sd"/artifacts/*-records.json; do
        [[ -f "$f" ]] || continue
        c=""; IFS= read -r -d '' c < "$f" || true
        [[ "$c" =~ \"by\"[[:space:]]*:[[:space:]]*\"([a-z][a-z0-9_-]*)\" ]] || continue
        st="${BASH_REMATCH[1]}"
        rsc_records_v lines "$sd" "$st" terminal
        ref=""; txt=""; q=""
        while IFS= read -r l || [[ -n "$ref" ]]; do
            if [[ -z "$l" || "$l" != " "* ]]; then
                if [[ -n "$ref" ]]; then
                    zb_json_str_v j1 "$ref"; zb_json_str_v j2 "$st"; zb_json_str_v j3 "$txt${q:+ — $q}"
                    items+="${items:+,}{\"ref\":$j1,\"opener\":$j2,\"text\":$j3}"
                    [[ "$_rrs" == *" $st "* ]] || _rrs+="$st "
                fi
                ref=""; txt=""; q=""
                [[ -n "$l" && "$l" =~ ^(.+)\ \[[a-z-]+\]\ (.*)$ ]] && { ref="${BASH_REMATCH[1]}"; txt="${BASH_REMATCH[2]}"; }
                [[ -n "$l" ]] || break
            elif [[ "$l" == "    quote: "* ]]; then q="${l#    quote: }"; fi
        done <<< "$lines"
    done
    _rri="[$items]"
}
