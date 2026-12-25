#!/usr/bin/env bash
# scripts/lib/records-seen.sh — the stages of a run that see each record kind
# (#2677, ADR-077): what the done rule waits on (zb_rec_done_v). Read from the
# template's stages and their manifests' records: sees:, in this shell.
#
# Sourced library: no set -euo pipefail. Needs _inputs_stage_manifest_v
# (core/plugin-registry/manifest-index.sh, loaded with input-resolve.sh).

[[ -n "${_ZBUILD_RECORDS_SEEN_LOADED:-}" ]] && return 0
_ZBUILD_RECORDS_SEEN_LOADED=1
# shellcheck source=./manifest-records.sh
source "${BASH_SOURCE[0]%/*}/manifest-records.sh"

# _zb_records_map_v <var> <sees|creates> <prefixes 0|1> <plugins_root> <stage…>
# — "kind:id,id kind:id": each kind some stage sees (or creates), kinds in name
# order, with the manifest ids of those stages in the order given, each once;
# with <prefixes> 1, then each such stage's id prefix, "@PX:id", in that order,
# and each such stage whose manifest says stops_run: true, "!id" (#2677 step 4).
# A name with no stage file (a loop's or a map's) adds nothing; a stage file's
# own path (….yaml) stands for its stage (ADR-054). In this shell.
_zb_records_map_v() {
    local -n _zrs="$1"; local _key="$2" _wpx="$3" _proot="$4" _st _m _id _px _k _l _zrs_kinds _zrs_px="" _zrs_stop="" _sr; shift 4
    local -A _by=() _done=()
    local -a _kinds=()
    _zrs=""
    for _st in "$@"; do
        # A stage, or a manifest's own path (a stage alone, its run not known).
        _m="$_st"; [[ "$_st" == */*.yaml ]] || { _m=""; _inputs_stage_manifest_v _m "$_st" "$_proot" 2>/dev/null || continue; }
        [[ -r "$_m" ]] || continue
        _id=""; _px=""; _sr=0
        while IFS= read -r _l || [[ -n "$_l" ]]; do
            [[ "$_l" =~ ^id:[[:space:]]*([A-Za-z0-9_.-]+) ]] && _id="${BASH_REMATCH[1]}"
            [[ "$_l" =~ ^id_prefix:[[:space:]]*\"?([A-Z]{2})\"? ]] && _px="${BASH_REMATCH[1]}"
            [[ "$_l" =~ ^[[:space:]]{2}stops_run:[[:space:]]*true[[:space:]]*$ ]] && _sr=1
        done < "$_m"
        [[ -n "$_id" && -z "${_done[$_id]:-}" ]] || continue
        _done[$_id]=1
        zb_manifest_records_v _zrs_kinds "$_m" "$_key" 2>/dev/null || continue
        [[ -n "$_zrs_kinds" && "$_wpx" == 1 && -n "$_px" ]] && _zrs_px+=" @$_px:$_id"
        [[ -n "$_zrs_kinds" && "$_wpx" == 1 && "$_sr" == 1 ]] && _zrs_stop+=" !$_id"
        for _k in $_zrs_kinds; do
            [[ -n "${_by[$_k]:-}" ]] || _kinds+=("$_k")
            _by[$_k]+="${_by[$_k]:+,}$_id"
        done
    done
    # Kinds in name order, sorted in this shell: a handful, no process.
    local _i _j _t
    for (( _i = 1; _i < ${#_kinds[@]}; _i++ )); do
        _t="${_kinds[_i]}"
        for (( _j = _i - 1; _j >= 0; _j-- )); do
            [[ "${_kinds[_j]}" > "$_t" ]] || break
            _kinds[_j + 1]="${_kinds[_j]}"
        done
        _kinds[_j + 1]="$_t"
    done
    for _k in ${_kinds[@]+"${_kinds[@]}"}; do _zrs+="${_zrs:+ }$_k:${_by[$_k]}"; done
    _zrs+="$_zrs_px$_zrs_stop"; _zrs="${_zrs# }"
    return 0
}

# zb_records_seen_v <var> <plugins_root> <stage…> — each kind the stages see,
# with those stages (manifest ids): "kind:id,id kind:id".
zb_records_seen_v() { _zb_records_map_v "$1" sees 0 "${@:2}"; }

# zb_records_makers_v <var> <plugins_root> <stage…> — each kind the stages
# create, with those stages, then each creating stage's id prefix:
# "kind:id,id … @PX:id …" (#2677 step 4: where a finding goes).
zb_records_makers_v() { _zb_records_map_v "$1" creates 1 "${@:2}"; }

# zb_records_kinds_text_v <var> <plugins_root> <stage…> — the run's record
# kinds and types as a stage's prompt lists them (#2677 step 5): each kind each
# stage creates, with that stage and its description, its words and what each
# means, then each of its types
# with what it is, when to raise a finding about one, and its fields; empty
# when no stage creates records. In bash, from the manifests' declarations.
zb_records_kinds_text_v() {
    local -n _zrk="$1"; local _proot="$2" _st _m _id _k _t _l _cr _rw _f _out=""; local -a _fs=(); shift 2
    local -A _done=() _dv=()
    _zrk=""
    for _st in "$@"; do
        _m=""; _inputs_stage_manifest_v _m "$_st" "$_proot" 2>/dev/null || continue
        [[ -r "$_m" ]] || continue
        _id=""
        while IFS= read -r _l || [[ -n "$_l" ]]; do
            [[ "$_l" =~ ^id:[[:space:]]*([A-Za-z0-9_.-]+) ]] && { _id="${BASH_REMATCH[1]}"; break; }
        done < "$_m"
        [[ -n "$_id" && -z "${_done[$_id]:-}" ]] || continue
        _done[$_id]=1
        zb_manifest_records_v _cr "$_m" creates 2>/dev/null || continue
        [[ -n "$_cr" ]] || continue
        _dv=(); zb_manifest_records_decl_v _dv "$_m" || continue
        for _k in $_cr; do
            _out+="- $_k, by $_id: ${_dv[kind.$_k.description]:-}"$'\n'
            # Each word and what it means (audit B: F17), in the manifest's order.
            _l=""
            for _t in ${_dv[kind.$_k.words]:-}; do _l+="${_l:+, }$_t (${_dv[kind.$_k.word.$_t]})"; done
            [[ -n "$_l" ]] && _out+="  - words: $_l"$'\n'
            for _t in "${!_dv[@]}"; do
                [[ "$_t" =~ ^type\.$_k\.([a-z0-9-]+)\.description$ ]] || continue
                _t="${BASH_REMATCH[1]}"; _rw="${_dv[type.$_k.$_t.raise_when]:-}"
                if [[ "$_rw" == never* ]]; then _rw="Only $_id raises one."; else _rw="Raise a finding about one $_rw."; fi
                _l=""
                read -r -a _fs <<< "${_dv[type.$_k.$_t.fields]:-}"
                for _f in ${_fs[@]+"${_fs[@]}"}; do
                    [[ "$_f" == *\? ]] && _f="${_f%\?} (optional)"
                    _l+="${_l:+, }$_f"
                done
                _out+="  - type $_t: ${_dv[type.$_k.$_t.description]:-}. $_rw Fields: $_l."$'\n'
            done
        done
    done
    [[ -n "$_out" ]] || return 0
    _zrk="Record kinds and types in this run — what each is, and when to raise a finding about one (a finding names the kinds that must change and the ids of the records it is about):"$'\n'"${_out%$'\n'}"
}

# _zb_records_run_v <var> <env-name> <fn> — the run's, as zb_records_seen_run_v
# says.
_zb_records_run_v() {
    local -n _zrr="$1"; local _env="$2" _fn="$3"
    _zrr=""
    if [[ -n "${!_env+x}" ]]; then _zrr="${!_env}"; return 0; fi
    # #2680: a delivery run shows the records of the run that built the change,
    # so they are judged by that run's template (the deliver job is told it),
    # worked out in a subshell: the template this run runs stays loaded.
    if [[ -n "${ZBUILD_RECORDS_TEMPLATE:-}" ]]; then
        local _zrr_f
        declare -F resolve_template_file >/dev/null 2>&1 \
            || source "${BASH_SOURCE[0]%/*}/../../core/pipeline/template-resolver.sh" 2>/dev/null || return 1
        _zrr_f="$(resolve_template_file "$ZBUILD_RECORDS_TEMPLATE" "${ZBUILD_MAIN_REPO_ROOT:-$PWD}" 2>/dev/null)" && [[ -r "$_zrr_f" ]] || {
            printf 'records-seen: the template that built the change (%s) cannot be found\n' "$ZBUILD_RECORDS_TEMPLATE" >&2; return 1; }
        _zrr="$(unset ZBUILD_RECORDS_TEMPLATE _TPL_STAGES; _TPL_SOURCE_FILE="$_zrr_f"
            _zb_records_run_v _ZB_RECORDS_BUILT "$_env" "$_fn" && printf '%s' "$_ZB_RECORDS_BUILT")" || return 1
        export "$_env=$_zrr"
        return 0
    fi
    if [[ -z "${_TPL_STAGES[0]+x}" ]]; then
        [[ -r "${_TPL_SOURCE_FILE:-}" ]] || return 1
        declare -F load_template >/dev/null 2>&1 \
            || source "${BASH_SOURCE[0]%/*}/../../core/pipeline/template.sh" 2>/dev/null || return 1
        load_template "$_TPL_SOURCE_FILE" >/dev/null 2>&1 || return 1
    fi
    declare -F _inputs_stage_manifest_v >/dev/null 2>&1 \
        || source "${BASH_SOURCE[0]%/*}/../../core/pipeline/input-resolve.sh" 2>/dev/null || return 1
    # The engine's own spelling of the plugins folder: the manifest index is
    # kept by that name, so another spelling of the same folder builds it again.
    # A map's stages are the run's stages too (ADR-054): it is a mechanism.
    local -a _zrr_st=(); template_flow_stages_v _zrr_st
    _zrr_st+=(${_TPL_ALWAYS_RUN[@]+"${_TPL_ALWAYS_RUN[@]}"})
    "$_fn" _zrr "${ZBUILD_PLUGINS_ROOT:-${_ZBUILD_ROOT:-${BASH_SOURCE[0]%/*}/../..}/plugins}" \
        ${_zrr_st[@]+"${_zrr_st[@]}"} || true
    export "$_env=$_zrr"
    return 0
}

# zb_records_seen_run_v <var> — the run's: ZBUILD_RECORDS_SEEN when set; else
# from the template this process has loaded (the runner: its flow and always-run
# stages); else from the template file the runner names (_TPL_SOURCE_FILE),
# loaded here once (the status comment's own process). Either is kept in
# ZBUILD_RECORDS_SEEN for the next read. No template, or one that cannot be
# read: rc 1, nothing kept, so a reader takes nothing as done.
zb_records_seen_run_v() { _zb_records_run_v "$1" ZBUILD_RECORDS_SEEN zb_records_seen_v; }

# zb_records_makers_run_v <var> — the run's makers, the same way, kept in
# ZBUILD_RECORDS_MAKERS.
zb_records_makers_run_v() { _zb_records_run_v "$1" ZBUILD_RECORDS_MAKERS zb_records_makers_v; }

# zb_run_fix_kinds_v <var> [line-var] [list-var] — the kinds a finding may name
# on fix: (ADR-068 §4): each kind a stage of the run creates, but finding, by
# name; when the run makes none (or there is no run), each kind the rules have.
# Into [line-var], the fix: line every prompt shows; into [list-var], each kind
# a line with its description from its maker's stage file. No process.
zb_run_fix_kinds_v() {
    local -n _zfk="$1"; local _zfk_mk="" _w _f _id; local -A _zfk_s=() _zfk_by=()
    _zfk=""
    if zb_records_makers_run_v _zfk_mk; then
        for _w in $_zfk_mk; do
            [[ "$_w" == [a-z]*:* ]] || continue; _id="${_w#*:}"; _w="${_w%%:*}"
            [[ "$_w" == finding || -n "${_zfk_s[$_w]:-}" ]] || { _zfk_s[$_w]=1; _zfk_by[$_w]="${_id%%,*}"; _zfk+="${_zfk:+ }$_w"; }
        done
    fi
    if [[ -z "$_zfk" ]]; then
        declare -p ZB_REC_RULES_FILES >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/record-jq.sh"
        for _f in ${ZB_REC_RULES_FILES[@]+"${ZB_REC_RULES_FILES[@]}"}; do
            _w="${_f##*/}"; _w="${_w%.json}"; [[ "$_w" == finding ]] && continue
            _zfk+="${_zfk:+ }$_w"; _id="${_f%/*}"; _zfk_by[$_w]="${_id##*/}"
        done
    fi
    if [[ -n "${2:-}" ]]; then
        local -n _zfl="$2"; local _l="${_zfk// /, }"
        [[ "$_l" == *", "* ]] && _l="${_l%, *} or ${_l##*, }"
        _zfl="fix: <the kind that must change: $_l; if you cannot tell which, each it could be, as words, and say so>"
    fi
    [[ -n "${3:-}" ]] || return 0
    local -n _zfd="$3"; local _m; local -A _dv=(); _zfd=""
    declare -F _inputs_stage_manifest_v >/dev/null 2>&1 \
        || source "${BASH_SOURCE[0]%/*}/../../core/pipeline/input-resolve.sh" 2>/dev/null
    for _w in $_zfk; do
        _dv=(); _m=""
        _inputs_stage_manifest_v _m "${_zfk_by[$_w]:-}" 2>/dev/null && zb_manifest_records_decl_v _dv "$_m" 2>/dev/null
        _zfd+="${_zfd:+$'\n'}- $_w: ${_dv[kind.$_w.description]:-}"
    done
}

# zb_records_kinds_text_run_v <var> — the run's kinds and types text, the same
# way, kept in ZBUILD_RECORDS_KINDS.
zb_records_kinds_text_run_v() { _zb_records_run_v "$1" ZBUILD_RECORDS_KINDS zb_records_kinds_text_v; }
