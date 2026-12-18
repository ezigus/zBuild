#!/usr/bin/env bash
# scripts/lib/required-software.sh — the software zbuild needs, from one list,
# config/required-software.txt (ADR-023 §3). zbuild checks it at start; install.sh
# and CI's macOS setup install from it (--install).
#
# Runs under Bash 3.2 too: CI's macOS setup and install.sh call it before Bash 5
# is installed. So no namerefs, no associative arrays, no ${v,,}. It starts no
# process: `command -v` is a builtin.

[[ -n "${_ZB_REQSW_LOADED:-}" ]] && return 0
_ZB_REQSW_LOADED=1

_ZB_REQSW_LIST="$(cd "${BASH_SOURCE[0]%/*}/../.." 2>/dev/null && pwd)/config/required-software.txt"

# zb_required_software_missing — sets _ZB_REQSW_MISSING to the list's lines
# for programs not installed, one a line. Bash counts as installed when the shell
# running this is Bash 5 or later.
zb_required_software_missing() {
    local list="$_ZB_REQSW_LIST" line p alt found
    _ZB_REQSW_MISSING=""
    while IFS= read -r line || [[ -n "$line" ]]; do
        case "$line" in ''|'#'*) continue ;; esac
        p="${line%%$'\t'*}"
        found=""
        if [[ "$p" == bash ]]; then
            (( BASH_VERSINFO[0] >= 5 )) && found=1
        else
            for alt in ${p//|/ }; do
                if command -v "$alt" >/dev/null 2>&1; then found=1; break; fi
            done
        fi
        [[ -n "$found" ]] || _ZB_REQSW_MISSING+="$line"$'\n'
    done < "$list"
}

# zb_required_software_check — 0 when everything listed is installed;
# otherwise names every missing program, why, and how to install it here, and
# returns 1.
zb_required_software_check() {
    zb_required_software_missing
    [[ -z "$_ZB_REQSW_MISSING" ]] && return 0
    local line p why mac lin how
    printf 'zbuild needs software that is not installed:\n' >&2
    while IFS=$'\t' read -r p why mac lin; do
        [[ -z "$p" ]] && continue
        case "$OSTYPE" in darwin*) how="$mac" ;; *) how="$lin" ;; esac
        printf '  %s — %s. Install: %s\n' "$p" "$why" "$how" >&2
    done <<< "$_ZB_REQSW_MISSING"
    return 1
}

# zb_required_software_gate <command> — the check, for every zbuild command but
# help and version, which need nothing.
zb_required_software_gate() {
    case "${1:-}" in ""|-h|--help|help|--version|version) return 0 ;; esac
    zb_required_software_check
}

# zb_required_software_install — on macOS with Homebrew, runs the install
# command of each missing program; elsewhere, says what to install. Returns 1
# when something could not be installed here.
zb_required_software_install() {
    zb_required_software_missing
    [[ -z "$_ZB_REQSW_MISSING" ]] && return 0
    case "$OSTYPE" in darwin*) ;; *) zb_required_software_check; return 1 ;; esac
    command -v brew >/dev/null 2>&1 || { zb_required_software_check; return 1; }
    local p why mac lin rc=0
    while IFS=$'\t' read -r p why mac lin; do
        [[ -z "$p" ]] && continue
        printf 'installing %s: %s\n' "$p" "$mac"
        $mac || rc=1
    done <<< "$_ZB_REQSW_MISSING"
    return "$rc"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    case "${1:-}" in
        --install) zb_required_software_install; exit $? ;;
        *)         zb_required_software_check; exit $? ;;
    esac
fi
