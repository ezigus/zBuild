#!/usr/bin/env bash
# scripts/lib/unclear-report.sh — the reports' side of scripts/lib/unclear.sh
# (#2571, ADR-069 §3, ADR-064 §3): the questions section every report shows —
# the run-status comment on every tick, the failed run's report, the PR body —
# read from the stages' records (#2680: no stage copies them into its result).
# Sourced by unclear.sh; no set -euo pipefail. One jq, and only when a records
# file holds a question or a suspicion.
[[ -n "${_ZBUILD_UNCLEAR_REPORT_LOADED:-}" ]] && return 0
_ZBUILD_UNCLEAR_REPORT_LOADED=1
# shellcheck source=./json-text.sh
source "${BASH_SOURCE[0]%/*}/json-text.sh"
# shellcheck source=./md-text.sh
source "${BASH_SOURCE[0]%/*}/md-text.sh"

# _zb_unclear_read_v <var> <file> — the file's text, rc 1 when it is over
# _ZB_UNCLEAR_FILE_MAX characters (then not read further) or empty.
_zb_unclear_read_v() {
    local -n _zrd="$1"
    _zrd=""
    [[ -n "${2:-}" && -s "$2" ]] || return 1
    IFS= read -r -N "$(( _ZB_UNCLEAR_FILE_MAX + 1 ))" _zrd < "$2" || true
    (( ${#_zrd} <= _ZB_UNCLEAR_FILE_MAX )) || { _zrd=""; return 1; }
    return 0
}

# _zb_unclear_esc_v <var> <text> — what the model wrote, as the section's
# reader needs it. Escaped where the text enters markdown, at the boundary:
# for GitHub (the default), shown as written — it mentions no one, links no
# issue and makes no link (#2571 review; scripts/lib/md-text.sh); for a
# terminal (zb_unclear_records_text_v), as it is.
_zb_unclear_esc_v() { "${_ZB_UNCLEAR_ESC:-zb_md_text_v}" "$1" "$2"; }
_zb_unclear_as_is_v() { printf -v "$1" '%s' "$2"; }

# _zb_unclear_section_v <var> <stage> <array_name> — one stage's questions
# (lines as written, each after a 1 when only the issue's author can settle it,
# else 0), or empty when none is readable.
_zb_unclear_section_v() {
    local -n _zus="$1" _zus_a="$3"; local _zus_l _zus_p _zus_id _zus_q _zus_r _zus_as _zus_x="" _zus_au _zus_fl="**needs you: edit the issue** — "
    [[ "${_ZB_UNCLEAR_ESC:-}" == _zb_unclear_as_is_v ]] && _zus_fl="needs you: edit the issue — "
    _zus=""
    for _zus_l in ${_zus_a[@]+"${_zus_a[@]}"}; do
        _zus_au=""; [[ "${_zus_l:0:1}" == 1 ]] && _zus_au="$_zus_fl"   # only the issue's author can settle it
        _zus_l="${_zus_l:1}"
        # A line the form does not split is still shown, as it is (never dropped).
        zb_unclear_parse_v _zus_p "$_zus_l" || { _zb_unclear_esc_v _zus_l "$_zus_l"; _zus_x+=$'\n'"- ${_zus_l}"; continue; }
        local -a _zus_f=(); _zb_unclear_split_v _zus_f "$_zus_p"
        _zus_id="${_zus_f[0]}"; _zus_q="${_zus_f[1]}"; _zus_r="${_zus_f[2]}"; _zus_as="${_zus_f[3]}"
        _zb_unclear_esc_v _zus_id "$_zus_id"; _zb_unclear_esc_v _zus_q "$_zus_q"
        _zb_unclear_esc_v _zus_r "$_zus_r"; _zb_unclear_esc_v _zus_as "$_zus_as"
        _zus_x+=$'\n'"- ${_zus_id}: ${_zus_au}${_zus_q:+\"$_zus_q\" — }${_zus_r} — assumed: ${_zus_as}"
    done
    [[ -n "$_zus_x" ]] || return 0
    _zus="**Questions $2 could not settle** (it went on with the assumption shown):"$'\n'"$_zus_x"
}

# _zb_unclear_retired_v <var> <stage> <array_name> — the questions one stage's
# check closed this run ("<id> TAB <answered|not needed> TAB <why> TAB
# <quote>"), or empty.
_zb_unclear_retired_v() {
    local -n _zur="$1" _zur_a="$3"; local _zur_l _zur_x="" _zur_id _zur_y _zur_q
    _zur=""
    for _zur_l in ${_zur_a[@]+"${_zur_a[@]}"}; do
        local -a _zur_f=(); _zb_unclear_split_v _zur_f "$_zur_l"
        [[ -n "${_zur_f[0]}" && ( "${_zur_f[1]:-}" == answered || "${_zur_f[1]:-}" == "not needed" ) ]] || continue
        _zb_unclear_esc_v _zur_id "${_zur_f[0]}"; _zb_unclear_esc_v _zur_y "${_zur_f[2]:-}"; _zb_unclear_esc_v _zur_q "${_zur_f[3]:-}"
        _zur_x+=$'\n'"- ${_zur_id}: ${_zur_f[1]} — ${_zur_y}${_zur_q:+ — \"$_zur_q\"}"
    done
    [[ -n "$_zur_x" ]] || return 0
    _zur="**Questions $2 retired** (its check found the issue answers them, or no longer needs them):"$'\n'"$_zur_x"
}

# _zb_unclear_suspected_v <var> <stage> <array_name> — the suspicions one
# stage left open ("<file> TAB <suspicion> TAB <confirm_by> TAB <quote>"), for
# a person to check, or empty.
_zb_unclear_suspected_v() {
    local -n _zsv="$1" _zsv_a="$3"; local _zsv_l _zsv_x="" _zsv_f _zsv_s _zsv_c
    _zsv=""
    for _zsv_l in ${_zsv_a[@]+"${_zsv_a[@]}"}; do
        local -a _zsv_p=(); _zb_unclear_split_v _zsv_p "$_zsv_l"
        _zb_unclear_esc_v _zsv_f "${_zsv_p[0]:-}"; _zb_unclear_esc_v _zsv_s "${_zsv_p[1]:-}"; _zb_unclear_esc_v _zsv_c "${_zsv_p[2]:-}"
        _zsv_x+=$'\n'"- ${_zsv_f:+$_zsv_f: }${_zsv_s} — what would confirm it: ${_zsv_c:-not said}"
    done
    [[ -n "$_zsv_x" ]] || return 0
    _zsv="**Suspicions $2 could not confirm** (open: a person should check each):"$'\n'"$_zsv_x"
}

# zb_unclear_records_markdown_v <var> [records_file...] — the questions
# section of every report, read from the stages' records (#2680, decided with
# the user 2026-12-16: no stage copies them into its result): each stage's open
# question findings, those closed in this run (ZBUILD_RUN_ID) as retired, and
# the suspicions a lens left open (#2584), under the stage's name (the file's
# `by`). Records that hold no question or suspicion are read with no process
# (the status comment renders on every tick); else one jq for them all.
zb_unclear_records_markdown_v() {
    local -n _zrm_out="$1"; shift
    local _zrm_f _zrm_c _zrm_l _zrm_t _zrm_st _zrm_cur="" _zrm_s _zrm_all="" _zrm_x _zrm_au
    local -a _zrm_fs=() _zrm_q=() _zrm_r=() _zrm_u=()
    _zrm_out=""
    for _zrm_f in "$@"; do
        if _zb_unclear_read_v _zrm_c "$_zrm_f"; then
            [[ "$_zrm_c" == *'"type":"question"'* || "$_zrm_c" == *'"type":"suspicion"'* ]] && _zrm_fs+=("$_zrm_f")
        elif [[ -s "$_zrm_f" ]]; then
            _zrm_fs+=("$_zrm_f")   # too big to look in first: jq reads it, never dropped
        fi
    done
    (( ${#_zrm_fs[@]} )) || return 0
    declare -p ZB_REC_JQ >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/record-jq.sh"
    declare -F zb_records_author_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/records-seen.sh"
    _zrm_all="$(jq "${ZB_REC_RULES_ARGS[@]}" -rn --arg run "${ZBUILD_RUN_ID:-}" --argjson max "$_ZB_UNCLEAR_READ_MAX" --argjson lmax "$_ZB_UNCLEAR_LINE_MAX" "$ZB_REC_JQ"'
        def flat: tostring | gsub("[\\p{Cntrl}]"; " ") | .[:$lmax];
        def line: (.text | sub("\\s+—\\s+ACCEPTED IF:.*$"; "") | flat) as $t | (($t | capture("^(?<r>.*?)[;,]?\\s*ASSUMED:\\s*(?<a>.*)$"; "i")) // {r: $t, a: ""}) as $p
            | "UNCLEAR \(.id) | \"\(.fields.quote // "")\" | \($p.r) | ASSUMED: \($p.a)" | flat;
        inputs | (.by // "" | flat) as $st | [.records[]? | select(rec_isfinding)] as $f
        | ([$f[] | select(.fields.type == "question" and rec_live)][:$max][] | "Q\u001f\($st)\u001f\(.fields.fix // "" | if type == "array" then join(" ") else tostring end | flat)\u001e\(.fields.about // "" | flat)\u001e\(line)"),
          ([$f[] | select(.fields.type == "question" and .state == rec_closeto and $run != "" and ((.history | last | .run) // "") == $run)][:$max][]
            | (.history | last) as $h | ($h.text // "" | flat) as $w
            | "R\u001f\($st)\u001f\(.id)\t\(if ($w | ascii_downcase | startswith("not needed")) then "not needed" else "answered" end)\t\($w | sub("^(answered|not needed)\\s*:\\s*"; ""; "i"))\t\($h.quote // .fields.quote // "" | flat)"),
          ([$f[] | select(.fields.type == "suspicion" and rec_live)][:$max][] | (.fields.quote // "" | flat) as $q
            | "S\u001f\($st)\u001f\($q | split(" | ")[0])\t\(.text | split(" — ACCEPTED IF:")[0] | flat)\t\(.fields.confirm_by // "" | flat)\t\($q | split(" | ")[1:] | join(" | "))")' \
        "${_zrm_fs[@]}" 2>/dev/null)" || {
        # Never "no questions": the reports say they could not be read.
        _zrm_out="Questions: the records could not be read (${_zrm_fs[*]##*/})."
        printf 'zb_unclear_records: %s\n' "$_zrm_out" >&2
        return 1
    }
    _zrm_all+=$'\n'"E"$'\x1f'
    while IFS= read -r _zrm_l; do
        _zrm_t="${_zrm_l%%$'\x1f'*}"; _zrm_l="${_zrm_l#*$'\x1f'}"; _zrm_st="${_zrm_l%%$'\x1f'*}"; _zrm_l="${_zrm_l#*$'\x1f'}"
        if [[ "$_zrm_st" != "$_zrm_cur" || "$_zrm_t" == E ]]; then
            if [[ -n "$_zrm_cur" ]]; then
                _zb_unclear_section_v _zrm_s "$_zrm_cur" _zrm_q; [[ -n "$_zrm_s" ]] && _zrm_out+="${_zrm_out:+$'\n\n'}$_zrm_s"
                _zb_unclear_retired_v _zrm_s "$_zrm_cur" _zrm_r; [[ -n "$_zrm_s" ]] && _zrm_out+="${_zrm_out:+$'\n\n'}$_zrm_s"
                _zb_unclear_suspected_v _zrm_s "$_zrm_cur" _zrm_u; [[ -n "$_zrm_s" ]] && _zrm_out+="${_zrm_out:+$'\n\n'}$_zrm_s"
            fi
            _zrm_cur="$_zrm_st"; _zrm_q=(); _zrm_r=(); _zrm_u=()
        fi
        # A question only the issue's author can settle is flagged (ADR-064 §3).
        [[ "$_zrm_t" == Q ]] && { _zrm_x="${_zrm_l#*$'\x1e'}"; zb_records_author_v _zrm_au "${_zrm_l%%$'\x1e'*}" "${_zrm_x%%$'\x1e'*}"; _zrm_l="$_zrm_au${_zrm_x#*$'\x1e'}"; }
        case "$_zrm_t" in Q) _zrm_q+=("$_zrm_l") ;; R) _zrm_r+=("$_zrm_l") ;; S) _zrm_u+=("$_zrm_l") ;; esac
    done <<< "$_zrm_all"
    return 0
}

# zb_unclear_records_text_v <var> [records_file...] — the same section for a
# terminal: the model's words as they are, never escaped for markdown.
zb_unclear_records_text_v() { local _ZB_UNCLEAR_ESC=_zb_unclear_as_is_v; zb_unclear_records_markdown_v "$@"; }

# zb_unclear_records_markdown [records_file...] — the same, printed.
zb_unclear_records_markdown() {
    local _zm; zb_unclear_records_markdown_v _zm "$@" || true   # a read failure is said in it
    [[ -n "$_zm" ]] && printf '%s\n' "$_zm"
    return 0
}
