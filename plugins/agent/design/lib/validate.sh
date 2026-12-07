#!/usr/bin/env bash
# plugins/agent/design/lib/validate.sh — design's validator: its second call,
# which judges design's records against the issue (#2369, ADR-040 §5, ADR-070
# §4, ADR-072; #2678: in the one record reply form, through the one take).
#
# It states holds on each requirement the SPECs cover, or raises a finding
# about it (uncovered; none: no test could observe it, the issue's owner's to
# fix); it notes each SPEC, step and decision it finds right, or raises a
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
    local _px="${_DCK_ID_PREFIX:-DS}"
    cat <<EOF2
You are checking whether a DESIGN, written as its records, covers what an ISSUE
asked for, part by part. Find EVERY problem — not only the first: the design is
revised once per round and fixes only what you list.

${_DJR_PARTS}

${_DJR_STATUS}

${_DJR_SEVERAL}

${_DJR_COVER}

Answer only with records, one block each, a blank line after each.

For every requirement under REQUIREMENTS: holds when the SPECs cover it all,
naming them —
<the requirement's id>: holds — covered by <the SPEC ids>
— or a finding about it:
${_px}COVR: open — <what no SPEC covers> — ACCEPTED IF: <what the SPECs must demand for it to be covered>
check: uncovered
about: <the requirement's id>
quote: <the requirement's own words that no SPEC covers>
When nothing a test could observe would show a requirement met, no SPEC can
cover it and the issue must be fixed by its owner: check: none, and ACCEPTED IF
says what the requirement must say for a test to observe it.

For every SPEC, step and decision under THE DESIGN: a note when nothing is
wrong with it —
<its id>: proposed — ok
— or, for each thing wrong with it, a finding about it:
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
- test — a step whose work is writing or changing a test: the tests are test-author's.
- unhandled — a decision that relies on an outside thing it does not say how
  it handles.
For untestable or how, ACCEPTED IF is what a test could observe after the When
for the same requirement. ACCEPTED IF says what must be true, in the issue's
words — never how to build it. A finding with no ACCEPTED IF cannot be used.

A quote is copied as it is from what it names, with no quote marks: words of
the record it is about, of the requirement, or <file> | <one line of it> for
new-owner and status. It is checked: one that is not there makes the answer
unusable.
EOF2
    printf '\n%s\nThe decisions must name each outside assumption the design makes and how it is handled; one not named, or named without how it is handled, is a finding: check: unhandled.\n' "${ZB_OUTSIDE_ASSUMPTIONS_RULE:-}"
}

# _dval_prompt_judge <issue> <requirements view> <design view> <limits> <terms> <base>
_dval_prompt_judge() {
    [[ -n "${1:-}" ]] && printf 'ISSUE — the issue itself, in the requester'"'"'s own words:\n%s\n' "$1"
    [[ -n "${2:-}" ]] && cat <<EOF2

REQUIREMENTS — the issue's requirements, as intake's records. Judge each by its
words; read the issue for what it means. An issue holds more than requirements
— context, rationale, links, history: their absence from the SPECs is no gap.
You judge the design before any code exists: a requirement about how the change
is verified (the tests fail first, the suite is green) is judged once the change
exists, and is not uncovered. A done SPEC covers its requirement: its claim is
judged against the code once the change is built.

$2
EOF2
    printf '\nTHE DESIGN — design'"'"'s records, each with its fields:\n%s\n' "${3:-(none)}"
    [[ -n "${5:-}" ]] && printf '\nTERMS — what the issue says each of these words means, and only this. Any part of the design that uses a term differently contradicts it.\n%s\n' "$5"
    [[ -n "${4:-}" ]] && printf '\nLIMITS — what the change must not do. They are not requirements: give them no answer. Any part of the design that does what a limit forbids contradicts it.\n%s\n' "$4"
    [[ -n "${6:-}" ]] && printf '\nThe code from before this change is a copy at %s — check each SPEC'"'"'s\ntag there. The repository as it is now is the current directory.\n' "$6"
    return 0
}

