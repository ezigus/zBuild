#!/usr/bin/env bash
# plugins/agent/intake/lib/repo-check.sh — intake's repository check: its
# third call judges each requirement against the repository as it is, at the
# commit the run's branch began from (#2614, ADR-069; audit E: moved here from
# the issue-check stage, decided with the user 2026-12-15).
#
# Its call is shown intake's requirements (on a goal run, the run's text, whole)
# and answers each: holds, or a finding of intake's about it — already-true,
# contradicts-adr or gone, its why and ACCEPTED IF in its text, a quote
# `<file> | <line>`, fix: requirement (it waits on intake, which stops the
# run). It is asked only about a requirement new
# or changed since its last status (its holds say "the repository: "), or not
# yet judged in this run: an ADR may have changed since (#2780). A
# finding whose quote is not in its file is left out with a note (F14), its
# requirement not judged. Its findings stop the run by the standard rule:
# intake's records stop it.
#
# Sourced library (by plugin.sh): no set -euo pipefail.

[[ -n "${_ZBUILD_INTAKE_REPO_LOADED:-}" ]] && return 0
_ZBUILD_INTAKE_REPO_LOADED=1
# shellcheck source=../../../../scripts/lib/merge-base.sh
declare -F zbuild_resolve_merge_base_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/merge-base.sh"
# Its finding types (_IRC_TYPES) and intake's shared views are reply.sh's.
# shellcheck source=reply.sh
source "${BASH_SOURCE[0]%/*}/reply.sh"

_IRC_SAY='{"already-true": "is already true today", "contradicts-adr": "contradicts an ADR", "gone": "is about something that no longer exists"}'

# _irc_prompt <unused> <unused> <starting commit or empty> [goal] — the call's own
# part; the records it judges are drawn under Records (ADR-067 §2).
_irc_prompt() {
    local start="the repository as it is now" what="ISSUE REQUIREMENTS — the issue's requirements: the requirement records marked answer this under Records." _rf=""
    zb_record_form_v _rf
    local _qa="" _qc="" _qq=""; zb_quote_form_v _qa intake finding.already-true; zb_quote_form_v _qc intake finding.contradicts-adr; zb_quote_form_v _qq intake finding.question
    [[ -n "$3" ]] && start="the repository at commit $3, where this run's branch began on the default branch. The branch's own commits after it are earlier work on this issue, not the repository as it is: read files as they are at that commit (git show $3:<path>, git log $3)"
    [[ "${4:-}" == goal ]] && what="ISSUE REQUIREMENTS — the run's goal, as one record marked answer this under Records: judge it whole, as one requirement."
    cat <<EOF
You are checking whether an ISSUE still makes sense against the repository as
it is.

## What you own
One judgement for every requirement in ISSUE REQUIREMENTS, by its id: does the
repository as it is still need it? Answer only with records, one block each, a
blank line after each.

A requirement still needed — the repository does not do it yet, and no ADR
forbids it — holds: its why says why it is still needed. Your finding about
one that does not hold has the code RQ, then 3 or
4 capital letters or digits, a letter first, that say what it is about, with no number:
RQCODE: open — <what is wrong> — ACCEPTED IF: <what the issue could ask instead, or: the requirement is dropped>
type: <already-true, contradicts-adr or gone>
about: <the requirement's id>
${_qa}
(a contradicts-adr finding: ${_qc})

- already-true — the repository already does what it asks.
- contradicts-adr — a live ADR decided otherwise, and the issue does not say it
  changes that decision. A requirement that would reverse a recorded decision
  contradicts it: only the person who wrote the issue may reverse it. An issue
  that names the ADR and says it amends or supersedes that statement is still
  needed: its author is the one changing the decision.
- gone — it is about code, a check, an event or a file that has been removed
  or replaced, so it cannot be built as written.
Nothing else: a requirement that does not hold is already-true, contradicts-adr
or gone. Its about: a finding is about one requirement you were shown: about: <its id>.
Never two findings about one requirement.

Your findings from earlier are shown with the requirements, with the writing
call's answers: read the answer and judge the requirement again — holds when
the answer shows it is still needed, else the same finding again.

Verify each ADR, and each § of one, that the issue cites against that ADR as it
stands. When a citation does not match it — the ADR or the section is not
there, or it says something else — write a question for the
person reviewing, its code made as above:
RQCODE: open — <what the issue cites>; <what the ADR holds instead>; ASSUMED: <the reading you act on>
type: question
${_qq}
A question goes to the person reviewing and does not stop the run: judge each
requirement as above all the same. In all: the repository check judges each
requirement it is shown, and asks a question about an ADR the issue cites that
does not match; nothing else.

${_rf}

## What you judge against
ISSUE — what was asked for, in the requester's own words: its text records under Records.
$what
THE REPOSITORY — $start. Read it yourself: its code, its tests, its ADRs
(docs/adr/, each stating what holds today), and its history (git log). Read the ADRs the issue cites, and the
ones about the code it names. An issue written long ago may name files or
behaviour that later changes removed: look for them, and when they are gone,
find out with git log what removed or replaced them.

A holds needs no quote. A finding whose quote is not found is kept, marked
unchecked, and its requirement is not judged until it is.

## What you must not do
- Do not change any file: you read only.
- Do not judge whether the issue is a good idea: only whether it still holds
  against the repository as it is.
- Do not raise a finding about a requirement without a quote that shows it.
- Answer only, in the form above.
EOF
}

