#!/usr/bin/env bash
# scripts/lib/lint-output-types.sh — the engine's standard output types
# (config/output-types.json, ADR-077) as manifests and stage files declare
# them: every output names a type, and only a stage's primary output is its one
# output file (stage-output.json@1: its verdict, then its records; #2754). An output of any other type is not the engine's
# concern (audit F24/D8): it is kept as an artifact, unchecked. The check
# names types, never a stage.
#
# Usage: bash scripts/lib/lint-output-types.sh [repo_root]
# Exit:  0 clean; 1 an output with no type, or a stage-output.json@1 not primary.
set -euo pipefail

ROOT="${1:-$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd)}"
# shellcheck source=./helpers.sh
source "${BASH_SOURCE[0]%/*}/helpers.sh"

bad=0
_fail() { printf 'lint-output-types: %s\n' "$1" >&2; bad=$((bad + 1)); }

# Each output's declared type, read as the engine's check reads it.
# shellcheck source=../../core/plugin-registry/output-paths.sh
source "$(cd "${BASH_SOURCE[0]%/*}/../../core/plugin-registry" && pwd)/output-paths.sh"
# A stage's outputs are in its stage file; a plugin no stage runs keeps its own
# in its manifest (ADR-054 §1, §2).
for m in "$ROOT"/config/stages/*.yaml "$ROOT"/plugins/*/*/manifest.yaml; do
    [[ -f "$m" ]] || continue
    rel="${m#"$ROOT"/}"; rows=""; _registry_output_rows_v rows "$m" || continue
    while IFS=$'\x1f' read -r oid _p t _rq _pr _; do
        [[ -n "$oid$_p$t" ]] || continue
        if [[ -z "$t" ]]; then
            _fail "$rel: ${oid:-an output} declares no type: give it a standard type (config/output-types.json)"
            continue
        fi
        if [[ "$t" == stage-output.json@1 && "$_pr" != true ]]; then
            _fail "$rel: ${oid:-an output} is of type stage-output.json@1 but is not the stage's primary output: a stage has one output file"
        fi
    done <<< "$rows"
done

if (( bad > 0 )); then
    printf 'lint-output-types: %d problem(s)\n' "$bad" >&2
    exit 1
fi
printf 'lint-output-types: every output names a type, and only a primary output is a result\n'
