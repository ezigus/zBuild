#!/usr/bin/env bash
# scripts/test-results.sh — zBuild's results command (ADR-078 §3): the last run's
# results, one line per test, `<status> TAB <test file> TAB <test id> [TAB <message>]`.
# Each test file is a test, its id its path, and so is each assertion in it, its id its label.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./lib/test-results-store.sh
source "$SCRIPT_DIR/lib/test-results-store.sh"

store=""; zb_test_results_store_v store
[[ -d "$store" ]] || exit 0
shopt -s nullglob
declare -A seen told
for rcf in "$store"/*.rc; do
    # A check that is no test file (lint, mutation) carries its own id.
    cid=""; IFS=$'\t' read -r rc file cid < "$rcf"
    # A path with // in it (a TMPDIR ending in /) is the same path: compare without.
    id="${file//\/\//\/}"; id="${id#"${PWD//\/\//\/}"/}"; fst=passed
    seen=(); told=(); reached=""
    if [[ -z "$cid" && -f "${rcf%.rc}.lines" ]]; then
        while IFS=$'\t' read -r st label msg; do
            [[ -n "$st" ]] || continue
            # A file that exits 0 having only skipped is a skipped file.
            [[ "$st" == skipped && -z "$reached" ]] && fst=skipped
            [[ "$st" == skipped ]] || fst=passed
            n=$(( ${seen[$label]:-0} + 1 )); seen[$label]=$n
            name="$label"; [[ $n -gt 1 ]] && name+=" ($n)"
            reached+="$label"$'\n'
            if [[ -n "$msg" ]]; then printf '%s\t%s\t%s\t%s\n' "$st" "$id" "$name" "$msg"; else printf '%s\t%s\t%s\n' "$st" "$id" "$name"; fi
        done < "${rcf%.rc}.lines"
    fi
    if [[ "$rc" == 0 ]]; then printf '%s\t%s\t%s\n' "$fst" "$id" "${cid:-$id}"
    else
        why=""; [[ -f "${rcf%.rc}.tail" ]] && { IFS= read -r why < "${rcf%.rc}.tail" || true; }
        # The runner's timeout exits (#1613): 124 gave up, 137 KILL, 143 TERM.
        how="$rc"; case "$rc" in 124|137|143) how+=" (timed out)" ;; esac
        printf 'failed\t%s\t%s\texited %s%s\n' "$id" "${cid:-$id}" "$how" "${why:+: $why}"
    fi
    [[ -z "$cid" ]] || continue
    [[ "$rc" == 0 || ! -f "$file" ]] && continue
    # A file that stopped: each SPEC tag it holds but never reached did not run.
    while IFS= read -r l || [[ -n "$l" ]]; do
        while [[ "$l" =~ (\[#[0-9]+/[A-Za-z0-9_-]+\])(.*) ]]; do
            tag="${BASH_REMATCH[1]}"; l="${BASH_REMATCH[2]}"
            [[ "$reached" == *"$tag"* || -n "${told[$tag]:-}" ]] && continue
            told[$tag]=1
            printf 'not-built\t%s\t%s\tthe file exited %s before this ran\n' "$id" "$tag" "$rc"
        done
    done < "$file"
done
