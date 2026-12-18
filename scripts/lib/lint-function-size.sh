#!/usr/bin/env bash
# scripts/lib/lint-function-size.sh — a function stays short (#2743, ADR-065 §6).
#
# A bash function in the engine's code — core/, scripts/ and plugins/ (their
# tests/ folders aside) and scripts/zbuild — longer than 250 lines fails, unless
# config/function-size-always-shrink.txt holds it: `<lines>|<path>|<function>`,
# one per function that was over 250 when the rule came in, with its length
# then. A listed function never grows past its count; one at or under 250, or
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

_LIMIT=250
_LIST_F="config/function-size-always-shrink.txt"
_ADR="ADR-065 §6"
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

# Every function's length, the longest when a file defines a name twice. A
# tracked file deleted but not staged has no functions; one that cannot be read
# fails the lint, never goes unmeasured.
_files="$(git -C "$ROOT" ls-files --cached --others --exclude-standard -- \
    'core/*.sh' 'scripts/*.sh' 'plugins/*.sh' scripts/zbuild ':!*/tests/*' ':!legacy-DoNotUse')"
_read=()
while IFS= read -r _p; do
    [[ -n "$_p" && -e "$ROOT/$_p" ]] || continue
    if [[ -r "$ROOT/$_p" ]]; then _read+=("$_p"); else _lfn_fail "$_p: cannot be read, so its functions are not measured ($_ADR)."; fi
done <<< "$_files"
_rows=""
if (( ${#_read[@]} )); then
    # shellcheck disable=SC2016  # the awk program is meant to be in single quotes
    _rows="$(cd "$ROOT" && awk '
        # A function still open when its file ends has an end the lint cannot find.
        function unclosed() { while (top > 0) { printf "%s|%s|open\n", pf, sn[top]; top-- } }
        FNR == 1 { unclosed(); top = 0; hd = ""; pn = ""; pf = FILENAME }
        # A heredoc body is text, not code: skipped to its terminator.
        hd != "" { l = $0; if (hdtab) sub(/^\t+/, "", l); if (l == hd) hd = ""; next }
        # `name()` alone, its brace on the next line at the same indent.
        pn != "" { if (index($0, pi) == 1 && substr($0, length(pi) + 1) ~ /^[{(][ \t]*(#.*)?$/) {
                       top++; sn[top] = pn; si[top] = pi; ss[top] = pl; sc[top] = (substr($0, length(pi) + 1, 1) == "(" ? ")" : "}"); pn = ""; next }
                   pn = "" }
        match($0, /^[ \t]*(function[ \t]+[^] \t()=;|&<>{}$"\047`[]+([ \t]*\(\))?|[^] \t()=;|&<>{}$"\047`[]+[ \t]*\(\))[ \t]*(#.*)?$/) {
            pi = $0; sub(/[^ \t].*$/, "", pi)
            pn = $0; sub(/^[ \t]*(function[ \t]+)?/, "", pn); sub(/[ \t(].*$/, "", pn); pl = FNR; next
        }
        match($0, /^[ \t]*(function[ \t]+[^] \t()=;|&<>{}$"\047`[]+([ \t]*\(\))?|[^] \t()=;|&<>{}$"\047`[]+[ \t]*\(\))[ \t]*[{(]([ \t]|$)/) {
            # A one-line function (its body closed on the same line) is not measured.
            if ($0 ~ /[ \t;&][})][ \t]*(#.*)?$/) next
            ind = $0; sub(/[^ \t].*$/, "", ind)
            nm = $0; sub(/^[ \t]*(function[ \t]+)?/, "", nm); sub(/[ \t(].*$/, "", nm)
            op = $0; sub(/^[ \t]*(function[ \t]+)?[^ \t(]+([ \t]*\(\))?[ \t]*/, "", op); op = substr(op, 1, 1)
            # A `( … )` body follows `()`; `function name(` is awk text, not bash.
            if (op == "(" && $0 !~ /\(\)[ \t]*\(/) next
            top++; sn[top] = nm; si[top] = ind; ss[top] = FNR; sc[top] = (op == "(" ? ")" : "}"); next
        }
        top > 0 && index($0, si[top] sc[top]) == 1 && substr($0, length(si[top]) + 2, 1) !~ /[A-Za-z0-9_]/ {
            printf "%s|%s|%d\n", FILENAME, sn[top], FNR - ss[top] + 1; top--; next
        }
        # A heredoc starts here (not a <<< here-string): its word, quoted or not.
        match($0, /(^|[^<])<<-?[ \t]*["\047]?[A-Za-z_][A-Za-z0-9_]*["\047]?/) {
            w = substr($0, RSTART, RLENGTH); sub(/^[^<]*<</, "", w)
            hdtab = (substr(w, 1, 1) == "-"); sub(/^-?[ \t]*/, "", w); gsub(/["\047]/, "", w); hd = w
        }
        END { unclosed() }' "${_read[@]}")" || { _lfn_fail "awk failed reading the code, so functions are not measured ($_ADR)."; exit 1; }
fi
while IFS='|' read -r _p _f _n; do
    [[ -n "$_p" ]] || continue
    if [[ "$_n" == open ]]; then
        _lfn_fail "$_p: $_f has no closing brace the lint can find, so it is not measured. Put its closing } on a line of its own ($_ADR)."
        continue
    fi
    [[ -n "${_len[$_p|$_f]:-}" && "${_len[$_p|$_f]}" -ge "$_n" ]] || _len["$_p|$_f"]="$_n"
done <<< "$_rows"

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
if [[ -z "$_base" ]]; then
    printf '::warning file=%s::lint-function-size: no commit the branch started from was found; additions to the list and raised counts are not checked (%s).\n' "$_LIST_F" "$_ADR" >&2
elif git -C "$ROOT" cat-file -e "$_base:$_LIST_F" 2>/dev/null; then
    _lfn_read_list "$(git -C "$ROOT" show "$_base:$_LIST_F")" _brec "$_LIST_F (at $_base)"
    # A file the branch moved keeps its entry: git's rename names its old path.
    declare -A _from=()
    while IFS=$'\t' read -r _st _old _new; do
        [[ "$_st" == R* ]] && _from[$_new]="$_old"
    done < <(git -C "$ROOT" diff -M --name-status --diff-filter=R "$_base" -- 2>/dev/null || true)
    for _k in "${!_rec[@]}"; do
        _bk="$_k"; _p="${_k%|*}"
        [[ -z "${_brec[$_k]:-}" && -n "${_from[$_p]:-}" ]] && _bk="${_from[$_p]}|${_k##*|}"
        if [[ -z "${_brec[$_bk]:-}" ]]; then
            _lfn_fail "$_LIST_F: $_k was added. Nothing is added to this list; split the function ($_ADR)."
        elif (( ${_rec[$_k]} > ${_brec[$_bk]} )); then
            _lfn_fail "$_LIST_F: ${_k##*|}'s count rose from ${_brec[$_bk]} to ${_rec[$_k]}. A count only goes down ($_ADR)."
        fi
    done
fi

exit "$_bad"
