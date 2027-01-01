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
# shellcheck source=../../../../scripts/lib/check-hold.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/check-hold.sh"

# The rules the check judges a lens's finding by, written once: the lens and
# its check are both given this text (ADR-067 §7). No blank line inside.
IFS= read -r -d '' _RL_JUDGED <<'EOF2' || true
### The rules each record is judged by
A finding can happen unless it is shown that it cannot on a real run: its trigger never occurs, or something already stops it.
A finding is judged on whether it can happen, never on how it is worded.
EOF2

# _rl_check_prompt <change> — the check's own three parts; the findings are
# under Records, marked answer this (ADR-067 §2): this text names none.
_rl_check_prompt() {
    local _RL_CHK_RULES=""; zb_check_rules_text_v _RL_CHK_RULES
    cat <<EOF
## What you own
Your job: for each finding marked answer this under Records, try to show that it cannot happen. Read the
code each finding names, what calls it, and what feeds it its input, and judge
it by the rules below. Judge only these findings: add none of your own.

${_RL_JUDGED}

${_RL_CHK_RULES}

## What you judge against
THE CHANGE — the commit the branch started from and the files it changed; read
any change with git, as it says:
$1

## What you must not do
- Do not add findings, and do not change any file.
EOF
}

# _rl_check_v <lens> <records> <change> <prefix> <tier> — the check of the
# lens's open findings and suspicions, unchecked ones too (audit D7), and its questions kept unchecked (#2552,
# ADR-069), every round (it keeps
# no answer, ADR-067 §7), through the call take: each confirmed, overturned or
# closed on its record. _RL_CHECK_RC is 130 or 10 when the call was cut short;
# _RL_CHECK_DISP is how a check call that did not land ends the lens, as every
# stage's (zb_check_call_fail_v, ADR-068 §6); _RL_CHECK_NOTE says when its
# prompt could not be composed (its findings then stand as they are). It is shown the files in _RL_FILES (the lens's, with
# every answer other stages gave its findings, #2679) — its records file alone
# when none is set.
_rl_check_v() {
    local lens="$1" rec="$2" change="$3" px="$4" tier="${5:-T2}" open="" msg="" prompt rc=0
    _RL_CHECK_RC=0; _RL_CHECK_NOTE=""; _RL_CHECK_DISP=""; _RL_KNOCKED=0
    local by="${by:-}"; [[ -n "$by" ]] || _rl_by_v by "$lens"
    [[ -s "$rec" ]] || return 0
    open="$(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'[.records[]? | select(rec_isfinding and rec_live and (.fields.type != "question" or (.fields.unchecked // "") != "")) | .id] | join(" ")' "$rec" 2>/dev/null)"
    [[ -n "$open" ]] || return 0
    local -a fs=("${_RL_FILES[@]:-$rec}")
    # The quote: line its rules show and hold, its types' (ADR-077 §9); a question kept unchecked is judged too (ADR-068 §6).
    local _qf="" _qq=""; zb_quote_form_v _qf "$by" finding.finding; zb_quote_form_v _qq "$by" finding.question
    _ZB_CHK_FORM="$_qf; or ${_qq#quote: }"
    msg="$(zb_rec_message engine "$by" "$open" "" "${fs[@]}" 2>/dev/null)" || msg=""
    # ADR-054 §8: the call the manifest names `check`, as its persona; set
    # before the prompt, whose Records shows the call its types (ADR-067 §5).
    local -x ZBUILD_ROUTE_CALL=check
    if [[ -z "$msg" ]] || ! prompt="$(stage_prompt_compose_parts --fresh --answers "$open" "$(_rl_check_prompt "$change")")"; then
        _RL_CHECK_NOTE="the check could not be run: its prompt could not be composed"
        emit_event "review_lens.check_unusable" "lens=$lens" "reason=compose_failed"
        return 0
    fi
    local _h=""; zb_stage_hold_v _h "$by" check || { _RL_CHECK_NOTE="the check could not be run: this stage's file names no hold"; return 0; }   # the hold its stage file names (ADR-054 §1)
    stage_signal_begin _review_lens_interrupt_handler
    _RL_REC="$rec" _RL_OPEN="$open"
    zb_rec_call_take "$rec" "$msg" "{\"by\":\"$by\",\"prefix\":\"$px\",\"creates\":[\"finding\"],\"closes\":true}" \
        "$_h" "$prompt" "${_RL_CHECK_TIER:-$tier}" > /dev/null 2>&1 || rc=$?
    stage_signal_end
    if [[ "${_rl_interrupted:-0}" == 1 ]]; then _RL_CHECK_RC=130; return 0; fi
    if [[ "$rc" == 4 && ( "$_ZB_REC_TAKE_ASK_RC" == 130 || "$_ZB_REC_TAKE_ASK_RC" == 10 ) ]]; then
        _RL_CHECK_RC="$_ZB_REC_TAKE_ASK_RC"; return 0
    fi
    # One mapping for every stage's check call (ADR-068 §6).
    if [[ "$rc" != 0 ]]; then zb_check_call_fail_v _RL_CHECK_DISP "$rc"; return 0; fi
    emit_event "review_lens.checked" "lens=$lens" "knocked_down=${_RL_KNOCKED:-0}"
    return 0
}
