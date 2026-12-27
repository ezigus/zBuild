#!/usr/bin/env bash
# scripts/lib/stage-previous-records.sh — the records a stage is shown in
# Records (#2677, ADR-077, ADR-067 §2): those of the kinds its manifest
# answers and sees (records: answers:, sees:), from each earlier stage's records file (an output of
# type stage-output.json@1, #2754), one line each. Split from stage-previous-work.sh, which
# is near 500 lines.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_SP_RECORDS_LOADED:-}" ]] && return 0
_ZBUILD_SP_RECORDS_LOADED=1
# A stage's file and the plugin it runs (ADR-054).
# shellcheck source=/dev/null
declare -F _inputs_stage_manifest_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../core/plugin-registry/manifest-index.sh"
# shellcheck source=./manifest-records.sh
source "${BASH_SOURCE[0]%/*}/manifest-records.sh"
# shellcheck source=./records-seen.sh
source "${BASH_SOURCE[0]%/*}/records-seen.sh"

# _sp_records_v <out-var> <self-manifest> <plugins_root> <state_dir> <order-arr> <outs-assoc> <outpath-assoc> <stage>
# — <out-var> = the records this stage is shown (#2677 step 6), grouped by the
# stage that made them and their kind (zb_rec_render_sections_v): its own, the
# findings meant for it (their targets, from the run's makers; from its own
# manifest when they cannot be worked out) and those of the kinds its
# manifest answers or sees; or, when the records cannot be read, one line saying so and
# why. Nothing when it lists no kind, or no earlier stage
# keeps records. One jq for all the files.
_sp_records_v() {
    local -n _spr="$1" _spo="$5" _spout="$6" _sppath="$7"
    local _man="$2" _proot="$3" _sd="$4" _me="${8:-}" _sees="" _s _m _ids _id _p _err="" _l _self="" _mk="" _seen="" _kt=""
    local -a _files=()
    _spr=""
    zb_manifest_kinds_v _sees "$_man" 2>/dev/null || return 0
    local _cr=""; zb_manifest_records_v _cr "$_man" creates 2>/dev/null || true
    [[ "$_sees" != "|" || -n "$_cr" ]] || return 0
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        [[ "$_l" =~ ^id:[[:space:]]*([A-Za-z0-9_.-]+) ]] && { _self="${BASH_REMATCH[1]}"; break; }
    done < "$_man"
    # A stage's records carry its own id (a map member is a stage, ADR-054).
    local _by="$_self"
    zb_records_makers_run_v _mk || zb_records_makers_v _mk "" "$_man"
    zb_records_seen_run_v _seen || _seen=""
    zb_records_kinds_text_run_v _kt || _kt=""
    for _s in ${_spo[@]+"${_spo[@]}"}; do
        [[ -n "${_spout[$_s]:-}" ]] || continue
        _m=""; _inputs_stage_manifest_v _m "$_s" "$_proot" 2>/dev/null || continue
        zb_manifest_records_outputs_v _ids "$_m" 2>/dev/null || continue
        for _id in $_ids; do
            [[ " ${_spout[$_s]} " == *" $_id "* ]] || continue
            # A map group's output is one file a member (a lens's records,
            # audit B: F1): each is read, as a single file is. One holding
            # its verdict alone holds no records (#2754): no process for it.
            while IFS= read -r _p; do
                [[ -n "$_p" && -e "$_p" ]] && ! _inputs_verdict_only "$_p" && _files+=("$_p")
            done <<< "${_sppath[$_id]:-}"
        done
    done
    # Its own output (ADR-077) whatever the index lists: one written since the
    # dispatch began is in no index, and its own records are always shown.
    _p="${ZBUILD_ARTIFACT_DIR:-$_sd/artifacts}/${_me:-$_self}-output.json"
    [[ -n "${_me:-$_self}" && -s "$_p" && " ${_files[*]-} " != *" $_p "* ]] && ! _inputs_verdict_only "$_p" && _files+=("$_p")
    (( ${#_files[@]} )) || return 0
    declare -F zb_rec_render_sections_v >/dev/null 2>&1 || {
        # shellcheck source=./record-file.sh
        source "${BASH_SOURCE[0]%/*}/record-file.sh"
        # shellcheck source=./record-render.sh
        source "${BASH_SOURCE[0]%/*}/record-render.sh"
    }
    # One error file a stage, written over each time: two stages' prompts built
    # at once never read each other's, and none piles up.
    local _ef="$_sd/runtime/previous-records-${_me:-stage}.err"
    [[ -d "$_sd/runtime" ]] || mkdir -p "$_sd/runtime" 2>/dev/null || true
    if ! zb_rec_render_sections_v _spr "$_self" "$_sees" "$_mk" "$_seen" "$_kt" "$_by" "${_files[@]}" 2> "$_ef"; then
        IFS= read -r _err < "$_ef" || true
        _spr="Records could not be read: ${_err#record-file: }"
        # Said where people look too, not only in the prompt.
        declare -F emit_event >/dev/null 2>&1 \
            && emit_event "stage.records.unreadable" "stage=$_me" "why=${_err#record-file: }" 2>/dev/null || true
    fi
    return 0
}

# _sp_kinds_own_v <out-var> <kinds-text> <self-manifest> <records-text> — of
# the run's kinds text, the kinds that are this stage's own (ADR-067 §2): each
# it creates, answers or sees, and each a record it is shown is of (a group of
# that kind in <records-text>); under a kind the engine describes (finding),
# the stage's own types of it (#2860), and no other stage's. In this shell.
_sp_kinds_own_v() {
    local -n _sko="$1"; local _kt="$2" _man="$3" _recs=$'\n'"$4" _cr="" _se="" _l _keep=0 _k="" _own="" _ot="" _gh
    _sko=""; [[ -n "$_kt" ]] || return 0
    zb_manifest_records_v _cr "$_man" creates 2>/dev/null || _cr=""
    zb_manifest_kinds_v _se "$_man" 2>/dev/null || _se=""; _se="${_se//|/ }"
    while IFS= read -r _l; do
        if [[ "$_l" =~ ^-\ ([a-z-]+):\  ]]; then
            [[ -n "$_own" ]] && _sko+="$_own"$'\n'
            _own=""; _k="${BASH_REMATCH[1]}"; _keep=0
            # A group it is shown: a heading line, never a record's words.
            _gh=$'\n'"### [a-z0-9-]+ — $_k: "
            [[ " $_cr $_se " == *" $_k "* || "$_recs" =~ $_gh ]] && _keep=1
            if (( _keep )) && [[ " $_cr " == *" $_k "* ]]; then
                _ot=""; zb_records_own_types_v _ot "$_man" "$_k"; _own="$_ot"
            fi
        elif [[ "$_l" != "  "* ]]; then
            _keep=1
        fi
        (( _keep )) && _sko+="$_l"$'\n'
    done <<< "$_kt"
    [[ -n "$_own" ]] && _sko+="$_own"$'\n'
    _sko="${_sko%$'\n'}"
    # Only the heading left: no kind is this stage's.
    [[ "$_sko" == *$'\n'* ]] || _sko=""
    return 0
}
