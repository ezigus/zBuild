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
for m in "$ROOT"/plugins/*/*/manifest.yaml; do
    [[ -f "$m" ]] || continue
    rd=""; zb_manifest_records_reader_v rd "$m"
    [[ -n "$rd" ]] || continue
    cr=""; zb_manifest_records_v cr "$m" creates
    d="${m%/manifest.yaml}"; d="${d#"$ROOT"/}"
    for k in $cr; do [[ "$k" == finding ]] || owner[$k]="$d"; done
done

bad=0 files=0
for f in "$ROOT"/plugins/*/*/*.sh "$ROOT"/plugins/*/*/lib/*.sh "$ROOT"/scripts/*.sh "$ROOT"/scripts/lib/*.sh "$ROOT"/core/*/*.sh; do
    [[ -f "$f" ]] || continue
    rel="${f#"$ROOT"/}"
    [[ "$rel" == */tests/* ]] && continue
    files=$((files + 1))
    c=""; IFS= read -r -d '' c < "$f" || true
    for k in "${!owner[@]}"; do
        [[ "$rel" == "${owner[$k]}/"* ]] && continue
        re="kind[[:space:]]*==[[:space:]]*\\\\?\"$k\\\\?\""
        re2="\"kind\\\\?\":\\\\?\"$k\\\\?\""
        [[ "$c" =~ $re || "$c" =~ $re2 ]] || continue
        printf 'lint-record-readers: %s reads %s records: read them with the reader %s declares (zb_reader_load %s)\n' "$rel" "$k" "${owner[$k]}" "$k" >&2
        bad=$((bad + 1))
    done
done

if (( bad > 0 )); then
    printf 'lint-record-readers: %d copy(ies) of a stage'"'"'s reader in %d file(s)\n' "$bad" "$files" >&2
    exit 1
fi
printf 'lint-record-readers: %d file(s) read each stage'"'"'s records only through its reader\n' "$files"
