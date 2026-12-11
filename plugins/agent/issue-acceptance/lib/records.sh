#!/usr/bin/env bash
# plugins/agent/issue-acceptance/lib/records.sh — issue-acceptance's
# judgements, made by its call in the record reply form through the one take
# every stage uses (#2679 R1, ADR-077 §2 §3 §8; decided with the user
# 2026-12-07/08: every open requirement judged each run).
#
# Its call is shown intake's requirements and limits as records and answers
# each: holds (the change meets it), or a finding of its own about it by its id
# — unmet (a requirement) or broken-limit (a limit), naming the kinds that must
# change. A part of the change no requirement asks for is an unasked finding
# about the change; words of the issue that read two ways are a question, which
# never stands for a requirement's verdict. _ia_hold holds the reply to those
# rules (the take's hook); _ia_records_close is the mechanical check after it.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_IA_RECORDS_LOADED:-}" ]] && return 0
_ZBUILD_IA_RECORDS_LOADED=1
# shellcheck source=../../../../scripts/lib/record-reply.sh
declare -F zb_rec_reply_take >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-reply.sh"
# shellcheck source=../../../../scripts/lib/unclear.sh
declare -F _zb_unclear_words_hold >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/unclear.sh"
# shellcheck source=../../../../scripts/lib/record-takes.sh
declare -F zb_rec_call_take >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-takes.sh"

