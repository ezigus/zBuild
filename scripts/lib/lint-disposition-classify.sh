#!/usr/bin/env bash
# scripts/lib/lint-disposition-classify.sh — #1959 (shipped in #2129)
#
# The manifest is the source of truth for what a plugin can put on its
# failures[] channel; scripts/lib/acceptance-disposition.sh is the engine's
# reader. Nothing checked the two agree, so the table drifted five times
# (#1583, #1585, #1686, #1670, #2097) and every drift was found the same way:
# a run halted `terminal` on a class nobody had named, then a one-line patch.
#
# For every plugin whose plugin.sh writes failures[] (`failures+=(`) it asserts,
# of each stage file that runs it (config: is a stage's, ADR-054; the plugin's
# manifest when no stage runs it):
#   1. `config.valid_failure_classes` is declared (absent is a failure); and
#   2. every declared class maps to a disposition.
# Mirrors lint-verdict-classify.sh (#1708).
#
# Usage: bash scripts/lib/lint-disposition-classify.sh [plugins_root]
# Exit:  0 = every declared class classifies; 1 = at least one violation.
set -euo pipefail

_LDC_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
_LDC_ROOT="$(cd "$_LDC_DIR/../.." && pwd)"
PLUGINS_ROOT="${1:-$_LDC_ROOT/plugins}"

if [[ ! -d "$PLUGINS_ROOT" ]]; then
    echo "lint-disposition-classify: plugins root not found: $PLUGINS_ROOT" >&2
    exit 1
fi

# shellcheck source=./acceptance-disposition.sh
source "$_LDC_DIR/acceptance-disposition.sh"

# _ldc_classes <manifest> → "absent" | "empty" | "list <c1> <c2> …" (block list under config:)
_ldc_classes() {
    awk '
        /^config:[[:space:]]*$/ { in_cfg=1; next }
        in_cfg && /^[a-zA-Z_]/  { in_cfg=0 }
        in_cfg && /^[[:space:]]*valid_failure_classes:/ { found=1; in_list=1; next }
        in_cfg && in_list && /^[[:space:]]+-[[:space:]]*[^[:space:]]/ {
            v=$0; sub(/^[[:space:]]*-[[:space:]]*/, "", v); sub(/[[:space:]]*#.*$/, "", v)
            gsub(/[[:space:]]*$/, "", v); if (v != "") vals[n++]=v; next
        }
        in_cfg && in_list && /^[[:space:]]*#/ { next }
        in_cfg && in_list && /^[[:space:]]+[^-[:space:]]/ { in_list=0 }
        END {
            if (!found) { print "absent"; exit }
            # An explicit `[]` or a bare key is "writes none" — say so, rather
            # than emitting a bare "list" the caller would read as a class.
            if (n == 0) { print "empty"; exit }
            printf "list"; for (i = 0; i < n; i++) printf " %s", vals[i]; printf "\n"
        }
    ' "$1"
}

# The stage files: where a stage's config: is (ADR-054).
STAGES_ROOT="${ZBUILD_STAGES_ROOT:-$_LDC_ROOT/config/stages}"
# _ldc_config_files <plugin id> <manifest> — the stage files that run the
# plugin, one a line; the manifest itself when none does.
_ldc_config_files() {
    local f l any=0
    for f in "$STAGES_ROOT"/*.yaml; do
        [[ -f "$f" ]] || continue
        while IFS= read -r l || [[ -n "$l" ]]; do
            [[ "$l" =~ ^runs:[[:space:]]*\"?([A-Za-z0-9_-]+) ]] || continue
            [[ "${BASH_REMATCH[1]}" == "$1" ]] && { printf '%s\n' "$f"; any=1; }
            break
        done < "$f"
    done
    (( any )) || printf '%s\n' "$2"
}

violations=0
checked=0
while IFS= read -r manifest; do
    _dir="$(dirname "$manifest")"
    [[ -f "$_dir/plugin.sh" ]] || continue
    # The plugin's code: plugin.sh and its lib/ (#2372: the acceptance check
    # lives in plugins/tool/test/lib/).
    _ldc_files=("$_dir/plugin.sh"); for _f in "$_dir"/lib/*.sh; do [[ -f "$_f" ]] && _ldc_files+=("$_f"); done
    grep -q 'failures+=(' "${_ldc_files[@]}" 2>/dev/null || continue
    while IFS= read -r cfg; do
        checked=$((checked + 1))
        plugin_rel="${cfg#"$_LDC_ROOT"/}"
        state="$(_ldc_classes "$cfg")"
        case "$state" in
            absent)
                echo "✗ $plugin_rel: its code writes failures[] but it declares no config.valid_failure_classes" >&2
                violations=$((violations + 1))
                ;;
            empty)
                : # explicit "writes no class" — nothing to classify
                ;;
            list*)
                _ldc_list=()
                read -ra _ldc_list <<< "${state#list }"
                for c in "${_ldc_list[@]+"${_ldc_list[@]}"}"; do
                    if [[ -z "$(_ag_failure_class_disposition "$c")" ]]; then
                        echo "✗ $plugin_rel: declares failure class '$c', which scripts/lib/acceptance-disposition.sh does not map" >&2
                        echo "    add a row (recoverable | advisory | terminal) or correct the file." >&2
                        violations=$((violations + 1))
                    fi
                done
                ;;
        esac
    done < <(_ldc_config_files "${_dir##*/}" "$manifest")
done < <(find "$PLUGINS_ROOT" -name manifest.yaml -type f -not -path '*/tests/*' | sort)

if [[ "$checked" -eq 0 ]]; then
    echo "lint-disposition-classify: no failures[] writer found under $PLUGINS_ROOT — a vacuous pass is not a pass" >&2
    exit 1
fi
if [[ "$violations" -gt 0 ]]; then
    echo "lint-disposition-classify: $violations violation(s) across $checked file(s)" >&2
    exit 1
fi
echo "lint-disposition-classify: $checked file(s) checked, all declared failure classes classify"
