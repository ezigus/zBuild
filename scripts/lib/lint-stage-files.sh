#!/usr/bin/env bash
# scripts/lib/lint-stage-files.sh — what a stage is lives in its stage file
# (ADR-054).
#
# Fails, naming each: a stage a template runs (its flow, the stages its maps
# list, always_run) with no stage file, config/stages/<stage>.yaml; a stage
# file whose id is not its name, or whose runs: names no plugin; the manifest
# of a plugin a stage runs holding a stage's key (description, id_prefix,
# takes, records, calls, personas, results, outputs, config) or a role
# (provides.role); a stage file the
# engine's manifest checks (validate_manifest) refuse, read with the manifest
# of the plugin it runs, as the two were one file before. runs: is read as the
# engine reads it (zb_manifest_code_dir_v). A plugin no stage runs (a backend:
# a cache, an orchestrator) keeps its own settings.
#
# Usage: bash scripts/lib/lint-stage-files.sh [repo_root]
# Exit:  0 clean; 1 one or more faults.
set -euo pipefail

_LSF_ENGINE="$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd)"
ROOT="${1:-$_LSF_ENGINE}"
# shellcheck source=./helpers.sh
source "$_LSF_ENGINE/scripts/lib/helpers.sh"
# shellcheck source=../../core/pipeline/template.sh
source "$_LSF_ENGINE/core/pipeline/template.sh"
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$_LSF_ENGINE/core/pipeline/input-resolve.sh"
# shellcheck source=../../core/plugin-registry/registry.sh
source "$_LSF_ENGINE/core/plugin-registry/registry.sh" >/dev/null 2>&1

bad=0
_LSF_TMP="$(mktemp)"; trap 'rm -f "$_LSF_TMP"' EXIT
_say() { printf '%s\n' "$1" >&2; bad=1; }

declare -A plugin=() ran=()
for m in "$ROOT"/plugins/*/*/manifest.yaml; do
    [[ -f "$m" ]] || continue
    while IFS= read -r l || [[ -n "$l" ]]; do
        [[ "$l" =~ ^id:[[:space:]]*[\"\']?([A-Za-z0-9_.-]+) ]] && { plugin[${BASH_REMATCH[1]}]="$m"; break; }
    done < "$m"
done

for f in "$ROOT"/config/stages/*.yaml; do
    [[ -f "$f" ]] || continue
    name="${f##*/}"; name="${name%.yaml}"; id=""; runs=""
    while IFS= read -r l || [[ -n "$l" ]]; do
        [[ -z "$id" && "$l" =~ ^id:[[:space:]]*[\"\']?([A-Za-z0-9_.-]+) ]] && id="${BASH_REMATCH[1]}"
        [[ -z "$runs" && "$l" =~ ^runs:[[:space:]]*\"?([A-Za-z0-9_.-]+)\"?[[:space:]]*$ ]] && runs="${BASH_REMATCH[1]}"
    done < "$f"
    [[ "$id" == "$name" ]] || _say "config/stages/$name.yaml: its id is ${id:-missing}, not $name"
    if [[ -z "$runs" ]]; then
        _say "config/stages/$name.yaml: names no plugin it runs (runs:)"
    elif [[ -z "${plugin[$runs]:-}" ]]; then
        _say "config/stages/$name.yaml: runs $runs, which is no plugin"
    else
        ran[$runs]=1
        # The pair as the one manifest it was: the plugin's, then the stage's keys.
        { cat "${plugin[$runs]}"; grep -vE '^(id|runs):' "$f" || true; } > "$_LSF_TMP"
        while IFS= read -r l; do
            [[ "$l" == *"validate_manifest("*"): "* ]] && _say "config/stages/$name.yaml: ${l#*): }"
        done < <(validate_manifest "$_LSF_TMP" 2>&1 >/dev/null || true)
    fi
done

for p in "${!ran[@]}"; do
    m="${plugin[$p]}"; inp=0
    while IFS= read -r l || [[ -n "$l" ]]; do
        [[ "$l" =~ ^(description|id_prefix|takes|records|calls|personas|results|outputs|config): ]] \
            && _say "${m#"$ROOT"/}: holds ${BASH_REMATCH[1]}:, a stage's key; it goes in the stage's file"
        [[ "$l" =~ ^[^[:space:]#] ]] && { [[ "$l" == provides:* ]] && inp=1 || inp=0; }
        (( inp )) && [[ "$l" =~ ^[[:space:]]+role: ]] \
            && _say "${m#"$ROOT"/}: gives provides.role, which is gone for a stage (its stage file names it)"
    done < "$m"
done

for t in "$ROOT"/config/templates/*.yaml; do
    [[ -f "$t" ]] || continue
    if ! load_template "$t" >/dev/null 2>&1; then
        _say "${t#"$ROOT"/}: does not load"
        continue
    fi
    flow=(); template_flow_stages_v flow
    for s in ${flow[@]+"${flow[@]}"} ${_TPL_ALWAYS_RUN[@]+"${_TPL_ALWAYS_RUN[@]}"}; do
        [[ -f "$ROOT/config/stages/$s.yaml" ]] \
            || _say "${t#"$ROOT"/}: stage $s has no stage file (config/stages/$s.yaml)"
    done
done
exit "$bad"
