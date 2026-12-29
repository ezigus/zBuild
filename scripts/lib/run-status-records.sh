#!/usr/bin/env bash
# scripts/lib/run-status-records.sh — a stage's records as people see them, in
# the status comment and the log (#2677 R6, ADR-067 §4, ADR-064): drawn by
# zb_rec_render_people from the saved copy the run keeps (<state>/saved,
# artifact-persist.sh), so an id is shown only once saved. A records file
# restored from an earlier run is read as the run's own (audit C4, F18): the
# engine's done rule reads it too.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_RSC_RECORDS_LOADED:-}" ]] && return 0
_ZBUILD_RSC_RECORDS_LOADED=1
_RSC_RECORDS_DIR="${BASH_SOURCE[0]%/*}"
# shellcheck source=./json-text.sh
declare -F zb_json_str_v >/dev/null 2>&1 || source "$_RSC_RECORDS_DIR/json-text.sh"
# shellcheck source=./records-seen.sh
source "$_RSC_RECORDS_DIR/records-seen.sh"

# _rsc_closed_words_v <var> — every kind's closed states, space-padded, read
# from the rules (record-rules.sh lists them) by the shell.
_rsc_closed_words_v() {
    local -n _rcw="$1"; local _f _c
    _rcw=" "
    # The list the record library made once when it loaded, not a new one per call.
    declare -F _zb_rec_rules_args >/dev/null 2>&1 || source "$_RSC_RECORDS_DIR/record-jq.sh"
    for _f in ${ZB_REC_RULES_FILES[@]+"${ZB_REC_RULES_FILES[@]}"}; do
        _c=""; IFS= read -r -d '' _c < "$_f" || true
        [[ "$_c" =~ \"closed\"[[:space:]]*:[[:space:]]*\[([^]]*)\] ]] || continue
        _c="${BASH_REMATCH[1]//[\",]/ }"; _rcw+="$_c "
    done
}

# _rsc_record_head <line> — a drawn record's header, "- **<ref>** (<state>[;
# statuses]): <text>", split from the left: a ref holds no "*", a state word
# no ";" or ")", so nothing in the text can move either. Sets _RSC_REF,
# _RSC_STATE, _RSC_TEXT; returns 1 for any other line.
_rsc_record_head() {
    local l="$1" rest
    [[ "$l" =~ ^-\ \*\*([^*]+)\*\*\ \(([a-z][a-z-]*)[\;\)] ]] || return 1
    _RSC_REF="${BASH_REMATCH[1]}"; _RSC_STATE="${BASH_REMATCH[2]}"
    rest="${l#*\*\* (}"; _RSC_TEXT="${rest#*): }"
}

# rsc_records_v <var> <state_dir> <stage> — the stage's records not done, each
# with its fields and the stages it waits on, drawn for GitHub (escaped,
# masked); empty when it keeps none or all are done. One draw (one jq) a records file of the stage's. Sets
# _RSC_RECORDS_UNSAVED=1 when the saved copy does not hold a file as it is,
# so what is drawn may change once the save lands: the row is not frozen.
# _rsc_records_files_v <array-var> <state_dir> — the run's records files
# (zb_run_records_files_v, audit C2): never any file named *-output.json.
_rsc_records_files_v() {
    local -a _rrf_any=("$2"/artifacts/*-output.json)
    [[ -e "${_rrf_any[0]}" ]] || return 0   # none: no load, no process
    declare -F zb_run_records_files_v >/dev/null 2>&1 || source "$_RSC_RECORDS_DIR/../../core/pipeline/loop-waits.sh" 2>/dev/null || return 1
    zb_run_records_files_v "$1" "${ZBUILD_PLUGINS_ROOT:-${_ZBUILD_ROOT:-$_RSC_RECORDS_DIR/../..}/plugins}" "$2"
}

rsc_records_v() {
    local -n _rrv="$1"; local sd="$2" st="$3" f c sc out="" l keep=0 closed
    local -a _rsc_rf=()
    _rrv=""; _RSC_RECORDS_UNSAVED=0
    _rsc_records_files_v _rsc_rf "$sd"
    for f in ${_rsc_rf[@]+"${_rsc_rf[@]}"}; do
        [[ -f "$f" ]] || continue
        c=""; IFS= read -r -d '' c < "$f" || true
        [[ "$c" =~ \"by\"[[:space:]]*:[[:space:]]*\"${st}\" ]] || continue
        sc=""; [[ -f "$sd/saved/${f##*/}" ]] && { IFS= read -r -d '' sc < "$sd/saved/${f##*/}" || true; }
        [[ "$sc" == "$c" ]] || _RSC_RECORDS_UNSAVED=1
        declare -F zb_rec_render_people >/dev/null 2>&1 || {
            # shellcheck source=./record-file.sh
            source "$_RSC_RECORDS_DIR/record-file.sh"
            # shellcheck source=./record-render.sh
            source "$_RSC_RECORDS_DIR/record-render.sh"
        }
        out+="$(zb_rec_render_people "$sd/saved" markdown "$f" 2>/dev/null)"$'\n'
    done
    [[ -n "${out//$'\n'/}" ]] || return 0
    _rsc_closed_words_v closed
    # #2677 (ADR-077): a done record is no open item; one not done says which
    # stages it waits on: the run's stages that see its kind
    # (zb_records_seen_run_v). Read once a draw (rsc_records_items_v reads it
    # once for all its stages).
    if [[ -z "${_RSC_IN_ITEMS:-}" || "${_RSC_DONE_SD:-}" != "$sd" ]]; then
        local -a _rsf=(${_rsc_rf[@]+"${_rsc_rf[@]}"})
        # Not worked out (no template to read): nothing is taken as done.
        local seen mk=""
        _RSC_DONE=" "; _RSC_WAITS=""; _RSC_NOBODY=""
        zb_records_makers_run_v mk || mk=""
        (( ${#_rsf[@]} )) && zb_records_seen_run_v seen \
            && { zb_rec_done_v _RSC_DONE _RSC_WAITS _RSC_NOBODY "$seen" "$mk" "${_rsf[@]}" 2>/dev/null || { _RSC_DONE=" "; _RSC_WAITS=""; _RSC_NOBODY=""; }; }
        _RSC_DONE_SD="$sd"
    fi
    local id w mk="${ZBUILD_RECORDS_MAKERS:-}" hi=-1 isq=0 au=0 t
    local -a outl=()
    # ADR-064 §3: what only the issue's author can settle — a kind a stops_run
    # stage makes ("!<stage>" in the makers), or a record under its prefix.
    local auk=" " aup=" "
    for t in $mk; do
        [[ "$t" == [a-z]*:* && " $mk " == *" !${t#*:} "* ]] && auk+="${t%%:*} "
        [[ "$t" == @*:* && " $mk " == *" !${t#*:} "* ]] && { t="${t#@}"; aup+="${t%%:*} "; }
    done
    while IFS= read -r l; do
        [[ -n "$l" ]] || continue
        if _rsc_record_head "$l"; then
            _rsc_flag_author; isq=0; au=0
            id="${_RSC_REF//$'\u200b'/}"; keep=1
            [[ "$closed" == *" $_RSC_STATE "* || "$_RSC_DONE" == *" $id "* ]] && keep=0
            w=$'\n'"$_RSC_WAITS"
            if (( keep )) && [[ "$w" == *$'\n'"$id "* ]]; then
                w="${w#*$'\n'"$id "}"; w="${w%%$'\n'*}"
                l+=" (waits on ${w// /, })"
            fi
            # #2677 step 4: a finding no stage of the run can take says so.
            w=$'\n'"${_RSC_NOBODY:-}"
            if (( keep )) && [[ -n "$mk" && "$w" == *$'\n'"$id "* ]]; then
                w="${w#*$'\n'"$id "}"; w="${w%%$'\n'*}"
                l+=" (no stage in this run creates ${w//,/ or })"
            fi
        fi
        if (( keep )); then
            [[ "$l" == "- **"* ]] && hi=${#outl[@]}
            [[ "$l" == "  - type: question" ]] && isq=1
            if [[ "$l" == "  - fix: "* ]]; then for t in ${l#  - fix: }; do [[ "$auk" == *" $t "* ]] && au=1; done; fi
            t="${l#  - about: }"; t="${t//$'\u200b'/}"
            [[ "$l" == "  - about: "* && "$aup" == *" ${t:0:2} "* ]] && au=1
            outl+=("$l")
        fi
    done <<< "$out"
    _rsc_flag_author
    local IFS=$'\n'; _rrv="${outl[*]}"
    return 0
}

# _rsc_flag_author — the record just read (head at outl[hi]), when it is an open
# question only the issue's author can settle, is flagged so it stands out.
_rsc_flag_author() {
    (( hi >= 0 && isq && au )) || { hi=-1; return 0; }
    outl[hi]="${outl[hi]/): /): **needs you: edit the issue** — }"; hi=-1
}

# rsc_records_items_v <var> <stages-var> <state_dir> — every open record of
# the run's own records files as open items, a JSON list [{ref, opener,
# text}]: its id once saved, else what it is ("new finding"); its text, its
# quote and why it failed (failure; audit A2), as drawn for GitHub. <stages-var>: the stages that gave any,
# space-padded.
rsc_records_items_v() {
    local -n _rri="$1" _rrs="$2"; local sd="$3" f c st lines l ref="" txt="" q="" fl="" items="" j1 j2 j3
    _rri="[]"; _rrs=" "; local _RSC_IN_ITEMS=1 _RSC_DONE_SD=""; local -a _rri_rf=()
    _rsc_records_files_v _rri_rf "$sd"
    for f in ${_rri_rf[@]+"${_rri_rf[@]}"}; do
        [[ -f "$f" ]] || continue
        c=""; IFS= read -r -d '' c < "$f" || true
        [[ "$c" =~ \"by\"[[:space:]]*:[[:space:]]*\"([a-z][a-z0-9_-]*)\" ]] || continue
        st="${BASH_REMATCH[1]}"
        [[ "$_rrs" == *" $st "* ]] && continue
        rsc_records_v lines "$sd" "$st"
        [[ -n "$lines" ]] || continue
        _rrs+="$st "
        while IFS= read -r l; do
            if _rsc_record_head "$l"; then
                _rsc_item_add; ref="$_RSC_REF"; txt="$_RSC_TEXT"; q="" fl=""
            elif [[ "$l" == "  - quote: "* ]]; then q="${l#  - quote: }"
            elif [[ "$l" == "  - failure: "* ]]; then fl="${l#  - failure: }"; fi
        done <<< "$lines"
        _rsc_item_add
    done
    _rri="[$items]"
}

# _rsc_item_add — adds the record read so far (ref, txt, q, st) to items.
_rsc_item_add() {
    [[ -n "$ref" ]] || return 0
    zb_json_str_v j1 "$ref"; zb_json_str_v j2 "$st"; zb_json_str_v j3 "$txt${q:+ — $q}${fl:+ — $fl}"
    items+="${items:+,}{\"ref\":$j1,\"opener\":$j2,\"text\":$j3}"
    ref=""
}
