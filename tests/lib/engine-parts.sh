#!/usr/bin/env bash
# tests/lib/engine-parts.sh — an engine file and its parts: the files it
# sources from its own folder (runner.sh, cycle-orchestrator.sh, template.sh,
# 2026-12-13). A test that reads an engine file by path for what it must or
# must not contain reads all of them, so a function moved out stays checked.
# Found from the file's own source lines, never from a header a part could drop.
# Sourced library: no set -euo pipefail.

# zb_test_engine_parts <repo_root> <repo-relative path> — the file, then each
# file it sources as `source "$<dir var>/<name>.sh"` that is in its folder, one
# absolute path per line.
zb_test_engine_parts() {
    local root="$1" rel="$2" l d
    d="$root/${rel%/*}"
    printf '%s\n' "$root/$rel"
    while IFS= read -r l; do
        if [[ "$l" =~ ^[[:space:]]*source\ \"\$\{?[A-Za-z_][A-Za-z0-9_]*\}?/([A-Za-z0-9._-]+\.sh)\" ]] \
           && [[ -f "$d/${BASH_REMATCH[1]}" ]]; then
            printf '%s\n' "$d/${BASH_REMATCH[1]}"
        fi
    done < "$root/$rel"
}
