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
declare -F zb_check_call_fail_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/check-hold.sh"

_DVAL_CHECKS="uncovered none not-asked untestable how contradicts duplicate new-owner status test unhandled"

# _dval_prompt_own — what the validator owns, and its reply form.
_dval_prompt_own() {
    local _px="${_DCK_ID_PREFIX:-DS}" _rf="" _DJR_QREC="" _DJR_QISSUE="" _DJR_QBEFORE="" _DJR_QCODE=""; zb_record_form_v _rf
    # Each place's form in the words the check's refusal names (ADR-077 §9).
    zb_quote_place_says_v _DJR_QREC record; zb_quote_place_says_v _DJR_QISSUE issue
    zb_quote_place_says_v _DJR_QBEFORE code-before; zb_quote_place_says_v _DJR_QCODE code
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
quote: ${_DJR_QREC}, the requirement's own words that no SPEC covers
When nothing a test could observe would show a requirement met, no SPEC can
cover it and the issue must be fixed by its owner: check: none, and ACCEPTED IF
says what the requirement must say for a test to observe it.

Every SPEC, step and decision under TO JUDGE holds when nothing is wrong with
it. Your finding about one with something wrong, one for each thing wrong,
looks like this:
${_px}CHCK: open — <the line>: <the problem>: <why> — ACCEPTED IF: <what must be true of it to be accepted>
check: <the problem>
about: <its id>
quote: ${_DJR_QREC}, words from that line

<the line> is Title (its words), Given, When, Then, And, or the step or the
decision itself. <the problem> is one of:
${_DJR_LINES_A}
${_DJR_LINES_B}
- status — only on a SPEC's Title, when its tag is not the one its facts give:
  the three facts are the finding's fields, each yes or no —
  doc: <yes or no>
  before: <yes or no>
  work: <yes or no>
  — say in its words what shows them, and quote the code: ${_DJR_QBEFORE}; or
  ${_DJR_QCODE} — a line of the code from before this change, or of the document,
  that shows the fact the tag gets wrong. The status the facts give is
  worked out from them; facts that give the SPEC's own tag cannot be used.
For untestable or how, ACCEPTED IF is what a test could observe after the When
for the same requirement. ACCEPTED IF says what must be true, in the issue's
words — never how to make it. A finding with no ACCEPTED IF cannot be used.

For every question under TO JUDGE (a finding of the plan's, its
assumption after ASSUMED:): confirm it when the issue still leaves it open —
<its id>: confirmed — <why the issue still leaves it open>
— or retire it, when the issue answers it, quoting the issue's words that
answer it under it —
<its id>: closed — answered: <how the issue answers it>
quote: ${_DJR_QISSUE}
— or when it is not needed —
<its id>: closed — not needed: <why>

A finding's quote is ${_DJR_QREC} for the requirement or part it is about, or
${_DJR_QISSUE}; for new-owner, ${_DJR_QBEFORE}; for status, as above.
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
# _DVAL_REQS and _DVAL_PARTS (the ids it must answer) and _DESIGN_RECF. Each
# requirement holds or has a finding about it; each part holds or has a finding
# about it, never both; each finding names a problem, an ACCEPTED IF and a
# quote (the take has checked it, in the places its check may name: design's
# stage file, check_quotes:; ADR-077 §9). A finding already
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
    local out _rf="$_DESIGN_RECF"
    [[ -s "$_rf" ]] || _rf=/dev/null
    # One jq (ADR-065): its ops with the questions it retires and what it leaves unjudged.
    local _qrf="" _qis=""; zb_quote_place_says_v _qrf record; zb_quote_place_says_v _qis issue
    out="$(jq "${ZB_REC_RULES_ARGS[@]}" -r --arg qrf "$_qrf" --arg qis "$_qis" --arg reqs "$_DVAL_REQS" --arg parts "$_DVAL_PARTS" --arg checks "$_DVAL_CHECKS" --arg qs "${_DVAL_QS:-}" --arg shown "${_DVAL_SHOWN:-$_DVAL_PARTS}" \
            --slurpfile f "$_rf" "$ZB_REC_JQ $_ZB_REC_HOLD_JQ"'
        # ADR-067 (#2543): the status three facts give.
        def status($f): if $f.doc == "yes" then "doc" elif $f.before == "no" then "code" elif $f.work == "yes" then "no-code" else "done" end;
        def tagof($i): ([($f[0] // {}).records[]? | select(.id == $i) | .fields.tag][0] // "");
        ($reqs | split(" ") | map(select(. != ""))) as $rq
        | ($parts | split(" ") | map(select(. != ""))) as $pt
        | ($qs | split(" ") | map(select(. != ""))) as $qq
        | ($shown | split(" ") | map(select(. != ""))) as $sh
        | ($checks | split(" ")) as $ck
        | ([($f[0] // {}).records[]? | select(rec_isfinding and ((.fields.check // "") | startswith("validator:")))]) as $mine
        | reduce .[] as $o ({ops: [], hard: [], soft: [], said: {}, about: {}, raised: [], qclose: []};
            if $o.op == "answer" then .said[$o.id] = true | .ops += [$o]
            elif $o.op == "move" and $o.to == rec_closeto and ($qq | index($o.id)) != null then
              .said[$o.id] = true | .qclose += [$o]
            # A question that still stands: its status is its state (audit A2).
            elif $o.op == "move" and $o.to == rec_standsto and ($qq | index($o.id)) != null then
              .said[$o.id] = true | .ops += [$o]
            elif $o.op == "new" and ($o | rec_isfinding) then
              ($o.fields.check // "") as $c | ($o | f_about) as $ab
              | if ($ck | index($c)) == null then .soft += ["line \($o.line): \($o.code) names no problem the check knows: check: one of \($ck | join(", "))"]
                elif ($ab | length) == 1 and ($qq | index($ab[0])) != null then .soft += ["line \($o.line): \($o.code) is about a question: a question is \(rec_standsto), or you retire it: <its id>: \(rec_standsto) — <why the issue still leaves it open>, or <its id>: \(rec_closeto) — answered: <how the issue answers it>, with quote: \($qis) on the line under it"]
                elif ($ab | length) != 1 or (($rq + $sh) | index($ab[0])) == null then .soft += ["line \($o.line): \($o.code) is about \($ab | join(", ") | if . == "" then "nothing" else . end): a finding is about one requirement or part you were shown: about: <its id>"]
                # #2467 (ADR-069 §3): untestable is for a Then or an And, duplicate for a When.
                elif $c == "untestable" and ($o.text | test("^\\s*(Then|And)\\b"; "i") | not) then .soft += ["line \($o.line): \($o.code): untestable is only for a Then or an And: start the finding with the line, Then: or And:"]
                elif $c == "duplicate" and ($o.text | test("^\\s*When\\b"; "i") | not) then .soft += ["line \($o.line): \($o.code): duplicate is only for the When: start the finding with When:"]
                elif ($o.text | test("ACCEPTED IF:"; "i") | not) then .soft += ["line \($o.line): \($o.code) says no ACCEPTED IF: say what must be true for it to be accepted"]
                elif ($o.fields.quote // "") == "" then .soft += ["line \($o.line): \($o.code) has no quote: quote: \($qrf), words from what it is about"]
                elif $c == "status" and ([$o.fields.doc, $o.fields.before, $o.fields.work] | any(. != "yes" and . != "no")) then .soft += ["line \($o.line): \($o.code) is a status finding: doc:, before: and work: are each yes or no"]
                elif $c == "status" and (status($o.fields) == tagof($ab[0])) then .soft += ["line \($o.line): \($o.code)'"'"'s facts give [\(status($o.fields))], the tag \($ab[0]) has: a status finding is only for a SPEC whose tag is wrong"]
                else (if $c == "status" then .x = " — it is [\(status($o.fields))], not [\(tagof($ab[0]))]" else .x = "" end) as $s
                  | ($s.x) as $x | $s | del(.x) | .about[$ab[0]] = true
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
        | (.ops + .qclose) as $all | ([.raised[] | del(.line)]) as $rn
        | ([$all[] | select(.op == "answer") | .id] + [$rn[] | .about] + ($qs | split(" "))) as $done
        | holdout([($all | tojson), ($rn | tojson),
            ([($reqs + " " + $parts) | split(" ")[] | select(. != "") | select(. as $i | $done | index($i) | not)] | join(" "))])' <<< "$1" 2>/dev/null)" || return 2
    _zb_rec_hold_split "$out"
    _ZB_REC_HOLD_OPS="${_ZB_REC_HOLD_X[0]:-[]}" _ZB_REC_HOLD_RAISED="${_ZB_REC_HOLD_X[1]:-[]}" _ZB_REC_HOLD_UNSAID="${_ZB_REC_HOLD_X[2]:-}"
    return 0
}

# _dval_close <records> — after the take: each open finding of the validator
# it did not raise again this try (_DVAL_RAISED), about a record it judged, is
# closed, as every stage's validator closes its own (zb_stage_validator_close);
# one kept unchecked (_DVAL_UNC) is the check's answer's to move, never closed so.
_dval_close() {
    zb_stage_validator_close "$1" design "validator:" "${_DVAL_RAISED:-[]}" "$_DVAL_PARTS $_DVAL_REQS" "${_DVAL_LEFT:-}" "${_DVAL_UNC:-}" || return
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
        # Its findings kept unchecked (ADR-068 §6): judged by the rules every check holds, though nothing else is.
        | [$d.records[]? | select(rec_isfinding and rec_live and (.fields.unchecked // "") != "" and ((.fields.check // "") | startswith("validator:"))) | .id] as $uc
        | [($pj | join(" ")), ($rj | join(" ")), ([$ps[] | .id] | join(" ")), ([$ps[] | select(rec_isfinding and (rec_held($d; "validator:") | not)) | .id] | join(" ")), ($uc | join(" "))] | join("\u001f")' "$rec" 2>/dev/null)" || { _DESIGN_VAL_OUTCOME=broken; return 1; }
    local unc=""
    IFS=$'\x1f' read -r pids rids shown qs unc <<< "$sel"
    [[ -n "$rf" && -s "$rf" ]] && files+=("$rf")
    if [[ -z "$pids" && -z "$rids" && -z "$unc" ]]; then
        return 0
    fi
    # A removed part one of its findings is about is shown, as removed (#2775).
    IFS=$'\x1f' read -r ids gone < <(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'. as $d | [.records[]? | select(.kind == "design-part" and .state != "proposed" and rec_found_by($d; "validator:")) | .id] as $g
        | [([.records[]? | select((.kind == "design-part" and (.state == "proposed" or (.id | IN($g[])))) or (rec_isfinding and .state == rec_initial and .fields.type == "question") or (rec_isfinding and rec_live and ((.fields.check // "") | startswith("validator:")))) | .id] | join(" ")), ($g | join(" "))] | join("\u001f")' "$rec" 2>/dev/null)
    # Only one it judges now is shown: one judged since it changed waits on design (#2775).
    local _g _gj=""; for _g in $gone; do [[ " $pids " == *" $_g "* ]] && _gj+=" $_g"; done; gone="${_gj# }"
    msg="$(zb_rec_message engine design "$ids${rids:+ $rids}${unc:+ $unc}" "" "${files[@]}" 2>/dev/null)" || { _DESIGN_VAL_OUTCOME=broken; return 1; }
    # The requirements are always shown: a part is judged against them.
    local _allr=""; [[ -n "$rf" && -s "$rf" ]] && _allr="$(jq -r "$ZB_REQUIREMENT_JQ"'[.records[]? | select(rq_listed) | .id] | join(" ")' "$rf" 2>/dev/null)"
    # Records draws them (ADR-067 §2): this text only says whether there are any.
    reqv="$_allr"; desv="$ids"
    local _DESIGN_RECF="$rec"
    _DVAL_REQS="$rids" _DVAL_PARTS="$pids" _DVAL_GONE="$gone" _DVAL_QS="$qs" _DVAL_SHOWN="$shown" _DVAL_ISSUE="$issue" _DVAL_RF="$rf" _DVAL_REPO="${ZBUILD_REPO_ROOT:-$PWD}" _DVAL_BASE="${_DESIGN_BASE_DIR:-}" _DVAL_TIER="$tier"
    zb_quote_where issue="$issue" repo="$_DVAL_REPO" base_dir="$_DVAL_BASE" records="$rec${rf:+ $rf}"
    local framed _own _rules _ZB_CHK_FORM
    [[ -z "$unc" ]] || { zb_quote_form_v _ZB_CHK_FORM design finding.own-check; zb_check_rules_text_v _rules; }
    _own="$(_dval_prompt_judge "$reqv" "$desv" "$lims" "${_DESIGN_BASE_DIR:-}" "$issue")"
    if [[ -n "$unc" ]]; then
        _own+=$'\n\n'"YOUR FINDINGS MARKED UNCHECKED, under Records:"$'\n'"$_rules"
    fi
    # What it answers: the parts, questions and requirements it judges now, and its findings kept unchecked.
    local -x ZBUILD_ROUTE_CALL=coverage   # before the prompt: Records shows the call its types (ADR-067 §5)
    framed="$(stage_prompt_compose_text --check --answers "$pids $rids${unc:+ $unc}" "$(_dval_prompt_own)" \
        "$_own" \
        "- Do not suggest SPEC text, and do not rewrite the plan."$'\n'"- Answer only, in the form above.")" \
        || { _DESIGN_VAL_OUTCOME=misconfigured; return 1; }
    local _h=""; zb_stage_hold_v _h design coverage || { _DESIGN_VAL_OUTCOME=misconfigured; return 1; }   # the hold its stage file names (ADR-054 §1)
    _ZB_CHK_REC="$rec" _ZB_CHK_OPEN="$unc" _ZB_CHK_STAGE_HOLD="$_h" _DVAL_UNC="$unc"
    zb_rec_call_take "$rec" "$msg" "$(_design_stage_json validator)" zb_check_split_hold "$framed" "${_DVAL_TIER:-T2}" > /dev/null 2>&1 || rc=$?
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
        # One mapping for every stage's check call (ADR-068 §6).
        *) zb_check_call_fail_v _DESIGN_VAL_OUTCOME "$rc"; _DESIGN_VAL_WHY="$_ZB_REC_TAKE_WHY"; return 1 ;;
    esac
    return 0
}
