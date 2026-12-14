#!/usr/bin/env bash
# plugins/agent/issue-acceptance/lib/records.sh — issue-acceptance's
# judgements, made by its call in the record reply form through the one take
# every stage uses (#2679 R1, ADR-077 §2 §3 §8; decided with the user
# 2026-12-07/08: every open requirement judged each run).
#
# Its call is shown intake's requirements and limits as records and answers
# each: holds (the change meets it), or a finding of its own about it by its id
# — unmet (a requirement) or broken-limit (a limit), naming the kind that must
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
# limit ids shown, space-separated), _IA_ISSUE
# (the issue's words) and _IA_REPO. Another stage's finding it was shown it
# answers fixed, wrong or not mine. Each requirement and limit shown is answered holds or is the one
# record an unmet (a requirement) or broken-limit (a limit) finding is about,
# never both; that finding names the one kind that must change (change, design-
# part or test; change when it names none). An unasked finding is about the
# quoted file's change record and names the change. A question is about the
# issue text its words are in. Every finding quotes: <file> | <a line of three
# words or more> in that file, or, for a question, words of the issue. The
# same claim stands; a closed one is reopened; one overturned is never raised
# again under its id (audit A2). A holds already stated since the requirement's latest change is not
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
        zb_stage_index_records_v _rf "${_IA_ART:-}" || { _ZB_REC_HOLD_WHY="$_ZB_ABOUT_WHY"; return 2; }
    fi
    zb_stage_about_load || { _ZB_REC_HOLD_WHY="a records reader cannot be loaded"; return 2; }
    out="$(jq "${ZB_REC_RULES_ARGS[@]}" -rn --arg reqs "$_IA_REQS" --arg lims "$_IA_LIMS" --arg mraw "${_IA_MSG:-}" --slurpfile f "$_src" "$ZB_REC_JQ$ZB_ABOUT_MAP_JQ$_ZB_REC_HOLD_JQ$ZB_REQUIREMENT_JQ"'
        input as $in | ([inputs] | about_map) as $am | $in
        | ($reqs | split(" ") | map(select(. != ""))) as $rq
        | ($lims | split(" ") | map(select(. != ""))) as $lm
        | ($rq + $lm) as $shown
        | ($f[0] // {records: [], answers: []}) as $doc
        | [$doc.records[]? | select(rec_isfinding)] as $mine
        | reduce .[] as $o ({ops: [], hard: [], held: {}, about: {}, quotes: [], claims: [], said: {unasked: [], questions: []}};
            if $o.op == "answer" and ($o | rec_isfinding) then .ops += [$o]
            # Its status on a record of another kind it sees, the change (#2737,
            # ADR-077 amended): the reader took only a word that kind answers with.
            elif $o.op == "answer" and ($o | rq | not) then .ops += [$o]
            elif $o.op == "answer" then
              if ($shown | index($o.id)) == null then .hard += ["line \($o.line): \($o.id) is not a requirement or limit shown to you: answer only those, holds or a finding about it"]
              elif $o.state != "holds" then .hard += ["line \($o.line): \($o.id) is answered \($o.state): a requirement or limit the change meets is holds; one it does not is a finding of yours about it"]
              else .held[$o.id] = true
                | if any(($doc.answers // [])[]; .id == $o.id and .of == $o.of and .after == $o.after and .state == "holds") then . else .ops += [$o] end end
            elif $o.op == "new" then
              ($o.fields.type // "") as $t | ($o.fields.quote // "") as $q
              | ($am.itx // []) as $it
              # The one requirement or limit it is about (audit A2), and the one kind to fix.
              | ($o | f_about[0] // "") as $ab | ($o.fields.fix // "") as $fx
              | if ($t | IN("unmet", "broken-limit", "unasked", "question") | not) then .hard += ["line \($o.line): \($o.code) is of type \($t | if . == "" then "none" else . end): a finding of yours is unmet, broken-limit, unasked or question"]
                elif $q == "" then .hard += ["line \($o.line): \($o.code) has no quote: quote: <file> | <the line that shows it>"]
                elif ($t | IN("unasked", "question")) and $ab != "" then .hard += ["line \($o.line): \($o.code) is \($t) and about \($ab): \(if $t == "unasked" then "an unasked part is about no requirement" else "a question is about the issue'"'"'s words: name the requirement in its text" end), with no about: line"]
                elif $t != "unasked" and $t != "question" and ($shown | length) == 0 and ($ab != "" or $t == "broken-limit") then .hard += ["line \($o.line): \($o.code) is about \(if $ab == "" then "a limit" else $ab end): no requirement or limit was shown to you, so a finding is about the issue itself, with no about: line"]
                elif $t != "unasked" and $t != "question" and ($shown | length) > 0 and ($shown | index($ab)) == null then .hard += ["line \($o.line): \($o.code) is about \(if $ab == "" then "nothing" else $ab end): a finding is about one requirement or limit shown to you: about: <its id>"]
                elif $t == "unmet" and ($lm | index($ab)) != null then .hard += ["line \($o.line): \($o.code) is unmet and about the limit \($ab): a limit the change breaks is broken-limit"]
                elif $t == "broken-limit" and ($lm | index($ab)) == null then .hard += ["line \($o.line): \($o.code) is broken-limit and about \($ab), which is not a limit: a requirement not met is unmet"]
                elif ($t | IN("unmet", "broken-limit")) and ($fx | IN("", "change", "design-part", "test") | not) then .hard += ["line \($o.line): \($o.code) has fix: \($fx): what must change is change, design-part or test"]
                elif $t == "question" and ($fx | IN("", "issue-text") | not) then .hard += ["line \($o.line): \($o.code) is a question: what must change is the issue'"'"'s text, with no fix: line"]
                elif ($it | length) == 0 and ($t == "question" or $ab == "") then .hard += ["line \($o.line): \($o.code) is about the issue, and no issue text is shown to be about: leave it out"]
                else
                  # What it is about (audit D5/F22, A2: one record): a question,
                  # the issue text its words are in; an unasked part, the quoted
                  # file: its change record, else the issue; else its requirement,
                  # or the issue when none was shown.
                  (if $t == "question" then {about: ($am.itr | it_about($q)), fix: "issue-text"}
                   elif $t == "unasked" then {about: ((($am.files[$q | split(" | ")[0]] // [])[0]) // $it[0]), fix: "change"}
                   else {about: (if $ab == "" then $it[0] else $ab end), fix: (if $fx == "" then "change" else $fx end)} end) as $f
                  | (if $t == "question" then .said.questions += [$q] elif $t == "unasked" then .said.unasked += [$q]
                     elif $ab == "" then .said.issue = true else .about[$ab] = (.about[$ab] // 0) + 1 end)
                  | .quotes += [{code: $o.code, type: $t, q: $q}]
                  # ADR-075 §3: a part nothing asks for has one outcome, in the engine words.
                  | ($o | .fields += $f | if $t == "unasked" then .text = ((.text | sub("\\s*—\\s*ACCEPTED IF:.*$"; ""; "s")) + " — ACCEPTED IF: the change without it") else . end) as $n
                  # The same claim stands, a closed one reopens, one overturned
                  # is never raised again under its id (audit A2).
                  | .claims += [$n | f_claim]
                  | .ops += [$n | rec_raise($mine) | . + {line: $o.line}] end
            elif ($o.op == "move" or $o.op == "reword") and any($mine[]; .id == $o.id) then .ops += [$o]
            else .hard += ["line \($o.line): issue-acceptance answers each requirement and limit it is shown, holds or a finding about it; names the parts of the change nothing asks for; asks about words of the issue; nothing else"] end)
        | . as $st
        | .hard += [$shown[] | select(($st.held[.] // false) and (($st.about[.] // 0) > 0)) | "\(.) is answered holds and has a finding about it: give it one"]
        | .hard += [$shown[] | select(($st.held[.] | not) and (($st.about[.] // 0) == 0)) | "\(.) has no answer: holds, or a finding about it (a question is never its verdict)"]
        | .hard += [$shown[] | select(($st.about[.] // 0) > 1) | "\(.) has more than one finding about it"]
        # The change it sees, shown in full, is owed its status (#2737).
        | zb_seen_due(($mraw | try fromjson catch {}); $in)
        | holdout([({held: (.held | keys), about: (.about | keys), unasked: .said.unasked, questions: .said.questions, issue: (.said.issue // false), claims} | tojson),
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
    # One about a test file is raised again as stored (fix: test), so the
    # next try's is the same claim (audit A2).
    [[ -z "$tk" && -z "$unc" ]] || _ZB_REC_HOLD_OPS="$(jq "${ZB_REC_RULES_ARGS[@]}" -c --slurpfile f "$_src" --arg tk "$tk" --arg unc "$unc" "$ZB_REC_JQ"'
        ($unc | split("\n") | map(select(. != "") | split("\u001f") | {key: .[0], value: .[1]}) | from_entries) as $u
        | [($f[0] // {}).records[]? | select(rec_isfinding)] as $mine
        | map(if .op != "new" then . else .code as $c
            | (if $u[$c] then .fields.unchecked = $u[$c] else . end)
            | (if ($tk | contains(" \($c) ")) then .fields.fix = "test" | .line as $l | rec_raise($mine) | . + {line: $l} else . end) end)' <<< "$_ZB_REC_HOLD_OPS")" || return 2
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
    [[ -n "$said" ]] || said='{"held":[],"about":[],"unasked":[],"questions":[],"claims":[]}'
    local -a lst=(--argjson reqs 'null')
    [[ -s "$rf" ]] && lst=(--slurpfile reqs "$rf")
    ops="$(jq "${ZB_REC_RULES_ARGS[@]}" -c "${lst[@]}" --argjson said "$said" "$ZB_REC_JQ$ZB_REQUIREMENT_JQ"'
        (if $reqs == null then null else [$reqs[0].records[]? | select(rq_open) | .id] end) as $listed
        | [.records[]? | select(rec_isfinding and rec_live)
            # The requirement or limit it is about, when it is one (not an
            # issue text); a claim about one raised again otherwise is closed.
            | (.fields.about // "") as $ab | f_claim as $k
            | (if $reqs == null or ([$reqs[0].records[]? | select(rq) | .id] | index($ab)) == null then null else $ab end) as $a
            # A quote said again is the same, its spaces aside (rec_qnorm, as f_claim reads it).
            | select(if .fields.type == "unasked" then (.fields.quote // "" | rec_qnorm) as $q | ($said.unasked | map(rec_qnorm) | index($q)) == null
                     elif .fields.type == "question" then (.fields.quote // "" | rec_qnorm) as $q | ($said.questions | map(rec_qnorm) | index($q)) == null
                     elif $a == null then ($said.issue // false) | not
                     else ($said.held | index($a)) != null or ($listed != null and ($listed | index($a)) == null)
                       or (any(($said.claims // [])[]; .[1] == $a) and (($said.claims // []) | index([$k]) | not)) end)
            | {op: "move", id, to: rec_closeto, at: .state}]' "$rec" 2>/dev/null)" || return 3
    [[ "$ops" == "[]" ]] && return 0
    zb_rec_apply "$rec" issue-acceptance "$ops" > /dev/null
}
