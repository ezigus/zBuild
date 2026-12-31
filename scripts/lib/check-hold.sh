#!/usr/bin/env bash
# scripts/lib/check-hold.sh — a stage's check call on its own findings, the
# rules every such check holds a reply to (ADR-068 §6, ADR-077 §9): a lens's
# check, and the check calls of issue-acceptance, test-author and build on a
# finding of theirs kept unchecked.
#
# Each finding shown is answered once, by a line on its own record: confirmed
# (it can happen), overturned (it cannot, with quote: the line that shows it)
# or closed (it no longer happens). A finding kept unchecked (its quote could
# not be found) stands only when confirmed with a quote, and is dropped only by
# an overturn with one: a claim with no evidence does not stand. Every quote is
# checked by the take before this hold (scripts/lib/record-quote-hold.sh).
#
# Sourced library: inherits the caller's pipefail/errexit; do not set them here.

[[ -n "${_ZB_CHECK_HOLD_LOADED:-}" ]] && return 0
_ZB_CHECK_HOLD_LOADED=1

# zb_check_rules_text_v <var> — what the check is told of a finding kept
# unchecked, with the quote: line of the findings' types from the stage file
# (_ZB_CHK_FORM, set by zb_quote_form_v; else code:), as its refusal names it.
zb_check_rules_text_v() {
    local -n _zcr="$1"
    : "${_ZB_CHK_FORM:=quote: code: <file> | <a line of the code as it is now>}"
    _zcr="Answer once for each finding, by its id, a line on its record, then a blank line:
<the finding's id>: confirmed — <why it can happen>
<the finding's id>: overturned — <why it cannot happen>
${_ZB_CHK_FORM}
<the finding's id>: closed — <what in the change now stops it>

An overturn stands only on a quote that is a whole line of the file it names,
and not the finding's own line. A finding marked unchecked could not be checked
as it was written (its quote was not found, or it did not say what would be
accepted): confirm it only with a quote: line
under the confirmed line, holding the whole line that shows it can happen;
close it, as you overturn it, only with a quote: line under the closed line,
holding the whole line that shows it cannot happen.
A finding answered not-required: close it when no requirement and nothing the issue says asks for what it asks;
confirm it when one does, naming that requirement, or quoting the issue's words that ask for it."
}

# zb_check_call_fail_v <var> <rc> — how a check call's take that did not land
# ends its stage, one mapping for every stage (ADR-068 §6): a failed model call
# is the router's disposition (a signal: interrupted), a reply that cannot be
# used is unusable, a records write that failed is broken; an event says so.
# <var> is empty for rc 0.
zb_check_call_fail_v() {
    local -n _zcf="$1"; local _rv="" _rr=""
    _zcf=""
    case "$2" in
        0) return 0 ;;
        4) declare -F _router_rc_classify >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/router-rc-classify.sh"
           _router_rc_classify "${_ZB_REC_TAKE_ASK_RC:-1}" _rv _rr 2>/dev/null || true
           _zcf="$(router_reason_disposition "${_rr:-router_rc_nonzero}" 2>/dev/null)"; : "${_zcf:=unavailable}" ;;
        2) _zcf=unusable ;;
        *) _zcf=broken ;;
    esac
    declare -F emit_event >/dev/null 2>&1 \
        && emit_event "stage.call_failed" "stage=${ZBUILD_CURRENT_STAGE:-}" "call=${ZBUILD_ROUTE_CALL:-check}" "disposition=$_zcf" "reason=${_ZB_REC_TAKE_WHY:-rc $2}"
    return 0
}

