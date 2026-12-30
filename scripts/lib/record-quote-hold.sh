#!/usr/bin/env bash
# scripts/lib/record-quote-hold.sh — every quote a reply gives is checked when
# it is given, by one rule, the same in every stage (ADR-077 §9): on a new
# record, a reword, a move or an answer. The places a quote may name are its
# record type's, from the stage file (quotes: [...]); an answer's, the stage's
# answer_quotes: [...]. A quote not there, or naming a place not listed, costs
# only its own line: left out, with a note naming why. An answer that confirms
# or disputes a record, and a check's move of a finding to stands or knocked,
# quotes something other than that record's own quote.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZB_REC_QUOTE_HOLD_LOADED:-}" ]] && return 0
_ZB_REC_QUOTE_HOLD_LOADED=1
# shellcheck source=quote-check.sh
source "${BASH_SOURCE[0]%/*}/quote-check.sh"

# The reader's list of the quotes a reply gives (in the jq it runs already, so
# no process of its own; ADR-065): one entry each, separated by \x1e, its
# fields by \x1f — its line, its id (or code), its op, its kind.type ("" for an
# answer), the quote, the quote it may not repeat, what it is about, then each
# record it may quote with that record's words.
# shellcheck disable=SC2016  # jq source, expanded by jq
_ZB_REC_QUOTES_JQ='def zb_rec_qflat: tostring | gsub("[\n\r\u001e\u001f]"; " ");
def zb_rec_quotes($mine; $m):
  [.[] | (if .op == "new" then .fields.quote else .note.quote end // "" | tostring) as $q
   | select($q != "" and (.op | IN("new", "move", "reword", "answer")))
   | (if .op == "new" then {t: "\(.kind).\(if (.fields.type // "" | IN("", "own-check")) and (.fields.check // "") != "" then "own-check:\(.fields.check)" else .fields.type // "" end)", ab: (.fields.about // ""), own: ""}
      elif .op == "answer" then {t: "", ab: .id, own: ($m.said[.id].q // "")}
      else $mine[.id] as $r | {t: "\($r.kind).\($r.fields.type // "")", ab: ($r.fields.about // ""),
        own: (if .op == "move" and (.to == rec_standsto or .to == rec_knockedto) then ($r.fields.quote // "") else "" end)} end) as $x
   | ($x.ab | tostring | split(" ") | map(select(. != ""))[0] // "") as $ab
   | ([($q | capture("^record:\\s*(?<i>[A-Z]{2}[A-Z][A-Z0-9]{2,3}-[0-9]+)").i)?, $ab] | map(select(. != "")) | unique) as $ids
   | [(.line | tostring), (.id // .code), .op, $x.t, $q, $x.own, $ab] + [$ids[] | ., ($mine[.].qw // "")]
   | map(zb_rec_qflat) | join("\u001f")] | join("\u001e");'

declare -gA _ZB_QH_PLACES=()
_ZB_QH_STALE=""

# _zb_rec_qh_places_v <var> <by> <kind.type> [check] — the places a quote of
# that type (an answer's: "") may name, from the stage file of <by>; read once
# a shell. A new record that names no type (<kind>.) is the type its stage's
# hold gives it: a check's own-check (its check's places when the stage file
# narrows them, check_quotes:), else any other type of its kind. rc 1
# when the stage declares no such type: its hold and the writer refuse it.
_zb_rec_qh_places_v() {
    local -n _zqhp="$1"; local _by="$2" _t="$3" _m="" _f _p _k=""
    if [[ -z "${_ZB_QH_PLACES[$_by|]+x}" ]]; then
        local -A _d=()
        declare -F _inputs_stage_manifest_v >/dev/null 2>&1 \
            || source "${BASH_SOURCE[0]%/*}/../../core/plugin-registry/manifest-index.sh"
        declare -F zb_manifest_records_decl_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/manifest-records.sh"
        _inputs_stage_manifest_v _m "$_by" 2>/dev/null && zb_manifest_records_decl_v _d "$_m"
        _ZB_QH_PLACES[$_by|]="${_d[answer_quotes]:-}"
        for _f in "${!_d[@]}"; do
            [[ "$_f" =~ ^type\.([a-z0-9-]+)\.([a-z0-9-]+)\.fields$ ]] || continue
            _k="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}"
            _ZB_QH_PLACES["$_by|$_k"]="${_d[type.$_k.quotes]:-}"
        done
        for _f in "${!_d[@]}"; do
            [[ "$_f" =~ ^type\.([a-z0-9-]+)\.([a-z0-9-]+)\.check_quotes\.([a-z0-9-]+)$ ]] || continue
            _ZB_QH_PLACES["$_by|${BASH_REMATCH[1]}.${BASH_REMATCH[2]}:${BASH_REMATCH[3]}"]="${_d[$_f]}"
        done
    fi
    _zqhp=""
    # A check's own finding: the places its check narrows them to, when its stage gives them.
    if [[ "$_t" == *.own-check:* ]]; then
        [[ -n "${4:-}" && -n "${_ZB_QH_PLACES[$_by|$_t]+x}" ]] && { _zqhp="${_ZB_QH_PLACES[$_by|$_t]}"; return 0; }
        _t="${_t%%.*}."
    fi
    [[ -z "$_t" || "$_t" != ?*. ]] && { [[ -n "${_ZB_QH_PLACES[$_by|$_t]+x}" ]] || return 1; _zqhp="${_ZB_QH_PLACES[$_by|$_t]}"; return 0; }
    if [[ -n "${4:-}" ]]; then
        [[ -n "${_ZB_QH_PLACES[$_by|${_t}own-check]+x}" ]] || return 1
        _zqhp="${_ZB_QH_PLACES[$_by|${_t}own-check]}"; return 0
    fi
    _k=""
    for _f in "${!_ZB_QH_PLACES[@]}"; do
        [[ "$_f" == "$_by|$_t"* && "$_f" != *.own-check ]] || continue
        _k=1
        for _p in ${_ZB_QH_PLACES[$_f]}; do [[ " $_zqhp " == *" $_p "* ]] || _zqhp+="${_zqhp:+ }$_p"; done
    done
    [[ -n "$_k" ]]
}

# _zb_rec_qh_own_v <var> <own quote> <about> — where a record's own quote lands,
# read in every place (its label, else its shape, says which); a quote no
# longer found lands nowhere, and no answer's quote is it.
_zb_rec_qh_own_v() {
    local -n _zqho="$1"; local _w=""
    _zqho=$'\x1d'
    zb_quote_check_v _w "$2" "code code-before test issue record" "$3" && zb_quote_landing_v _zqho
    return 0
}

# _zb_rec_qh_added_load <by> <check> — the lines this change added, by one git
# call for every file a quote of the reply names in a place narrowed to them,
# read anew for each reply (zb_rec_reply_take clears them after each ask: the
# model may have changed files), never again on one reply's passes (ADR-065).
_zb_rec_qh_added_load() {
    local _all="${_ZB_REC_REPLY_QUOTES:-}" _e _pl _x _jqs_path _jqs_txt _p; local -a _f=() _fs=()
    zb_quote_places_load || return 0
    while [[ -n "$_all" ]]; do
        _e="${_all%%$'\x1e'*}"; [[ "$_all" == *$'\x1e'* ]] && _all="${_all#*$'\x1e'}" || _all=""
        IFS=$'\x1f' read -r -d '' -a _f <<< "$_e"
        _zb_rec_qh_places_v _pl "$1" "${_f[3]}" "$2" || continue
        for _x in $_pl; do
            [[ "${_ZB_QP_HOW[$_x]:-}" == + ]] && _judge_quote_split "${_f[4]}" || continue
            _zb_qc_path_v _p "$_jqs_path"; _fs+=("$_p"); break
        done
    done
    (( ${#_fs[@]} )) && zb_quote_added_load "${_fs[@]}"
    return 0
}

# zb_rec_quote_hold <ops-var> <soft-var> <by> <stage-json> — each quote the reply gives
# (_ZB_REC_REPLY_QUOTES, from the reader) checked; why one fails is added to
# <soft-var>, a line each (asked about once). A new record whose quote fails is
# kept, marked unchecked, for its stage's check to judge; any other op is taken
# out of <ops-var>. _ZB_QH_STALE is set when the ops change: what is owed is judged again.
zb_rec_quote_hold() {
    local -n _zqh_ops="$1" _zqh_soft="$2"; local _by="$3" _ck="" _all="${_ZB_REC_REPLY_QUOTES:-}" _e _pl _w _qb _ob _tn _left="" _unc="" _strip=""
    local -a _f=()
    _ZB_QH_STALE=""
    [[ -n "$_all" ]] || return 0
    [[ "${4:-}" == *'"closes":true'* ]] && _ck=1
    _zb_rec_qh_added_load "$_by" "$_ck"
    while [[ -n "$_all" ]]; do
        _e="${_all%%$'\x1e'*}"; [[ "$_all" == *$'\x1e'* ]] && _all="${_all#*$'\x1e'}" || _all=""
        IFS=$'\x1f' read -r -d '' -a _f <<< "$_e"; _f[${#_f[@]}-1]="${_f[${#_f[@]}-1]%$'\n'}"
        local _i
        _ZB_QC_RECWORDS=()
        for (( _i = 7; _i + 1 < ${#_f[@]}; _i += 2 )); do _ZB_QC_RECWORDS[${_f[_i]}]="${_f[_i+1]}"; done
        _zb_rec_qh_places_v _pl "$_by" "${_f[3]}" "$_ck" || continue
        _w=""
        if [[ -z "$_pl" ]]; then
            # A quote its type does not allow costs only its own line (ADR-067 §5).
            _tn="${_f[3]#*.}"; _strip+=" ${_f[0]}"; _w="an answer of yours has no quote"
            [[ -z "${_f[3]}" ]] || _w="a ${_tn:-${_f[3]%.}} has no field quote"
            _zqh_soft+="${_zqh_soft:+$'\n'}${_f[1]}'s quote cannot be given: $_w — the quote is left out"; continue
        elif ! zb_quote_check_v _w "${_f[4]}" "$_pl" "${_f[6]}"; then
            _w="${_f[1]}'s quote $_w"
        elif [[ -n "${_f[5]}" ]] && { zb_quote_landing_v _qb; _zb_rec_qh_own_v _ob "${_f[5]}" "${_f[6]}"; [[ "$_qb" == "$_ob" ]]; }; then
            _w="${_f[1]}'s quote is its own record's: an answer quotes what shows it, never the line it answers"
        else _w=""; fi
        [[ -n "$_w" ]] || continue
        # A claim is never lost to its quote: a new record is kept, marked
        # unchecked, for its stage's check to judge; any other op is left out.
        if [[ "${_f[2]}" == new ]]; then
            _unc+="${_f[0]}"$'\x1f'"its quote ${_w#*"'s quote "}"$'\n'; _zqh_soft+="${_zqh_soft:+$'\n'}$_w — kept, marked unchecked"
        else _left+=" ${_f[0]}"; _zqh_soft+="${_zqh_soft:+$'\n'}$_w — left out"; fi
    done
    [[ -n "$_left$_unc$_strip" ]] || return 0
    _ZB_QH_STALE=1
    _zqh_ops="$(jq -c --arg b "$_left " --arg s "$_strip " --arg u "$_unc" '($u | split("\n") | map(select(. != "") | split("\u001f") | {key: .[0], value: .[1]}) | from_entries) as $u
        | [.[] | (" \(.line // "x") ") as $l | select($b | contains($l) | not)
           | if .op == "new" and $u[.line | tostring] then .fields.unchecked = $u[.line | tostring] else . end
           | if ($s | contains($l)) then del(.fields.quote, .note.quote) else . end]' <<< "$_zqh_ops")"
}

# zb_quote_form_v <var> <by> <kind.type> — the quote: line a prompt shows for
# that type of <by>'s (an answer's: ""), from its stage file, in the words the
# check's refusal names: `quote: code: <file> | <a line this change added>`;
# several places, each, joined "; or ". Empty when the type quotes nothing.
zb_quote_form_v() {
    local -n _zqf="$1"; local _zqf_p="" _zqf_s=""
    _zqf=""
    _zb_rec_qh_places_v _zqf_p "$2" "$3" || return 0
    [[ -n "$_zqf_p" ]] || return 0
    zb_quote_places_say_v _zqf_s "$_zqf_p"
    _zqf="quote: $_zqf_s"
}
