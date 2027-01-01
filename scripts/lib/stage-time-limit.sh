#!/usr/bin/env bash
# scripts/lib/stage-time-limit.sh — the whole-stage time limit (ADR-021, amended
# 2026-10-15). Read from the loaded template (_TPL_SOURCE_FILE, exported by
# load_template), so every dispatch arm — the map arm's generated script
# included — sees the same value.
#
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

[[ -n "${_ZBUILD_STAGE_TIME_LIMIT_LOADED:-}" ]] && return 0
_ZBUILD_STAGE_TIME_LIMIT_LOADED=1
_ZB_STL_ROOT="${BASH_SOURCE[0]%/*}/../.."   # the checkout, with no process
[[ "$_ZB_STL_ROOT" == /* ]] || _ZB_STL_ROOT="$PWD/$_ZB_STL_ROOT"

# Per-stage `timeout_s:` — how long the engine lets the WHOLE stage run before
# it stops it (every model call, check and retry inside it). Not router.timeout_s,
# which bounds one model call. 900 seconds (15 minutes) when unset. Read lazily
# from the template source, like template_stage_retry.
template_stage_time_limit() {
    local _tstl; template_stage_time_limit_v _tstl "$1"; printf '%s' "$_tstl"
}
# template_stage_time_limit_v <var> <stage> — the same into <var>. One read of
# the template gives every stage's limit (template_stage_time_limits_load), and
# load_template makes that read in the runner's shell, so every dispatch
# inherits it (ADR-065 §5): asked per stage, the read was redone in each
# dispatch's subshell.
declare -gA _ZB_STAGE_TL_MEMO=()   # "<template>\034<stage>" → its timeout_s text; "<template>\034" → read
template_stage_time_limit_v() {
    local -n _tstv="$1"
    template_stage_time_limits_load
    _tstv="${_ZB_STAGE_TL_MEMO["${_TPL_SOURCE_FILE:-}"$'\034'"$2"]:-}"
    # A stage a map lists, with no limit of its own, has the map's (ADR-054).
    local _tst_m="_TPL_MAP_OF_${2//-/_}"
    [[ -n "$_tstv" || -z "${!_tst_m:-}" ]] || _tstv="${_ZB_STAGE_TL_MEMO["${_TPL_SOURCE_FILE:-}"$'\034'"${!_tst_m}"]:-}"
    [[ "$_tstv" =~ ^[1-9][0-9]*$ ]] || _tstv=900
}

# template_stage_time_limits_load — every stage's `timeout_s:` from the template,
# in one pass, into _ZB_STAGE_TL_MEMO; once per template (…_reload reads again).
# A stage's limit is its block's own `timeout_s:` one level in: the block opens
# at `<stage>:` in column 0, or two deep under `stage_definitions:`, and closes
# at the next line no deeper than its header; the first such line wins, and a
# block can open again further down. Every stage is followed at once, rule for
# rule as the per-stage reader this replaces (tests/unit/shell-work-cost-test.sh
# W5 holds the two equal).
template_stage_time_limits_load() {
    local f="${_TPL_SOURCE_FILE:-}"
    [[ -n "$f" ]] || return 0
    [[ -n "${_ZB_STAGE_TL_MEMO["$f"$'\034']+x}" ]] && return 0
    _ZB_STAGE_TL_MEMO["$f"$'\034']=1
    [[ -f "$f" ]] || return 0
    local line lead li in_defs=0 s s1 s4 s4_was v
    local -A open=() ind=() found=()
    while IFS= read -r line || [[ -n "$line" ]]; do
        if [[ "$line" =~ ^stage_definitions:[[:space:]]*$ ]]; then in_defs=1; continue; fi
        lead="${line%%[! ]*}"; li=${#lead}
        s1=""; [[ "$line" =~ ^([A-Za-z_][A-Za-z0-9_.-]*):[[:space:]]*$ ]] && s1="${BASH_REMATCH[1]}"
        (( in_defs )) && [[ "$line" =~ ^[a-zA-Z_] ]] && in_defs=0
        s4=""; (( in_defs )) && [[ "$line" =~ ^\ \ ([A-Za-z_][A-Za-z0-9_.-]*):[[:space:]]*$ ]] && s4="${BASH_REMATCH[1]}"
        s4_was="${s4:+${open[$s4]:-}}"
        for s in "${!open[@]}"; do
            if [[ "$line" =~ [^[:space:]] ]] && (( li <= ind[$s] )); then unset 'open[$s]'; continue; fi
            if (( li == ind[$s] + 2 )) && [[ "$line" =~ ^[[:space:]]+timeout_s:[[:space:]]* ]]; then
                v="${line:${#BASH_REMATCH[0]}}"
                if [[ "$v" == *#* ]]; then v="${v%%#*}"; v="${v%"${v##*[![:space:]]}"}"; fi
                _ZB_STAGE_TL_MEMO["$f"$'\034'"$s"]="${v//[[:space:]]/}"
                found[$s]=1; unset 'open[$s]'
            fi
        done
        if [[ -n "$s1" && -z "${found[$s1]:-}" ]]; then open[$s1]=1; ind[$s1]=0; fi
        if [[ -n "$s4" && -z "${found[$s4]:-}" && -z "$s4_was" ]]; then open[$s4]=1; ind[$s4]=2; fi
    done 2>/dev/null < "$f"
}

# template_stage_time_limits_reload — forget the template's limits and read it
# again: load_template's call, as the file may have changed since it was read.
template_stage_time_limits_reload() {
    local f="${_TPL_SOURCE_FILE:-}" k
    [[ -n "$f" ]] || return 0
    for k in "${!_ZB_STAGE_TL_MEMO[@]}"; do
        [[ "$k" == "$f"$'\034'* ]] && unset "_ZB_STAGE_TL_MEMO[$k]"
    done
    template_stage_time_limits_load
}

# stage_time_limit_marker_path <state_file> <stage> — the file the stage's
# watchdog writes when it stops the stage at its limit (plugin_hook_call), and
# beside it the stage's pid file. #2611: a map member's is its own, as it is a
# stage of its own (ADR-054). _v <var> <state_file> <stage>: the same into <var>, no process.
stage_time_limit_marker_path() {
    local _stlm; stage_time_limit_marker_path_v _stlm "$1" "$2"; printf '%s' "$_stlm"
}
stage_time_limit_marker_path_v() {
    local -n _stlmv="$1"; local _sd="${2%/*}"
    [[ "$_sd" == "$2" ]] && _sd="."
    _stlmv="$_sd/runtime/stage-time-limit.${3//[^A-Za-z0-9._-]/_}"
}

# Each stage's longest finished try is a file of its own, <times>.<stage>,
# written only by that stage: the stages of a map finish at once, and none
# rewrites another's (ADR-021 §5).
# stage_time_needed_v <var> <stage> <times> — the stage's limit: twice its
# longest finished try, at least 600 s and at most its timeout_s; its
# timeout_s when it has finished none.
stage_time_needed_v() {
    local -n _stn="$1"; local _tpl _max=""
    template_stage_time_limit_v _tpl "$2"; _stn="$_tpl"
    [[ -f "$3.$2" && ! -L "$3.$2" ]] && IFS= read -r _max < "$3.$2"
    [[ "$_max" =~ ^[0-9]{1,9}$ ]] || return 0
    _stn=$(( 10#$_max * 2 )); (( _stn >= 600 )) || _stn=600; (( _stn <= _tpl )) || _stn=$_tpl
}

# stage_time_record <stage> <seconds> <times> — notes a finished try: kept
# only when it is the stage's longest, so no run of short tries lowers the
# limit below what a whole try needs.
stage_time_record() {
    local _f="$3.$1" _old=""
    [[ "$2" =~ ^[0-9]{1,9}$ && "$1" =~ ^[A-Za-z0-9._-]+$ && ! -L "$_f" ]] || return 0
    [[ -f "$_f" ]] && IFS= read -r _old < "$_f"
    [[ "$_old" =~ ^[0-9]{1,9}$ ]] && (( 10#$_old >= 10#$2 )) && return 0
    printf '%s\n' "$(( 10#$2 ))" > "$_f" 2>/dev/null || true
}

# stage_time_try_end <stage> <start> <stopped-mark> <rc> <times> <state_dir>
# — notes how long a try took: a try stopped at its limit as
# needing the template's whole limit; a try that passed, as long as it took;
# any other try, not at all, so no short try holds the limit below what a
# whole try needs (ADR-021 §5).
stage_time_try_end() {
    local _tpl _m="" _p="" _h=""
    if [[ -f "$3" ]]; then
        template_stage_time_limit_v _tpl "$1"; stage_time_record "$1" "$_tpl" "$5"
        return 0
    fi
    zb_stage_file_v _m; [[ "$4" == 0 && -f "$_m" ]] || return 0
    # Only a try that passed did its whole work: one that stopped early (a
    # check that ended it before its main step) never lowers the limit.
    declare -F _verdict_primary_output_path_v >/dev/null 2>&1 \
        || source "$_ZB_STL_ROOT/core/pipeline/verdict.sh" 2>/dev/null || return 0
    _verdict_primary_output_path_v _p "$_m"; [[ -n "$_p" ]] || return 0
    _verdict_resolve_path_v _p "$_p" "$6"
    [[ -f "$_p" && ! -L "$_p" ]] && IFS= read -r -n 64 _h < "$_p"
    [[ "$_h" =~ ^\{\"output\":[0-9]+,\"outcome\":\"pass\" ]] || return 0
    stage_time_record "$1" $(( EPOCHSECONDS - $2 )) "$5"
}

# stage_time_fits <seconds> — 0 when the run (ZBUILD_RUN_DEADLINE) has time
# left for a try of that long, and always for an end-of-run stage (the
# always-run stages still run). Otherwise the try is not started: it says
# why, and the run stops as at its own limit (ADR-021 §5).
stage_time_fits() {
    local _left
    [[ -z "${ZBUILD_TEARDOWN_SCOPE:-}" && "${ZBUILD_RUN_DEADLINE:-}" =~ ^[0-9]+$ ]] || return 0
    _left=$(( ZBUILD_RUN_DEADLINE - EPOCHSECONDS ))
    (( _left >= $1 )) && return 0
    warn "not enough time left to finish ${ZBUILD_CURRENT_STAGE:-the stage} (it may take ${1}s, the run has ${_left}s left): it is not started, and the run stops here"
    emit_event "stage.not_started.no_time" "stage=${ZBUILD_CURRENT_STAGE:-}" "seconds=$1" "left=$_left" 2>/dev/null || true
    # A map member's own script loads no stop code: load it, so the run stops.
    declare -F _zbuild_arm_abort_sentinel >/dev/null 2>&1 \
        || source "$_ZB_STL_ROOT/scripts/lib/abort-propagation.sh" 2>/dev/null || true
    declare -F _zbuild_arm_abort_sentinel >/dev/null 2>&1 && _zbuild_arm_abort_sentinel timed_out
    return 1
}

# stage_time_limit_v <var> <stage> <times> — the seconds the engine lets a try
# of the stage run: what it needs (stage_time_needed_v) and, as a call may
# finish in its grace past its own limit, the same grace (ADR-021 §5); a stage
# whose stage file lists no model calls makes none and gets no grace.
stage_time_limit_v() {
    local -n _stl="$1"; local _stl_grace="${ZBUILD_CALL_GRACE_S:-300}" _stl_sf="" _stl_calls=""
    stage_time_needed_v _stl "$2" "$3"
    [[ "$_stl_grace" =~ ^[0-9]+$ ]] || _stl_grace=300
    zb_stage_file_v _stl_sf; manifest_calls_v _stl_calls "$_stl_sf"
    [[ -n "$_stl_calls" ]] || _stl_grace=0
    _stl=$(( _stl + _stl_grace ))
}