# zb_check_hold <ops> — the take's hook for a check call. Reads _ZB_CHK_REC
# (the records file) and _ZB_CHK_OPEN (the findings shown, space-separated);
# sets _ZB_CHK_KNOCKED to how many it knocks down. A confirmed one confirmed
# again stays as it is; one judged wrong is overturned, confirmed before or not
# (audit F30).
zb_check_hold() {
    local out
    out="$(jq "${ZB_REC_RULES_ARGS[@]}" -r --arg form "${_ZB_CHK_FORM:-quote: code: <file> | <a line of the code as it is now>}" --arg open "$_ZB_CHK_OPEN" --slurpfile f "$_ZB_CHK_REC" "$ZB_REC_JQ$_ZB_REC_HOLD_JQ"'
        ($open | split(" ") | map(select(. != ""))) as $shown
        | ([$f[0].records[]? | {key: .id, value: .}] | from_entries) as $rc
        | def knock($o; $now): {op: "move", id: $o.id, to: rec_knockedto, at: $now, line: $o.line,
            note: {text: "confirmed with no line that shows it: a claim with no evidence does not stand"}};
        def unc($o): ($rc[$o.id].fields.unchecked // "") != "";
        def noq($o): ($o.note.quote // "") == "";
        # Its quote goes with the words it confirms (ADR-077 §9): on the move, or said again with them.
        def conf($o; $now): if noq($o) then .ops += [knock($o; $now)] | .knocked += 1
            else .ops += (if $now == rec_standsto then [{op: "reword", id: $o.id, at: $now, note: {text: ($rc[$o.id] | rec_words), quote: $o.note.quote}, line: $o.line}]
                  else [$o | .op = "move" | .to = rec_standsto | .at = $now | .note = {quote: $o.note.quote}] end)
                + [{op: "field", id: $o.id, field: "unchecked", value: null, line: $o.line}] end;
        def drops($o): $o.to == rec_knockedto or ($o.to == rec_closeto and unc($o));
        reduce .[] as $o ({ops: [], hard: [], seen: {}, knocked: 0};
            if $o.op == "move" and ($shown | index($o.id)) != null and ($o.to | IN(rec_standsto, rec_knockedto, rec_closeto)) then
              .seen[$o.id] = true
              | ($rc[$o.id].state // rec_initial) as $now
              | if $o.to == rec_standsto and unc($o) then conf($o; $now)
                elif $o.to == rec_standsto and $now == rec_standsto then .
                elif drops($o) and noq($o) then .hard += ["line \($o.line): \($o.id) is \($o.to) with no quote: \($form)"]
                elif drops($o) then .knocked += 1 | .ops += [$o | .at = $now | .to = rec_knockedto
                    | .note = {text: "\(.note.text // "it cannot happen") — shown by: \(.note.quote)", quote: .note.quote}]
                # Confirmed keeps the words of the finding: the reason of the check is not them (K19).
                else .ops += [$o | .at = $now | if .to == rec_standsto then .note = {} else . end] end
            # A confirmed one confirmed again reads as its words said again: it stays as it is.
            elif $o.op == "reword" and ($shown | index($o.id)) != null and ($rc[$o.id].state // "") == rec_standsto then .seen[$o.id] = true
              | if unc($o) then conf($o; rec_standsto) else . end
            else .hard += ["line \($o.line): the check answers each finding it is shown, by its id: \(rec_checkwords)"] end)
        | . as $s
        | .hard += [$shown[] | select(($s.seen[.] // false) | not) | "\(.) has no answer: \(rec_checkwords)"]
        | holdout([(.knocked | tostring)])' <<< "$1" 2>/dev/null)" || return 2
    _zb_rec_hold_split "$out"
    _ZB_CHK_KNOCKED="${_ZB_REC_HOLD_X[0]:-0}"
    return 0
}

# zb_check_split_hold <ops> — the hook for a check call that also judges its
# stage's findings kept unchecked (_ZB_CHK_OPEN): the ops on those go to
# zb_check_hold, the rest to the stage's own hold (_ZB_CHK_STAGE_HOLD), and
# their results are one. With none unchecked, the stage's hold alone: no
# process of its own (ADR-065).
zb_check_split_hold() {
    local _mine="" _rest="" _o _hd _sf _d="" _i
    [[ -n "${_ZB_CHK_OPEN// }" ]] || { "$_ZB_CHK_STAGE_HOLD" "$1"; return; }
    { IFS= read -r _mine; IFS= read -r _rest; } < <(jq -c --arg open " $_ZB_CHK_OPEN " \
        'def chk: .id as $i | $i != null and ($open | contains(" \($i) ")); map(select(chk)), map(select(chk | not))' <<< "$1" 2>/dev/null)
    [[ -n "$_mine" && -n "$_rest" ]] || return 2
    ZB_REC_DUE="" zb_check_hold "$_mine" || return 2
    _o="$_ZB_REC_HOLD_OPS" _hd="$_ZB_REC_HOLD_HARD" _sf="$_ZB_REC_HOLD_SOFT"
    # What the stage's hold is owed leaves out what the check hold answers.
    for _i in ${ZB_REC_DUE:-}; do [[ " $_ZB_CHK_OPEN " == *" ${_i#@} "* ]] || _d+=" $_i"; done
    ZB_REC_DUE="${_d# }" "$_ZB_CHK_STAGE_HOLD" "$_rest" || return 2
    if [[ "$_o" != "[]" ]]; then
        if [[ "$_ZB_REC_HOLD_OPS" == "[]" ]]; then _ZB_REC_HOLD_OPS="$_o"; else _ZB_REC_HOLD_OPS="${_o%]},${_ZB_REC_HOLD_OPS#[}"; fi
    fi
    [[ -z "$_hd" ]] || _ZB_REC_HOLD_HARD="$_hd${_ZB_REC_HOLD_HARD:+$'\n'$_ZB_REC_HOLD_HARD}"
    [[ -z "$_sf" ]] || _ZB_REC_HOLD_SOFT="$_sf${_ZB_REC_HOLD_SOFT:+$'\n'$_ZB_REC_HOLD_SOFT}"
    return 0
}
