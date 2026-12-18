#!/usr/bin/env bash
# scripts/lib/lint-adr-citations.sh — every ADR citation names an ADR, and a
# section, that exist (ADR-066 §5).
#
# Reads every tracked file but the frozen legacy tree, the dated audits and the
# changelog (they record history as written) for `ADR-nnn` and `ADR-nnn §n`;
# ADR-9xx numbers are kept for test fixtures, in tests/ only.
# The ADR must be a file in docs/adr; the section must be a `### §n` heading in
# it. One git grep for the whole tree.
#
# Usage: bash scripts/lib/lint-adr-citations.sh [repo_root]
# Exit:  0 = every citation resolves; 1 = one does not, each named.
set -euo pipefail

ROOT="${1:-$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd)}"
ADR_DIR="$ROOT/docs/adr"
[[ -d "$ADR_DIR" ]] || { echo "lint-adr-citations: no $ADR_DIR" >&2; exit 1; }

declare -A _adr=() _sec=()
for f in "$ADR_DIR"/ADR-[0-9][0-9][0-9]-*.md; do
    [[ -f "$f" ]] || continue
    n="${f##*/}"; n="${n:0:7}"
    _adr["$n"]=1
    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ "$line" =~ ^'### §'([0-9]+[a-z]?)[[:space:]] ]] && _sec["$n §${BASH_REMATCH[1]}"]=1
    done < "$f"
done

bad=0 seen=0 rc=0
# A citation and every section after it in a list or range: §4, §6 · §4–§8 · §4/§6.
hits="$(git -C "$ROOT" grep -noE 'ADR-[0-9]{3}( §[0-9]+[a-z]?((, | and |/|–|-| )§[0-9]+[a-z]?)*)?' -- . \
    ':!legacy-DoNotUse' ':!docs/audits' ':!CHANGELOG.md' 2>/dev/null)" || rc=$?
# git grep exits 1 when nothing matches; anything else is a failure, never a pass.
(( rc <= 1 )) || { echo "lint-adr-citations: git grep failed (rc $rc) in $ROOT" >&2; exit 1; }
# A citation wrapped onto the next line (`… ADR-067` / `# §5 …`) is read as one.
# Each grep's failure (not its "no match", rc 1) fails the lint.
# Output NULs become \001 inside the capture: a bash string cannot hold a NUL.
_grep() { local _o _r; _o="$(git -C "$ROOT" grep "$@" -- . ':!legacy-DoNotUse' ':!docs/audits' ':!CHANGELOG.md' 2>/dev/null | tr '\0' '\001'; exit "${PIPESTATUS[0]}")" && _r=0 || _r=$?
    (( _r <= 1 )) || { echo "lint-adr-citations: git grep failed (rc $_r) in $ROOT" >&2; exit 1; }
    printf '%s' "$_o"
}
wrapped="$(_grep -z -n -A1 -E 'ADR-[0-9]{3}[[:space:]]*$')" || exit 1
malformed="$(_grep -noE $'ADR-[0-9]{3}(§| § | §§|, §| §[0-9]+[a-z]?[–-][0-9]| section [0-9]|\xc2\xa0)')" || exit 1
while IFS=$'\001' read -r f n t; do
    [[ -n "$f" && -n "$n" ]] || continue
    if [[ "$f" == "${pf:-}" && "$n" == "$(( ${pn:-0} + 1 ))" && "$t" =~ ^[[:space:]#/*-]*(§[0-9]+[a-z]?((, | and |/|–|-| )§[0-9]+[a-z]?)*) ]]; then
        hits+=$'\n'"$pf:$pn:${pt##*[!A-Z0-9-]} ${BASH_REMATCH[1]}"
    fi
    pf="" pn="" pt=""
    [[ "$t" =~ ADR-[0-9]{3}[[:space:]]*$ ]] && { pf="$f" pn="$n" pt="${t%"${t##*[![:space:]]}"}"; }
done <<< "$wrapped"
# A citation not in the one form: its section would go unchecked.
while IFS= read -r hit; do
    [[ -n "$hit" ]] || continue
    echo "lint-adr-citations: ${hit%%:ADR-*} — write it as ADR-nnn §n (a list: §n, §m; a range: §n–§m)" >&2
    bad=$((bad + 1))
done <<< "$malformed"
while IFS= read -r hit; do
    [[ -n "$hit" ]] || continue
    seen=$((seen + 1))
    cite="${hit#*:}"; cite="${cite#*:}"; where="${hit%:"$cite"}"
    num="${cite:0:7}"
    [[ "$num" == ADR-9* && "$where" == tests/* ]] && continue   # ADR-9xx: a test's fixture
    if [[ -z "${_adr[$num]:-}" ]]; then
        echo "lint-adr-citations: $where cites $cite — there is no $num in docs/adr" >&2
        bad=$((bad + 1)); continue
    fi
    rest="${cite:7}"
    while [[ "$rest" =~ §([0-9]+[a-z]?) ]]; do
        sec="${BASH_REMATCH[1]}"; rest="${rest#*"§$sec"}"
        if [[ -z "${_sec[$num §$sec]:-}" ]]; then
            echo "lint-adr-citations: $where cites $num §$sec — $num has no section §$sec" >&2
            bad=$((bad + 1))
        fi
    done
done <<< "$hits"

if (( bad > 0 )); then
    echo "lint-adr-citations: $bad citation(s) name an ADR or section that does not exist" >&2
    exit 1
fi
echo "lint-adr-citations: $seen citation(s) checked, each names an ADR and section that exist"