# _ia_hold <ops> — issue-acceptance's rules on its reply (the take's hook).
# Reads _IA_REC (its records file), _IA_REQS and _IA_LIMS (the requirement and
# limit ids shown, space-separated), _IA_ROUTED (the findings other stages
# raised about its records, which it answers fixed, wrong or not mine), _IA_ISSUE
# (the issue's words) and _IA_REPO. Each requirement and limit shown is answered holds or is the one
# record an unmet (a requirement) or broken-limit (a limit) finding is about,
# never both; that finding names the kinds that must change (change, design-
# part or test; change when it names none). An unasked finding is about no
# requirement and names the change. A question is about one requirement shown
# and names the issue's words. Every finding quotes: <file> | <a line of three
# words or more> in that file, or, for a question, words of the issue. A finding
# already open about the same thing is kept, not made again; a closed one is
# reopened. A holds already stated since the requirement's latest change is not
# stated again.
_ia_hold() {
    local out k t q w qt qp="" tk="" unc=""
    local -a qw=()
    # One jq (ADR-065): its ops and problems, then what the reply said (JSON)
    # and each quote, a line each.
    local _src=/dev/null; [[ -s "$_IA_REC" ]] && _src="$_IA_REC"
    # The records files among the inputs, for what an entry is about: listed
    # only when the reply raises a finding, read after it by this one jq.
    local -a _rf=()
    if [[ "$1" == *'"op":"new"'* ]]; then
        local -a _ic=(); _eo_candidates_v _ic "${_IA_ART:-}"; zb_stage_records_only_v _rf ${_ic[@]+"${_ic[@]}"}
    fi
    zb_stage_about_load || { _ZB_REC_HOLD_WHY="a records reader cannot be loaded"; return 2; }
    out="$(jq -rn --arg reqs "$_IA_REQS" --arg lims "$_IA_LIMS" --arg routed "${_IA_ROUTED:-}" --slurpfile f "$_src" "$ZB_ABOUT_MAP_JQ$_ZB_REC_HOLD_JQ"'
        input as $in | ([inputs] | about_map) as $am | $in
        | ($reqs | split(" ") | map(select(. != ""))) as $rq
        | ($lims | split(" ") | map(select(. != ""))) as $lm
        | ($rq + $lm) as $shown
        | ($f[0] // {records: [], answers: []}) as $doc
        | [$doc.records[]? | select(.kind == "finding")] as $mine
        | def key($t; $a; $q): if $t == "unasked" then "unasked|\($q)" else "\($t)|\($a)" end;
          ([$mine[] | {key: key(.fields.type; ([(.fields.kinds // [])[]?.about[]?][0] // ""); (.fields.quote // "")), value: .}] | from_entries) as $have
        | reduce .[] as $o ({ops: [], hard: [], held: {}, about: {}, quotes: [], said: {unasked: [], questions: []}};
            if $o.op == "answer" and (($routed | split(" ") | index($o.id)) != null) then .ops += [$o]
            elif $o.op == "answer" then
              if ($shown | index($o.id)) == null then .hard += ["line \($o.line): \($o.id) is not a requirement or limit shown to you: answer only those, holds or a finding about it"]
              elif $o.state != "holds" then .hard += ["line \($o.line): \($o.id) is answered \($o.state): a requirement or limit the change meets is holds; one it does not is a finding of yours about it"]
              else .held[$o.id] = true
                | if any(($doc.answers // [])[]; .id == $o.id and .of == $o.of and .after == $o.after and .state == "holds") then . else .ops += [$o] end end
            elif $o.op == "new" then
              ($o.fields.type // "") as $t | ($o.fields.quote // "") as $q
              | ($am.itx // []) as $it
              # The requirement or limit its kinds: lines name; a question names
              # the issue texts too (audit D5/F22).
              | ([($o.fields.kinds // [])[]?.about[]? | select(. as $x | $it | index($x) | not)] | unique) as $ab
              | [($o.fields.kinds // [])[]?.kind] as $kd
              | if ($t | IN("unmet", "broken-limit", "unasked", "question") | not) then .hard += ["line \($o.line): \($o.code) is of type \($t | if . == "" then "none" else . end): a finding of yours is unmet, broken-limit, unasked or question"]
                elif $q == "" then .hard += ["line \($o.line): \($o.code) has no quote: quote: <file> | <the line that shows it>"]
                elif $t == "unasked" and ($ab | length) > 0 then .hard += ["line \($o.line): \($o.code) is unasked and about \($ab | join(", ")): an unasked part is about no requirement"]
                elif $t != "unasked" and ($shown | length) == 0 and (($ab | length) > 0 or $t == "broken-limit") then .hard += ["line \($o.line): \($o.code) is about \($ab | join(", ") | if . == "" then "a limit" else . end): no requirement or limit was shown to you, so a finding is about the issue itself, with no about: line"]
                elif $t != "unasked" and ($shown | length) > 0 and (($ab | length) != 1 or ($shown | index($ab[0])) == null) then .hard += ["line \($o.line): \($o.code) is about \($ab | join(", ") | if . == "" then "nothing" else . end): a finding is about one requirement or limit shown to you"]
                elif $t == "unmet" and ($lm | index($ab[0])) != null then .hard += ["line \($o.line): \($o.code) is unmet and about the limit \($ab[0]): a limit the change breaks is broken-limit"]
                elif $t == "broken-limit" and ($lm | index($ab[0])) == null then .hard += ["line \($o.line): \($o.code) is broken-limit and about \($ab[0]), which is not a limit: a requirement not met is unmet"]
                elif ($t | IN("unmet", "broken-limit")) and any($kd[]; IN("change", "design-part", "test") | not) then .hard += ["line \($o.line): \($o.code) names the kinds \($kd | join(", ")): the kinds that must change are change, design-part or test"]
                elif $t == "question" and any($kd[]; . != "issue-text") then .hard += ["line \($o.line): \($o.code) is a question: kinds: issue-text <the requirement'"'"'s id> — <what the issue should say>"]
                elif ($it | length) == 0 and ($t == "question" or ($ab | length) == 0) then .hard += ["line \($o.line): \($o.code) is about the issue, and no issue text is shown to be about: leave it out"]
                else
                  # The changed file the quote names: its change records, else every one, else the issue (audit D5/F22).
                  (($q | split(" | ")[0]) as $qf | ($am.files[$qf] // []) | if length > 0 then . else $it end) as $cq
                  | (if $t == "question" then [{kind: "issue-text", about: ($it + $ab), text: ($o.fields.kinds[0].text // "say which reading the issue means")}]
                     elif $t == "unasked" then [{kind: "change", about: $cq, text: "take it out of the change"}]
                     elif ($ab | length) == 0 then ([($o.fields.kinds // [])[] | .about = $it | if (.text // "") == "" then .text = "do what the issue asks" else . end] | if length > 0 then . else [{kind: "change", about: $it, text: "do what the issue asks"}] end)
                     else [$o.fields.kinds[] | if (.about | length) == 0 then .about = $cq else . end] end) as $k
                  | (if $t == "question" then .said.questions += [$ab[0] // $q] elif $t == "unasked" then .said.unasked += [$q]
                     elif ($ab | length) == 0 then .said.issue = true else .about[$ab[0]] = (.about[$ab[0]] // 0) + 1 end)
                  | .quotes += [{code: $o.code, type: $t, q: $q}]
                  | ($have[key($t; ($ab[0] // ""); $q)] // null) as $r
                  # ADR-075 §3: a part nothing asks for has one outcome, in the engine words.
                  | ($o | if $t == "unasked" then .text = ((.text | sub("\\s*—\\s*ACCEPTED IF:.*$"; ""; "s")) + " — ACCEPTED IF: the change without it") else . end) as $o
                  | if $r == null then .ops += [$o | .fields.kinds = $k]
                    elif $r.state == "closed" or $r.state == "overturned" then .ops += [{op: "move", id: $r.id, at: $r.state, to: "open", note: {text: $o.text}, line: $o.line}]
                    else . end end
            elif ($o.op == "move" or $o.op == "reword") and any($mine[]; .id == $o.id) then .ops += [$o]
            else .hard += ["line \($o.line): issue-acceptance answers each requirement and limit it is shown, holds or a finding about it; names the parts of the change nothing asks for; asks about words of the issue; nothing else"] end)
        | . as $st
        | .hard += [$shown[] | select(($st.held[.] // false) and (($st.about[.] // 0) > 0)) | "\(.) is answered holds and has a finding about it: give it one"]
        | .hard += [$shown[] | select(($st.held[.] | not) and (($st.about[.] // 0) == 0)) | "\(.) has no answer: holds, or a finding about it (a question is never its verdict)"]
        | .hard += [$shown[] | select(($st.about[.] // 0) > 1) | "\(.) has more than one finding about it"]
        | holdout([({held: (.held | keys), about: (.about | keys), unasked: .said.unasked, questions: .said.questions, issue: (.said.issue // false)} | tojson),
            ([.quotes[] | "\(.code)\u001f\(.type)\u001f\(.q | gsub("[\n\u001f]"; " "))"] | join("\n"))])' - ${_rf[@]+"${_rf[@]}"} <<< "$1" 2>/dev/null)" || { zb_stage_records_bad ${_rf[@]+"${_rf[@]}"} && _ZB_REC_HOLD_WHY="$_ZB_ABOUT_WHY"; return 2; }
    _zb_rec_hold_split "$out"
    # Every quote is checked. A question's that is not the issue's makes the
    # answer unusable; a finding's that is not there costs only it (#2598): a
    # soft problem (asked again once), and the finding kept marked unchecked.
    while IFS=$'\x1f' read -r k t q; do
        [[ -n "$k" ]] || continue
        if [[ "$t" == question && "$q" != *"|"* ]]; then
            _zb_unclear_words_hold "$_IA_ISSUE" "$q" && continue   # whole words, as the lens checks them
            w="$k quotes words that are not the issue's: copy them as they are"
        else
            qt="${q#*|}"; read -ra qw <<< "$qt"
            if [[ "$q" != *"|"* || ${#qw[@]} -lt 3 ]]; then w="$k's quote is not <file> | <a line of at least three words>"
            elif judge_quote_check_v w "$q" "" "$_IA_REPO"; then
                # #2523: a part nothing asks for in a test file is the tests' to undo.
                [[ "$t" == unasked ]] && judge_quote_path_v qp "$q" "$_IA_REPO" && [[ -n "$qp" ]] \
                    && zb_is_test_path "$qp" "$_IA_REPO" && tk+=" $k "
                continue
            else w="$k's quote $w"; fi
        fi
        if [[ "$t" == question ]]; then _ZB_REC_HOLD_HARD+="${_ZB_REC_HOLD_HARD:+$'\n'}$w"
        else _ZB_REC_HOLD_SOFT+="${_ZB_REC_HOLD_SOFT:+$'\n'}$w"; unc+="$k"$'\x1f'"${w#"$k"\'s }"$'\n'; fi
    done <<< "${_ZB_REC_HOLD_X[1]:-}"
    # Only when one names a test file or is unchecked does a jq change the ops (ADR-065).
    [[ -z "$tk" && -z "$unc" ]] || _ZB_REC_HOLD_OPS="$(jq -c --arg tk "$tk" --arg unc "$unc" '
        ($unc | split("\n") | map(select(. != "") | split("\u001f") | {key: .[0], value: .[1]}) | from_entries) as $u
        | map(if .op != "new" then . else .code as $c
            | (if ($tk | contains(" \($c) ")) then .fields.kinds = [.fields.kinds[]? | .kind = "test"] | .fields.kinds |= unique_by(.kind, .about) else . end)
            | (if $u[$c] then .fields.unchecked = $u[$c] else . end) end)' <<< "$_ZB_REC_HOLD_OPS")" || return 2
    return 0
}

# _ia_records_close <records> <requirements-records> [said] — the mechanical
# check after a take (<said>: what the reply the take wrote said, its hook's first field): each open finding
# about a requirement or limit now answered holds, or one intake no longer
# lists, is closed; each open unasked finding or question not raised again is
# closed, and so is one about the issue itself (no requirement) not raised
# again. Rc of the write; 0 with nothing to change.
_ia_records_close() {
    local rec="$1" rf="$2" said="${3:-}" ops
    [[ -s "$rec" ]] || return 0
    [[ -n "$said" ]] || said='{"held":[],"about":[],"unasked":[],"questions":[]}'
    local -a lst=(--argjson reqs 'null')
    [[ -s "$rf" ]] && lst=(--slurpfile reqs "$rf")
    ops="$(jq -c "${lst[@]}" --argjson said "$said" "$ZB_REQUIREMENT_JQ"'
        (if $reqs == null then null else [$reqs[0].records[]? | select(rq_open) | .id] end) as $listed
        | [.records[]? | select(.kind == "finding" and (.state == "open" or .state == "confirmed"))
            # The requirement or limit it is about: one of its records that is
            # a requirement (the issue texts it names besides are not).
            | [(.fields.kinds // [])[]?.about[]?] as $all
            | (if $reqs == null then null else [$all[] | select(. as $x | [$reqs[0].records[]? | select(rq) | .id] | index($x))][0] end) as $a
            | select(if .fields.type == "unasked" then (.fields.quote // "") as $q | ($said.unasked | index($q)) == null
                     elif .fields.type == "question" then ($said.questions | any(. as $x | ($all | index($x)) or $x == ($a // ""))) | not
                     elif $a == null then ($said.issue // false) | not
                     else ($said.held | index($a)) != null or ($listed != null and ($listed | index($a)) == null) end)
            | {op: "move", id, to: "closed", at: .state}]' "$rec" 2>/dev/null)" || return 3
    [[ "$ops" == "[]" ]] && return 0
    zb_rec_apply "$rec" issue-acceptance "$ops" > /dev/null
}
