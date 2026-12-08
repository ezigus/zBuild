#!/usr/bin/env bash
# scripts/lib/pr-url.sh — a pull request's address, the standard form of a
# pr-url.txt@1 output (ADR-077, 2026-12-07): one line, a GitHub pull request
# URL. One definition for the engine's check and every stage that writes one.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_PR_URL_LOADED:-}" ]] && return 0
_ZB_PR_URL_LOADED=1

# zb_pr_url_ok <text> — rc 0 when <text> is a pull request's address.
zb_pr_url_ok() { [[ "${1:-}" =~ ^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[0-9]+$ ]]; }

# zb_pr_url_write <url> <file> — write <url> as the stage's pull request
# address. A stage with no address (none opened yet, or gh did not say) leaves
# none: an earlier try's address at <file> is taken away, so neither a non-
# address nor a stale one is handed on. rc 1 when nothing is written.
zb_pr_url_write() {
    if ! zb_pr_url_ok "${1:-}"; then
        [[ -n "${2:-}" ]] && rm -f -- "$2"
        return 1
    fi
    printf '%s\n' "$1" | atomic_write "$2" || return 1
}
