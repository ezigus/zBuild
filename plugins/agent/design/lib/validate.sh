#!/usr/bin/env bash
# plugins/agent/design/lib/validate.sh — design's validator: its second call,
# which judges design's records against the issue (#2369, ADR-021 §3, ADR-069
# §4, ADR-067; #2678: in the one record reply form, through the one take).
#
# It states holds on each requirement the SPECs cover, or raises a finding
# about it (uncovered; none: no test could observe it, the issue's owner's to
# fix); it states holds on each SPEC, step and decision it finds right (its
# status on design's own record, audit A2: no notes), or raises a
# finding about it, naming the problem (check: not-asked, untestable, how,
# contradicts, duplicate, new-owner, status, test, unhandled), with a quote.
# Its findings are design's, kind design-part (a none finding: requirement);
# after the take, one it raised before and did not raise again is closed (it
# is the validator: ADR-077 step 8), one it raises again is kept, never made
# twice.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_DESIGN_VALIDATE_LOADED:-}" ]] && return 0
_ZBUILD_DESIGN_VALIDATE_LOADED=1
# shellcheck source=../../../../scripts/lib/judge.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/judge.sh"
# shellcheck source=judged-rules.sh
source "${BASH_SOURCE[0]%/*}/judged-rules.sh"

_DVAL_CHECKS="uncovered none not-asked untestable how contradicts duplicate new-owner status test unhandled"

# _dval_prompt_own — what the validator owns, and its reply form.
_dval_prompt_own() {
    local _px="${_DCK_ID_PREFIX:-DS}" _rf=""; zb_record_form_v _rf
    cat <<EOF2
You are checking whether a PLAN, written as its records, covers what an ISSUE
asked for, part by part. Find EVERY problem, not only the first: only what you
list can be fixed.

${_DJR_PARTS}

${_DJR_STATUS}

${_DJR_CARRIES}

${_DJR_SEVERAL}

${_DJR_COVER}

Answer only with records, one block each, a blank line after each.

Every requirement under TO JUDGE holds when the SPECs cover it all, its why
naming them (covered by <the SPEC ids>). Your finding about one they do not
cover looks like this:
${_px}COVR: open — <what no SPEC covers> — ACCEPTED IF: <what the SPECs must demand for it to be covered>
check: uncovered
about: <the requirement's id>
quote: <the requirement's own words that no SPEC covers>
When nothing a test could observe would show a requirement met, no SPEC can
cover it and the issue must be fixed by its owner: check: none, and ACCEPTED IF
says what the requirement must say for a test to observe it.

Every SPEC, step and decision under TO JUDGE holds when nothing is wrong with
it. Your finding about one with something wrong, one for each thing wrong,
looks like this:
${_px}CHCK: open — <the line>: <the problem>: <why> — ACCEPTED IF: <what must be true of it to be accepted>
check: <the problem>
about: <its id>
quote: <words from that line>

<the line> is Title (its words), Given, When, Then, And, or the step or the
decision itself. <the problem> is one of:
${_DJR_LINES_A}
${_DJR_LINES_B}
- status — only on a SPEC's Title, when its tag is not the one its facts give:
  the three facts are the finding's fields, each yes or no —
  doc: <yes or no>
  before: <yes or no>
  work: <yes or no>
  — say in its words what shows them, and quote the code: <file> | <one line
  of it> — a line of the code from before this change, or of the document,
  that shows the fact the tag gets wrong. The status the facts give is
  worked out from them; facts that give the SPEC's own tag cannot be used.
For untestable or how, ACCEPTED IF is what a test could observe after the When
for the same requirement. ACCEPTED IF says what must be true, in the issue's
words — never how to make it. A finding with no ACCEPTED IF cannot be used.

For every question under TO JUDGE (a finding of the plan's, its
assumption after ASSUMED:): confirm it when the issue still leaves it open —
<its id>: confirmed — <why the issue still leaves it open>
— or retire it, when the issue answers it, quoting the issue's words that
answer it under it, copied as they are (they are checked against the issue) —
<its id>: closed — answered: <how the issue answers it>
quote: <the issue's words that answer it>
— or when it is not needed —
<its id>: closed — not needed: <why>

A quote is copied as it is from what it names, with no quote marks: words of
the record it is about, of the requirement, or <file> | <one line of it> for
new-owner and status. It is checked: one that is not there makes the answer
unusable.
EOF2
    printf '\n%s\n' "$_rf"
    printf '\n%s\nThe decisions must name each outside assumption the plan makes and how it is handled; one not named, or named without how it is handled, is a finding: check: unhandled.\n' "${ZB_OUTSIDE_ASSUMPTIONS_RULE:-}"
}

