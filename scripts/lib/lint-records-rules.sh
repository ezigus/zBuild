#!/usr/bin/env bash
# scripts/lib/lint-records-rules.sh — the shared record's rules are consistent
# (ADR-077 §5, #2675).
#
# config/records.json is the one place a record's kinds, states, moves and
# fields are decided, and scripts/lib/record-store.sh enforces whatever it
# says. A move naming a state the kind lacks, a first state not among its
# states, a prefix two kinds share or a move or field naming no one would fail
# every write at run time; this catches it in `npm run lint` instead.
#
# Usage: bash scripts/lib/lint-records-rules.sh [root]
#        (the rules are <root>/config/records.json; default: this repository)
# Exit:  0 consistent; 1 a problem, each named.
set -euo pipefail

_LRR_HERE="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
_LRR_ROOT="${1:-$(cd "$_LRR_HERE/../.." && pwd)}"
export ZBUILD_RECORD_RULES="$_LRR_ROOT/config/records.json"
# shellcheck source=./record-store.sh
source "$_LRR_HERE/record-store.sh"

if zb_rec_rules_check; then
    printf 'lint-records-rules: %s is consistent\n' "$_ZB_REC_RULES"
    exit 0
fi
printf 'lint-records-rules: fix the rules above (ADR-077 §2–§3)\n' >&2
exit 1
