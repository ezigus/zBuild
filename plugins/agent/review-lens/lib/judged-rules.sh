#!/usr/bin/env bash
# plugins/agent/review-lens/lib/judged-rules.sh — the rules a lens's check
# judges a finding by, written once (ADR-067 §7): the lens's prompt and its
# check's both print them. No blank line inside: the section ends at its first.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_RL_JUDGED_LOADED:-}" ]] && return 0
_ZBUILD_RL_JUDGED_LOADED=1

IFS= read -r -d '' _RL_JUDGED <<'EOF2' || true
### The rules each record is judged by
A finding can happen unless it is shown that it cannot on a real run: its trigger never occurs, or something already stops it.
A finding is judged on whether it can happen, never on how it is worded.
EOF2
