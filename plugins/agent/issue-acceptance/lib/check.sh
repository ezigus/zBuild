#!/usr/bin/env bash
# plugins/agent/issue-acceptance/lib/check.sh — issue-acceptance's check call
# (ADR-069 §7): a finding of its own kept unchecked (its quote could not be
# found, ADR-077 §9), or one another stage answered not-required (ADR-068 §4), is
# judged by a second call, as a lens's are, with the rules every check holds
# (scripts/lib/check-hold.sh). It runs only when one is.
#
# Sourced library: inherits the caller's pipefail/errexit; do not set them here.

[[ -n "${_IA_CHECK_LOADED:-}" ]] && return 0
_IA_CHECK_LOADED=1
# shellcheck source=../../../../scripts/lib/check-hold.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/check-hold.sh"
declare -F zb_trace_rule_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/trace.sh"
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/outside-assumptions.sh"

# The rules the check judges a finding by, written once: the main call and its
# check are both given this text (ADR-067 §7). No blank line inside.
IFS= read -r -d '' _IA_JUDGED <<'EOF2' || true
### The rules each record is judged by
A finding stands when it holds for the change as it is: the code it names falls short of the issue as the finding says, or does what no requirement asks.
Code that words of the issue could be read as asking for is not unasked: those words are a question.
A finding is judged against the code it names and the issue's own words.
A requirement is judged against the issue's own words, not the SPECs: a SPEC that narrowed a requirement does not make the narrowed version enough. A requirement met only partly — a subset of the cases, a weaker condition, some of the files — is unmet.
A requirement is met only when the behaviour it asks for runs when the program runs: code that nothing calls, or a new file nothing uses, does not meet it.
A requirement with a test the change puts off ("to be tested later"), or with behaviour the change makes optional (off by default, or skipped when a value is missing), is unmet unless the issue asks for it that way.
An issue contains more than requirements — context, rationale, links, history: those are not requirements. A requirement is judged in full, including what its tests must catch (for example "putting the old code back turns the test red"): if the change were broken and its tests would not catch it, it is unmet.
A requirement whose change rests on an outside assumption it does not handle is unmet.
A requirement that cannot be told met is unmet, and so is one a failing test bears on that cannot be traced to the change within a few reads.
EOF2

# _ia_rules_v <var> — the section: the rules above, the outside-assumption rule
# and the shared trace rule, no blank line inside.
_ia_rules_v() {
    local -n _ijv="$1"; local _t=""
    zb_trace_rule_v _t "one of the issue's requirements" "the issue's text"
    _ijv="${_IA_JUDGED}${ZB_OUTSIDE_ASSUMPTIONS_RULE}"$'\n'"${_t}"$'\n'
}

# _ia_check_prompt <change> — the check's own three parts; the findings are
# under Records, marked answer this (ADR-067 §2).
_ia_check_prompt() {
    local _IA_CHK_RULES="" _ij=""; zb_check_rules_text_v _IA_CHK_RULES; _ia_rules_v _ij
    cat <<PROMPT
## What you own
Your job: for each finding marked answer this under Records, judge whether it
stands, by the rules below. Judge only these findings: add none of your own.

${_ij}
${_IA_CHK_RULES}

## What you judge against
THE CHANGE — the commit the branch started from and the files it changed; read
any change with git, as it says:
$1

## What you must not do
- Do not add findings, and do not change any file.
PROMPT
}

# _ia_nr_any <records> <file…> — whether a file besides its own holds a
# not-required answer: read in this shell, no process (ADR-065).
_ia_nr_any() {
    local rec="$1" _f body; shift
    for _f in "$@"; do
        [[ "$_f" != "$rec" && -s "$_f" ]] || continue
        body=""; IFS= read -r -d '' body < "$_f" || true
        [[ "$body" == *'"not-required"'* ]] && return 0
    done
    return 1
}

