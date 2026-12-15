#!/usr/bin/env bash
# plugins/agent/issue-check/lib/records.sh — issue-check's judgements, made by
# its call in the record reply form through the one take every stage uses
# (#2678 R2, ADR-077 §2 §3 §8; decided with the user 2026-12-06).
#
# Its call is shown intake's requirements as records and answers each: holds
# (still needed), or a finding of its own about it — its type (already-true,
# contradicts-adr, gone), its why and what would settle it in its text, its
# quote; what the issue could ask instead is its ACCEPTED IF (audit E, F21: no
# suggest type). _ic_hold holds the reply to issue-check's rules (the take's
# hook); _ic_records_close is the mechanical check after it: a finding about a
# requirement judged still needed, or no longer listed, is closed.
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
# more> that is in that file (an ADR's line for contradicts-adr). A finding
# whose quote is not there is left out with a note, the rest kept (audit E,
# F14, the one rule); its requirement is then not judged, and the hook's
# output names it for the result (_ZB_REC_HOLD_X[2]). The same claim
# (its requirement, type and quote) stands; a closed one is raised anew; one
# overturned is never raised again under its id. A holds already stated since the requirement's latest change is
# not stated again.
_ic_hold() {
    local out l k id ab q w qf qt left=""
    local -a qw=()
    # One jq (ADR-065), no cat: its ops and problems, then what the reply said
    # (JSON) and each quote, a line each.
    local _src=/dev/null; [[ -s "$_IC_REC" ]] && _src="$_IC_REC"
    out="$(jq "${ZB_REC_RULES_ARGS[@]}" -r --arg reqs "$_IC_REQS" --slurpfile f "$_src" "$ZB_REC_JQ$_ZB_REC_HOLD_JQ"'
        ($reqs | split(" ") | map(select(. != ""))) as $shown
        | {"already-true": "is already true today", "contradicts-adr": "contradicts an ADR", "gone": "is about something that no longer exists"} as $say
        | ($f[0] // {records: [], answers: []}) as $doc
        | ([$doc.records[]? | select(rec_isfinding and .fields.type != "suggest")]) as $mine
        | reduce .[] as $o ({ops: [], hard: [], held: {}, about: {}, quotes: [], claims: []};
            if $o.op == "answer" then
              .held[$o.id] = true
              | if any(($doc.answers // [])[]; .id == $o.id and .of == $o.of and .after == $o.after and .state == "holds") then . else .ops += [$o] end
            elif $o.op == "new" then
              ($o.fields.type // "") as $t | ($o | f_about) as $ab
              | if ($t | IN("already-true", "contradicts-adr", "gone") | not) then .hard += ["line \($o.line): \($o.code) is of type \($t | if . == "" then "none" else . end): a requirement that does not hold is already-true, contradicts-adr or gone"]
                elif ($ab | length) != 1 or ($shown | index($ab[0])) == null then .hard += ["line \($o.line): \($o.code) is about \($ab | join(", ") | if . == "" then "nothing" else . end): a finding is about one requirement you were shown: about: <its id>"]
                else .about[$ab[0]] = (.about[$ab[0]] // 0) + 1
                  | .quotes += [{line: $o.line, code: $o.code, type: $t, about: $ab[0], q: ($o.fields.quote // "")}]
                  # Its text names the requirement and what is wrong, for any reader.
                  | "\($ab[0]) \($say[$t]): \($o.text)" as $txt
                  # The same claim stands, a closed one is raised anew, one overturned
                  # is never raised again under its id (audit A2).
                  | ($o | .fields.fix = "requirement" | .text = $txt) as $n
                  | .claims += [$n | f_claim]
                  | .ops += [$n | rec_raise($mine) | . + {line: $o.line}] end
            else .hard += ["line \($o.line): issue-check answers each requirement it is shown, holds or a finding about it; nothing else"] end)
        | . as $st
        | .hard += [$shown[] | select(($st.held[.] // false) and (($st.about[.] // 0) > 0)) | "\(.) is answered holds and has a finding about it: give it one"]
        | .hard += [$shown[] | select(($st.held[.] | not) and (($st.about[.] // 0) == 0)) | "\(.) has no answer: holds, or a finding about it"]
        | .hard += [$shown[] | select(($st.about[.] // 0) > 1) | "\(.) has more than one finding about it"]
        | holdout([({held: (.held | keys), claims} | tojson),
            ([.quotes[] | "\(.line)\u001f\(.code)\u001f\(.type)\u001f\(.about)\u001f\(.q | gsub("[\n\u001f]"; " "))"] | join("\n"))])' <<< "$1" 2>/dev/null)" || return 2
    _zb_rec_hold_split "$out"
    # What this reply said, for the close after it (_ic_records_close).
    local said="${_ZB_REC_HOLD_X[0]:-}"
    # Every quote is checked: one that is not in its file never stops the run;
    # its finding is left out, with a note (F14).
    while IFS=$'\x1f' read -r l k id ab q; do
        [[ -n "$k" ]] || continue
        qf="${q%%|*}"; qf="${qf//[[:space:]]/}"; qt="${q#*|}"; read -ra qw <<< "$qt"
        if [[ -z "$q" ]]; then w="$k has no quote: quote: <file> | <the line that shows it>"
        elif [[ "$q" != *"|"* || ${#qw[@]} -lt 3 ]]; then w="$k's quote is not <file> | <a line of at least three words>"
        elif [[ "$id" == contradicts-adr && "$qf" != docs/adr/* ]]; then w="$k is contradicts-adr and quotes $qf, not an ADR in docs/adr/"
        elif judge_quote_check_v w "$q" "" "$_IC_REPO"; then continue
        else w="$k's quote $w"; fi
        zb_rec_hold_leave "$l" "line $l: $w — left out: $ab is not judged"
        left+="${left:+ }$ab"
    done <<< "${_ZB_REC_HOLD_X[1]:-}"
    zb_rec_hold_leave_apply
    # A claim left out is not said: the close keeps an earlier one about it.
    [[ -z "$left" ]] || said="$(jq -c --arg l " $left " '.claims |= map(select(. as $c | $l | contains(" \($c[1]) ") | not))' <<< "$said")"
    # Kept with the reply (the take keeps the hook's output of the reply it
    # writes): [0] what it said, [2] the requirements left unjudged.
    _ZB_REC_HOLD_X[0]="$said"; _ZB_REC_HOLD_X[2]="$left"
    return 0
}

# _ic_records_close <records> <requirements-records> [said] — the mechanical
# check after a take (<said>: what its reply said, _IC_SAID): each open
# finding of issue-check's about a requirement it answered holds, or one intake
# no longer lists, is closed; a suggestion an earlier run made (the type F21
# removed) is closed. Rc of the write; 0 with nothing to change.
_ic_records_close() {
    local rec="$1" rf="$2" said="${3:-}" ops
    [[ -s "$rec" ]] || return 0
    [[ -n "$said" ]] || said='{"held":[],"claims":[]}'
    local -a lst=(--argjson reqs 'null')
    [[ -s "$rf" ]] && lst=(--slurpfile reqs "$rf")
    ops="$(jq "${ZB_REC_RULES_ARGS[@]}" -c "${lst[@]}" --argjson said "$said" "$ZB_REC_JQ$ZB_REQUIREMENT_JQ"'
        (if $reqs == null then null else [$reqs[0].records[]? | select(rq_open) | .id] end) as $listed
        | [.records[]? | select(rec_isfinding and rec_live)
            | select(if .fields.type == "suggest" then true
                     # Or a claim about a requirement it raised again otherwise (audit A2).
                     else (.fields.about // "") as $a | f_claim as $k
                       | ($said.held | index($a)) != null or ($listed != null and ($listed | index($a)) == null)
                         or (any(($said.claims // [])[]; .[1] == $a) and (($said.claims // []) | index([$k]) | not)) end)
            | {op: "move", id, to: rec_closeto, at: .state}]' "$rec" 2>/dev/null)" || return 3
    [[ "$ops" == "[]" ]] && return 0
    zb_rec_apply "$rec" issue-check "$ops" > /dev/null
}
