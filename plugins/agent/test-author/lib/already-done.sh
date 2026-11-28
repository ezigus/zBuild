#!/usr/bin/env bash
# plugins/agent/test-author/lib/already-done.sh — test-author's report of a
# [code] requirement the code from before this change already meets (#2543,
# ADR-069, amended 2026-11-14).
#
# No test of such a requirement can fail on the old code, and no test can fix
# its status. The model reports it instead of looking for one:
#   <SPEC id>: already_done / why: <how> / quote: <file> | <one line of it>
#   (a block, #2609; the old one-line form is still read)
# The quote is checked in the copy of the code from before the change — the
# model's word is not taken. A report that holds ends the round with a finding
# for the requirement (ADR-068 §3); one that does not is a finding back to
# test-author.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_TA_ALREADY_DONE_LOADED:-}" ]] && return 0
_ZBUILD_TA_ALREADY_DONE_LOADED=1
# shellcheck source=../../../../scripts/lib/stage-handoff.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-handoff.sh"
# shellcheck source=../../../../scripts/lib/reply-units.sh
declare -F zb_reply_join_v >/dev/null 2>&1 \
    || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/reply-units.sh"

# _ta_to_design <dir> <findings_json> — a finding only design can fix (a SPEC no
# test can prove, a requirement the old code already meets) goes to
# test-author's design-findings output, the one design takes (#2569, ADR-071
# §1): its own result is test-findings. Added to what the engine's handoff
# writes there in the same run, never in its place.
_ta_to_design() {
    stage_findings_add "$1/test-author-design-result.json" "${2:-[]}" "${_TA_FCODE:-}" || true
}