# _irc_hold <ops> — the repository check's rules on its reply (the take's
# hook). Reads _IRC_REC (intake's records), _IRC_SHOWN (the ids shown),
# _IRC_REPO and _IRC_TEXTS (the issue's texts). A question about an ADR the
# issue cites (#2780) is held as intake's questions are: the issue's own words
# quoted (its text, not the labelled view), an ASSUMED:; else asked again
# (soft), then left out. Its words start "the repository: ", as its holds do:
# only its own questions are the same claim, or closed when not raised again. Each shown is answered holds or is the one record a finding is
# about, never both; a finding is of its types, about one shown, with a quote
# (the take checks it is there, ADR-077 §9), else left out with a note and its
# requirement not judged (F14; [2] names them). [0]: what it said.
_irc_hold() {
    local out l k ab q left=""
    local src=/dev/null; [[ -s "$_IRC_REC" ]] && src="$_IRC_REC"
    local _qq="" _qf=""; zb_quote_form_v _qq intake finding.question
    out="$(jq "${ZB_REC_RULES_ARGS[@]}" -r --arg reqs "$_IRC_SHOWN" --arg qq "$_qq" --slurpfile f "$src" --slurpfile tf "${_IRC_TEXTS:-/dev/null}" "$ZB_REC_JQ$ZB_ISSUE_TEXT_JQ$_ZB_REC_HOLD_JQ"'
        ($reqs | split(" ") | map(select(. != ""))) as $shown
        | '"$_IRC_SAY"' as $say
        | ([$f[0].records[]? | select(rec_isfinding and ((.fields.type // "") | IN('"$_IRC_TYPES"')))]) as $mine
        | ([$f[0].records[]? | select(rec_isfinding and (.fields.type // "") == "question" and (rec_words | startswith("the repository: ")))]) as $mq
        | ([$tf[0].records[]? | objects | select(it_current)]) as $tx
        | reduce .[] as $o ({ops: [], hard: [], held: {}, about: {}, quotes: [], claims: [], qs: [], qsoft: [], qclaims: []};
            if $o.op == "answer" and $o.state == "holds" and ($shown | index($o.id)) != null then
              .held[$o.id] = true | .ops += [$o | .text = "the repository: \(.text)"]
            elif $o.op == "new" and ($o.fields.type // "") == "question" then
              if ($o.fields.quote // "") == "" then .qsoft += ["line \($o.line): \($o.code) is a question: \($qq)"]
              elif ($o.text | test("ASSUMED:"; "i") | not) then .qsoft += ["line \($o.line): \($o.code) is a question and has no ASSUMED: say what the ADR holds instead, then ASSUMED: <the reading you act on>"]
              else ($o | .text = "the repository: \(.text)" | .fields = (.fields + {type: "question", fix: "issue-text", about: ($tx | it_about($o.fields.quote))})) as $n
                | .qclaims += [$n | f_claim] | .qs += [$n | rec_raise($mq)] end
            elif $o.op == "new" then
              ($o.fields.type // "") as $t | ($o | f_about) as $ab
              | if $t == "" then .hard += ["line \($o.line): \($o.code) is of type none: a requirement that does not hold is already-true, contradicts-adr or gone"]
                elif ($ab | length) != 1 or ($shown | index($ab[0])) == null then .hard += ["line \($o.line): \($o.code) is about \($ab | join(", ") | if . == "" then "nothing" else . end): a finding is about one requirement you were shown: about: <its id>"]
                else .about[$ab[0]] = (.about[$ab[0]] // 0) + 1
                  | .quotes += [{line: $o.line, code: $o.code, type: $t, about: $ab[0], q: ($o.fields.quote // "")}]
                  # Its text names the requirement and what is wrong, for any
                  # reader; the same claim stands, a closed one is raised anew,
                  # one overturned never again under its id (audit A2).
                  | ($o | .fields.fix = "requirement" | .text = "\($ab[0]) \($say[$t]): \($o.text)") as $n
                  | .claims += [$n | f_claim]
                  | .ops += [$n | rec_raise($mine) | . + {line: $o.line}] end
            else .hard += ["line \($o.line): the repository check judges each requirement it is shown, and asks a question about an ADR the issue cites that does not match; nothing else"] end)
        | . as $st
        | .hard += [$shown[] | select(($st.held[.] // false) and (($st.about[.] // 0) > 0)) | "\(.) is answered holds and has a finding about it: one that does not hold gets no line of its own: a finding of yours about it is its answer"]
        | .hard += [$shown[] | select(($st.held[.] | not) and (($st.about[.] // 0) == 0)) | "\(.) has no answer: it gets your status by its id when it holds"]
        | .hard += [$shown[] | select(($st.about[.] // 0) > 1) | "\(.) has more than one finding about it: never two findings about one requirement"]
        | .soft = .qsoft
        | holdout([({held: (.held | keys), claims, qclaims, qbad: ((.qsoft | length) > 0)} | tojson),
            ([.quotes[] | "\(.line)\u001f\(.code)\u001f\(.type)\u001f\(.about)\u001f\(.q | gsub("[\n\u001f]"; " "))"] | join("\n")),
            (.qs | tojson)])' <<< "$1" 2>/dev/null)" || return 2
    _zb_rec_hold_split "$out"
    local said="${_ZB_REC_HOLD_X[0]:-}" qs="${_ZB_REC_HOLD_X[2]:-[]}"
    # The questions join the ops, in the shell. The take has checked every quote (ADR-077 §9).
    if [[ "$qs" == "[]" ]]; then :
    elif [[ "$_ZB_REC_HOLD_OPS" == "[]" ]]; then _ZB_REC_HOLD_OPS="$qs"; else _ZB_REC_HOLD_OPS="${_ZB_REC_HOLD_OPS%]},${qs#[}"; fi
    local t
    while IFS=$'\x1f' read -r l k t ab q; do
        [[ -n "$k" && -z "$q" ]] || continue
        zb_quote_form_v _qf intake "finding.$t"
        zb_rec_hold_leave "$l" "line $l: $k has no quote: $_qf — left out: $ab is not judged"
        left+="${left:+ }$ab"
    done <<< "${_ZB_REC_HOLD_X[1]:-}"
    zb_rec_hold_leave_apply
    # A claim left out is not said: the close keeps an earlier one about it.
    [[ -z "$left" ]] || said="$(jq -c --arg l " $left " '.claims |= map(select(. as $c | $l | contains(" \($c[1]) ") | not))' <<< "$said")"
    _ZB_REC_HOLD_X[0]="$said"; _ZB_REC_HOLD_X[2]="$left"
    return 0
}

# _irc_rules_v <var> — what the check is told of its findings kept unchecked,
# with their quote: line from the stage file (zb_check_rules_text_v).
_irc_rules_v() {
    local -n _irv="$1"; local _ZB_CHK_FORM _r=""
    zb_quote_form_v _ZB_CHK_FORM intake finding.already-true; zb_check_rules_text_v _r
    _irv="YOUR FINDINGS MARKED UNCHECKED, under Records:"$'\n'"$_r"
}

# _irc_close <file> <said> <listed> — after its take: each live finding of its
# about a requirement it said holds, or one no longer listed, or a claim about
# a requirement it raised again otherwise, is closed; so is each live question
# of its own (#2780) it did not raise again, unless it refused one this call
# (one it could not read may be that one). One kept unchecked (_IRC_UNC) is its
# check's to move, never closed so. Rc of the write.
_irc_close() {
    local ops
    ops="$(jq "${ZB_REC_RULES_ARGS[@]}" -c --argjson said "$2" --arg listed " $3 " --arg unc " ${_IRC_UNC:-} " "$ZB_REC_JQ"'
        [.records[]? | select(rec_isfinding and rec_live and ((.fields.type // "") | IN('"$_IRC_TYPES"')))
            | .id as $i | select($unc | contains(" \($i) ") | not)
            | (.fields.about // "") as $a | f_claim as $k
            | select(($said.held | index($a)) != null or ($listed | contains(" \($a) ") | not)
                or (any($said.claims[]; .[1] == $a) and ($said.claims | index([$k]) | not)))
            | {op: "move", id, to: rec_closeto, at: .state}]
        + [.records[]? | select(($said.qbad // false | not) and rec_isfinding and rec_live and (.fields.type // "") == "question" and (rec_words | startswith("the repository: ")))
            | select(f_claim as $k | ($said.qclaims // []) | index([$k]) | not)
            | {op: "move", id, to: rec_closeto, at: .state, note: {text: "not needed: the repository check no longer finds this citation wrong"}}]' "$1" 2>/dev/null)" || return 3
    [[ "$ops" == "[]" ]] || zb_rec_apply "$1" intake "$ops" > /dev/null
}

# _intake_repo_check <file> <texts> — the repository check on intake's records
# <file> (on a goal run, the run's text in <texts>, hydrate's records). Sets
# _INTAKE_REPO_OUTCOME (pass, fail, or why it could not judge), _INTAKE_REPO_REASON,
# _INTAKE_REPO_BODY (the report) and _INTAKE_REPO_NOTES (what its take left
# out, one a line: a question it refused, never dropped in silence, #2780). Rc 0 when it judged; 1 when it could not.
_intake_repo_check() {
    local file="$1" texts="${2:-}" o ids="" owed="" fo="" closes="[]" live=0 goal="" msg base="" head root
    _INTAKE_REPO_OUTCOME="" _INTAKE_REPO_REASON="" _INTAKE_REPO_BODY="" _INTAKE_REPO_NOTES=""
    local -a tf=(--argjson tf '[{}]') mf=(--argjson mf '[{}]')
    [[ -n "$texts" && -s "$texts" ]] && tf=(--slurpfile tf "$texts")
    [[ -s "$file" ]] && mf=(--slurpfile mf "$file")
    # One jq (ADR-065): what it judges, those owed a status, the closes of
    # findings about one no longer listed, and how many stay live.
    o="$(jq "${ZB_REC_RULES_ARGS[@]}" -rn --arg run "${ZBUILD_RUN_ID:-}" "${tf[@]}" "${mf[@]}" "$ZB_REC_JQ$ZB_REQUIREMENT_JQ$ZB_ISSUE_TEXT_JQ"'
        ([$tf[0].records[]? | select(it_current)]) as $tx
        | (any($tx[]; .fields.form == "goal")) as $goal
        | (if $goal then $tx else [$mf[0].records[]? | select(rq_open)] end) as $on
        | [$on[].id] as $ids
        | [$mf[0].answers[]? | select(.state == "holds" and (.text | startswith("the repository: ")) and (.run // "") == $run)] as $h
        | [$mf[0].records[]? | select(rec_isfinding and rec_live and ((.fields.type // "") | IN('"$_IRC_TYPES"')))] as $fs
        # Its findings kept unchecked (ADR-068 §6) are judged by the rules every
        # check holds; their requirement waits on that, not owed a status.
        | [$fs[] | select((.fields.unchecked // "") != "")] as $uc
        | [$on[] | . as $r | select(any($h[]; .id == $r.id and .after == ($r | rec_lastmove)) | not)
            | select(any($uc[]; (.fields.about // "") == $r.id) | not) | .id] as $owed
        | [$fs[] | select((.fields.about // "") as $a | $ids | index($a) | not) | {op: "move", id, to: rec_closeto, at: .state}] as $cl
        # Its open findings about those it judges, shown with their answers (ADR-068 §4).
        | [$fs[] | select((.fields.about // "") as $a | $owed | index($a)) | .id] as $fo
        | [($goal | tostring), ($ids | join(" ")), ($owed | join(" ")), ($cl | tojson), (($fs | length) - ($cl | length) | tostring), ($fo | join(" ")),
           ([$uc[] | .id as $i | select(any($cl[]; .id == $i) | not) | $i] | join(" "))]
        | join("\u001e")' 2>/dev/null)" || { _INTAKE_REPO_OUTCOME=broken _INTAKE_REPO_REASON="its own records could not be read"; return 1; }
    local unc=""
    IFS=$'\x1e' read -r goal ids owed closes live fo unc <<< "$o"
    # An issue's texts with no list written: broken. No texts: nothing to judge.
    if [[ "$goal" != true && ! -s "$file" && -s "$texts" ]]; then
        _INTAKE_REPO_OUTCOME=broken _INTAKE_REPO_REASON="the issue's requirements were not written — the issue was not checked against the repository"
        return 1
    fi
    if [[ "$closes" != "[]" ]] && ! zb_rec_apply "$file" intake "$closes" > /dev/null 2>&1; then
        _INTAKE_REPO_OUTCOME=broken _INTAKE_REPO_REASON="the records could not be written"; return 1
    fi
    if [[ -n "${owed// }${unc// }" ]]; then
        root="${ZBUILD_REPO_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
        zbuild_resolve_merge_base_v base "$root"
        head="$(git -C "$root" rev-parse HEAD 2>/dev/null || true)"
        [[ "$base" == "$head" ]] && base=""
        local -a files=("$file"); [[ "$goal" == true ]] && files=("$texts")
        [[ -s "$file" && "$goal" == true ]] && files=("$file" "$texts")
        msg="$(zb_rec_message engine intake "$owed${fo:+ $fo}${unc:+ $unc}" "" "${files[@]}" 2>/dev/null)" \
            || { _INTAKE_REPO_OUTCOME=broken _INTAKE_REPO_REASON="the records judged could not be read"; return 1; }
        # It answers the records it judges: drawn in full under Records, and
        # marked (ADR-067 §2 §4).
        local framed rc=0 tier=T2
        [[ "$goal" == true ]] && goal=goal || goal=""
        # Its own tier and limits (the stage file's tiers: and limits:), in its
        # prompt's budget line too.
        local -x ZBUILD_ROUTE_CALL=repo
        local _own _rules _ZB_CHK_FORM
        [[ -z "$unc" ]] || { _irc_rules_v _rules; }
        _own="$(_irc_prompt "" "" "$base" "$goal")${_rules:+$'\n\n'$_rules}"
        framed="$(stage_prompt_compose_parts --check --answers "$owed${fo:+ $fo}${unc:+ $unc}" "$_own")" \
            || { _INTAKE_REPO_OUTCOME=misconfigured _INTAKE_REPO_REASON="the prompt could not be composed from the engine's blocks"; return 1; }
        _ireq_tier_v tier
        # ADR-069: a quote is checked in the commit the branch began from, the
        # repository judged, not in the branch's own earlier work.
        local bdir=""; [[ -n "$base" ]] && { judge_base_dir_v bdir "$root" 2>/dev/null || bdir=""; }
        _IRC_REC="$file" _IRC_SHOWN="$owed" _IRC_REPO="${bdir:-$root}" _IRC_TEXTS="$texts"; _ZB_REC_HOLD_X=(); zb_quote_where repo="${bdir:-$root}"
        local _h=""; zb_stage_hold_v _h intake repo || { _INTAKE_REPO_OUTCOME=misconfigured _INTAKE_REPO_REASON="this stage's file names no hold for the repository check"; return 1; }   # the hold its stage file names (ADR-054 §1)
        _ZB_CHK_REC="$file" _ZB_CHK_OPEN="$unc" _ZB_CHK_STAGE_HOLD="$_h" _ZB_CHK_KNOCKED=0 _IRC_UNC="$unc"
        zb_rec_call_take "$file" "$msg" "{\"by\":\"intake\",\"prefix\":\"${_IREQ_PX:-RQ}\",\"creates\":[\"finding\"],\"closes\":true}" \
            zb_check_split_hold "$framed" "$tier" > /dev/null 2>&1 || rc=$?
        case "$rc" in
            0) ;;
            # One mapping for every stage's check call (ADR-068 §6); its reason in intake's words.
            *)  zb_check_call_fail_v _INTAKE_REPO_OUTCOME "$rc"
                case "$rc" in
                    4) _INTAKE_REPO_REASON="the model call failed (rc=$_ZB_REC_TAKE_ASK_RC)" ;;
                    2) _INTAKE_REPO_REASON="the answer could not be used, even when asked again: ${_ZB_REC_TAKE_WHY#unusable: }" ;;
                    *) _INTAKE_REPO_REASON="the records could not be written: ${_ZB_REC_TAKE_WHY:-the records write failed}" ;;
                esac
                return 1 ;;
        esac
        local said="${_ZB_REC_HOLD_X[0]:-}" left="${_ZB_REC_HOLD_X[2]:-}"
        _INTAKE_REPO_NOTES="${_ZB_REC_TAKE_NOTES%$'\n'}"
        [[ -n "$said" ]] || said='{"held":[],"claims":[]}'
        _irc_close "$file" "$said" "$ids" || { _INTAKE_REPO_OUTCOME=broken _INTAKE_REPO_REASON="its findings could not be closed"; return 1; }
        # A finding left out (F14): its requirement is not judged, so this try
        # cannot pass; the rest of the answer is kept.
        if [[ -n "$left" ]]; then
            _INTAKE_REPO_OUTCOME=unusable _INTAKE_REPO_REASON="not judged: $left — ${_ZB_REC_TAKE_NOTES//$'\n'/; }"
            return 1
        fi
        # A finding kept unchecked that its check overturned leaves its requirement unjudged: the next check judges it.
        if [[ -n "$unc" && "${_ZB_CHK_KNOCKED:-0}" != 0 ]]; then
            _INTAKE_REPO_OUTCOME=unusable _INTAKE_REPO_REASON="not judged: a finding kept unchecked did not stand, so its requirement is judged again"
            return 1
        fi
        live=1
    fi
    (( live > 0 )) || { _INTAKE_REPO_OUTCOME=pass; return 0; }
    _irc_finish "$file" "$texts"
}

# _irc_finish <file> <texts> — the outcome and report from its live findings.
_irc_finish() {
    local o n=0 total=0 names=""
    local -a tf=(--argjson tf '[{}]')
    [[ -n "$2" && -s "$2" ]] && tf=(--slurpfile tf "$2")
    o="$(jq "${ZB_REC_RULES_ARGS[@]}" -j "${tf[@]}" "$ZB_REC_JQ$ZB_REQUIREMENT_JQ"'
        '"$_IRC_SAY"' as $w
        | ([.records[]?, $tf[0].records[]? | objects | select(.id != null) | {key: .id, value: rec_words}] | from_entries) as $words
        | ([.records[]? | select(rq_open)] | length) as $total
        | [.records[]? | select(rec_isfinding and rec_live and ((.fields.type // "") | IN('"$_IRC_TYPES"'))) | (.fields.about // "") as $a
            | (rec_words | ltrimstr($a + " ")) as $t
            | {line: "- \($a) (\($words[$a] // "")) \($t) — \(rec_quote)", name: "\($a) \($w[.fields.type])"}] as $p
        # One kept unchecked (its quote not found, ADR-077 §9) is not judged.
        | ([.records[]? | select(rec_isfinding and rec_live and (.fields.unchecked // "") != "" and ((.fields.type // "") | IN('"$_IRC_TYPES"'))) | .fields.about // .id] | unique | join(" ")) as $unc
        | [($total | if . == 0 then 1 else . end), ($p | length), ([$p[].name] | join(", ")), $unc, ([$p[].line] | join("\n"))]
        | map(tostring | gsub("\u001e"; " ")) | join("\u001e")' "$1" 2>/dev/null)" || { _INTAKE_REPO_OUTCOME=broken _INTAKE_REPO_REASON="its own records could not be read"; return 1; }
    local unc
    IFS=$'\x1e' read -r -d '' total n names unc _INTAKE_REPO_BODY <<< "$o" || true
    _INTAKE_REPO_BODY="${_INTAKE_REPO_BODY%$'\n'}"
    # A finding kept unchecked: its requirement is not judged, so this try
    # cannot pass or stop the run; the check judges it again (never a stop on a guess).
    if [[ -n "$unc" ]]; then
        _INTAKE_REPO_OUTCOME=unusable _INTAKE_REPO_REASON="not judged: $unc — ${_INTAKE_REPO_NOTES//$'\n'/; }"
        return 1
    fi
    if (( n == 0 )); then _INTAKE_REPO_OUTCOME=pass; return 0; fi
    _INTAKE_REPO_OUTCOME=fail
    _INTAKE_REPO_REASON="the issue needs rewriting: $n of $total requirement(s) no longer hold against the repository as it is — $names; each finding says what the issue could ask instead"
    return 0
}
