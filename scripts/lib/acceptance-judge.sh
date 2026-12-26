#!/usr/bin/env bash
# scripts/lib/acceptance-judge.sh — the design as the judges read it: its decision prose,
# and each requirement in plain words (#2304, ADR-069 §7).
# Split from acceptance-block.sh (#2525), which sources it: load that file, not
# this one.
#
# Sourced library: no set -euo pipefail.

# design_decisions_prose_v <var> <design_records> [max_lines] — the design's
# decisions: its title and each decision record, in its latest words, a blank
# line between (#2678: read from design's records), capped at max_lines lines
# (default 120; 0 is no cap). One reader for build (honours the decisions),
# review-lens (judges against them, #1654) and design's validator. No fork once
# the records are loaded.
design_decisions_prose_v() {
    local -n _ddp="$1"; local _ddp_cap="${3:-120}" _d _n=0
    _ddp=""
    zb_design_load "${2:-}" || return 0
    [[ -n "$_ZBD_TITLE" ]] && { _ddp="# $_ZBD_TITLE"; _n=1; }
    for _d in ${_ZBD_DECISIONS[@]+"${_ZBD_DECISIONS[@]}"}; do
        (( _ddp_cap > 0 && _n >= _ddp_cap )) && break
        _ddp+="${_ddp:+$'\n\n'}$_d"; _n=$((_n + 1))
    done
    [[ ${#_ZBD_DECISIONS[@]} -gt 0 ]] || _ddp=""
    return 0
}
# design_decisions_prose <design_records> [max_lines] — the same, printed.
design_decisions_prose() {
    local _ddp_out; design_decisions_prose_v _ddp_out "${1:-}" "${2:-120}"
    [[ -n "${_ddp_out//[[:space:]]/}" ]] && printf '%s\n' "$_ddp_out"
    return 0
}
# acceptance_requirements_for_judge <design_records>  (#2304, ADR-069 §7)
# The SPECs as issue-acceptance reads them: each one's words, its parts and, in
# plain words, what its status means — never the raw tag. A done one also gets
# its evidence, a file and a piece of its text: the judge opens the file and
# reads as much of it as it needs (#2464, ADR-067 §7). The caller cleans the
# text before it reaches a model.
acceptance_requirements_for_judge() {
    local rec="${1:-}" sid ev
    zb_design_has_contract "$rec" || return 0
    for sid in "${_ZBD_SPECS[@]}"; do
        _acceptance_spec_line "$rec" "$sid" || continue
        printf -- '- %s: %s\n' "$sid" "$_ACC_SPEC_TEXT"
        local -a _rfj_p=(); local _rfj_x
        acceptance_parts_shown_v _rfj_p "$_ACC_SPEC_PARTS"
        for _rfj_x in ${_rfj_p[@]+"${_rfj_p[@]}"}; do printf '  %s: %s\n' "${_rfj_x%%$'\t'*}" "${_rfj_x#*$'\t'}"; done
        case "$_ACC_SPEC_STATUS" in
            no-code) printf '  Status: needs work (no code) — nothing checked it mechanically; judge it yourself, and say whether its tests would catch it broken\n' ;;
            # #2525 (ADR-069 §7): no test proves a doc; the judge reads it.
            doc)     printf '  Status: a doc change — no test checks it; read the doc on the branch and judge whether it says this\n'; continue ;;
            done)    printf '  Status: already done — the plan says the code already does this; check the claim\n' ;;
            *)       printf '  Status: needs work (code) — its test failed on the old code and passes now\n'; continue ;;
        esac
        [[ "$_ACC_SPEC_STATUS" == "done" && -n "$_ACC_SPEC_EVID" ]] || continue
        local -a _evs=()
        _acceptance_evidence_items_v _evs "$_ACC_SPEC_EVID"
        for ev in "${_evs[@]+"${_evs[@]}"}"; do
            printf '  Evidence: %s — open the file and read the code around that text\n' "$ev"
        done
    done
    return 0
}
