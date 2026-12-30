#!/usr/bin/env bash
# plugins/agent/issue-acceptance/lib/check.sh — issue-acceptance's check call
# (ADR-069 §7): a finding of its own kept unchecked (its quote could not be
# found, ADR-077 §9) is judged by a second call, as a lens's are, with the
# rules every check holds (scripts/lib/check-hold.sh): confirmed with a quote it
# stands, overturned with one it is dropped. It runs only when one is unchecked.
#
# Sourced library: inherits the caller's pipefail/errexit; do not set them here.

[[ -n "${_IA_CHECK_LOADED:-}" ]] && return 0
_IA_CHECK_LOADED=1
# shellcheck source=../../../../scripts/lib/check-hold.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/check-hold.sh"

# _ia_check_prompt <change> — the check's own three parts; the findings are
# under Records, marked answer this (ADR-067 §2).
_ia_check_prompt() {
    local _IA_CHK_RULES=""; zb_check_rules_text_v _IA_CHK_RULES
    cat <<PROMPT
## What you own
Your job: for each finding marked answer this under Records, judge whether the
change really falls short of the issue as it says. Read the code it names and
the issue's words. Judge only these findings: add none of your own.

${_IA_CHK_RULES}

## What you judge against
THE CHANGE — the commit the branch started from and the files it changed; read
any change with git, as it says:
$1

## What you must not do
- Do not add findings, and do not change any file.
PROMPT
}

# _ia_check <records> <tier> <change> — the check of its findings kept
# unchecked, through the call take. No process runs unless the records file
# holds one (ADR-065). _IA_CHECK_NOTE says when the check could not be used:
# its findings then stand, unchecked, and fail the stage.
_ia_check() {
    local rec="$1" tier="$2" change="$3" body="" open="" msg="" prompt rc=0 notes="${_ZB_REC_TAKE_NOTES:-}"
    _IA_CHECK_NOTE="" _IA_CHECK_DISP=""
    [[ -s "$rec" ]] || return 0
    IFS= read -r -d '' body < "$rec" || true
    [[ "$body" == *'"unchecked"'* ]] || return 0
    open="$(jq "${ZB_REC_RULES_ARGS[@]}" -r "$ZB_REC_JQ"'[.records[]? | select(rec_isfinding and rec_live and (.fields.unchecked // "") != "") | .id] | join(" ")' "$rec" 2>/dev/null)"
    [[ -n "$open" ]] || return 0
    # The quote: line its rules show and hold, its types' (ADR-077 §9).
    local _qa="" _qb=""; zb_quote_form_v _qa issue-acceptance finding.unmet; zb_quote_form_v _qb issue-acceptance finding.question
    _ZB_CHK_FORM="$_qa; or ${_qb#quote: }"
    msg="$(zb_rec_message engine issue-acceptance "$open" "" "$rec" 2>/dev/null)" || msg=""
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
