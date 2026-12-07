#!/usr/bin/env bash
# plugins/agent/design/lib/summary.sh — what a passing design says it produced
# (#2476, ADR-064 §4).
#
# The summary's line is the row a reader sees on the issue: it names the SPECs,
# and each SPEC's line says what it covers, never only how many there are.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_DESIGN_SUMMARY_LOADED:-}" ]] && return 0
_ZBUILD_DESIGN_SUMMARY_LOADED=1

# _design_pass_summary_write <artifact_dir> <design_records> — design-summary.md
# for a passing design, read from design's records (#2678).
_design_pass_summary_write() {
    local dir="$1" rec="$2" ids="" body="" sid n=0
    zb_design_load "$rec" || true
    for sid in ${_ZBD_SPECS[@]+"${_ZBD_SPECS[@]}"}; do
        _acceptance_spec_line "$rec" "$sid" || continue
        ids+="${ids:+, }$sid"; n=$((n + 1))
        body+="- ${sid}${_ACC_SPEC_COVERS:+ (covers ${_ACC_SPEC_COVERS// /, })}: ${_ACC_SPEC_TEXT}"$'\n'
    done
    stage_summary_write "$dir/design-summary.md" "design" "pass" \
        "$n SPEC(s)${ids:+: $ids}" "${body%$'\n'}"
}
