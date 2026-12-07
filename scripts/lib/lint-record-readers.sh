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

declare -A owner=() towner=()   # kind / result topic -> its plugin folder, relative to ROOT
bad=0
for m in "$ROOT"/plugins/*/*/manifest.yaml; do
    [[ -f "$m" ]] || continue
    rs=""; zb_manifest_readers_v rs "$m"
    d="${m%/manifest.yaml}"; d="${d#"$ROOT"/}"
    while read -r w k _p; do
        [[ -n "$k" ]] || continue
        if [[ "$w" == topic ]]; then
            if [[ -n "${towner[$k]:-}" ]]; then
                printf 'lint-record-readers: %s is provided by %s and %s: a result topic has one provider, whose reader reads it (a shape several stages write stays shared)\n' "$k" "${towner[$k]}" "$d" >&2
                bad=$((bad + 1))
            else towner[$k]="$d"; fi
            continue
        fi
        if [[ -n "${owner[$k]:-}" ]]; then
            printf 'lint-record-readers: %s is created by %s and %s: a kind has one creator, whose reader reads it\n' "$k" "${owner[$k]}" "$d" >&2
            bad=$((bad + 1)); continue
        fi
        owner[$k]="$d"
    done <<< "$rs"
done
if (( ${#owner[@]} == 0 )); then
    (( bad > 0 )) && exit 1
    printf 'lint-record-readers: no stage declares a records reader\n'; exit 0
fi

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

# A function a reader defines (its lib/reader*.sh) is defined nowhere outside
# its plugin, but as the stand-in that loads the reader (_eo_reader ...): a
# stage's records and results are read with its reader, never a copy.
declare -A fowner=()
declare -A rdirs=()
for k in "${!owner[@]}"; do rdirs[${owner[$k]}]=1; done
for k in "${!towner[@]}"; do rdirs[${towner[$k]}]=1; done
for d in "${!rdirs[@]}"; do
    fl="$(grep -hoE '^[A-Za-z_][A-Za-z0-9_]*\(\)' "$ROOT/$d"/lib/reader*.sh 2>/dev/null)" || true
    while IFS= read -r fn; do [[ -n "$fn" ]] && fowner[${fn%()}]="$d"; done <<< "$fl"
done
if (( ${#fowner[@]} > 0 )); then
    alt=""; for fn in "${!fowner[@]}"; do alt+="${alt:+|}$fn"; done
    defs="$(grep -rnE --include='*.sh' "^[[:space:]]*($alt)\(\)" "$ROOT/plugins" "$ROOT/scripts" "$ROOT/core" 2>/dev/null)" || true
    while IFS= read -r h; do
        [[ -n "$h" ]] || continue
        f="${h%%:*}"; rel="${f#"$ROOT"/}"; line="${h#*:}"; line="${line#*:}"
        [[ "$rel" == */tests/* || "$line" == *"_eo_reader "* ]] && continue
        [[ "$line" =~ ^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*)\(\) ]] || continue
        fn="${BASH_REMATCH[1]}"; d="${fowner[$fn]:-}"
        [[ -n "$d" && "$rel" != "$d/"* ]] || continue
        printf 'lint-record-readers: %s defines %s, which %s'"'"'s reader defines: use the reader (zb_reader_load)\n' "$rel" "$fn" "$d" >&2
        bad=$((bad + 1))
    done <<< "$defs"
fi

if (( bad > 0 )); then
    printf 'lint-record-readers: %d problem(s)\n' "$bad" >&2
    exit 1
fi
printf 'lint-record-readers: each stage'"'"'s records read only through its reader (%d kind(s))\n' "${#owner[@]}"