# _dval_prompt_judge <requirement ids> <part ids> <limit ids> <base> [issue] —
# the ids and the issue only say whether there are any: Records draws the
# records, the issue's text with them (ADR-067 §2); this text names none.
_dval_prompt_judge() {
    if [[ -n "${5:-}" ]]; then
        printf 'THE ISSUE — its text records under Records, in the requester'"'"'s own words.\n'
        printf '\nTERMS — a word the issue'"'"'s Terms section defines means that, and only that. Any part of the plan that uses a term differently contradicts it.\n'
    fi
    [[ -n "${1:-}" ]] && cat <<EOF2

REQUIREMENTS — the issue's requirements, the requirement records under
Records. Judge each by its words; read the issue for what it means. An issue holds more than requirements
— context, rationale, links, history: their absence from the SPECs is no gap.
A requirement about how the change is verified (the tests fail first, the
suite is green) is not judged here, and is not uncovered. A done SPEC covers
its requirement: its claim is judged against the code, not here.
EOF2
    printf '\nTHE PLAN — its records under Records, each with its fields.\n'
    printf '\nTO JUDGE — the parts, questions and requirements marked answer this under Records; the others are unchanged since you judged them.\n'
    [[ -n "${_DVAL_GONE:-}" ]] && printf '%s\n' "$ZB_CHECK_GONE_RULE"
    [[ -n "${3:-}" ]] && printf '\nLIMITS — what the change must not do. They are not requirements: give them no answer. Any part of the plan that does what a limit forbids contradicts it. They are the requirement records marked limit, under Records.\n'
    [[ -n "${4:-}" ]] && printf '\nThe code from before this change is a copy at %s — check each SPEC'"'"'s\ntag there. The repository as it is now is the current directory.\n' "$4"
    return 0
}

# _dval_hold <ops> — the validator's rules on its reply (the take's hook). Reads
# _DVAL_REQS and _DVAL_PARTS (the ids it must answer), _DESIGN_RECF, _DVAL_RF
# (intake's records), _DVAL_REPO and _DVAL_BASE (the repository, and the code
# from before the change: a new-owner quote must be in that code only, #2555
# F7c; a status quote in either, a document's line being new). Each requirement holds or has a finding about
# it; each part holds or has a finding about it, never both; each finding
# names a problem, an ACCEPTED IF and a quote that is there. A finding already
# open about the same thing for the same problem is kept, not made twice; a
# closed one is raised anew.
# _dval_questions_rejudge <records> <issue texts> — a live question judged
# against other words of the issue takes the new ones, and one that stands
# goes back to the first state, to be judged again. Rc 1 if the write fails.
_dval_questions_rejudge() {
    local _qops
    _qops="$(jq "${ZB_REC_RULES_ARGS[@]}" -c --arg t "$2" "$ZB_REC_JQ"'[.records[]? | select(rec_isfinding and rec_live and .fields.type == "question" and (.fields.issue // "") != $t)
        | {op: "field", id, field: "issue", value: $t}, (if .state != rec_initial then {op: "move", id, at: .state, to: rec_initial} else empty end)]' "$1" 2>/dev/null)"
    [[ -n "$_qops" && "$_qops" != "[]" ]] || return 0
    zb_rec_apply "$1" design "$_qops" > /dev/null
}

