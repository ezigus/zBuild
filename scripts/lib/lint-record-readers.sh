#!/usr/bin/env bash
# scripts/lib/lint-record-readers.sh — a stage's records are read with that
# stage's own reader (decided with the user 2026-12-07; ADR-077 amendment).
#
# A stage that declares a reader (records: reader: <file>) owns the meaning of
# the kinds it creates (finding aside: the shared kind, read by the record
# library). Any file outside its plugin that selects one of those kinds
# (.kind == "<kind>") is a copy of its reader: it fails, named. Tests are not
# read (they make and read records to check them).
#
# Usage: bash scripts/lib/lint-record-readers.sh [repo_root]
# Exit:  0 = every stage's records read only through its reader; 1 = a copy.
set -euo pipefail

ROOT="${1:-$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd)}"
# shellcheck source=./manifest-records.sh
source "$ROOT/scripts/lib/manifest-records.sh" 2>/dev/null \
    || source "${BASH_SOURCE[0]%/*}/manifest-records.sh"

declare -A owner=()   # kind -> its plugin folder, relative to ROOT
bad=0
for m in "$ROOT"/plugins/*/*/manifest.yaml; do
    [[ -f "$m" ]] || continue
    rd=""; zb_manifest_records_reader_v rd "$m"
    [[ -n "$rd" ]] || continue
    cr=""; zb_manifest_records_v cr "$m" creates
    d="${m%/manifest.yaml}"; d="${d#"$ROOT"/}"
    for k in $cr; do
        [[ "$k" == finding ]] && continue
        if [[ -n "${owner[$k]:-}" ]]; then
            printf 'lint-record-readers: %s is created by %s and %s: a kind has one creator, whose reader reads it\n' "$k" "${owner[$k]}" "$d" >&2
            bad=$((bad + 1)); continue
        fi
        owner[$k]="$d"
    done
done
(( ${#owner[@]} > 0 )) || { printf 'lint-record-readers: no stage declares a reader\n'; exit "$(( bad > 0 ))"; }

# Every line, in every .sh under plugins/, scripts/ and core/ (tests aside),
# that names kind (not kinds: a finding names the kinds that must change) and
# one of these kinds quoted — any spelling of the comparison (==, !=, IN, the
# kind first, a JSON form) — in one look.
alt=""; for k in "${!owner[@]}"; do alt+="${alt:+|}${k//./\\.}"; done
q="\\\\?\"($alt)\\\\?\""
hits="$(grep -rnE --include='*.sh' "kind[^s].*$q|$q.*kind([^s]|\$)" "$ROOT/plugins" "$ROOT/scripts" "$ROOT/core" 2>/dev/null)" || true
declare -A seen=()
while IFS= read -r h; do
    [[ -n "$h" ]] || continue
    f="${h%%:*}"; rel="${f#"$ROOT"/}"; line="${h#*:}"; line="${line#*:}"
    [[ "$rel" == */tests/* ]] && continue
    for k in "${!owner[@]}"; do
        [[ "$rel" == "${owner[$k]}/"* ]] && continue
        [[ "$line" =~ \\?\"$k\\?\" ]] || continue
        [[ -n "${seen[$rel|$k]:-}" ]] && continue
        seen[$rel|$k]=1
        printf 'lint-record-readers: %s reads %s records: read them with the reader %s declares (zb_reader_load %s)\n' "$rel" "$k" "${owner[$k]}" "$k" >&2
        bad=$((bad + 1))
    done
done <<< "$hits"

if (( bad > 0 )); then
    printf 'lint-record-readers: %d problem(s)\n' "$bad" >&2
    exit 1
fi
printf 'lint-record-readers: each stage'"'"'s records read only through its reader (%d kind(s))\n' "${#owner[@]}"
