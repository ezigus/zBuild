#!/usr/bin/env bash
# plugins/agent/review-lens/lib/check.sh — a lens's findings, checked by a
# second call that tries to knock each one down (#2552, ADR-069, ADR-067 §6).
#
# The lens judges its own findings no further than its quote: on #1700 run
# 43663836927, 10 of 15 quoted a real line but described a case that cannot
# happen. This call is shown only the findings — file, severity, message,
# trigger, quote — never the lens's reasoning, and runs as the persona the
# manifest names for `check`, not as the lens's. Since #2679 it is the lens's
# validator (ADR-077): it is shown the lens's open findings as its records and
# confirms, overturns or closes each, by a line on its record; only it closes
# a lens's findings.
#
# Sourced library: inherits the caller's pipefail/errexit; do not set them here.

[[ -n "${_ZBUILD_REVIEW_LENS_CHECK_LOADED:-}" ]] && return 0
_ZBUILD_REVIEW_LENS_CHECK_LOADED=1

# _rl_check_prompt <change> — the check's own three parts; the findings are
# under Records, marked answer this (ADR-067 §2): this text names none.
_rl_check_prompt() {
    cat <<EOF
## What you own
Your job: for each finding marked answer this under Records, try to show that it cannot happen. Read the
code each finding names, what calls it, and what feeds it its input. A finding
can happen unless you can show it cannot on a real run — its trigger never
occurs, or something already stops it. Judge only these findings: add none of
your own.

Answer once for each finding, by its id, a line on its record, then a blank line:
<the finding's id>: confirmed — <why it can happen>
<the finding's id>: overturned — <why it cannot happen>
quote: <file> | <the whole line of code that shows it cannot happen>
<the finding's id>: closed — <what in the change now stops it>

An overturn stands only on a quote that is a whole line of the file it names,
and not the finding's own line: one that is not leaves the finding standing.
A finding marked unchecked could not be checked as this lens wrote it (its quote
is not in the change, or it does not say what would be accepted): confirm it
only with a quote: line under the confirmed line, as for an overturn, holding
the whole line of code that shows it can happen; close it, as you overturn it,
only with a quote: line under the closed line, holding the whole line of code
that shows it cannot happen.

## What you judge against
THE CHANGE — the commit the branch started from and the files it changed; read
any change with git, as it says:
$1

## What you must not do
- Do not add findings, and do not change any file.
- Do not overturn a finding for how it is worded: judge whether it can happen.
EOF
}

# _rl_check_v <lens> <records> <change> <prefix> <tier> — the check of the
# lens's open findings and suspicions, unchecked ones too (audit D7) (#2552,
# ADR-069), every round (it keeps
# no answer, ADR-067 §7), through the call take: each confirmed, overturned or
# closed on its record. _RL_CHECK_RC is 130 or 10 when the call was cut short;
# _RL_CHECK_NOTE says when the check could not be used (its findings then
# stand as they are). It is shown the files in _RL_FILES (the lens's, with
# every answer other stages gave its findings, #2679) — its records file alone
# when none is set.
_rl_check_v() {
    local lens="$1" rec="$2" change="$3" px="$4" tier="${5:-T2}" open="" msg="" prompt rc=0
    _RL_CHECK_RC=0; _RL_CHECK_NOTE=""; _RL_KNOCKED=0
    local by="${by:-}"; [[ -n "$by" ]] || _rl_by_v by "$lens"
    [[ -s "$rec" ]] || return 0
    open="$(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'[.records[]? | select(rec_isfinding and .fields.type != "question" and rec_live) | .id] | join(" ")' "$rec" 2>/dev/null)"
    [[ -n "$open" ]] || return 0
    local -a fs=("${_RL_FILES[@]:-$rec}")
    msg="$(zb_rec_message engine "$by" "$open" "" "${fs[@]}" 2>/dev/null)" || msg=""
    if [[ -z "$msg" ]] || ! prompt="$(stage_prompt_compose_parts --fresh --answers "$open" "$(_rl_check_prompt "$change")")"; then
        _RL_CHECK_NOTE="the check could not be run: its prompt could not be composed"
        emit_event "review_lens.check_unusable" "lens=$lens" "reason=compose_failed"
        return 0
    fi
    stage_signal_begin _review_lens_interrupt_handler
    # ADR-054 §8: the call the manifest names `check`, as its persona.
    _RL_REC="$rec" _RL_OPEN="$open"
    ZBUILD_ROUTE_CALL=check zb_rec_call_take "$rec" "$msg" "{\"by\":\"$by\",\"prefix\":\"$px\",\"creates\":[\"finding\"],\"closes\":true}" \
        _rl_check_hold "$prompt" "${_RL_CHECK_TIER:-$tier}" > /dev/null 2>&1 || rc=$?
    stage_signal_end
    if [[ "${_rl_interrupted:-0}" == 1 ]]; then _RL_CHECK_RC=130; return 0; fi
    if [[ "$rc" == 4 && ( "$_ZB_REC_TAKE_ASK_RC" == 130 || "$_ZB_REC_TAKE_ASK_RC" == 10 ) ]]; then
        _RL_CHECK_RC="$_ZB_REC_TAKE_ASK_RC"; return 0
    fi
    if [[ "$rc" != 0 ]]; then
        _RL_CHECK_NOTE="the check could not be used (${_ZB_REC_TAKE_WHY:-rc $rc}), so every finding stands"
        emit_event "review_lens.check_unusable" "lens=$lens" "reason=${_ZB_REC_TAKE_WHY:-rc $rc}"
        return 0
    fi
    emit_event "review_lens.checked" "lens=$lens" "knocked_down=${_RL_KNOCKED:-0}"
    return 0
}