_dval_hold() {
    local out k t q a ok ln wds _rf="$_DESIGN_RECF" _rqf="${_DVAL_RF:-}"
    local -a _qw=()
    [[ -s "$_rf" ]] || _rf=/dev/null
    [[ -n "$_rqf" && -s "$_rqf" ]] || _rqf=/dev/null
    # One jq on the usual path (ADR-065): its ops with the questions it retires
    # and what it leaves unjudged worked out as if every quote holds; a jq more
    # only when a question's words or a quote do not.
    out="$(jq "${ZB_REC_RULES_ARGS[@]}" -r --arg reqs "$_DVAL_REQS" --arg parts "$_DVAL_PARTS" --arg checks "$_DVAL_CHECKS" --arg qs "${_DVAL_QS:-}" --arg shown "${_DVAL_SHOWN:-$_DVAL_PARTS}" \
            --slurpfile f "$_rf" --slurpfile rqf "$_rqf" "$ZB_REC_JQ $_ZB_REC_HOLD_JQ"'
        # The words of a record the validator was shown (a design part: its words,
        # fields and parts; or a requirement of intake), for its quote checks.
        def wordsof($i): ([(($f[0] // {}).records[]?, ($rqf[0] // {}).records[]?) | select(.id == $i)
            | rec_words, (.fields | [.. | strings] | .[])] | join(" "));
        # ADR-067 (#2543): the status three facts give.
        def status($f): if $f.doc == "yes" then "doc" elif $f.before == "no" then "code" elif $f.work == "yes" then "no-code" else "done" end;
        def tagof($i): ([($f[0] // {}).records[]? | select(.id == $i) | .fields.tag][0] // "");
        ($reqs | split(" ") | map(select(. != ""))) as $rq
        | ($parts | split(" ") | map(select(. != ""))) as $pt
        | ($qs | split(" ") | map(select(. != ""))) as $qq
        | ($shown | split(" ") | map(select(. != ""))) as $sh
        | ($checks | split(" ")) as $ck
        | ([($f[0] // {}).records[]? | select(rec_isfinding and ((.fields.check // "") | startswith("validator:")))]) as $mine
        | reduce .[] as $o ({ops: [], hard: [], soft: [], said: {}, about: {}, quotes: [], raised: [], qclose: []};
            if $o.op == "answer" then .said[$o.id] = true | .ops += [$o]
            elif $o.op == "move" and $o.to == rec_closeto and ($qq | index($o.id)) != null then
              .said[$o.id] = true | .qclose += [$o]
            # A question that still stands: its status is its state (audit A2).
            elif $o.op == "move" and $o.to == rec_standsto and ($qq | index($o.id)) != null then
              .said[$o.id] = true | .ops += [$o]
            elif $o.op == "new" and ($o | rec_isfinding) then
              ($o.fields.check // "") as $c | ($o | f_about) as $ab
              | if ($ck | index($c)) == null then .soft += ["line \($o.line): \($o.code) names no problem the check knows: check: one of \($ck | join(", "))"]
                elif ($ab | length) == 1 and ($qq | index($ab[0])) != null then .soft += ["line \($o.line): \($o.code) is about a question: a question is \(rec_standsto), or you retire it: <its id>: \(rec_standsto) — <why the issue still leaves it open>, or <its id>: \(rec_closeto) — answered: <how the issue answers it>, with quote: <the words of the issue that answer it> on the line under it"]
                elif ($ab | length) != 1 or (($rq + $sh) | index($ab[0])) == null then .soft += ["line \($o.line): \($o.code) is about \($ab | join(", ") | if . == "" then "nothing" else . end): a finding is about one requirement or part you were shown: about: <its id>"]
                # #2467 (ADR-069 §3): untestable is for a Then or an And, duplicate for a When.
                elif $c == "untestable" and ($o.text | test("^\\s*(Then|And)\\b"; "i") | not) then .soft += ["line \($o.line): \($o.code): untestable is only for a Then or an And: start the finding with the line, Then: or And:"]
                elif $c == "duplicate" and ($o.text | test("^\\s*When\\b"; "i") | not) then .soft += ["line \($o.line): \($o.code): duplicate is only for the When: start the finding with When:"]
                elif ($o.text | test("ACCEPTED IF:"; "i") | not) then .soft += ["line \($o.line): \($o.code) says no ACCEPTED IF: say what must be true for it to be accepted"]
                elif ($o.fields.quote // "") == "" then .soft += ["line \($o.line): \($o.code) has no quote: quote: <words from what it is about>"]
                elif $c == "status" and ([$o.fields.doc, $o.fields.before, $o.fields.work] | any(. != "yes" and . != "no")) then .soft += ["line \($o.line): \($o.code) is a status finding: doc:, before: and work: are each yes or no"]
                elif $c == "status" and (status($o.fields) == tagof($ab[0])) then .soft += ["line \($o.line): \($o.code)'"'"'s facts give [\(status($o.fields))], the tag \($ab[0]) has: a status finding is only for a SPEC whose tag is wrong"]
                else (if $c == "status" then .x = " — it is [\(status($o.fields))], not [\(tagof($ab[0]))]" else .x = "" end) as $s
                  | ($s.x) as $x | $s | del(.x) | .about[$ab[0]] = true | .quotes += [{code: $o.code, c: $c, about: $ab[0], q: $o.fields.quote, line: $o.line}]
                  # The kind to fix: the requirement for check none, else the design.
                  | ($o | .text += $x | .fields = (.fields + {type: "own-check", check: "validator:\($c)", fix: (if $c == "none" then "requirement" else "design-part" end)})) as $n
                  | .raised += [{about: $ab[0], check: "validator:\($c)", claim: ($n | f_claim), line: $o.line}]
                  # The same claim (audit A2): kept while live, else new.
                  | .ops += [$n | rec_raise($mine) | if .op == "move" then . + {line: $o.line} else . end] end
            else .hard += ["line \($o.line): the check states holds on a requirement or a part it finds right, or raises a finding about one; nothing else"] end)
        | . as $s
        | .hard += [($rq + $pt)[] | select(($s.said[.] // false) and ($s.about[.] // false)) | "\(.) is answered and has a finding about it: give it one"]
        # ADR-067 §6: an item with no answer costs only itself (asked again once,
        # then left to the next try); a question left unjudged stays open (ADR-069 §3).
        | .soft += [($rq + $pt)[] | select(($s.said[.] | not) and ($s.about[.] | not)) | "\(.) has no answer: holds, or a finding about it"]
        | def one: tostring | gsub("[\n\u001f]"; " ");
        (.ops + .qclose) as $all | ([.raised[] | del(.line)]) as $rn
        | ([$all[] | select(.op == "answer") | .id] + [$rn[] | .about] + ($qs | split(" "))) as $done
        | holdout([(.qclose | tojson),
            ([.qclose[] | "\(.id)\u001f\(.note.quote // "" | one)"] | join("\n")),
            ([.quotes[] | "\(.code)\u001f\(.c)\u001f\(.about)\u001f\(.line)\u001f\(.q | one)\u001f\(wordsof(.about) | one)"] | join("\n")),
            (.raised | tojson), ($all | tojson), ($rn | tojson),
            ([($reqs + " " + $parts) | split(" ")[] | select(. != "") | select(. as $i | $done | index($i) | not)] | join(" "))])' <<< "$1" 2>/dev/null)" || return 2
    _zb_rec_hold_split "$out"
    local _qc="${_ZB_REC_HOLD_X[0]:-[]}" _rw="${_ZB_REC_HOLD_X[3]:-[]}" _qall=1
    # #2571 (ADR-069 §3): the check retires a question; its quote, when it
    # gives one, is checked against the issue, whatever its words say (ADR-077 §9).
    local _qok="" _qi=0 _qt
    while IFS=$'\x1f' read -r k _qt; do
        [[ -n "$k" ]] || { _qi=$((_qi + 1)); continue; }
        if [[ -z "$_qt" ]] || _zb_unclear_words_hold "${_DVAL_ISSUE:-}" "$_qt"; then _qok+="${_qok:+,}$_qi"
        else _qall=0; _ZB_REC_HOLD_SOFT+="${_ZB_REC_HOLD_SOFT:+$'\n'}$k is retired quoting words that are not in the issue: \"${_qt:0:100}\" — copy the issue's own words"; fi
        _qi=$((_qi + 1))
    done <<< "${_ZB_REC_HOLD_X[1]:-}"
    if (( _qall )); then _ZB_REC_HOLD_OPS="${_ZB_REC_HOLD_X[4]:-[]}"
    else _ZB_REC_HOLD_OPS="$(jq -nc --argjson o "$_ZB_REC_HOLD_OPS" --argjson q "$_qc" "\$o + (if \"$_qok\" == \"\" then [] else [\$q[$_qok]] end)" 2>/dev/null)"; fi
    # Every quote is checked; a finding whose quote is not there is left out
    # (ADR-067 §6: it costs only its own item).
    local _badl=""
    while IFS=$'\x1f' read -r k t a ln q wds; do
        [[ -n "$k" ]] || continue
        if [[ "$t" == new-owner ]]; then
            judge_quote_check_v ok "$q" "" "${_DVAL_BASE:-$_DVAL_REPO}" "${_DVAL_BASE:-$_DVAL_REPO}" && continue
            _ZB_REC_HOLD_SOFT+="${_ZB_REC_HOLD_SOFT:+$'\n'}$k's quote $ok in the code from before this change"; _badl+=" $ln"
        elif [[ "$t" == status ]]; then
            judge_quote_check_v ok "$q" "" "$_DVAL_REPO" "$_DVAL_BASE" && continue
            _ZB_REC_HOLD_SOFT+="${_ZB_REC_HOLD_SOFT:+$'\n'}$k's quote $ok"; _badl+=" $ln"
        else
            # A part's quote is at least three of its words (#2567), so it names that part.
            read -ra _qw <<< "$q"
            if [[ "$a" == "${_DCK_ID_PREFIX:-DS}"* && ${#_qw[@]} -lt 3 ]]; then
                _ZB_REC_HOLD_SOFT+="${_ZB_REC_HOLD_SOFT:+$'\n'}$k quotes \"${q:0:40}\": quote at least three words of $a"; _badl+=" $ln"; continue
            fi
            _judge_holds "$wds" "$q" && continue
            # #2527 (ADR-069 §2): a requirement's quote may be the issue's own words.
            [[ "$a" != "${_DCK_ID_PREFIX:-DS}"* && -n "${_DVAL_ISSUE:-}" ]] && _judge_holds "$_DVAL_ISSUE" "$q" && continue
            _ZB_REC_HOLD_SOFT+="${_ZB_REC_HOLD_SOFT:+$'\n'}$k quotes words that are not in $a: \"${q:0:100}\" — copy them from it"; _badl+=" $ln"
        fi
    done <<< "${_ZB_REC_HOLD_X[2]:-}"
    if [[ -z "$_badl" && "$_qall" == 1 ]]; then
        # Every question and quote holds: the one jq's answer stands.
        _ZB_REC_HOLD_RAISED="${_ZB_REC_HOLD_X[5]:-[]}" _ZB_REC_HOLD_UNSAID="${_ZB_REC_HOLD_X[6]:-}"
        return 0
    fi
    [[ -z "$_badl" ]] || _ZB_REC_HOLD_OPS="$(jq -c --arg b " $_badl " '[.[] | (" \(.line // "x") ") as $l | select($b | contains($l) | not)]' <<< "$_ZB_REC_HOLD_OPS")"
    _ZB_REC_HOLD_RAISED="$(jq -c --arg b " $_badl " '[.[] | (" \(.line) ") as $l | select($b | contains($l) | not) | del(.line)]' <<< "$_rw")"
    # What this answer leaves without a verdict (a question aside: it stays open).
    _ZB_REC_HOLD_UNSAID="$(jq -rn --arg ids "$_DVAL_PARTS $_DVAL_REQS" --arg qs " ${_DVAL_QS:-} " --argjson ops "$_ZB_REC_HOLD_OPS" --argjson r "$_ZB_REC_HOLD_RAISED" \
        '([$ops[] | select(.op == "answer") | .id] + [$r[] | .about] + ($qs | split(" "))) as $done
         | [$ids | split(" ")[] | select(. != "") | select(. as $i | $done | index($i) | not)] | join(" ")' 2>/dev/null)"
    return 0
}

# _dval_close <records> — after the take: each open finding of the validator
# it did not raise again this try (_DVAL_RAISED), about a record it judged, is
# closed, as every stage's validator closes its own (zb_stage_validator_close).
_dval_close() {
    zb_stage_validator_close "$1" design "validator:" "${_DVAL_RAISED:-[]}" "$_DVAL_PARTS $_DVAL_REQS" "${_DVAL_LEFT:-}" || return
    zb_stage_validator_judged "$1" design "validator:" "${_DVAL_RAISED:-[]}" ${_DVAL_RF:+"$_DVAL_RF"}
}

# _design_validate <records> <requirements> <issue> <limits> <terms> <tier> —
# (<terms>: kept for callers; the issue's terms are its text, in Records) —
# the validator's call and its take. Sets _DESIGN_VAL_OUTCOME to the failed
# call's disposition (or broken, unusable) when it could not judge; else empty.
_design_validate() {
    local rec="$1" rf="$2" issue="$3" lims="$4" tier="$6" msg="" reqv="" desv="" ids="" rids="" pids="" rc=0
    local -a files=("$rec")
    _DESIGN_VAL_OUTCOME="" _DESIGN_VAL_NOTES="" _DVAL_RAISED="[]" _DVAL_LEFT=""
    # ADR-067 §7 (#2678: as build's and test-author's validators): a part or
    # question is judged when it has no holds since its latest change; the
    # requirements whenever anything is judged, or one has no holds of
    # design's since its own latest change. Nothing to judge: no call.
    local sel shown="" qs="" itx="" gone=""
    # ADR-069 §3 (#2571 review): a question is judged again when the issue's
    # text changes — its issue field names the texts it was judged against, and
    # a change to it voids its kept verdict. The texts are hydrate's (audit
    # D2/D3), found by run.sh (_DESIGN_TEXTSF).
    if [[ -s "${_DESIGN_TEXTSF:-}" ]]; then
        itx="$(jq -r "$ZB_ISSUE_TEXT_JQ"'[.records[]? | select(it_current) | .id] | join(" ")' "$_DESIGN_TEXTSF" 2>/dev/null)"
        _dval_questions_rejudge "$rec" "$itx" || { _DESIGN_VAL_OUTCOME=broken; return 1; }
    fi
    sel="$(jq "${ZB_REC_RULES_ARGS[@]}" -r --slurpfile q <(if [[ -n "$rf" && -s "$rf" ]]; then cat "$rf"; else printf '{}'; fi) "$ZB_REC_JQ$ZB_REQUIREMENT_JQ"'
        . as $d
        # A removed part an open finding of the check is about is judged too (#2775).
        | def part: (.kind == "design-part" and (.state == "proposed" or rec_found_by($d; "validator:")) and (.fields.type | IN("spec", "step", "decision"))) or (rec_isfinding and .state == rec_initial and .fields.type == "question");
        [.records[]? | select(part)] as $ps
        | [$ps[] | select(rec_held($d; "validator:") | not) | .id] as $pj
        | [($q[0].records // [])[] | select(rq_listed)] as $rq
        | rec_unseen_about($d; "validator:") as $ua
        | [$rq[] | . as $r | ([$d.answers[]? | select(.id == $r.id)] | last) as $a
            # An answer to the validator'"'"'s finding about it brings it back (ADR-067 §7).
            | select((($ua | index($r.id)) != null) or ((($a != null and $a.state == "holds" and $a.after == ($r | rec_lastmove)) or ($r | rec_held($d; "validator:"))) | not))] as $rv
        # The requirements are judged again when a SPEC changed (what covers
        # them), or one has no verdict since its own change.
        | [(if any($ps[]; .fields.type == "spec" and (.id | IN($pj[]))) or ($rv | length) > 0 then $rq[] | .id else empty end)] as $rj
        | [($pj | join(" ")), ($rj | join(" ")), ([$ps[] | .id] | join(" ")), ([$ps[] | select(rec_isfinding and (rec_held($d; "validator:") | not)) | .id] | join(" "))] | join("\u001f")' "$rec" 2>/dev/null)" || { _DESIGN_VAL_OUTCOME=broken; return 1; }
    IFS=$'\x1f' read -r pids rids shown qs <<< "$sel"
    [[ -n "$rf" && -s "$rf" ]] && files+=("$rf")
    if [[ -z "$pids" && -z "$rids" ]]; then
        return 0
    fi
    # A removed part one of its findings is about is shown, as removed (#2775).
    IFS=$'\x1f' read -r ids gone < <(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'. as $d | [.records[]? | select(.kind == "design-part" and .state != "proposed" and rec_found_by($d; "validator:")) | .id] as $g
        | [([.records[]? | select((.kind == "design-part" and (.state == "proposed" or (.id | IN($g[])))) or (rec_isfinding and .state == rec_initial and .fields.type == "question") or (rec_isfinding and rec_live and ((.fields.check // "") | startswith("validator:")))) | .id] | join(" ")), ($g | join(" "))] | join("\u001f")' "$rec" 2>/dev/null)
    # Only one it judges now is shown: one judged since it changed waits on design (#2775).
    local _g _gj=""; for _g in $gone; do [[ " $pids " == *" $_g "* ]] && _gj+=" $_g"; done; gone="${_gj# }"
    msg="$(zb_rec_message engine design "$ids${rids:+ $rids}" "" "${files[@]}" 2>/dev/null)" || { _DESIGN_VAL_OUTCOME=broken; return 1; }
    # The requirements are always shown: a part is judged against them.
    local _allr=""; [[ -n "$rf" && -s "$rf" ]] && _allr="$(jq -r "$ZB_REQUIREMENT_JQ"'[.records[]? | select(rq_listed) | .id] | join(" ")' "$rf" 2>/dev/null)"
    # Records draws them (ADR-067 §2): this text only says whether there are any.
    reqv="$_allr"; desv="$ids"
    local _DESIGN_RECF="$rec"
    _DVAL_REQS="$rids" _DVAL_PARTS="$pids" _DVAL_GONE="$gone" _DVAL_QS="$qs" _DVAL_SHOWN="$shown" _DVAL_ISSUE="$issue" _DVAL_RF="$rf" _DVAL_REPO="${ZBUILD_REPO_ROOT:-$PWD}" _DVAL_BASE="${_DESIGN_BASE_DIR:-}" _DVAL_TIER="$tier"
    zb_quote_where issue="$issue" repo="$_DVAL_REPO" base_dir="$_DVAL_BASE"
    local framed
    # What it answers: the parts, questions and requirements it judges now.
    framed="$(stage_prompt_compose_text --check --answers "$pids $rids" "$(_dval_prompt_own)" \
        "$(_dval_prompt_judge "$reqv" "$desv" "$lims" "${_DESIGN_BASE_DIR:-}" "$issue")" \
        "- Do not suggest SPEC text, and do not rewrite the plan."$'\n'"- Answer only, in the form above.")" \
        || { _DESIGN_VAL_OUTCOME=misconfigured; return 1; }
    local -x ZBUILD_ROUTE_CALL=coverage
    zb_rec_call_take "$rec" "$msg" "$(_design_stage_json validator)" _dval_hold "$framed" "${_DVAL_TIER:-T2}" > /dev/null 2>&1 || rc=$?
    # What the kept reply raised and left unanswered (#2775).
    _DVAL_RAISED="$_ZB_REC_HOLD_RAISED" _DVAL_LEFT="$_ZB_REC_HOLD_UNSAID"
    case "$rc" in
        0) _dval_close "$rec" || { _DESIGN_VAL_OUTCOME=broken; return 1; }
           # ADR-067 §6: its good verdicts are kept; an item still unjudged after
           # the one re-ask makes the check unusable, and the next try asks for it.
           local _left="${_DVAL_LEFT:-}"
           [[ -z "$_left" ]] || { _DESIGN_VAL_OUTCOME=unusable; _DESIGN_VAL_WHY="not judged: $_left${_ZB_REC_TAKE_NOTES:+ ($_ZB_REC_TAKE_NOTES)}"; return 1; }
           # F14: what was left out is said in design's result.
           _DESIGN_VAL_NOTES="${_ZB_REC_TAKE_NOTES:-}" ;;
        4) local _rv _rr; _router_rc_classify "$_ZB_REC_TAKE_ASK_RC" _rv _rr 2>/dev/null || true
           _DESIGN_VAL_OUTCOME="$(router_reason_disposition "${_rr:-router_rc_nonzero}" 2>/dev/null)"; [[ -n "$_DESIGN_VAL_OUTCOME" ]] || _DESIGN_VAL_OUTCOME=unavailable; return 1 ;;
        2) _DESIGN_VAL_OUTCOME=unusable; _DESIGN_VAL_WHY="$_ZB_REC_TAKE_WHY"; return 1 ;;
        *) _DESIGN_VAL_OUTCOME=broken; _DESIGN_VAL_WHY="$_ZB_REC_TAKE_WHY"; return 1 ;;
    esac
    return 0
}
