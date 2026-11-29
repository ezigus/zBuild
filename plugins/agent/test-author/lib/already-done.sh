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
# A report it cannot read names what it reports: an id (letters, then a
# number) right before the word, perhaps tagged or marked, joined by up to three
# of is/was/are/were, a colon, =, a dash, an arrow, a comma, 's, a bar or a
# parenthesis — or quoted code (a quote: with words after its bar; a line of
# code may begin with bars, an empty table cell is none). Any other mention, a denial
# in any words included, is prose. A space before the number only in an id of
# capitals (DSX 1, never Step 1). The dashes and arrows are alternatives, not a
# bracket class, so they match in any locale.
_TA_DONE_JOIN="(:|—|–|=|,|→|-|->|=>|'s|[|]|\([^)]*\)|[Ii][Ss]|[Ww][Aa][Ss]|[Aa][Rr][Ee]|[Ww][Ee][Rr][Ee])"
_TA_DONE_ID_NEAR='(^|[^A-Za-z0-9_-])([A-Za-z][A-Za-z0-9_]*[-_]?|[[:upper:]][[:upper:][:digit:]_]*[[:space:]])[0-9][A-Za-z0-9_]*[*_`]*([[:space:]]*\[[^]]*\])?([[:space:]]*'"$_TA_DONE_JOIN"'){0,3}[[:space:]]*[*_`]*already_done'
_TA_DONE_QUOTED='quote[*_`]*[[:space:]]*:[^|]*[|][[:space:]]*([^[:space:]|]|[|]+[[:space:]]*[^[:space:]|])'
_TA_DONE_FORM='— write it as <SPEC id>: already_done, with why: and quote: lines under it, or write its test'
_ta_already_done() {
    local design="$1" reply="${2:-}" base="${3:-}"
    _TA_DONE_VERIFIED="" _TA_DONE_IDS="" _TA_DONE_FINDINGS=()
    [[ "$reply" == *already_done* ]] || return 0
    # #2649: a `<id>[status]:` head is the id's (its status is the design's), so
    # the shared reader joins a block under it as it does under `<id>:`. Only an
    # id (with a number) loses its tag: `NOTE[guard]:` stays the model's words.
    # The head may sit in a table row (its id in a cell of its own), after a
    # heading's #, or bold to its colon.
    local _tl _tr=""
    while IFS= read -r _tl || [[ -n "$_tl" ]]; do
        [[ "$_tl" =~ ^([[:space:]>*_\`#|-]*(([-*+]|[0-9]+[.\)])[[:space:]]+)?[*_\`]*[A-Za-z][A-Za-z0-9_]*[-_]?[0-9][A-Za-z0-9_-]*)([*_\`]*)[[:space:]]*\[(code|no-code|doc|done|change|guard)\]([*_\`]*[[:space:]]*(:|[|])[*_\`]*[[:space:]]*[*_\`]*already_done.*)$ ]] \
            && _tl="${BASH_REMATCH[1]}${BASH_REMATCH[4]}${BASH_REMATCH[6]}"
        _tr+="$_tl"$'\n'
    done <<< "$reply"
    # #2609 (ADR-072 §3): a report written as a block, or wrapped, is one line.
    zb_reply_join_v reply "${_tr%$'\n'}"
    local blk l sid head why quote w _lr _acc
    blk="$(extract_acceptance_block "$design" 2>/dev/null)" || blk=""
    # #2649 (ADR-072 §3): each line is read as every judge's is
    # (judge_reply_line_v): its head `<id>[tag]: already_done`, a WHY that may be
    # missing, and its QUOTE. A line that says already_done and cannot be read
    # is said, never dropped.
    # The word ends the head (marks or a full stop after it at most), and a
    # status tag is already gone: a head that goes on ("already_done? No, …",
    # "[withdrawn]") is not a report of it.
    local re='^([A-Za-z0-9][A-Za-z0-9_-]*)[[:space:]]*:[[:space:]]*[*_`]*already_done[*_`.!]*[[:space:]]*$'
    local _pend=""
    while IFS= read -r l; do
        # A QUOTE: line under prose that says the word (the join keeps such a
        # line apart, perhaps after its WHY:) makes that prose a report.
        if [[ "$l" != *already_done* ]]; then
            # a blank line or a fence between the prose and its QUOTE: is not a line of its own
            [[ -n "$_pend" && ( -z "${l//[[:space:]]/}" || "$l" =~ ^[[:space:]]*\`\`\` ) ]] && continue
            if [[ -n "$_pend" && "${l^^}" =~ ^[[:space:]\>*_\`+-]*([0-9]+[.\)][[:space:]]+)?([|][[:space:]]*)?[*_\`]*(WHY|QUOTE)[*_\`]*[[:space:]]*: ]]; then
                local _fk="${BASH_REMATCH[3]}"
                if [[ "${l,,}" =~ $_TA_DONE_QUOTED ]]; then
                    _TA_DONE_FINDINGS+=("a line says already_done but is not in the form <SPEC id>: already_done (\"${_pend:0:80}\") $_TA_DONE_FORM")
                elif [[ "$_fk" == WHY ]]; then continue; fi
            fi
            _pend=""; continue
        fi
        _pend=""
        _lr="$l"; judge_reply_line_v l "$l"; head="${l%% | *}"
        if [[ ! "$head" =~ $re ]]; then
            [[ "$_lr" =~ $_TA_DONE_ID_NEAR || "${_lr,,}" =~ $_TA_DONE_QUOTED ]] || { _pend="$head"; continue; }
            _TA_DONE_FINDINGS+=("a line says already_done but is not in the form <SPEC id>: already_done (\"${head:0:80}\") $_TA_DONE_FORM")
            continue
        fi
        sid="${BASH_REMATCH[1]}"
        [[ " $_TA_DONE_IDS " == *" $sid "* ]] && continue
        if ! _acceptance_spec_line "$blk" "$sid"; then
            # A head that is no SPEC: an id is told so; a word (Report:) is a
            # report only by its quote, here or in a QUOTE: line under it.
            if [[ "$sid" == *[0-9]* ]]; then
                _TA_DONE_FINDINGS+=("${sid:0:80} is no SPEC of the acceptance block (\"${head:0:80}\") — name the SPEC the report is for, or write its test")
            elif [[ "${_lr,,}" =~ $_TA_DONE_QUOTED ]]; then
                _TA_DONE_FINDINGS+=("a line says already_done but is not in the form <SPEC id>: already_done (\"${head:0:80}\") $_TA_DONE_FORM")
            else _pend="$head"; fi
            continue
        fi
        [[ "${_ACC_SPEC_STATUS:-code}" == code ]] || continue
        judge_reply_field_v why "$l" WHY; judge_reply_field_v quote "$l" QUOTE
        # an ACCEPTED IF the report carries is part of its why: design is shown it
        judge_reply_field_v _acc "$l" "ACCEPTED IF"; [[ -n "$_acc" ]] && why+="${why:+ }(accepted if: $_acc)"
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