# _dval_hold <ops> — the validator's rules on its reply (the take's hook). Reads
# _DVAL_REQS and _DVAL_PARTS (the ids it must answer), _DESIGN_RECF, _DVAL_RF
# (intake's records), _DVAL_REPO. Each requirement holds or has a finding about
# it; each part is noted or has a finding about it, never both; each finding
# names a problem, an ACCEPTED IF and a quote that is there. A finding already
# open about the same thing for the same problem is kept, not made twice; a
# closed one is reopened.
_dval_hold() {
    local out k t q a ok
    out="$(jq -c --arg reqs "$_DVAL_REQS" --arg parts "$_DVAL_PARTS" --arg checks "$_DVAL_CHECKS" \
            --slurpfile f <(if [[ -s "$_DESIGN_RECF" ]]; then cat "$_DESIGN_RECF"; else printf 'null'; fi) '
        # ADR-072 (#2543): the status three facts give.
        def status($f): if $f.doc == "yes" then "doc" elif $f.before == "no" then "code" elif $f.work == "yes" then "no-code" else "done" end;
        def tagof($i): ([($f[0] // {}).records[]? | select(.id == $i) | .fields.tag][0] // "");
        ($reqs | split(" ") | map(select(. != ""))) as $rq
        | ($parts | split(" ") | map(select(. != ""))) as $pt
        | ($checks | split(" ")) as $ck
        | ([($f[0] // {}).records[]? | select(.kind == "finding" and ((.fields.check // "") | startswith("validator:")))]) as $mine
        | reduce .[] as $o ({ops: [], hard: [], said: {}, about: {}, quotes: [], raised: []};
            if $o.op == "answer" then .said[$o.id] = true | .ops += [$o]
            elif $o.op == "note" then .said[$o.id] = true
            elif $o.op == "new" and $o.kind == "finding" then
              ($o.fields.check // "") as $c | ($o.fields.about // []) as $ab
              | if ($ck | index($c)) == null then .hard += ["line \($o.line): \($o.code) names no problem the check knows: check: one of \($ck | join(", "))"]
                elif ($ab | length) != 1 or (($rq + $pt) | index($ab[0])) == null then .hard += ["line \($o.line): \($o.code) is about \($ab | join(", ") | if . == "" then "nothing" else . end): a finding is about one requirement or part you were shown, about: <its id>"]
                elif ($o.text | test("ACCEPTED IF:"; "i") | not) then .hard += ["line \($o.line): \($o.code) says no ACCEPTED IF: say what must be true for it to be accepted"]
                elif ($o.fields.quote // "") == "" then .hard += ["line \($o.line): \($o.code) has no quote: quote: <words from what it is about>"]
                elif $c == "status" and ([$o.fields.doc, $o.fields.before, $o.fields.work] | any(. != "yes" and . != "no")) then .hard += ["line \($o.line): \($o.code) is a status finding: doc:, before: and work: are each yes or no"]
                elif $c == "status" and (status($o.fields) == tagof($ab[0])) then .hard += ["line \($o.line): \($o.code)'"'"'s facts give [\(status($o.fields))], the tag \($ab[0]) has: a status finding is only for a SPEC whose tag is wrong"]
                else (if $c == "status" then .x = " — it is [\(status($o.fields))], not [\(tagof($ab[0]))]" else .x = "" end) as $s
                  | ($s.x) as $x | $s | del(.x) | .about[$ab[0]] = true | .quotes += [{code: $o.code, c: $c, about: $ab[0], q: $o.fields.quote}]
                  | .raised += [{about: $ab[0], check: "validator:\($c)"}]
                  | ([$mine[] | select(.fields.about[0] == $ab[0] and .fields.check == "validator:\($c)")][0]) as $r
                  | if $r == null then .ops += [$o | .text += $x | .fields = (.fields + {type: "own-check", check: "validator:\($c)", kinds: [if $c == "none" then "requirement" else "design-part" end]})]
                    elif ($r.state == "closed" or $r.state == "overturned") then .ops += [{op: "move", id: $r.id, at: $r.state, to: "open", note: {text: ($o.text + $x)}, line: $o.line}]
                    else . end end
            else .hard += ["line \($o.line): the check states holds on a requirement, notes a part it finds right, or raises a finding about one; nothing else"] end)
        | . as $s
        | .hard += [($rq + $pt)[] | select(($s.said[.] // false) and ($s.about[.] // false)) | "\(.) is answered and has a finding about it: give it one"]
        | .hard += [($rq + $pt)[] | select(($s.said[.] | not) and ($s.about[.] | not)) | "\(.) has no answer: holds or ok, or a finding about it"]' <<< "$1" 2>/dev/null)" || return 2
    _ZB_REC_HOLD_OPS="$(jq -c '.ops' <<< "$out")"
    _ZB_REC_HOLD_HARD="$(jq -r '.hard | join("\n")' <<< "$out")"
    _ZB_REC_HOLD_SOFT=""
    _DVAL_RAISED="$(jq -c '.raised' <<< "$out")"
    # Every quote is checked: one that is not there never stops the run.
    while IFS=$'\x1f' read -r k t a q; do
        [[ -n "$k" ]] || continue
        if [[ "$t" == new-owner || "$t" == status ]]; then
            judge_quote_check_v ok "$q" "" "$_DVAL_REPO" && continue
            _ZB_REC_HOLD_HARD+="${_ZB_REC_HOLD_HARD:+$'\n'}$k's quote $ok"
        else
            _dval_words_v ok "$a"
            _judge_holds "$ok" "$q" && continue
            _ZB_REC_HOLD_HARD+="${_ZB_REC_HOLD_HARD:+$'\n'}$k quotes words that are not in $a: \"${q:0:100}\" — copy them from it"
        fi
    done < <(jq -r '.quotes[] | "\(.code)\u001f\(.c)\u001f\(.about)\u001f\(.q)"' <<< "$out")
    return 0
}

# _dval_words_v <var> <id> — the words of a record the validator was shown: a
# part of design's (its words, fields and parts) or a requirement of intake's.
_dval_words_v() {
    local -n _dvw="$1"; local f="$_DESIGN_RECF"
    [[ "$2" == "${_DCK_ID_PREFIX:-DS}"* ]] || f="$_DVAL_RF"
    _dvw="$(jq -r --arg i "$2" '[.records[]? | select(.id == $i) | (([.history[]? | .text // empty] | last) // .text), (.fields | [.. | strings] | .[])] | join(" ")' "$f" 2>/dev/null)"
}

# _dval_close <records> — after the take: each open finding of the validator
# it did not raise again this try (_DVAL_RAISED) is closed, as every stage's
# validator closes its own (zb_stage_validator_close).
_dval_close() { zb_stage_validator_close "$1" design "validator:" "${_DVAL_RAISED:-[]}"; }

# _design_validate <records> <requirements> <issue> <limits> <terms> <tier> —
# the validator's call and its take. Sets _DESIGN_VAL_OUTCOME to the failed
# call's disposition (or broken, unusable) when it could not judge; else empty.
_design_validate() {
    local rec="$1" rf="$2" issue="$3" lims="$4" terms="$5" tier="$6" msg="" reqv="" desv="" ids="" rids="" pids="" rc=0
    local -a files=("$rec")
    _DESIGN_VAL_OUTCOME="" _DVAL_RAISED="[]"
    pids="$(jq -r '[.records[]? | select(.kind == "design-part" and .state == "proposed" and (.fields.type | IN("spec", "step", "decision"))) | .id] | join(" ")' "$rec" 2>/dev/null)"
    [[ -n "$rf" && -s "$rf" ]] && { rids="$(jq -r '[.records[]? | select(.kind == "requirement" and (.state == "open" or .state == "rejudge") and .fields.limit != true) | .id] | join(" ")' "$rf" 2>/dev/null)"; files+=("$rf"); }
    ids="$(jq -r '[.records[]? | select((.kind == "design-part" and .state == "proposed") or (.kind == "finding" and (.state == "open" or .state == "confirmed") and ((.fields.check // "") | startswith("validator:")))) | .id] | join(" ")' "$rec" 2>/dev/null)"
    msg="$(zb_rec_message engine design "$ids${rids:+ $rids}" "" "${files[@]}" 2>/dev/null)" || { _DESIGN_VAL_OUTCOME=broken; return 1; }
    if [[ -n "$rids" ]]; then reqv="$(zb_rec_render_prompt "$(zb_rec_message engine design "$rids" "" "$rf" 2>/dev/null)" "$rf" 2>/dev/null)"; fi
    desv="$(zb_rec_render_prompt "$(zb_rec_message engine design "$ids" "" "$rec" 2>/dev/null)" "$rec" 2>/dev/null)"
    local framed
    framed="$(stage_prompt_compose_text --fresh "$(_dval_prompt_own)" \
        "$(_dval_prompt_judge "$issue" "$reqv" "$desv" "$lims" "$terms" "${_DESIGN_BASE_DIR:-}")" \
        "- Do not suggest SPEC text, and do not rewrite the design."$'\n'"- Answer only, in the form above.")" \
        || { _DESIGN_VAL_OUTCOME=misconfigured; return 1; }
    local _DESIGN_RECF="$rec"
    _DVAL_REQS="$rids" _DVAL_PARTS="$pids" _DVAL_RF="$rf" _DVAL_REPO="${ZBUILD_REPO_ROOT:-$PWD}" _DVAL_TIER="$tier"
    local -x ZBUILD_ROUTE_CALL=coverage
    zb_rec_reply_take "$rec" "$msg" "$(_design_stage_json validator)" _dval_ask "$framed" _dval_hold > /dev/null 2>&1 || rc=$?
    case "$rc" in
        0) _dval_close "$rec" || { _DESIGN_VAL_OUTCOME=broken; return 1; } ;;
        4) local _rv _rr; _router_rc_classify "$_ZB_REC_TAKE_ASK_RC" _rv _rr 2>/dev/null || true
           _DESIGN_VAL_OUTCOME="$(router_reason_disposition "${_rr:-router_rc_nonzero}" 2>/dev/null)"; [[ -n "$_DESIGN_VAL_OUTCOME" ]] || _DESIGN_VAL_OUTCOME=unavailable; return 1 ;;
        2) _DESIGN_VAL_OUTCOME=unusable; _DESIGN_VAL_WHY="$_ZB_REC_TAKE_WHY"; return 1 ;;
        *) _DESIGN_VAL_OUTCOME=broken; _DESIGN_VAL_WHY="$_ZB_REC_TAKE_WHY"; return 1 ;;
    esac
    return 0
}

# _dval_ask <prompt> — the validator's call, its reply printed: the take's ask.
_dval_ask() { route_to_model "${_DVAL_TIER:-T2}" "$1" </dev/null; }
