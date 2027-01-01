#!/usr/bin/env bash
# scripts/lib/records-seen.sh — the stages of a run that answer each record
# kind (#2677, ADR-077): what the done rule waits on (zb_rec_done_v). Read from
# the template's stages and their manifests' records: answers:, in this shell;
# a kind a stage only sees waits on nobody for it.
#
# Sourced library: no set -euo pipefail. Needs _inputs_stage_manifest_v
# (core/plugin-registry/manifest-index.sh, loaded with input-resolve.sh).

[[ -n "${_ZBUILD_RECORDS_SEEN_LOADED:-}" ]] && return 0
_ZBUILD_RECORDS_SEEN_LOADED=1
# shellcheck source=./manifest-records.sh
source "${BASH_SOURCE[0]%/*}/manifest-records.sh"

# _zb_records_map_v <var> <answers|creates> <prefixes 0|1> <plugins_root> <stage…>
# — "kind:id,id kind:id": each kind some stage answers (or creates), kinds in name
# order, with the manifest ids of those stages in the order given, each once;
# with <prefixes> 1, then each such stage's id prefix, "@PX:id", in that order,
# and each such stage whose manifest says stops_run: true, "!id" (#2677 step 4).
# A name with no stage file (a loop's or a map's) adds nothing; a stage file's
# own path (….yaml) stands for its stage (ADR-054). In this shell.
_zb_records_map_v() {
    local -n _zrs="$1"; local _key="$2" _wpx="$3" _proot="$4" _st _m _id _px _k _l _zrs_kinds _zrs_px="" _zrs_marks="" _sr _ce; shift 4
    local -A _by=() _done=()
    local -a _kinds=()
    _zrs=""
    for _st in "$@"; do
        # A stage, or a manifest's own path (a stage alone, its run not known).
        _m="$_st"; [[ "$_st" == */*.yaml ]] || { _m=""; _inputs_stage_manifest_v _m "$_st" "$_proot" 2>/dev/null || continue; }
        [[ -r "$_m" ]] || continue
        _id=""; _px=""; _sr=0; _ce=0
        while IFS= read -r _l || [[ -n "$_l" ]]; do
            [[ "$_l" =~ ^id:[[:space:]]*([A-Za-z0-9_.-]+) ]] && _id="${BASH_REMATCH[1]}"
            [[ "$_l" =~ ^id_prefix:[[:space:]]*\"?([A-Z]{2})\"? ]] && _px="${BASH_REMATCH[1]}"
            [[ "$_l" =~ ^[[:space:]]{2}stops_run:[[:space:]]*true[[:space:]]*$ ]] && _sr=1
            [[ "$_l" =~ ^[[:space:]]{2}checks_every_finding:[[:space:]]*true[[:space:]]*$ ]] && _ce=1
        done < "$_m"
        [[ -n "$_id" && -z "${_done[$_id]:-}" ]] || continue
        _done[$_id]=1
        zb_manifest_records_v _zrs_kinds "$_m" "$_key" 2>/dev/null || continue
        [[ -n "$_zrs_kinds" && "$_wpx" == 1 && -n "$_px" ]] && _zrs_px+=" @$_px:$_id"
        [[ -n "$_zrs_kinds" && "$_wpx" == 1 && "$_sr" == 1 ]] && _zrs_marks+=" !$_id"
        # Its check judges every not-required answer to a finding of its own (ADR-068 §4): "^<stage>".
        [[ -n "$_zrs_kinds" && "$_wpx" == 1 && "$_ce" == 1 ]] && _zrs_marks+=" ^$_id"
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
    _zrs+="$_zrs_px$_zrs_marks"; _zrs="${_zrs# }"
    return 0
}

# zb_records_seen_v <var> <plugins_root> <stage…> — each kind the stages
# answer, with those stages (manifest ids): "kind:id,id kind:id".
zb_records_seen_v() { _zb_records_map_v "$1" answers 0 "${@:2}"; }

# zb_records_makers_v <var> <plugins_root> <stage…> — each kind the stages
# create, with those stages, then each creating stage's id prefix:
# "kind:id,id … @PX:id …" (#2677 step 4: where a finding goes).
zb_records_makers_v() { _zb_records_map_v "$1" creates 1 "${@:2}"; }

# zb_records_author_v <var> <fix words> <about id> — <var> 1 when only the
# issue's author can settle a record (ADR-064 §3): its fix names a kind, or its
# about a record under the prefix, of a stage marked stops_run ("!<stage>" in
# the run's makers, zb_records_makers_run_v); else 0. In this shell.
zb_records_author_v() {
    local -n _zra="$1"; local _mk="" _t _s _w _hit; local -a _ws=()
    _zra=0
    zb_records_makers_run_v _mk || return 0
    _mk=" $_mk "
    [[ "$_mk" == *" !"* ]] || return 0
    read -r -a _ws <<< "$2"   # read as written: never a file pattern
    for _t in $_mk; do
        [[ "$_t" == *:* ]] || continue
        _hit=0; _s="${_t#*:}"
        for _s in ${_s//,/ }; do [[ "$_mk" == *" !$_s "* ]] && _hit=1; done
        (( _hit )) || continue
        if [[ "$_t" == @* ]]; then [[ -n "$3" && "${3:0:2}" == "${_t:1:2}" ]] && _zra=1
        else for _w in ${_ws[@]+"${_ws[@]}"}; do [[ "$_w" == "${_t%%:*}" ]] && _zra=1; done; fi
    done
    return 0
}

# zb_records_kinds_text_v <var> <plugins_root> <stage…> — the run's record
# kinds as a prompt lists them (#2677 step 5; #2860, ADR-067 §3): each kind
# once, by what it is and never by who makes it, with its words and what each
# means, then each of its types: what it is, when to raise a finding about one,
# and its fields. A kind whose rules file describes it (finding, the engine's)
# is described from there, without types: a stage is shown its own types of it
# (zb_records_own_types_v). Empty when no stage creates records. In bash.
zb_records_kinds_text_v() {
    local -n _zrk="$1"; local _proot="$2" _st _m _k _f _cr _out="" _eng=""; shift 2
    local -A _done=() _dv=() _zrk_rf=()
    local -a _zrk_fl=()
    _zrk=""
    declare -F zb_record_rules_files_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/record-rules.sh"
    zb_record_rules_files_v _zrk_fl
    for _f in ${_zrk_fl[@]+"${_zrk_fl[@]}"}; do _k="${_f##*/}"; _zrk_rf[${_k%.json}]="$_f"; done
    for _st in "$@"; do
        _m=""; _inputs_stage_manifest_v _m "$_st" "$_proot" 2>/dev/null || continue
        [[ -r "$_m" ]] || continue
        zb_manifest_records_v _cr "$_m" creates 2>/dev/null || continue
        [[ -n "$_cr" ]] || continue
        _dv=(); zb_manifest_records_decl_v _dv "$_m" || continue
        for _k in $_cr; do
            [[ -z "${_done[$_k]:-}" ]] || continue
            _done[$_k]=1
            # A made kind is described in its maker's stage file; one that is
            # not is the engine's, described by its rules file.
            [[ -n "${_dv[kind.$_k.description]:-}" ]] || { _eng+="${_eng:+ }$_k"; continue; }
            _out+="- $_k: ${_dv[kind.$_k.description]:-}"$'\n'
            _zb_records_words_v _out _dv "$_k"
            _zb_records_types_v _out _dv "$_k" any
        done
    done
    # The engine's kinds: their description and words, from their rules file.
    for _k in $_eng; do
        [[ -r "${_zrk_rf[$_k]:-}" ]] || continue
        _zb_records_rules_text_v _out "$_k" "${_zrk_rf[$_k]}"
    done
    [[ -n "$_out" ]] || return 0
    _zrk="Record kinds and types in this run — what each is, and when to raise a finding about one (a finding names the kinds that must change and the ids of the records it is about):"$'\n'"${_out%$'\n'}"
}

# _zb_records_words_v <var> <decl-assoc> <kind> — appends a kind's words and
# what each means, in its stage file's order (audit B: F17).
_zb_records_words_v() {
    local -n _zrw="$1" _zwd="$2"; local _t _l=""
    for _t in ${_zwd[kind.$3.words]:-}; do _l+="${_l:+, }$_t (${_zwd[kind.$3.word.$_t]})"; done
    [[ -n "$_l" ]] && _zrw+="  - words: $_l"$'\n'
    return 0
}

# _zb_records_types_v <var> <decl-assoc> <kind> <any|own> — appends each type of
# a kind: what it is, its fields, and when a finding is raised about one (any)
# or when the stage raises one of its own (own).
_zb_records_types_v() {
    local -n _zrt="$1" _ztd="$2"; local _k="$3" _t _rw _l _f; local -a _fs=()
    for _t in "${!_ztd[@]}"; do
        [[ "$_t" =~ ^type\.$_k\.([a-z0-9-]+)\.description$ ]] || continue
        _t="${BASH_REMATCH[1]}"; _rw="${_ztd[type.$_k.$_t.raise_when]:-}"
        if [[ "$4" == any ]]; then
            if [[ "$_rw" == never* ]]; then _rw=" No finding is raised about one."; else _rw=" Raise a finding about one $_rw."; fi
        elif [[ "$_rw" == never* || -z "$_rw" ]]; then _rw=""
        else _rw=" Raise one $_rw."
        fi
        _l=""
        read -r -a _fs <<< "${_ztd[type.$_k.$_t.fields]:-}"
        for _f in ${_fs[@]+"${_fs[@]}"}; do
            [[ "$_f" == *\? ]] && _f="${_f%\?} (optional)"
            _f="${_f%!}"   # field! is required of what you write
            _l+="${_l:+, }$_f"
        done
        _zrt+="  - type $_t: ${_ztd[type.$_k.$_t.description]:-}.$_rw Fields: $_l."$'\n'
    done
    return 0
}

# _zb_records_rules_text_v <var> <kind> <rules file> — appends the kind's line
# and its words from its rules file, read in bash, not jq: the block is built
# at the start of every run (ADR-065). The rules files are written two spaces
# a level, one key a line.
_zb_records_rules_text_v() {
    local -n _zrx="$1"; local _l _in=0 _d="" _w="" _v
    declare -F zb_json_unescape_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/json-text.sh"
    local _rd="^  \"description\": \"${ZB_JSON_STR_RE}\",?\$" _rw="^    \"([a-z-]+)\": \"${ZB_JSON_STR_RE}\",?\$"
    while IFS= read -r _l || [[ -n "$_l" ]]; do
        if (( _in )); then
            [[ "$_l" == "  }"* ]] && { _in=0; continue; }
            [[ "$_l" =~ $_rw ]] || continue
            zb_json_unescape_v _v "${BASH_REMATCH[2]}"; _w+="${_w:+, }${BASH_REMATCH[1]} ($_v)"
        elif [[ "$_l" =~ $_rd ]]; then
            zb_json_unescape_v _d "${BASH_REMATCH[1]}"
        elif [[ "$_l" == '  "words": {' ]]; then
            _in=1
        fi
    done < "$3"
    _zrx+="- $2: $_d"$'\n'
    [[ -z "$_w" ]] || _zrx+="  - words: $_w"$'\n'
}

# zb_records_own_types_v <var> <manifest> <kind> — a stage's own types of a
# kind the engine describes (finding): what each is and its fields; empty for a
# kind its stage file describes, or one it declares no types of.
zb_records_own_types_v() {
    local -n _zrot="$1"; local -A _odv=()
    _zrot=""
    zb_manifest_records_decl_v _odv "$2" 2>/dev/null || return 0
    # A kind its stage file describes lists its types for every stage already.
    [[ -z "${_odv[kind.$3.description]:-}" ]] || return 0
    _zb_records_types_v _zrot _odv "$3" own
    _zrot="${_zrot%$'\n'}"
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
        _zfl="fix: <the kind that must change: $_l; if you cannot tell which, each it could be (such as change or test), and say so in your words, not on this line; a list has spaces, commas, \"or\" or \"and\" between>"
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
