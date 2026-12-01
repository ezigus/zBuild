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
# It also holds the record kinds' prefixes as the store's (ADR-077 §4, ADR-001
# amended): no stage manifest under plugins/ declares one as its id_prefix or
# limit_id_prefix, unless that stage is the one that creates the kind (intake
# RQ and LM, design DS). Read with jq, so the file may be laid out any way.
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

_lrr_rc=0
zb_rec_rules_check || { printf 'lint-records-rules: fix the rules above (ADR-077 §2–§3)\n' >&2; exit 1; }

# Each kind prefix → "<kind>|<its one creator, or empty>".
declare -A _kp=()
_lrr_kp="$(jq -r '.kinds | to_entries[] | .key as $k | (.value.create // []) as $c
    | .value.prefixes[] | "\(.)\t\($k)\t\(if ($c | length) == 1 and $c[0] != "any" and $c[0] != "engine" then $c[0] else "" end)"' \
    "$ZBUILD_RECORD_RULES")" || exit 1
while IFS=$'\t' read -r _p _k _c; do [[ -n "$_p" ]] && _kp[$_p]="$_k|$_c"; done <<< "$_lrr_kp"
# The manifests the engine finds (discovery.sh: plugins/, three levels down),
# read with its own reader (yaml_get_v: quotes off, the first line a key holds).
# shellcheck source=./helpers.sh
source "$_LRR_HERE/helpers.sh"
# shellcheck source=../../core/plugin-registry/manifest-validation.sh
source "$_LRR_HERE/../../core/plugin-registry/manifest-validation.sh"
# Nothing read is nothing checked: a missing plugins folder, a folder find
# cannot read, or no manifest at all fails the lint rather than pass it.
[[ -d "$_LRR_ROOT/plugins" ]] || { printf 'lint-records-rules: no plugins folder under %s: nothing was checked\n' "$_LRR_ROOT" >&2; exit 1; }
_lrr_mans="$(find "$_LRR_ROOT/plugins" -maxdepth 3 -name 'manifest.yaml' -type f)" \
    || { printf 'lint-records-rules: could not read every folder under %s/plugins: not every stage manifest was checked\n' "$_LRR_ROOT" >&2; exit 1; }
[[ -n "$_lrr_mans" ]] || { printf 'lint-records-rules: no stage manifest found under %s/plugins: nothing was checked\n' "$_LRR_ROOT" >&2; exit 1; }
while IFS= read -r _m; do
    [[ -n "$_m" ]] || continue
    _sid=""; _p1=""; _p2=""
    yaml_get_v _sid "$_m" id; yaml_get_v _p1 "$_m" id_prefix; yaml_get_v _p2 "$_m" limit_id_prefix
    for _p in "$_p1" "$_p2"; do
        [[ -n "$_p" ]] || continue
        _e="${_kp[$_p]:-}"
        [[ -z "$_e" ]] && continue
        _k="${_e%%|*}" _c="${_e#*|}"
        [[ -n "$_c" && "$_c" == "$_sid" ]] && continue
        if [[ -z "$_c" ]]; then
            printf 'lint-records-rules: %s: %s is the prefix of the record kind %s; no stage may declare it; choose two capital letters no record kind uses (ADR-001, ADR-077)\n' "${_m#"$_LRR_ROOT"/}" "$_p" "$_k" >&2
        else
            printf 'lint-records-rules: %s: %s is the prefix of the record kind %s; only %s may declare it; choose two capital letters no record kind uses (ADR-001, ADR-077)\n' "${_m#"$_LRR_ROOT"/}" "$_p" "$_k" "$_c" >&2
        fi
        _lrr_rc=1
    done
done <<< "$_lrr_mans"
(( _lrr_rc == 0 )) && printf 'lint-records-rules: %s is consistent, and no stage declares a record kind prefix\n' "$_ZB_REC_RULES"
exit "$_lrr_rc"
