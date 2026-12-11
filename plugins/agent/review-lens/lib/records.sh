#!/usr/bin/env bash
# plugins/agent/review-lens/lib/records.sh — a lens's findings, as records
# (#2679 R2 R3, ADR-077; decided with the user 2026-12-07/08).
#
# Each lens writes its own records file under its own id prefix (the manifest's
# id_prefixes, one per lens). Its call replies in the record form: findings of
# type finding (severity, category, introduced, trigger, the kinds that must
# change, a quote), suspicion (the same, proven false, with what would confirm
# it) and question (words of the issue that read two ways). _rl_hold holds that
# reply to the lens's rules; _rl_check_hold holds the check's: the check is the
# lens's validator, which confirms, overturns or closes each open finding, and
# is the only one that closes them.
#
# Sourced library: inherits the caller's pipefail/errexit; do not set them here.

[[ -n "${_ZBUILD_REVIEW_LENS_RECORDS_LOADED:-}" ]] && return 0
_ZBUILD_REVIEW_LENS_RECORDS_LOADED=1
# shellcheck source=../../../../scripts/lib/record-reply.sh
declare -F zb_rec_reply_take >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-reply.sh"
# shellcheck source=../../../../scripts/lib/record-takes.sh
declare -F zb_rec_call_take >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/record-takes.sh"

