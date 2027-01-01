#!/usr/bin/env bash
# plugins/agent/build/lib/judged-rules.sh — the rules build's step check
# judges an answer to a step by, written once (ADR-067 §7): build's prompt and
# the check's both print them. No blank line inside: the section ends at its
# first.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_BUILD_JUDGED_LOADED:-}" ]] && return 0
_ZBUILD_BUILD_JUDGED_LOADED=1

IFS= read -r -d '' _BUILD_JUDGED <<'EOF2' || true
### The rules each record is judged by
A step answered done gives a line it quoted, and that line, read with the file around it, does what the step says: a line in the right file that does something else, or the opposite of what the step says, does not.
A step answered not needed gives a reason, read against the code the step names. Not needed means only that the code already does what the step says: a reason that the step is wrong does not hold (a wrong step is a finding about the plan), and a reason that only says the tests pass, or that the work was done before, does not hold unless the code shows it.
An answer is judged against its step as it is now: every part of the step as it is now must be shown done: "done before" covers only what the code before the change already did.
A step does part of what the SPECs it serves say (its serves: field): an answer that does what the step says but breaks one of those SPECs does not hold.
EOF2
