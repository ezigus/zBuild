#!/usr/bin/env bash
# scripts/lib/required-software.sh — the software zbuild needs, from one list,
# config/required-software.txt (ADR-023 §3). zbuild checks it at start; install.sh
# and CI's macOS setup install from it (--install).
#
# Runs under Bash 3.2 too: CI's macOS setup and install.sh call it before Bash 5.3
# is installed. So no namerefs, no associative arrays, no ${v,,}. It starts no
# process under Bash 5.3: `command -v` is a builtin.

[[ -n "${_ZB_REQSW_LOADED:-}" ]] && return 0
_ZB_REQSW_LOADED=1

_ZB_REQSW_DIR="${BASH_SOURCE[0]%/*}"
[[ "$_ZB_REQSW_DIR" == "${BASH_SOURCE[0]}" ]] && _ZB_REQSW_DIR=.
_ZB_REQSW_LIST="$_ZB_REQSW_DIR/../../config/required-software.txt"

# zb_bash_floor_ok <major> <minor> — rc 0 when that Bash meets zbuild's floor, 5.3 (ADR-023 §3).
zb_bash_floor_ok() { (( ${1:-0} > 5 || ( ${1:-0} == 5 && ${2:-0} >= 3 ) )); }

# zb_required_software_missing — sets _ZB_REQSW_MISSING to the list's lines
# for programs not installed, one a line; returns 1 when the list, or a line of
# it (_ZB_REQSW_BAD: no tab), cannot be read.
# Bash counts as installed when the shell running this, or the bash on PATH
# (asked only when this one is older), meets zb_bash_floor_ok.
zb_required_software_missing() {
    local list="$_ZB_REQSW_LIST" line p alt found
    _ZB_REQSW_MISSING="" _ZB_REQSW_BAD=""
    [[ -r "$list" ]] || return 1
    while IFS= read -r line || [[ -n "$line" ]]; do
        case "$line" in ''|'#'*) continue ;; esac
        [[ "$line" == *$'\t'* ]] || { _ZB_REQSW_BAD="$line"; return 1; }
        p="${line%%$'\t'*}"
        found=""
        if [[ "$p" == bash ]]; then
            if zb_bash_floor_ok "${BASH_VERSINFO[0]}" "${BASH_VERSINFO[1]}"; then found=1
            else
                # shellcheck disable=SC2046  # the two numbers, split
                zb_bash_floor_ok $(bash -c 'echo "${BASH_VERSINFO[0]} ${BASH_VERSINFO[1]}"' 2>/dev/null) 2>/dev/null && found=1
            fi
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
    if ! zb_required_software_missing; then
        printf 'zbuild cannot read its list of required software: %s\n' "$_ZB_REQSW_LIST" >&2
        [[ -n "$_ZB_REQSW_BAD" ]] && printf '  this line has no tabs: %s\n' "$_ZB_REQSW_BAD" >&2
        return 1
    fi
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
# command of each missing program. Returns 1 when something could not be
# installed here; the check that follows says what.
zb_required_software_install() {
    zb_required_software_missing || return 1
    [[ -z "$_ZB_REQSW_MISSING" ]] && return 0
    [[ "$OSTYPE" == darwin* ]] && command -v brew >/dev/null 2>&1 || return 1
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
        --install) zb_required_software_install; zb_required_software_check; exit $? ;;
        *)         zb_required_software_check; exit $? ;;
    esac
fi
