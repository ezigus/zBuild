#!/usr/bin/env bash
# plugins/agent/test-author/lib/judged-rules.sh — the rules test-author's check
# judges a test by, written once (ADR-067 §7): the check's prompt and the
# writing call's both print them, so the writer is told what it is judged by.
# No blank line inside, and no line starting with #: the section ends at the
# first. No fork.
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
An assertion must not pass when its requirement is not met: it checks the new value or file itself — the output, the field, the file's content — never only that something ran, which passes on the old code too.
Each assertion tests its SPEC's Given, When and Thens, and nothing more: the case where its condition is false and the values at its boundaries are part of it; a check of anything else is not that SPEC's.
For each condition its SPEC states, a test checks the case where it is false as well as the one where it is true, and the values at each boundary; a test that finds, extracts or lists things fails when it finds nothing.
A test aimed at the right thing but narrower than its SPEC — fewer of its cases, a weaker check — does not do what the SPEC demands; nor does one that checks more than its SPEC's parts.
A test is laid out in sections, marked with comments in the test's own language — in a shell test:
  # Given — the setup its Given lines name
  # When — the one action its When names
  # Then — an assertion for each of its Then lines
  # Cleanup — putting back anything the test changes outside its own sandbox: an exported variable, a file outside its own folder, global config or git state (when it changes any)
A test you touch that is not laid out this way — one you update, or one you add an assertion to — is rewritten into these sections, keeping everything it checks.
EOF2

# _ta_judged_rules_v <var> — the section, the shared trace rule last.
_ta_judged_rules_v() {
    local -n _tjr="$1"; local _t=""
    zb_trace_rule_v _t "a SPEC or a step's change" "a design part"
    _tjr="${_TA_JUDGED}${_t}"
}
