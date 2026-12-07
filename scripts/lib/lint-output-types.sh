#!/usr/bin/env bash
# scripts/lib/lint-output-types.sh — every output a stage declares is of one of
# the engine's standard types (config/output-types.json), or of a type not yet
# moved, listed in config/output-types-legacy.txt (decided with the user
# 2026-12-07; ADR-077). The list only shrinks: an entry no output declares
# fails (remove it), and so does one the branch added. The check names types,
# never a stage.
#
# Usage: bash scripts/lib/lint-output-types.sh [repo_root]
# Exit:  0 clean; 1 a type neither standard nor listed, or a list entry to remove.
set -euo pipefail

ROOT="${1:-$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd)}"
STD="$ROOT/config/output-types.json"
LEG="config/output-types-legacy.txt"
# shellcheck source=./helpers.sh
source "${BASH_SOURCE[0]%/*}/helpers.sh"
# shellcheck source=./merge-base.sh
declare -F zbuild_resolve_merge_base_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/merge-base.sh"

bad=0
_fail() { printf 'lint-output-types: %s\n' "$1" >&2; bad=$((bad + 1)); }

declare -A std=() leg=() used=()
[[ -r "$STD" ]] || { _fail "config/output-types.json is missing"; exit 1; }
while IFS= read -r t; do [[ -n "$t" ]] && std[$t]=1; done <<< "$(jq -r '.types | keys[]' "$STD")"
if [[ -r "$ROOT/$LEG" ]]; then
    while IFS= read -r l || [[ -n "$l" ]]; do
        [[ -z "$l" || "$l" == "#"* ]] && continue
        leg[$l]=1
    done < "$ROOT/$LEG"
fi

# Each output's declared type, read from its manifest's outputs: block.
for m in "$ROOT"/plugins/*/*/manifest.yaml; do
    [[ -f "$m" ]] || continue
    rel="${m#"$ROOT"/}"; in=0; oid=""
    while IFS= read -r l || [[ -n "$l" ]]; do
        if [[ "$l" == "outputs:"* ]]; then in=1; continue; fi
        [[ "$in" == 1 ]] || continue
        [[ -z "$l" || "$l" =~ ^[[:space:]] ]] || break
        if [[ "$l" =~ ^[[:space:]]*-[[:space:]]+id:[[:space:]]*\"?([A-Za-z0-9_.-]+) ]]; then oid="${BASH_REMATCH[1]}"; continue; fi
        if [[ "$l" =~ ^[[:space:]]+type:[[:space:]]*\"?([^\"#[:space:]]+) ]]; then
            t="${BASH_REMATCH[1]}"; used[$t]=1
            [[ -n "${std[$t]:-}" || -n "${leg[$t]:-}" ]] && continue
            _fail "$rel: ${oid:-an output} is of type $t, not a standard type (config/output-types.json): write it in a standard format"
        fi
    done < "$m"
done

for t in "${!leg[@]}"; do
    [[ -n "${used[$t]:-}" ]] || _fail "$LEG: $t is declared by no output: remove it"
done

# Against the commit the branch started from, nothing is added to the list.
base=""; zbuild_resolve_merge_base_v base "$ROOT" 2>/dev/null || base=""
if [[ -n "$base" ]] && bl="$(git -C "$ROOT" show "$base:$LEG" 2>/dev/null)"; then
    declare -A had=()
    while IFS= read -r l; do [[ -z "$l" || "$l" == "#"* ]] || had[$l]=1; done <<< "$bl"
    for t in "${!leg[@]}"; do
        [[ -n "${had[$t]:-}" ]] || _fail "$LEG: $t was added: the list only shrinks"
    done
fi

if (( bad > 0 )); then
    printf 'lint-output-types: %d problem(s)\n' "$bad" >&2
    exit 1
fi
printf 'lint-output-types: every output of a standard type or of one not yet moved (%d listed)\n' "${#leg[@]}"
