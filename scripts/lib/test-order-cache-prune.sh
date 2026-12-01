#!/usr/bin/env bash
# scripts/lib/test-order-cache-prune.sh <key-prefix> <ref> — delete a CI job's
# older test-order caches, keeping the newest (#2684, ADR-065 §5).
#
# Each CI run saves the order cache under a new key (an Actions cache key cannot
# be overwritten), so entries pile up. This keeps the newest entry of the job's
# key prefix on the ref and deletes the rest; another job's or ref's entry is
# never touched (the choice is zb_test_order_prune_ids). Housekeeping only: a
# token that may not list or delete caches (a fork's pull request) is a
# warning on the run, never a failed job.
set -euo pipefail

_TOCP_HERE="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
# shellcheck source=./test-order-cache.sh
source "$_TOCP_HERE/test-order-cache.sh"

prefix="${1:?usage: test-order-cache-prune.sh <key-prefix> <ref>}"
ref="${2:?usage: test-order-cache-prune.sh <key-prefix> <ref>}"

if ! list="$(gh cache list --key "$prefix" --ref "$ref" --limit 100 --json id,key,ref,createdAt 2>&1)"; then
    printf '::warning::test-order-cache-prune: could not list caches for %s: %s\n' "$prefix" "${list//$'\n'/ }"
    exit 0
fi
ids="$(zb_test_order_prune_ids "$prefix" "$ref" <<< "$list")" || {
    printf '::warning::test-order-cache-prune: could not read the cache list for %s\n' "$prefix"
    exit 0
}
n=0
while IFS= read -r id; do
    [[ -n "$id" ]] || continue
    if gh cache delete "$id" >/dev/null 2>&1; then
        n=$((n + 1))
    else
        printf '::warning::test-order-cache-prune: could not delete cache %s\n' "$id"
    fi
done <<< "$ids"
printf 'test-order-cache-prune: %s on %s: %d older entr%s deleted\n' "$prefix" "$ref" "$n" "$([[ $n -eq 1 ]] && echo y || echo ies)"
