#!/usr/bin/env bash
# scripts/lib/lint-function-size.sh — a function stays short (#2743, ADR-076 §5).
#
# A bash function in the engine's code — core/, scripts/ and plugins/ (their
# tests/ folders aside) and scripts/zbuild — longer than 150 lines fails, unless
# config/function-size-always-shrink.txt holds it: `<lines>|<path>|<function>`,
# one per function that was over 150 when the rule came in, with its length
# then. A listed function never grows past its count; one at or under 150, or
# no longer there, fails until its entry is removed. Against the commit the
# branch started from, nothing is added to the list and no count rises.
#
# A function runs from its `name() {` (or `function name {`) line to the `}`
# at the start of a line with the same indent, both counted; one defined inside
# another is measured on its own, and the outer one counts all its lines. A
# one-line function is not measured. legacy-DoNotUse/ is not read.
#
# Usage: bash scripts/lib/lint-function-size.sh [repo_root]
# Exit:  0 clean; 1 one or more functions or entries break the rule.
set -euo pipefail

_LFN_HERE="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
ROOT="${1:-$(cd "$_LFN_HERE/../.." && pwd)}"
# shellcheck source=./merge-base.sh
source "$_LFN_HERE/merge-base.sh"

_LIMIT=150
_LIST_F="config/function-size-always-shrink.txt"
_ADR="ADR-076 §5"
_bad=0
_lfn_fail() { printf 'lint-function-size: %s\n' "${1//[[:cntrl:]]/?}" >&2; _bad=1; }

# _lfn_read_list <text> <assoc> <what> — the list's entries, keyed path|name.
_lfn_read_list() {
    local -n _rl="$2"; local _l
    while IFS= read -r _l; do
        [[ -z "${_l//[[:space:]]/}" || "$_l" == \#* ]] && continue
        if [[ "$_l" =~ ^([1-9][0-9]{0,8})\|([^|]+)\|([A-Za-z_][A-Za-z0-9_:.-]*)$ ]]; then
            _rl["${BASH_REMATCH[2]}|${BASH_REMATCH[3]}"]="${BASH_REMATCH[1]}"
        else
            _lfn_fail "$3: \"$_l\" is not \`<lines>|<path>|<function>\` ($_ADR)."
        fi
    done <<< "$1"
}

declare -A _rec=() _brec=() _len=()
_list_text=""
[[ -f "$ROOT/$_LIST_F" ]] && _list_text="$(cat "$ROOT/$_LIST_F")"
_lfn_read_list "$_list_text" _rec "$_LIST_F"

# Every function's length, the longest when a file defines a name twice.
_files="$(git -C "$ROOT" ls-files --cached --others --exclude-standard -- \
    'core/*.sh' 'scripts/*.sh' 'plugins/*.sh' scripts/zbuild ':!*/tests/*' ':!legacy-DoNotUse')"
if [[ -n "$_files" ]]; then
    # shellcheck disable=SC2016  # the awk program is meant to be in single quotes
    while IFS='|' read -r _p _f _n; do
        [[ -n "${_len[$_p|$_f]:-}" && "${_len[$_p|$_f]}" -ge "$_n" ]] || _len["$_p|$_f"]="$_n"
    done < <(cd "$ROOT" && tr '\n' '\0' <<< "$_files" | xargs -0 awk '
        FNR == 1 { top = 0 }
        match($0, /^[ \t]*(function[ \t]+[A-Za-z_][A-Za-z0-9_:.-]*([ \t]*\(\))?|[A-Za-z_][A-Za-z0-9_:.-]*[ \t]*\(\))[ \t]*\{[ \t]*$/) {
            ind = $0; sub(/[^ \t].*$/, "", ind)
            nm = $0; sub(/^[ \t]*(function[ \t]+)?/, "", nm); sub(/[ \t(].*$/, "", nm)
            top++; sn[top] = nm; si[top] = ind; ss[top] = FNR; next
        }
        top > 0 && index($0, si[top] "}") == 1 && substr($0, length(si[top]) + 2, 1) !~ /[A-Za-z0-9_]/ {
            printf "%s|%s|%d\n", FILENAME, sn[top], FNR - ss[top] + 1; top--
        }')
fi

for _k in "${!_len[@]}"; do
    _c="${_len[$_k]}"; _p="${_k%|*}"; _f="${_k##*|}"
    if [[ -n "${_rec[$_k]:-}" ]]; then
        _r="${_rec[$_k]}"
        if (( _c > _r )); then
            _lfn_fail "$_p: $_f is $_c lines, more than the $_LIST_F count of $_r. A listed function never grows ($_ADR)."
        elif (( _c <= _LIMIT )); then
            _lfn_fail "$_p: $_f is $_c lines, at or under $_LIMIT now — remove its entry from $_LIST_F ($_ADR)."
        fi
    elif (( _c > _LIMIT )); then
        _lfn_fail "$_p: $_f is $_c lines, over $_LIMIT. Split it into named steps ($_ADR)."
    fi
done
for _k in "${!_rec[@]}"; do
    [[ -n "${_len[$_k]:-}" ]] || _lfn_fail "${_k%|*}: ${_k##*|} is not there — remove its entry from $_LIST_F ($_ADR)."
done

# Against the commit the branch started from: nothing added, no count raised.
_base=""; zbuild_resolve_merge_base_v _base "$ROOT"
if [[ -n "$_base" ]] && git -C "$ROOT" cat-file -e "$_base:$_LIST_F" 2>/dev/null; then
    _lfn_read_list "$(git -C "$ROOT" show "$_base:$_LIST_F")" _brec "$_LIST_F (at $_base)"
    for _k in "${!_rec[@]}"; do
        if [[ -z "${_brec[$_k]:-}" ]]; then
            _lfn_fail "$_LIST_F: $_k was added. Nothing is added to this list; split the function ($_ADR)."
        elif (( ${_rec[$_k]} > ${_brec[$_k]} )); then
            _lfn_fail "$_LIST_F: ${_k##*|}'s count rose from ${_brec[$_k]} to ${_rec[$_k]}. A count only goes down ($_ADR)."
        fi
    done
fi

exit "$_bad"