# _ia_judged_v <var> <only-not-required: 0|1> <file…> — its live findings its check
# judges: each holding a current not-required answer (given since its raiser last
# moved it: the view's statuses), and, unless only those, each kept unchecked.
_ia_judged_v() {
    local -n _ijv="$1"; local _nro="$2"; shift 2
    _ijv=""
    _zb_rec_view_run 'def viewtail: [.[] | select(.by == "issue-acceptance" and rec_isfinding and rec_live
        and ((($nro == "0") and (.fields.unchecked // "") != "") or any(.statuses[]; .state == "not-required"))) | .id] | join(" ");' \
        --arg nro "$_nro" -- "$@" 2>/dev/null || return 1
    _ijv="$_ZB_REC_VIEW_OUT"
}

# _ia_nr_ids_v <var> <records> <file…> — its live findings holding a current
# not-required answer; none, with no process, when no other file holds one.
# 1 when the records cannot be read (_ZB_REC_ERR says why): never taken for none.
_ia_nr_ids_v() {
    local -n _inv="$1"; _inv=""
    _ia_nr_any "${@:2}" || return 0
    _ia_judged_v _inv 1 "${@:3}"
}

# _ia_check <records> <tier> <change> <not-required ids> [file…] — the check of
# its findings kept unchecked or answered not-required (<ids>: _ia_nr_ids_v's),
# through the call take, shown the files (<file…>: the ones the stage reads, its
# own among them; its own alone when none). No process runs unless its file holds
# an unchecked one or <ids> names one (ADR-065). _IA_CHECK_NOTE says when the
# check could not be used: its findings then stand, and fail the stage;
# _IA_CHECK_DISP, when it could not run (records it cannot read: broken).
_ia_check() {
    local rec="$1" tier="$2" change="$3" nr="$4" body="" open="" msg="" prompt rc=0 notes="${_ZB_REC_TAKE_NOTES:-}"
    _IA_CHECK_NOTE="" _IA_CHECK_DISP=""
    [[ -s "$rec" ]] || return 0
    local -a fs=("${@:5}"); (( ${#fs[@]} )) || fs=("$rec")
    IFS= read -r -d '' body < "$rec" || true
    [[ "$body" == *'"unchecked"'* || -n "${nr// }" ]] || return 0
    if ! _ia_judged_v open 0 "${fs[@]}"; then
        _IA_CHECK_DISP=broken _ZB_REC_TAKE_WHY="the records could not be read: ${_ZB_REC_ERR:-the records view failed}"
        return 0
    fi
    [[ -n "$open" ]] || return 0
    # The quote: line its rules show and hold, its types' (ADR-077 §9).
    local _qa="" _qb=""; zb_quote_form_v _qa issue-acceptance finding.unmet; zb_quote_form_v _qb issue-acceptance finding.question
    _ZB_CHK_FORM="$_qa; or ${_qb#quote: }"
    msg="$(zb_rec_message engine issue-acceptance "$open" "" "${fs[@]}" 2>/dev/null)" || msg=""
    # ADR-054 §8: the call the stage file names check, as its persona; set
    # before the prompt, whose Records shows the call its types (ADR-067 §5).
    local -x ZBUILD_ROUTE_CALL=check
    if [[ -z "$msg" ]] || ! prompt="$(stage_prompt_compose_parts --fresh --answers "$open" "$(_ia_check_prompt "$change")")"; then
        _IA_CHECK_NOTE="the check could not be run: its prompt could not be composed"; return 0
    fi
    local _h=""; zb_stage_hold_v _h issue-acceptance check || { _IA_CHECK_NOTE="the check could not be run: this stage's file names no hold"; return 0; }   # the hold its stage file names (ADR-054 §1)
    _ZB_CHK_REC="$rec" _ZB_CHK_OPEN="$open" zb_rec_call_take "$rec" "$msg" \
        "{\"by\":\"issue-acceptance\",\"prefix\":\"${_IA_PREFIX:-IA}\",\"creates\":[\"finding\"],\"closes\":true}" \
        "$_h" "$prompt" "$tier" > /dev/null 2>&1 || rc=$?
    # The notes the stage reports are its main call's.
    _ZB_REC_TAKE_NOTES="$notes"
    zb_check_call_fail_v _IA_CHECK_DISP "$rc"
    return 0
}
