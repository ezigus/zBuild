#!/usr/bin/env bash
# plugins/agent/intake/lib/check.sh — intake's check, answered in the record
# form (#2678 R1, ADR-077 §8, ADR-070 §1; decided with the user 2026-12-06).
# The list is written to intake's records first; the check is shown it as
# records (state, words, source as numbered parts, a limit marked) and changes
# them itself: a requirement the list misses is a new record in the issue's
# own words with the parts it came from, one that is no requirement is moved
# to removed with its why. Its lines are read by the shared parser
# (zb_rec_reply_ops_v) and held to intake's rules before they are written:
# a limit is never removed, a new requirement names parts the issue has, and
# its words are the issue's (asked again once; then kept, and said so).
#
# Sourced library (by requirements.sh): no set -euo pipefail.

[[ -n "${_ZBUILD_INTAKE_CHECK_LOADED:-}" ]] && return 0
_ZBUILD_INTAKE_CHECK_LOADED=1
# shellcheck source=../../../../scripts/lib/record-reply.sh
declare -F zb_rec_reply_ops_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-reply.sh"

# Each part P<n> of the texts, by its record: "<issue-text id>:<part>". The
# texts' current records are found by their ref, as records.sh made them.
_IREQ_PMAP_JQ='
def pmap($texts; $recs): ([$recs[] | select(.kind == "issue-text" and .state == "current") | {key: (.fields.ref // ""), value: .id}] | from_entries) as $ids
  | [$texts.texts[] | . as $t | range(0; $t.parts | length) | "\($ids[$t.ref] // "?"):\(. + 1)"];'

# _ireq_check_list_v <var> <file> <texts_json> — the list as the check sees it:
# each open requirement as a record block, its source as numbered parts.
# _IREQ_CHECK_CARRY gets their ids (what the check may change).
_ireq_check_list_v() {
    local -n _icl="$1"; local _o
    _icl=""; _IREQ_CHECK_CARRY=""
    _o="$(jq -r --slurpfile textsf /dev/fd/3 "$_IREQ_PMAP_JQ"'
        $textsf[0] as $texts | (.records // []) as $recs | pmap($texts; $recs) as $pm
        | [$recs[] | select((.kind == "requirement" and (.state == "open" or .state == "rejudge"))
                         or (.kind == "finding" and (.fields.type // "") == "question" and (.state == "open" or .state == "confirmed")))] as $open
        | ($open | map(.id) | join(" ")),
          ($open[] | "\(.id): \(.state) — \(([.history[]? | .text // empty] | last) // .text)"
            + ([(.fields.source // [])[] as $s | ($pm | index($s)) | select(. != null) | "P\(. + 1)"] | if length > 0 then "\nsource: " + join(", ") else "" end)
            + (if .fields.limit == true then "\nlimit: true" else "" end) + "\n")' "$2" 3<<< "$3" 2>/dev/null)" || return 1
    IFS= read -r _IREQ_CHECK_CARRY <<< "$_o"
    _icl="${_o#*$'\n'}"
    [[ "$_o" == *$'\n'* ]] || _icl=""
}

# _ireq_check_records <file> <texts_json> <shown> <issue> — the check call,
# its answer held to intake's rules and written. rc 1 with
# _INTAKE_REQ_OUTCOME set when the call fails, its answer cannot be used, or
# the write is refused (broken, _INTAKE_REQ_WHY in the library's words).
_ireq_check_records() {
    local file="$1" texts="$2" shown="$3" issue="$4" list msg prompt ask reply ops probs out _try _ni="" w code text soft hard
    # The check is intake's validator: it closes intake's questions (ADR-077 step 8).
    local st="{\"by\":\"intake\",\"prefix\":\"${_IREQ_PX:-RQ}\",\"creates\":[\"requirement\"],\"closes\":true}"
    _ireq_check_list_v list "$file" "$texts" || { _INTAKE_REQ_OUTCOME=broken; _INTAKE_REQ_WHY="intake could not read its own records ($file)"; return 1; }
    msg="$(zb_rec_message engine intake "$_IREQ_CHECK_CARRY" "" "$file" 2>/dev/null)" \
        || { _INTAKE_REQ_OUTCOME=broken; _INTAKE_REQ_WHY="intake could not read its own records ($file)"; return 1; }
    local _rmb=""; _ireq_check_removed_v _rmb "$file"
    # #1608: the limits the writer says the issue no longer states.
    [[ -n "${_IREQ_CHECK_PENDING// }" ]] && _rmb+=$'\n\n'"LIMITS THE WRITER REMOVED: ${_IREQ_CHECK_PENDING% } — the writer says the issue no longer states them. Move each to removed, saying how the issue changed, when the issue no longer states it; leave it as it is when the issue still does."
    prompt="$(stage_prompt_compose_text --fresh "$(_ireq_check_own)" \
        "ISSUE (its parts numbered):"$'\n'"$shown"$'\n\n'"THE LIST:"$'\n'"${list:-(empty)}$_rmb" "$(_ireq_limits)")" \
        || { _INTAKE_REQ_OUTCOME=misconfigured; return 1; }
    local -x ZBUILD_ROUTE_CALL=check
    ask="$prompt"
    for _try in 1 2; do
        _ireq_call_v reply "$ask" || return 1
        # The record form's own reader takes the lines as written (no joining).
        zb_rec_reply_ops_v ops probs "$file" "$msg" "$st" "$reply"
        if (( $? == 2 )); then _INTAKE_REQ_OUTCOME=broken; _INTAKE_REQ_WHY="$probs"; return 1; fi
        hard="$probs" soft=""
        if [[ -z "$hard" ]]; then
            out="$(jq -c --slurpfile textsf /dev/fd/3 --slurpfile f "$file" --arg pendw "${_IREQ_CHECK_PENDING:-}" "$_IREQ_PMAP_JQ"'
                $textsf[0] as $texts | pmap($texts; $f[0].records // []) as $pm
                | ($pendw | split(" ") | map(select(. != ""))) as $pend
                | ([$f[0].records[]? | select(.kind == "requirement" and .fields.limit == true) | .id]) as $lims
                | reduce .[] as $o ({ops: [], probs: [], words: []};
                    if $o.op == "new" then
                      [($o.fields.source // [])[] | {p: ., n: (ltrimstr("P") | tonumber? // 0)}] as $src
                      | if ($src | length) == 0 then .probs += ["\($o.code) does not say which part of the issue it came from — give it a line source: P<n>"]
                        elif any($src[]; .n < 1 or .n > ($pm | length)) then .probs += ["\($o.code) names \([$src[] | select(.n < 1 or .n > ($pm | length)) | .p] | join(", ")), which the issue does not have"]
                        # A limit says what the change must not do, as the writer'"'"'s must.
                        elif $o.fields.limit == true and (($o.text | ascii_downcase | test("^(do not|don.t|never)\\s")) | not) then
                          .probs += ["\($o.code) does not say what the change must not do — a limit starts \"Do not\" or \"Never\""]
                        else .ops += [$o | .fields.source = [$src[] | $pm[.n - 1]]]
                          | if $o.fields.limit == true then . else .words += [{code: $o.code, text: $o.text}] end end
                    elif $o.op == "move" and $o.to == "closed" and ([$f[0].records[]? | select(.kind == "finding") | .id] | index($o.id)) != null then
                      .ops += [$o]
                      # An answered question quotes the issue words that answer it (#2571).
                      | (($o.note.text // "") | capture("^\\s*answered\\s*:\\s*(?<q>.*)$"; "i").q // null) as $q
                      | if $q != null then .answers += [{id: $o.id, q: $q}] else . end
                    elif $o.op == "move" and $o.to == "removed" then
                      if ($lims | index($o.id)) != null and ($pend | index($o.id)) == null then .probs += ["\($o.id) is a limit — something the change must not do — and is kept: write no removed line for it"]
                      else .ops += [$o | .note = {why: ($o.note.text // "")}] end
                    else .probs += ["line \($o.line): the check makes a new requirement, moves one to removed or closes a question, nothing else"] end)' <<< "$ops" 3<<< "$texts" 2>/dev/null)" \
                || { _INTAKE_REQ_OUTCOME=broken; _INTAKE_REQ_WHY="intake could not read the check's answer against its records"; return 1; }
            hard="$(jq -r '.probs | join("\n")' <<< "$out")"
            while IFS=$'\x1f' read -r code text; do
                [[ -n "$code" ]] || continue
                _zb_unclear_words_hold "$issue" "$text" \
                    || hard+="${hard:+$'\n'}$code is answered with words that are not in the issue: \"${text:0:100}\" — quote the issue's own words that answer it"
            done < <(jq -r '(.answers // [])[] | "\(.id)\u001f\(.q)"' <<< "$out")
            while IFS=$'\x1f' read -r code text; do
                [[ -n "$code" ]] || continue
                [[ -n "$_ni" ]] || _ireq_issue_norm_v _ni "$issue"
                _ireq_in_norm "$text" "$_ni" || soft+="${soft:+$'\n'}$code is not in the issue's words: \"${text:0:100}\" — copy the requirement from the issue as it is written, whole sentences, never a paraphrase or a part of a sentence"
            done < <(jq -r '.words[] | "\(.code)\u001f\(.text)"' <<< "$out")
        fi
        if [[ -z "$hard" && ( -z "$soft" || $_try -eq 2 ) ]]; then
            while IFS= read -r w; do [[ -n "$w" ]] && _INTAKE_REQ_NOTES+="${w%% — copy*} — kept as the check wrote it"$'\n'; done <<< "$soft"
            ops="$(jq -c '.ops | map(del(.line))' <<< "$out")"
            [[ "$ops" == "[]" ]] && return 0
            _ireq_records_apply "$file" "$ops"
            return
        fi
        ask="$(stage_prompt_reask "$prompt" $'\n'"$hard${hard:+${soft:+$'\n'}}$soft" "$reply")"
    done
    _INTAKE_REQ_OUTCOME=unusable
    _INTAKE_REQ_WHY="${hard//$'\n'/; }${hard:+${soft:+; }}${soft//$'\n'/; }"
    return 1
}

# _ireq_check_removed_v <var> <file> — the removed ones, each with its words
# and why, so the check sees a note is gone rather than naming it again.
_ireq_check_removed_v() {
    local -n _icr="$1"; _icr=""
    local _l; _l="$(jq -r '[.records[]? | select(.kind == "requirement" and .state == "removed")
        | "- \(.id) — \(([.history[]? | .text // empty] | last) // .text) (removed: \([.history[] | select(.state == "removed")] | last | .why // ""))"] | join("\n")' "$2" 2>/dev/null)"
    [[ -n "$_l" ]] && _icr=$'\n\n'"ALREADY REMOVED (not requirements; never use their ids again):"$'\n'"$_l"
    return 0
}
