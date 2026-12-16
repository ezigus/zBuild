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

# zb_test_engine_loads <repo_root> <repo-relative path> — every file the file
# loads from its own folder, however the line names that folder (a variable,
# ${BASH_SOURCE[0]%/*}, or $(cd ...; pwd); `source` or `.`, after `||` or
# not), one absolute path per line: its parts and the libraries it shares with
# other files. A path that climbs out with `..` is another folder.
zb_test_engine_loads() {
    local root="$1" rel="$2" l d re='(^|[[:space:];&|{])(source|\.)[[:space:]]+(.*)/([A-Za-z0-9._-]+\.sh)"?([[:space:];)]|$)'
    d="$root/${rel%/*}"
    while IFS= read -r l; do
        [[ "$l" =~ ^[[:space:]]*# ]] && continue
        if [[ "$l" =~ $re ]] && [[ "${BASH_REMATCH[3]}" != *..* ]] && [[ -f "$d/${BASH_REMATCH[4]}" ]]; then
            printf '%s\n' "$d/${BASH_REMATCH[4]}"
        fi
    done < "$root/$rel"
}