# _rl_prefix_v <var> <lens> — the lens's own id prefix, from the manifest's
# id_prefixes (one per lens; _RL_MANIFEST, the stage's manifest unless a test
# gives its made-up lenses one); empty when it declares none. No process.
_rl_prefix_v() {
    local -n _rlp="$1"; local lens="$2" l in=0
    _rlp=""
    while IFS= read -r l || [[ -n "$l" ]]; do
        if [[ "$l" == "id_prefixes:"* ]]; then in=1; continue; fi
        (( in )) || continue
        [[ "$l" =~ ^[[:space:]] ]] || break
        [[ "$l" =~ ^[[:space:]]+\"?([a-z0-9-]+)\"?:[[:space:]]*\"?([A-Z]{2})\"? ]] || continue
        [[ "${BASH_REMATCH[1]}" == "$lens" ]] && { _rlp="${BASH_REMATCH[2]}"; return 0; }
    done < "${_RL_MANIFEST:-${BASH_SOURCE[0]%/*}/../manifest.yaml}"
    return 0
}

# _rl_hold <ops> — a lens's rules on its reply (the take's hook). Reads _RL_REC
# (its records file), _RL_BASE (the commit the change started from), _RL_REPO
# and _RL_PATCH. Each finding is of type finding, suspicion or question; a
# finding or suspicion grades its severity, names its category, whether the
# change introduced it, its trigger and the kinds that must change (change, test,
# design-part, or issue-text when the issue itself is wrong); a suspicion says
# what would confirm it (one that does not is left out, a note saying why,
# #2584); every finding quotes <file> | <a line> that is in the
# file now, in it before the change, or in the change's patch — one whose quote
# is not is asked about again, and then kept marked unchecked, saying why: it
# costs only itself (#2598 R2). One already open with the same quote is kept,
# one closed is reopened. A question (#2571, #2679) quotes the issue's words
# (_RL_ISSUE) and says the reading it judged by (ASSUMED:); one that does not
# is asked about again, then left out with a note. A question of its own the
# lens closes quotes the issue's words that answer it; one that does not stays
# open, a note saying why — the rest of the reply is kept. It closes one by a
# line on it in its state (answered: or not needed:), which this hook makes
# the close.
_rl_hold() {
    local out k f q w old t drop=""
    local _src=/dev/null; [[ -s "$_RL_REC" ]] && _src="$_RL_REC"
    # The records files among the inputs the lens has read (context.sh), for
    # what an entry is about: read after the reply by this one jq.
    local -a _rf=(); zb_stage_records_only_v _rf ${_RL_CANDS[@]+"${_RL_CANDS[@]}"}
    zb_stage_about_load || { _ZB_REC_HOLD_WHY="a records reader cannot be loaded"; return 2; }
    out="$(jq -rn --slurpfile f "$_src" "$ZB_ABOUT_MAP_JQ$_ZB_REC_HOLD_JQ"'
        input as $in | ([inputs] | about_map) as $ab | $in
        | ($f[0] // {records: []}) as $doc
        # What an entry is about, from the quoted file (audit D5/F22).
        | def aboutof($q): ($ab.files[$q | split(" | ")[0]] // []) | if length > 0 then . else ($ab.itx // []) end; .
        # A finding is the same record only when it makes the same claim: its
        # quote, type, category and severity. One the check overturned is not
        # kept against: raised again, it is a new record the check sees.
        | def claim: [.quote // "", .type // "", .category // "", (.severity // "" | ascii_downcase)] | join("\u001f");
          ([$doc.records[]? | select(.kind == "finding" and .state != "overturned") | {key: (.fields | claim), value: .}] | from_entries) as $have
        | def said: (. // "" | tostring | gsub("^\\s+|\\s+$"; "")) | length > 0;
          def filler: (. // "" | tostring | ascii_downcase | gsub("[[:space:].]"; "")) | test("^(unknown|n/a|na|none|tbd|-+|null)?$");
        reduce .[] as $o ({ops: [], hard: [], soft: [], quotes: []};
            if $o.op != "new" then
              ([$doc.records[]? | select(.id == $o.id)][0] // null) as $r
              # Its question the issue answers: closed, here, once its words are
              # found in the issue (only a validator closes by its reply, ADR-077).
              | if $o.op == "reword" and ($r.fields.type // "") == "question" and (($o.note.text // "") | test("^\\s*(answered|not needed)\\s*:"; "i")) then
                  .ops += [{op: "move", id: $o.id, at: $r.state, to: "closed", note: $o.note, line: $o.line}] | .quotes += [{t: "C", code: $o.id, q: ($o.note.quote // "")}]
                elif ($o.op == "move" or $o.op == "reword") and $r != null then .ops += [$o]
              else .hard += ["line \($o.line): a lens reports findings of its own; nothing else"] end
            else
              ($o | if (.fields.severity | type) == "string" then .fields.severity |= ascii_downcase else . end) as $o
              | ($o.fields.type // "") as $t | [($o.fields.kinds // [])[]?.kind] as $kd | ($o.fields.quote // "") as $q
              | if ($t | IN("finding", "suspicion", "question") | not) then .hard += ["line \($o.line): \($o.code) is of type \($t | if . == "" then "none" else . end): a lens reports a finding, a suspicion or a question"]
                elif $t == "question" and ($q | said | not) then .soft += ["\($o.code) is a question: quote the issue'"'"'s unclear words under it, quote: <the words>"]
                elif $t == "question" and ($o.text | test("ASSUMED:"; "i") | not) then .soft += ["\($o.code) is a question and has no ASSUMED: give the readings you see and the one you judged by, ASSUMED: <the reading>"]
                elif ($q | said | not) or ($t != "question" and ($q | contains(" | ") | not)) then .hard += ["line \($o.line): \($o.code) has no quote: quote: <file> | <the line that shows it>"]
                elif $t != "question" and (($o.fields.severity // "") | IN("low", "medium", "high", "critical") | not) then .hard += ["line \($o.line): \($o.code) has no severity: low, medium, high or critical"]
                elif $t != "question" and ($o.fields.introduced | type) != "boolean" then .hard += ["line \($o.line): \($o.code) does not say whether the change introduced it: introduced: true or false"]
                elif $t == "suspicion" and ($o.fields.confirm_by | filler) then .soft += ["\($o.code) is a suspicion that says nothing would confirm it, so it was left out: confirm_by: <what would confirm or rule it out>"]
                elif $t != "question" and (($kd | length) == 0 or any($kd[]; IN("change", "test", "design-part", "issue-text") | not)) then .hard += ["line \($o.line): \($o.code) names the kinds \($kd | join(", ")): what must change is change, test, design-part or issue-text"]
                else
                  (if $t != "question" and ($o.fields.trigger | filler) then .soft += ["\($o.code) has no trigger: say what makes it happen on a real run"] else . end)
                  # #2598: one that does not say what would be accepted costs only itself: kept, unchecked.
                  | ($o.text | test("ACCEPTED IF:")) as $acc
                  | (if $acc then . else .soft += ["\($o.code) does not say what would be accepted: — ACCEPTED IF: <what must be true, in the words of the issue>"] end)
                  | (if $t == "question" then [{kind: "issue-text", about: ($ab.itx // []), text: "say which reading the issue means"}]
                     else [($o.fields.kinds // [])[] | .about = (if (.about | length) > 0 then .about else aboutof($q) end)
                           | .text = (if (.text // "") != "" then .text else "resolve it" end)] end) as $k
                  | ((if $t == "suspicion" then ($o.fields + {proven: false, kinds: $k}) else ($o.fields + {kinds: $k}) end)
                     | if $acc then . else . + {unchecked: "it does not say what would be accepted"} end) as $fl
                  | .quotes += [{t: (if $t == "question" then "Q" else "N" end), code: $o.code, q: $q}]
                  | ($have[$o.fields | claim] // null) as $r
                  | if $r == null then .ops += [$o | .fields = $fl]
                    elif $r.state == "closed" then .ops += [{op: "move", id: $r.id, at: "closed", to: "open", note: {text: $o.text}, line: $o.line}]
                    else . end end
            end)
        | holdout([([.quotes[] | "\(.t)\u001f\(.code)\u001f\(.q | gsub("[\n\u001f]"; " "))"] | join("\n"))])' - ${_rf[@]+"${_rf[@]}"} <<< "$1" 2>/dev/null)" || { zb_stage_records_bad ${_rf[@]+"${_rf[@]}"} && _ZB_REC_HOLD_WHY="$_ZB_ABOUT_WHY"; return 2; }
    _zb_rec_hold_split "$out"
    # Every quote is checked: in the file now, in it before the change (a line
    # the change removed), or in the change's patch (#2507, ADR-072 §7). One
    # that is not there is a soft problem (asked again once) and marks its
    # finding unchecked, so a reply still wrong keeps the rest.
    local unc="" tk=""
    while IFS=$'\x1f' read -r t k q; do
        [[ -n "$k" ]] || continue
        # A question's words, and those that close one, are the issue's: checked against it.
        if [[ "$t" != N ]]; then
            [[ -n "$q" ]] && _zb_unclear_words_hold "${_RL_ISSUE:-}" "$q" && continue
            drop+=" $k"
            if [[ "$t" == Q ]]; then _ZB_REC_HOLD_SOFT+="${_ZB_REC_HOLD_SOFT:+$'\n'}$k quotes words that are not in the issue: \"${q:0:100}\" — copy the issue's own words"
            else _ZB_REC_HOLD_SOFT+="${_ZB_REC_HOLD_SOFT:+$'\n'}$k stays open: closing it quotes the issue's words that answer it, and \"${q:0:100}\" are not the issue's"; fi
            continue
        fi
        f="${q%% | *}"; f="${f//[[:space:]]/}"
        # #2599: a finding about a test file is the tests' to fix, whatever kind it named.
        [[ -n "$f" ]] && zb_is_test_path "$f" "$_RL_REPO" && tk+=" $k"
        judge_quote_check_v w "$q" "" "$_RL_REPO" && continue
        if [[ -n "${_RL_BASE:-}" && -n "$f" ]]; then
            old="$(git -C "$_RL_REPO" show "$_RL_BASE:$f" 2>/dev/null)" && _judge_holds "$old" "${q#* | }" && continue
        fi
        [[ -n "${_RL_PATCH:-}" ]] && _judge_holds "$_RL_PATCH" "${q#* | }" && continue
        _ZB_REC_HOLD_SOFT+="${_ZB_REC_HOLD_SOFT:+$'\n'}$k's quote $w"
        unc+="$k"$'\x1f'"its quote $w"$'\n'
    done <<< "${_ZB_REC_HOLD_X[0]:-}"
    # Only when one is unchecked, left out or about a test file does a jq change the ops (ADR-065).
    [[ -z "$unc" && -z "$drop" && -z "$tk" ]] || _ZB_REC_HOLD_OPS="$(jq -c --arg unc "$unc" --arg d "$drop " --arg tk "$tk " '
        ($unc | split("\n") | map(select(. != "") | split("\u001f") | {key: .[0], value: .[1]}) | from_entries) as $u
        | map((.code // .id) as $k | select(($d | contains(" \($k) ")) | not)
            | if .op == "new" and $u[.code // ""] then .fields.unchecked = $u[.code] else . end
            | if .op == "new" and ($tk | contains(" \($k) ")) then .fields.kinds = [.fields.kinds[]? | .kind = "test"] | .fields.kinds |= unique_by(.kind, .about) else . end)' <<< "$_ZB_REC_HOLD_OPS")" || return 2
    return 0
}

# _rl_check_hold <ops> — the check's rules (the validator's take hook). Reads
# _RL_REC and _RL_OPEN (the lens's open findings shown, space-separated). Each
# is answered once, by a line on its own record: confirmed (it can happen),
# overturned (it cannot, saying why, with quote: <file> | <the line that shows
# it>) or closed (it no longer happens); a confirmed one confirmed again stays
# as it is, and one overturned after it was confirmed is closed. An overturn
# stands only on a quote that is a whole line of the file it names and is not
# the finding's own line (a fragment such as "return 0" is in every file, and
# the finding's own line shows only that it is there, #2552); any other leaves
# the finding standing. One with no quote is asked again.
_rl_check_hold() {
    local out mv q own qn on qp body line whole w
    out="$(jq -r --arg open "$_RL_OPEN" --slurpfile f "$_RL_REC" "$_ZB_REC_HOLD_JQ"'
        ($open | split(" ") | map(select(. != ""))) as $shown
        | ([$f[0].records[]? | {key: .id, value: .}] | from_entries) as $rc
        | reduce .[] as $o ({ops: [], hard: [], seen: {}, over: []};
            if ($o.op == "move") and (($shown | index($o.id)) != null) and ($o.to | IN("confirmed", "overturned", "closed")) then
              .seen[$o.id] = true
              | ($rc[$o.id].state // "open") as $now
              | if $o.to == "confirmed" and $now == "confirmed" then .
                elif $o.to == "overturned" and ($o.note.quote // "") == "" then .hard += ["line \($o.line): \($o.id) is overturned with no quote: quote: <file> | <the line that shows it cannot happen>"]
                elif $o.to == "overturned" then .over += [{m: ($o | .at = $now | if $now != "open" then .to = "closed" else . end
                    | .note = {text: "\(.note.text // "it cannot happen") — shown by: \(.note.quote)"}), q: $o.note.quote, own: ($rc[$o.id].fields.quote // "")}]
                # Confirmed keeps the words of the finding: the reason of the check is not them (K19).
                else .ops += [$o | .at = $now | if .to == "confirmed" then .note = {} else . end] end
            # A confirmed one confirmed again reads as its words said again: it stays as it is.
            elif $o.op == "reword" and (($shown | index($o.id)) != null) and ($rc[$o.id].state // "") == "confirmed" then .seen[$o.id] = true
            else .hard += ["line \($o.line): the check answers each finding it is shown, by its id: confirmed, overturned or closed"] end)
        | . as $s
        | .hard += [$shown[] | select(($s.seen[.] // false) | not) | "\(.) has no answer: confirmed, overturned or closed"]
        | holdout([([.over[] | "\(.m | tojson)\u001f\(.q | gsub("[\n\u001f]"; " "))\u001f\(.own | gsub("[\n\u001f]"; " "))"] | join("\n"))])' <<< "$1" 2>/dev/null)" || return 2
    _zb_rec_hold_split "$out"
    while IFS=$'\x1f' read -r mv q own; do
        [[ -n "$mv" ]] || continue
        judge_quote_check_v w "$q" "" "$_RL_REPO" || continue
        qn="${q#*|}"; qn="${qn#"${qn%%[![:space:]]*}"}"; qn="${qn%"${qn##*[![:space:]]}"}"
        on="${own#*|}"; on="${on#"${on%%[![:space:]]*}"}"; on="${on%"${on##*[![:space:]]}"}"
        [[ -n "$on" && ( "$on" == *"$qn"* || "$qn" == *"$on"* ) ]] && continue
        judge_quote_path_v qp "$q" "$_RL_REPO"; whole=0
        if [[ -n "$qp" && -f "$_RL_REPO/$qp" ]]; then
            IFS= read -r -d '' body < "$_RL_REPO/$qp" || true
            while IFS= read -r line; do
                line="${line#"${line%%[![:space:]]*}"}"; line="${line%"${line##*[![:space:]]}"}"
                [[ "$line" == "$qn" ]] && { whole=1; break; }
            done <<< "$body"
        fi
        (( whole )) || continue
        if [[ "$_ZB_REC_HOLD_OPS" == "[]" ]]; then _ZB_REC_HOLD_OPS="[$mv]"; else _ZB_REC_HOLD_OPS="${_ZB_REC_HOLD_OPS%]},$mv]"; fi
        _RL_KNOCKED=$(( ${_RL_KNOCKED:-0} + 1 ))
    done <<< "${_ZB_REC_HOLD_X[0]:-}"
    return 0
}

# rl_outcome($on; $now) — the lens's outcome from its records (jq; the
# plugin reads it in the same pass as its result data, ADR-065): misconfigured
# when a finding at a fail_on severity says the issue itself is wrong (no stage
# can fix it); fail when a finding could not be checked (its quote; when the
# template lists any fail_on, #2598 R2), when a finding the change introduced is
# at a fail_on severity, or a suspicion is raised this round (it sends the
# change round once, ADR-038 #2630); pass otherwise. A question fails nothing;
# an unchecked finding, only in the round it was raised.
# shellcheck disable=SC2016
_RL_OUTCOME_JQ='def rl_outcome($on; $now):
    def now: (.history[0] // {}) | "\(.run).\(.try)" == $now;
    # An unchecked finding counts only the round it was raised in: nothing can
    # close it (the check is not shown it), and each round once started fresh.
    [.records[]? | select(.kind == "finding" and (.state == "open" or .state == "confirmed")
        and ((.fields.unchecked // "") == "" or now))] as $open
    | def failing: (.fields.severity // "") as $s | ($on | contains(" \($s) "));
    ([$open[] | select(.fields.type == "finding" and failing and (f_kinds | index(["issue-text"])) != null)] | first // null) as $issue
    | if $issue != null then "misconfigured\u001f\($issue.text | gsub("\n"; " "))"
      elif $on != "  " and any($open[]; (.fields.unchecked // "") != "") then "unchecked\u001f"
      elif any($open[]; .fields.type == "finding" and .fields.introduced == true and failing) then "fail\u001f"
      elif any($open[]; .fields.type == "suspicion" and now) then "fail\u001f"
      else "pass\u001f" end;'

# _rl_outcome_words <outcome-var> <reason-var> <rl_outcome's line> <lens> <fail_on>
_rl_outcome_words() {
    local -n _rlo="$1" _rlr="$2"; local o="$3" lens="$4" on="$5"
    _rlo="${o%%$'\x1f'*}"
    _rlr="the ${lens} lens found no ${on:+${on// / or } }problem the change introduced that fails it"
    case "$_rlo" in
        pass) ;;
        unchecked) _rlo=fail; _rlr="the ${lens} lens has a finding whose quote could not be checked against the change" ;;
        fail) _rlr="the ${lens} lens found a ${on// / or } problem the change introduced, or raised a suspicion" ;;
        misconfigured) _rlr="the ${lens} lens found that the issue itself is wrong: ${o#*$'\x1f'}" ;;
        *) _rlo=broken; _rlr="the ${lens} lens's records could not be read" ;;
    esac
    return 0
}
