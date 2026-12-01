#!/usr/bin/env bash
# scripts/lib/test-durations.sh <timing-log> [out] | --from-cache [out] — write tests/test-durations.tsv
# from a ZBUILD_TEST_TIMING_FILE log (ADR-065).
#
# scripts/run-tests.sh starts a tier's pool longest-first by this file, so a
# long file never starts last and holds the tier open. Lines are
# `<whole seconds>TAB<path relative to the repo root>`, longest first; a file
# timed twice keeps its slowest record; a file outside the repo is dropped.
#
# The runner only appends to the log, so start a new, empty one: an old run's
# deleted file would come back. A log with no test file in it is refused, and
# the file is left as it was.
#
#   L="$(mktemp)"; ZBUILD_TEST_TIMING_FILE="$L" npm test; bash scripts/lib/test-durations.sh "$L"
set -euo pipefail

_TD_ROOT="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)"
# --from-cache [out]: write the seed from the order cache this machine learned
# (#2684, scripts/lib/test-order-cache.sh) — whole seconds, repo-relative,
# longest first; a path outside the repository is dropped. No run needed.
if [[ "${1:-}" == "--from-cache" ]]; then
    # shellcheck source=./test-order-cache.sh
    source "$_TD_ROOT/scripts/lib/test-order-cache.sh"
    cache="${ZBUILD_TEST_ORDER_CACHE:-}"
    [[ -n "$cache" && "$cache" != off ]] || zb_test_order_cache_path_v cache "$_TD_ROOT"
    out="${2:-$_TD_ROOT/tests/test-durations.tsv}"
    if [[ -z "$cache" ]]; then
        printf 'test-durations: no order cache (it needs HOME and a git repository): %s left as it was\n' "$out" >&2
        exit 1
    fi
    if [[ ! -s "$cache" ]]; then
        printf 'test-durations: no order cache at %s (a run of the suite makes one): %s left as it was\n' "$cache" "$out" >&2
        exit 1
    fi
    # The cache's times over the seed's: a seed line the cache does not hold
    # (a tier this machine has not run) is kept. Only this tree's test files the
    # suite runs (the cache is shared by every worktree, so it may name a file
    # this one lacks), whole seconds.
    run_re='^(tests/(unit|integration|e2e|golden)/[^/]*-test\.sh|plugins/(.*/)?tests/.*-test\.sh)$'
    declare -A t=() from_cache=()
    keys=()
    for src in "$out" "$cache"; do
        [[ -f "$src" ]] || continue
        while IFS=$'\t' read -r s p; do
            [[ "$s" =~ ^[0-9]+([.][0-9]+)?$ && "$p" =~ $run_re && -f "$_TD_ROOT/$p" ]] || continue
            [[ -n "${t[$p]+x}" ]] || keys+=("$p")
            t[$p]="${s%%.*}"
            [[ "$src" == "$cache" ]] && from_cache[$p]=1
        done < "$src"
    done
    rows=""
    (( ${#from_cache[@]} )) && for p in "${keys[@]}"; do rows+="${t[$p]}"$'\t'"$p"$'\n'; done
    rows="${rows%$'\n'}"
    if [[ -z "$rows" ]]; then
        printf 'test-durations: %s holds no test file of this repository: %s left as it was\n' "$cache" "$out" >&2
        exit 1
    fi
    LC_ALL=C sort -t $'\t' -k1,1nr -k2,2 <<< "$rows" > "$out"
    exit 0
fi

log="${1:?usage: test-durations.sh <timing-log> [out] | --from-cache [out]}"
out="${2:-$_TD_ROOT/tests/test-durations.tsv}"

rows="$(awk -v root="$_TD_ROOT/" '
    $1 == "file" && index($3, root) == 1 {
        p = substr($3, length(root) + 1)
        if (!(p in ms) || $2 + 0 > ms[p]) ms[p] = $2 + 0
    }
    END { for (p in ms) printf "%d\t%s\n", int(ms[p] / 1000), p }
' "$log")" || { printf 'test-durations: cannot read %s\n' "$log" >&2; exit 1; }
if [[ -z "$rows" ]]; then
    printf 'test-durations: %s holds no test file under %s: %s left as it was\n' "$log" "$_TD_ROOT" "$out" >&2
    exit 1
fi
sort -t $'\t' -k1,1nr -k2,2 <<< "$rows" > "$out"
