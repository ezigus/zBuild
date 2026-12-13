#!/usr/bin/env bash
# tests/lib/engine-parts.sh — an engine file and the files that are part of it.
# A file that says `# Part of: <path>` in its first lines holds functions moved
# out of <path> (runner.sh, cycle-orchestrator.sh, template.sh, 2026-12-13). A
# test that reads an engine file by path for what it must or must not contain
# reads all of them, so a function moved out stays checked.
# Sourced library: no set -euo pipefail.

# zb_test_engine_parts <repo_root> <repo-relative path> — the file, then each
# file in its folder that says it is part of it, one absolute path per line.
zb_test_engine_parts() {
    local root="$1" rel="$2" f hl n
    printf '%s\n' "$root/$rel"
    for f in "$root/${rel%/*}"/*.sh; do
        [[ "$f" == "$root/$rel" ]] && continue
        n=0
        while IFS= read -r hl && (( n++ < 6 )); do
            if [[ "$hl" == "# Part of: $rel" || "$hl" == "# Part of: $rel "* ]]; then
                printf '%s\n' "$f"; break
            fi
        done < "$f"
    done
}