# _ta_already_done <design.md> <reply> <base_dir> — reads the reply's reports.
# Sets _TA_DONE_VERIFIED (one finding line per report whose quote is in the old
# code), _TA_DONE_IDS (their ids) and _TA_DONE_FINDINGS (one entry per report
# whose quote is not). A report for a SPEC not marked [code] is not read.
# A head that is an id (letters, then a number) before already_done.
# The word itself denied ("not already_done", "none of them is already_done").
_TA_DONE_NOT='(^|[^a-z])(not|never)[[:space:]]+(yet[[:space:]]+)?already_done|(^|[^a-z])(none|nothing)([^.;:|]*[^a-z])?(is|are|was)[[:space:]]+already_done'
_TA_DONE_ID_HEAD='^[[:space:]*_`]*[A-Za-z][A-Za-z0-9_]*[-_ ]?[0-9][A-Za-z0-9_]*[*_`]*([[:space:]]*\[[^]]*\])?[[:space:]]*[:—–=-]?[[:space:]]*[*_`]*already_done'
_ta_already_done() {
    local design="$1" reply="${2:-}" base="${3:-}"
    _TA_DONE_VERIFIED="" _TA_DONE_IDS="" _TA_DONE_FINDINGS=()
    [[ "$reply" == *already_done* ]] || return 0
    # #2649: a `<id>[tag]:` head is the id's (its status is the design's), so
    # the shared reader joins a block under it as it does under `<id>:`.
    local _tl _tr=""
    while IFS= read -r _tl || [[ -n "$_tl" ]]; do
        [[ "$_tl" =~ ^([[:space:]>*_\`-]*(([-*+]|[0-9]+[.\)])[[:space:]]+)?[*_\`]*[A-Za-z0-9][A-Za-z0-9_-]*)([*_\`]*)[[:space:]]*\[[^]]*\]([*_\`]*[[:space:]]*:[[:space:]]*[*_\`]*already_done.*)$ ]] \
            && _tl="${BASH_REMATCH[1]}${BASH_REMATCH[4]}${BASH_REMATCH[5]}"
        _tr+="$_tl"$'\n'
    done <<< "$reply"
    # #2609 (ADR-072 §3): a report written as a block, or wrapped, is one line.
    zb_reply_join_v reply "${_tr%$'\n'}"
    local blk l sid head why quote w _lr
    blk="$(extract_acceptance_block "$design" 2>/dev/null)" || blk=""
    # #2649 (ADR-072 §3): each line is read as every judge's is
    # (judge_reply_line_v): its head `<id>[tag]: already_done`, a WHY that may be
    # missing, and its QUOTE. A line that says already_done and cannot be read
    # is said, never dropped.
    local re='^([A-Za-z0-9][A-Za-z0-9_-]*)(\[[^]]*\])?[[:space:]]*:[[:space:]]*already_done([^A-Za-z0-9_]|$)'
    local _pend="" _pneg=0
    while IFS= read -r l; do
        # A WHY: or QUOTE: line standing alone under prose that says the word
        # (the join keeps such a line apart) makes that prose a report.
        if [[ "$l" != *already_done* ]]; then
            if [[ -n "$_pend" && "${l^^}" =~ ^[[:space:]\>*_\`+-]*([|][[:space:]]*)?[*_\`]*(WHY|QUOTE)[*_\`]*[[:space:]]*: ]]; then
                # under a denial only a QUOTE: makes it a report; its WHY: may come first
                (( _pneg )) && [[ "${BASH_REMATCH[2]}" == WHY && "${l^^}" != *"QUOTE:"* ]] && continue
                _TA_DONE_FINDINGS+=("a line says already_done but is not in the form <SPEC id>: already_done (\"${_pend:0:80}\") — write it as <SPEC id>: already_done, with why: and quote: lines under it, or write its test")
            fi
            _pend="" _pneg=0; continue
        fi
        _pend="" _pneg=0
        _lr="$l"; judge_reply_line_v l "$l"; head="${l%% | *}"
        if [[ ! "$head" =~ $re ]]; then
            # A line denying the word is no report, unless it quotes code: a
            # denial never does, so then it is a report it cannot read.
            if [[ "${_lr,,}" =~ $_TA_DONE_NOT ]]; then
                [[ "$l" == *"| QUOTE:"* || "${_lr,,}" =~ quote[*_\`]*[[:space:]]*:[^|]*[|] ]] || { _pend="$head" _pneg=1; continue; }
            fi
            # Prose that only mentions already_done is no report. A report is a
            # line with a field after the word, or an id (letters and a number,
            # perhaps tagged) then the word.
            [[ "$l" == *"| WHY:"* || "$l" == *"| QUOTE:"* || "${_lr,,}" =~ already_done.*[[:space:]][*_\`]*(why[*_\`]*[[:space:]]*:|quote[*_\`]*[[:space:]]*:[^|]*[|]) \
               || "$head" =~ $_TA_DONE_ID_HEAD ]] || { _pend="$head"; continue; }
            _TA_DONE_FINDINGS+=("a line says already_done but is not in the form <SPEC id>: already_done (\"${head:0:80}\") — write it as <SPEC id>: already_done, with why: and quote: lines under it, or write its test")
            continue
        fi
        sid="${BASH_REMATCH[1]}"
        [[ " $_TA_DONE_IDS " == *" $sid "* ]] && continue
        _acceptance_spec_line "$blk" "$sid" || continue
        [[ "${_ACC_SPEC_STATUS:-code}" == code ]] || continue
        judge_reply_field_v why "$l" WHY; judge_reply_field_v quote "$l" QUOTE
        [[ -n "$quote" ]] || { _TA_DONE_FINDINGS+=("$sid's already_done report has no QUOTE — quote a line of the code from before this change that already does it, or write its test"); continue; }
        w=""
        if [[ -z "$base" ]]; then
            w="could not be checked: there is no copy of the code from before this change"
        # The old code as the repository, and no second copy: the quote is
        # looked for in the code from before the change only.
        elif judge_quote_check_v w "$quote" "" "$base"; then
            _TA_DONE_IDS+="${_TA_DONE_IDS:+ }$sid"
            _TA_DONE_VERIFIED+="${_TA_DONE_VERIFIED:+$'\n'}$sid: the code from before this change already does this — ${why:-it already does it} — evidence: $quote [FIX IN DESIGN: mark it [done] with this evidence, or say what this change makes different]"
            continue
        fi
        _TA_DONE_FINDINGS+=("$sid's already_done quote $w — quote a line of the code from before this change that already does it, or write its test")
    done <<< "$reply"
    return 0
}
