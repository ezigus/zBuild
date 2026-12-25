#!/usr/bin/env bash
# scripts/lib/lint-records-rules.sh — each record kind's rules are consistent
# (ADR-077 §2, #2675, #2677).
#
# A kind's rules file is the one place its states, moves, answer
# words and fields are decided (finding's in config/records, each other kind's
# beside the stage file that names it), and scripts/lib/record-file.sh enforces
# whatever they say. A move naming a state the kind lacks, a first state not
# among its states, or a rule naming a stage (the engine knows no stage) would
# fail at run time or break that contract; this catches it in `npm run lint`.
#
# Usage: bash scripts/lib/lint-records-rules.sh [root]
#        (the rules are listed from <root>/config; default: this repository)
# Every manifest's records: block names kinds of those rules
# (zb_manifest_records_check, #2677).
#
# Exit:  0 consistent; 1 a problem, each named.
set -euo pipefail

_LRR_HERE="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
_LRR_ROOT="${1:-$(cd "$_LRR_HERE/../.." && pwd)}"
# shellcheck source=./record-file.sh
source "$_LRR_HERE/record-file.sh"
# shellcheck source=./manifest-records.sh
source "$_LRR_HERE/manifest-records.sh"

# The kinds' rules: finding in config/records, each other beside the stage
# file that names it (record-rules.sh).
_LRR_FILES=()
zb_record_rules_files_v _LRR_FILES "$_LRR_ROOT/config/stages" "$_LRR_ROOT/config/records"
(( ${#_LRR_FILES[@]} )) || { printf 'record-file: no record rules in %s/config/records or its stage files\n' "$_LRR_ROOT" >&2; exit 1; }
zb_rec_rules_check "${_LRR_FILES[@]}" || { printf 'lint-records-rules: fix the rules above (ADR-077 §2)\n' >&2; exit 1; }
zb_manifest_records_check "$_LRR_ROOT" || { printf 'lint-records-rules: fix the manifests above (ADR-077)\n' >&2; exit 1; }
