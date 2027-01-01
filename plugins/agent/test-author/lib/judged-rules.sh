#!/usr/bin/env bash
# plugins/agent/test-author/lib/judged-rules.sh — the rules test-author's check
# judges a test by, written once (ADR-067 §7): the check's prompt and the
# writing call's both print them, so the writer is told what it is judged by.
# No blank line inside: the section ends at its first. No fork.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_TA_JUDGED_LOADED:-}" ]] && return 0
_ZBUILD_TA_JUDGED_LOADED=1
# shellcheck source=../../../../scripts/lib/trace.sh
declare -F zb_trace_rule_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/trace.sh"

IFS= read -r -d '' _TA_JUDGED <<'EOF2' || true
### The rules each record is judged by
Each assertion tagged with a SPEC must test what that SPEC demands: its When, and each of its Thens, a check that fails when the code does not do it — never one that passes whatever the code does, and never one that tests something else.
A check with no tag must test what a SPEC or a step of the plan asks for: a line changed for what a step changes is asked for by that step; a line that only checks a tagged test's own setup happened is part of that test.
A line in a helper that a tagged assertion calls traces to that assertion's SPEC.
A test aimed at the right thing but narrower than its SPEC — fewer of its cases, a weaker check — does not do what the SPEC demands; nor does one that checks more than its SPEC's parts. The case where its condition is false and the values at its boundaries are part of it.
EOF2

# _ta_judged_rules_v <var> — the section, the shared trace rule last.
_ta_judged_rules_v() {
    local -n _tjr="$1"; local _t=""
    zb_trace_rule_v _t "a SPEC or a step's change" "a design part"
    _tjr="${_TA_JUDGED}${_t}"
}
