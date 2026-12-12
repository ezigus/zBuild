#!/usr/bin/env bash
# plugins/agent/issue-check/lib/records.sh — issue-check's judgements, made by
# its call in the record reply form through the one take every stage uses
# (#2678 R2, ADR-077 §2 §3 §8; decided with the user 2026-12-06).
#
# Its call is shown intake's requirements as records and answers each: holds
# (still needed), or a finding of its own about it — its type (already-true,
# contradicts-adr, gone), its why and what would settle it in its text, its
# quote. When any requirement does not hold, it suggests a better set of
# requirements, a finding of type suggest each. _ic_hold holds the reply to
# issue-check's rules (the take's hook); _ic_records_close is the mechanical
# check after it: a finding about a requirement judged still needed, or no
# longer listed, is closed, and a suggestion not made again with it.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_IC_RECORDS_LOADED:-}" ]] && return 0
_ZBUILD_IC_RECORDS_LOADED=1
# shellcheck source=../../../../scripts/lib/record-reply.sh
declare -F zb_rec_reply_take >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-reply.sh"
# shellcheck source=../../../../scripts/lib/record-takes.sh
declare -F zb_rec_call_take >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-takes.sh"

# _ic_hold <ops> — issue-check's rules on its reply (the take's hook). Reads
# _IC_REC (its records file), _IC_REQS (the ids shown, space-separated) and
# _IC_REPO. Each requirement shown is answered holds or is the one record a
# finding is about, never both; a finding is of a type issue-check declares,
# about one requirement shown, quoting <file> | <a line of three words or
# more> that is in that file (an ADR's line for contradicts-adr); a finding
# about a requirement makes a better set of suggestions owed. The same claim
# (its requirement, type and quote) stands; a closed one is reopened; one
# overturned is never raised again under its id. A holds already stated since the requirement's latest change is
# not stated again.
_ic_hold() {
    local out k id q w qf qt
    local -a qw=()
    # One jq (ADR-065), no cat: its ops and problems, then what the reply said
    # (JSON) and each quote, a line each.
    local _src=/dev/null; [[ -s "$_IC_REC" ]] && _src="$_IC_REC"
    out="$(jq "${ZB_REC_RULES_ARGS[@]}" -r --arg reqs "$_IC_REQS" --slurpfile f "$_src" "$ZB_REC_JQ$_ZB_REC_HOLD_JQ"'
        ($reqs | split(" ") | map(select(. != ""))) as $shown
        | {"already-true": "is already true today", "contradicts-adr": "contradicts an ADR", "gone": "is about something that no longer exists"} as $say
        | ($f[0] // {records: [], answers: []}) as $doc
        | ([$doc.records[]? | select(.kind == "finding" and .fields.type != "suggest")]) as $mine
        | ([$doc.records[]? | select(.kind == "finding" and .fields.type == "suggest" and .state == "open") | .text]) as $sugg
        | reduce .[] as $o ({ops: [], hard: [], held: {}, about: {}, quotes: [], problems: 0, suggests: 0, stexts: [], claims: []};
            if $o.op == "answer" then
              .held[$o.id] = true
              | if any(($doc.answers // [])[]; .id == $o.id and .of == $o.of and .after == $o.after and .state == "holds") then . else .ops += [$o] end
            elif $o.op == "new" and ($o.fields.type // "") == "suggest" then
              .suggests += 1 | .stexts += [$o.text] | if ($sugg | index($o.text)) != null then . else .ops += [$o] end
            elif $o.op == "new" then
              ($o.fields.type // "") as $t | ($o | f_about) as $ab
              | if ($t | IN("already-true", "contradicts-adr", "gone") | not) then .hard += ["line \($o.line): \($o.code) is of type \($t | if . == "" then "none" else . end): a requirement that does not hold is already-true, contradicts-adr or gone, and a better requirement is suggest"]
                elif ($ab | length) != 1 or ($shown | index($ab[0])) == null then .hard += ["line \($o.line): \($o.code) is about \($ab | join(", ") | if . == "" then "nothing" else . end): a finding is about one requirement you were shown: about: <its id>"]
                elif ($o.fields.quote // "") == "" then .hard += ["line \($o.line): \($o.code) has no quote: quote: <file> | <the line that shows it>"]
                else .about[$ab[0]] = (.about[$ab[0]] // 0) + 1 | .problems += 1
                  | .quotes += [{code: $o.code, type: $t, q: $o.fields.quote}]
                  # Its text names the requirement and what is wrong, for any reader.
                  | "\($ab[0]) \($say[$t]): \($o.text)" as $txt
                  # The same claim stands, a closed one reopens, one overturned
                  # is never raised again under its id (audit A2).
                  | ($o | .fields.fix = "requirement" | .text = $txt) as $n
                  | .claims += [$n | f_claim]
                  | .ops += [$n | rec_raise($mine) | . + {line: $o.line}] end
            else .hard += ["line \($o.line): issue-check answers each requirement it is shown, holds or a finding about it, and suggests better ones; nothing else"] end)
        | . as $st
        | .hard += [$shown[] | select(($st.held[.] // false) and (($st.about[.] // 0) > 0)) | "\(.) is answered holds and has a finding about it: give it one"]
        | .hard += [$shown[] | select(($st.held[.] | not) and (($st.about[.] // 0) == 0)) | "\(.) has no answer: holds, or a finding about it"]
        | .hard += [$shown[] | select(($st.about[.] // 0) > 1) | "\(.) has more than one finding about it"]
        # A suggestion is about the first requirement that does not hold (audit
        # D5/F22, A2: one record); with none that does not hold, it is left out.
        | (.about | keys) as $bad
        | .ops |= [.[] | if .op == "new" and (.fields.type // "") == "suggest"
            then (if ($bad | length) > 0 then .fields += {about: $bad[0], fix: "requirement"} else empty end) else . end]
        | (if .problems > 0 and .suggests == 0 then .hard += ["a requirement does not hold, and there is no better set of requirements: suggest them, one record each of type suggest"] else . end)
        | holdout([({held: (.held | keys), problems, suggests: .stexts, claims} | tojson),
            ([.quotes[] | "\(.code)\u001f\(.type)\u001f\(.q | gsub("[\n\u001f]"; " "))"] | join("\n"))])' <<< "$1" 2>/dev/null)" || return 2
    _zb_rec_hold_split "$out"
    # What this reply said, for the close after it (_ic_records_close).
    _IC_SAID="${_ZB_REC_HOLD_X[0]:-}"
    # Every quote is checked: one that is not in its file never stops the run.
    while IFS=$'\x1f' read -r k id q; do
        [[ -n "$k" ]] || continue
        qf="${q%%|*}"; qf="${qf//[[:space:]]/}"; qt="${q#*|}"; read -ra qw <<< "$qt"
        if [[ "$q" != *"|"* || ${#qw[@]} -lt 3 ]]; then w="$k's quote is not <file> | <a line of at least three words>"
        elif [[ "$id" == contradicts-adr && "$qf" != docs/adr/* ]]; then w="$k is contradicts-adr and quotes $qf, not an ADR in docs/adr/"
        elif judge_quote_check_v w "$q" "" "$_IC_REPO"; then continue
        else w="$k's quote $w"; fi
        _ZB_REC_HOLD_HARD+="${_ZB_REC_HOLD_HARD:+$'\n'}$w"
    done <<< "${_ZB_REC_HOLD_X[1]:-}"
    return 0
}

# _ic_records_close <records> <requirements-records> [said] — the mechanical
# check after a take (<said>: what its reply said, _IC_SAID): each open
# finding of issue-check's about a requirement it answered holds, or one intake
# no longer lists, is closed; each open suggestion not made again, or every
# one when no requirement fails, is closed. Rc of the write; 0 with nothing to
# change.
_ic_records_close() {
    local rec="$1" rf="$2" said="${3:-}" ops
    [[ -s "$rec" ]] || return 0
    [[ -n "$said" ]] || said='{"held":[],"problems":0,"suggests":[],"claims":[]}'
    local -a lst=(--argjson reqs 'null')
    [[ -s "$rf" ]] && lst=(--slurpfile reqs "$rf")
    ops="$(jq "${ZB_REC_RULES_ARGS[@]}" -c "${lst[@]}" --argjson said "$said" "$ZB_REC_JQ$ZB_REQUIREMENT_JQ"'
        (if $reqs == null then null else [$reqs[0].records[]? | select(rq_open) | .id] end) as $listed
        | [.records[]? | select(.kind == "finding" and (.state == "open" or .state == "confirmed"))
            | select(if .fields.type == "suggest" then $said.problems == 0 or (.text as $t | $said.suggests | index($t) | not)
                     # Or a claim about a requirement it raised again otherwise (audit A2).
                     else (.fields.about // "") as $a | f_claim as $k
                       | ($said.held | index($a)) != null or ($listed != null and ($listed | index($a)) == null)
                         or (any(($said.claims // [])[]; .[1] == $a) and (($said.claims // []) | index([$k]) | not)) end)
            | {op: "move", id, to: "closed", at: .state}]' "$rec" 2>/dev/null)" || return 3
    [[ "$ops" == "[]" ]] && return 0
    zb_rec_apply "$rec" issue-check "$ops" > /dev/null
}
