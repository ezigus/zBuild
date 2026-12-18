#!/usr/bin/env bash
# core/pipeline/dispatch.sh — plugin dispatch helpers extracted from runner.sh
# (issue #279). Resolves stage name → plugin directory via the registry.
# No behavior change from the original runner-embedded version.

[[ -n "${_ZBUILD_DISPATCH_LOADED:-}" ]] && return 0
_ZBUILD_DISPATCH_LOADED=1
# A stage's file and the plugin it runs (ADR-054).
# shellcheck source=/dev/null
declare -F _inputs_stage_manifest_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../plugin-registry/manifest-index.sh"

_ZBUILD_DISPATCH_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
_ZBUILD_DISPATCH_ROOT="$(cd "$_ZBUILD_DISPATCH_DIR/../.." && pwd)"

# Depends on yaml_get and discover_plugins — both in
# core/plugin-registry/registry.sh. Re-source defensively if either is
# absent so the file is self-contained when tests source dispatch.sh
# directly. (Copilot caught on #280: yaml_get is NOT in helpers.sh.)
if ! declare -F yaml_get >/dev/null 2>&1 || ! declare -F discover_plugins >/dev/null 2>&1; then
    source "$_ZBUILD_DISPATCH_ROOT/core/plugin-registry/registry.sh"
fi

# resolve_stage_plugin <stage> [plugins_root] — the folder of the plugin the
# stage's file names (runs:, ADR-054); rc 1, saying why, when it has no stage
# file or names no plugin. Echoes the folder.
resolve_stage_plugin() {
    local _rsp
    if zb_stage_plugin_dir_v _rsp "$1" "${2:-}"; then printf '%s\n' "$_rsp"; return 0; fi
    printf 'resolve_stage_plugin: %s\n' "$_ZB_STAGE_WHY" >&2
    return 1
}
