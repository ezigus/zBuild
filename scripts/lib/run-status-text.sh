#!/usr/bin/env bash
# scripts/lib/run-status-text.sh — what a row of the run-status comment says
# (#2131, ADR-064 §4): a stage's findings and its summary's first line, as
# text. Sourced by run-status-render.sh; split from it (#2480) to keep each
# under 500 lines. Pure: reads files, writes nothing.

[[ -n "${_ZBUILD_RUN_STATUS_TEXT_LOADED:-}" ]] && return 0 2>/dev/null
_ZBUILD_RUN_STATUS_TEXT_LOADED=1
# A stage's file and the plugin it runs (ADR-078), when the engine is here:
# post-run's checkout holds scripts/lib alone.
_RST_INDEX="${BASH_SOURCE[0]%/*}/../../core/plugin-registry/manifest-index.sh"
# shellcheck source=/dev/null
declare -F _inputs_stage_manifest_v >/dev/null 2>&1 || { [[ -r "$_RST_INDEX" ]] && source "$_RST_INDEX"; }

# rsc_row_word_v <var> <state_dir> <stage> <verdict> <rc> <summary> — a closed
# try's word, bold (audit C4, ADR-064 §4; decided with the user 2026-12-13). A
# try that broke keeps its own word and exit code. One that finished — judged
# pass or fail, ran again for what it found (`unusable` with records or
# findings shown), or ran again for a finding waiting on it (`complete`) — is
# "failed — waiting on it: <ids>" when something open waits on its stage (or
# on one in it, a loop), failed saying why when the records cannot be read,
# else "finished" (audit C2's one rule): its own pass or fail is never shown.
# An id no saved copy holds is counted, not named, and _RSC_RECORDS_UNSAVED=1
# so the row is drawn again.
rsc_row_word_v() {
    local -n _rww="$1"
    local _w_sd="$2" _w_st="$3" _w_v="$4" _w_rc="$5" _w_sm="$6" _w_l _w_id _w_sv="" _w_names="" _w_new=0 _w_ids _w_f
    local -a _w_rf=() _w_lv=()
    if [[ -n "$_w_rc" && "$_w_rc" != 0 ]] || [[ "$_w_v" != pass && "$_w_v" != fail && "$_w_v" != failed && "$_w_v" != complete \
          && ! ( "$_w_v" == unusable && ( "$_w_sm" == "open: "* || "$_w_sm" == "found: "* ) ) ]]; then
        # A pass or fail word is the stage's own: one that exited non-zero failed.
        [[ "$_w_v" == pass || "$_w_v" == fail ]] && _w_v=failed
        _rww="**${_w_v}**"; [[ -n "$_w_rc" && "$_w_rc" != 0 ]] && _rww="**${_w_v} rc=${_w_rc}**"
        return 0
    fi
    _rww="**finished**"; [[ "$_w_v" == failed ]] && _rww="**failed**"
    _w_rf=("$_w_sd"/artifacts/*-records.json); [[ -e "${_w_rf[0]}" ]] || return 0   # none: no load, no process
    declare -F _zb_lw_done >/dev/null 2>&1 || source "$_RSC_ROOT/core/pipeline/loop-waits.sh" 2>/dev/null || return 0
    local _w_root="${ZBUILD_PLUGINS_ROOT:-$_RSC_ROOT/plugins}"
    zb_run_records_files_v _w_rf "$_w_root" "$_w_sd"; (( ${#_w_rf[@]} )) || return 0
    # A read that failed is never frozen: the row is drawn again once it reads.
    if ! _zb_lw_done "$_w_root" "$_w_sd"; then
        _RSC_RECORDS_UNSAVED=1; _rww="**failed** — ${_ZB_LOOP_WAITS_WHY:-its records cannot be read}"; return 0
    fi
    declare -F _tpl_flow_leaves_v >/dev/null 2>&1 && _tpl_flow_leaves_v _w_lv "$_w_st"
    (( ${#_w_lv[@]} )) || _w_lv=("$_w_st")
    _zb_lw_ids_v _w_ids "$_w_root" "${_w_lv[@]}"; [[ "$_w_ids" == " " ]] && _w_ids=" $_w_st "
    for _w_f in "${_w_rf[@]}"; do
        _w_f="$_w_sd/saved/${_w_f##*/}"
        [[ -f "$_w_f" ]] && { _w_l=""; IFS= read -r -d '' _w_l < "$_w_f" || true; _w_sv+="$_w_l"; }
    done
    while IFS= read -r _w_l; do
        [[ -n "$_w_l" ]] || continue
        for _w_id in ${_w_l#* }; do [[ "$_w_ids" == *" $_w_id "* ]] && { _w_id="${_w_l%% *}"; break; }; _w_id=""; done
        [[ -n "$_w_id" ]] || continue
        if [[ "$_w_sv" =~ \"id\"[[:space:]]*:[[:space:]]*\""$_w_id"\" ]]; then _w_names+="${_w_names:+, }$_w_id"
        else _w_new=$((_w_new + 1)); fi
    done <<< "$_ZB_LW_WAITS"
    if (( _w_new )); then
        _RSC_RECORDS_UNSAVED=1; _w_names+="${_w_names:+, }$_w_new new record"; (( _w_new > 1 )) && _w_names+="s"
    fi
    [[ -n "$_w_names" ]] && _rww="**failed** — waiting on it: $_w_names"
    return 0
}

# rsc_records_warm <state_dir> — the records rule set up once in the sidecar's
# shell (ADR-065): loop-waits.sh, the stages that see and make each kind, and
# the producer index, so a refresh (a subshell) inherits them and runs only the
# done rule. Rc 1 when the stages cannot be worked out (no template).
rsc_records_warm() {
    local _rw_s="" _rw_m=""
    declare -F _zb_lw_done >/dev/null 2>&1 || source "$_RSC_ROOT/core/pipeline/loop-waits.sh" 2>/dev/null || return 1
    zb_records_seen_run_v _rw_s && zb_records_makers_run_v _rw_m || return 1
    _inputs_build_producer_index "${ZBUILD_PLUGINS_ROOT:-$_RSC_ROOT/plugins}" "$1" 2>/dev/null
    return 0
}

# rsc_records_count_v <var> <state_dir> — "<open> of <all> records open" for
# the run's records (audit C4: a running row counts records, never failing
# stages); empty when it keeps none or they cannot be read.
rsc_records_count_v() {
    local -n _rcv="$1"; local -a rf=("$2"/artifacts/*-records.json)
    _rcv=""; [[ -e "${rf[0]}" ]] || return 0
    declare -F zb_run_records_count_v >/dev/null 2>&1 || source "$_RSC_ROOT/core/pipeline/loop-waits.sh" 2>/dev/null || return 0
    zb_run_records_count_v _rcv "${ZBUILD_PLUGINS_ROOT:-$_RSC_ROOT/plugins}" "$2" 2>/dev/null || _rcv=""
    return 0
}

# rsc_row_findings_v <var> <state_dir> <stage> [result_path] — what a try that
# did not pass raised and is still open (ADR-064 §4; audit C4): its stage's
# records, drawn from the saved copy (an id only once saved, #2677 R6); empty
# when it keeps none, or for a map member's row (one given its result). A
# result holds no findings list (audit D-2): only records are read.
rsc_row_findings_v() {
    local _rfv_l _rfv_rec="" _rfv_n=0
    printf -v "$1" '%s' ""
    [[ -z "${4:-}" ]] && declare -F rsc_records_v >/dev/null 2>&1 || return 0
    rsc_records_v _rfv_rec "$2" "$3"
    [[ -n "$_rfv_rec" ]] || return 0
    while IFS= read -r _rfv_l; do [[ "$_rfv_l" == "- **"* ]] && _rfv_n=$((_rfv_n + 1)); done <<< "$_rfv_rec"
    # Audit C4 (F33): what it raised and is still open, never "what failed".
    if (( _rfv_n == 1 )); then _rfv_l="${_rfv_rec%%$'\n'*}"; _rfv_l="open: ${_rfv_l#- }"
    else _rfv_l="open: $_rfv_n records"; fi
    printf -v "$1" '%s\n<details><summary>open records</summary>\n\n%s\n\n</details>' "$_rfv_l" "$_rfv_rec"
}

# _rsc_first_line_v <var> <summary_file> — the first line with a non-blank
# character that is not a heading, `- ` stripped, `|` escaped, whole; the rest
# folded under it.
_rsc_first_line_v() {
    local _rsv_p="$2" _rsv_l=""
    printf -v "$1" '%s' ""
    [[ -s "$_rsv_p" ]] || return 0
    # The first line with a non-blank character that is not a heading, read by
    # the shell (it was an awk: `NF && $0 !~ /^#/`).
    local _rsv_found=0 _rsv_rest="" _rsv_x
    while IFS= read -r _rsv_x || [[ -n "$_rsv_x" ]]; do
        if (( _rsv_found )); then
            _rsv_rest+="${_rsv_x}"$'\n'
        elif [[ "$_rsv_x" =~ [^[:space:]] && "$_rsv_x" != \#* ]]; then
            _rsv_found=1; _rsv_l="$_rsv_x"
        fi
    done < "$_rsv_p"
    (( _rsv_found )) || return 0
    _rsv_l="${_rsv_l#- }"
    _rsc_text_v _rsv_l "$_rsv_l"
    _rsv_l="${_rsv_l//|/\\|}"
    # The rest, without its leading and trailing blank lines.
    while [[ "$_rsv_rest" == $'\n'* ]]; do _rsv_rest="${_rsv_rest#$'\n'}"; done
    while [[ "$_rsv_rest" == *$'\n' ]]; do _rsv_rest="${_rsv_rest%$'\n'}"; done
    _rsc_text_v _rsv_rest "$_rsv_rest"
    [[ "$_rsv_rest" =~ [^[:space:]] ]] \
        && _rsv_l+=$'\n'"<details><summary>the rest of what it reported</summary>"$'\n\n'"${_rsv_rest}"$'\n\n'"</details>"
    _rsc_code_labels_v _rsv_l "$_rsv_l"
    printf -v "$1" '%s' "$_rsv_l"
}

# _rsc_text_v <var> <text> — what a stage wrote, as text (#2480, ADR-064 §4):
# `<` and `>` outside a code span become &lt; and &gt;, so GitHub never takes
# `<s>` for a tag; inside one they stay. Read by the shell, appended piece by
# piece: a pattern replacement's `&` means the match in bash 5.2.
_rsc_text_v() {
    local -n _rtv="$1"; local _rt_in="$2" _rt_out="" _rt_seg _rt_code=0
    while [[ "$_rt_in" == *'`'* ]]; do
        _rt_seg="${_rt_in%%\`*}"; _rt_in="${_rt_in#*\`}"
        if (( _rt_code )); then _rt_out+="$_rt_seg"; else _rsc_text_plain "$_rt_seg"; fi
        _rt_out+='`'; _rt_code=$(( 1 - _rt_code ))
    done
    # A backtick with no partner opens no span (review on #2481): what follows
    # it is text.
    _rsc_text_plain "$_rt_in"
    _rtv="$_rt_out"
}
# _rsc_text_plain <text> — <text> outside a code span, escaped, appended to
# _rt_out, the local of its caller _rsc_text_v (bash's dynamic scope).
_rsc_text_plain() {
    local _rtp="$1"
    while [[ "$_rtp" == *[\<\>]* ]]; do
        _rt_out+="${_rtp%%[\<\>]*}"; _rtp="${_rtp#"${_rtp%%[\<\>]*}"}"
        if [[ "$_rtp" == \<* ]]; then _rt_out+='&lt;'; else _rt_out+='&gt;'; fi
        _rtp="${_rtp:1}"
    done
    _rt_out+="$_rtp"
}

# _rsc_code_labels_v <var> <text> — each requirement label, `[#1805/FSTG-1]`
# (#2462: any SPEC id, descriptive or the old SPEC-3; #2482: with its prefix),
# shown as code (#2460): GitHub links `#1805` and shows the issue's title in its
# place. One already between backticks is left as it is. Read by the shell.
_rsc_code_labels_v() {
    local -n _rcl="$1"; local _in="$2" _out="" _pre _lbl
    local _re='\[#[0-9]+/[A-Z][A-Z0-9]{2,5}-[0-9]+\]'
    while [[ "$_in" =~ $_re ]]; do
        _lbl="${BASH_REMATCH[0]}"; _pre="${_in%%"$_lbl"*}"
        if [[ "$_pre" == *'`' ]]; then _out+="$_pre$_lbl"; else _out+="$_pre\`$_lbl\`"; fi
        _in="${_in#*"$_lbl"}"
    done
    _rcl="$_out$_in"
}
