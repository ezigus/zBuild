#!/usr/bin/env bash
# ╔═══════════════════════════════════════════════════════════════════════════╗
# ║  plugin-registry — directory scan, listing, lockfile pin + verification    ║
# ╚═══════════════════════════════════════════════════════════════════════════╝
#
# Split from registry.sh (#364). Owns discovery (`discover_plugins`,
# `list_plugins_table`, `find_plugin_for_role`) and the lockfile/tamper layer
# (`lockfile_write`, `lockfile_validate`, `verify_plugin_for_source`,
# `_hash_plugin_pair`). Depends on `yaml_get` / `validate_manifest` from
# manifest-validation.sh — sourced together via the registry.sh facade.
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZBUILD_REGISTRY_DISCOVERY_LOADED:-}" ]] && return 0
_ZBUILD_REGISTRY_DISCOVERY_LOADED=1
# shellcheck source=../../scripts/lib/digest.sh
declare -F zb_digest_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/../../scripts/lib/digest.sh"

# Lockfile location
ZBUILD_LOCKFILE="${ZBUILD_LOCKFILE:-${ZBUILD_STATE_ROOT:-${HOME}/.zbuild/state}/plugins.lock}"
ZBUILD_DISABLED_FILE="${ZBUILD_DISABLED_FILE:-${_ZBUILD_ROOT}/config/plugins.disabled}"

# ─── discover_plugins ───────────────────────────────────────────────────────
# Returns (stdout, one per line): <plugin_path>
# Memoised per plugins_root. The walk validates EVERY manifest on every call —
# 39ms x ~56 plugins = ~1.47s even with the yaml cache warm — and one call
# happens per stage resolution. template-resolvability-preflight-test.sh makes
# 38 of them across 2 templates against an unchanged tree: ~56s, which was its
# entire remaining cost after the read-cache fix (#2090).
#
# Filled in whichever shell calls it first, and inherited by every subshell that
# descends from there. That is why _runner_validate_leaf_resolvability warms it
# alongside the yaml cache: callers consume discovery through `< <(…)` and
# resolve_stage_plugin wraps that in `$( )`, so a memo filled lazily inside
# those would die with them — the same defect that made the yaml cache inert.
#
# Keyed on the root AND the disabled-list path, both of which change the answer,
# so a fixture tree can never be handed the real tree's result.
# ZBUILD_PLUGIN_DISCOVERY_CACHE=0 disables it, mirroring ZBUILD_YAML_CACHE, for
# a caller that mutates a tree in place between calls.
#
# #2105: the memo is checked against the tree's SHAPE on every hit — the sorted
# list of manifest paths, one `find` (~20ms) instead of the ~2.5s walk. A plugin
# added or removed since the walk (test fixtures do this between direct calls;
# before #2105 the memo never survived long enough to notice) re-walks. An
# in-place EDIT of a manifest is not in the shape; that case keeps the flush /
# off-switch contract, the same one the yaml cache has (#1614).
declare -gA _ZBUILD_DISCOVERY_CACHE=()
declare -gA _ZBUILD_DISCOVERY_SHAPE=()
_discovery_tree_shape() { local _dts; _discovery_tree_shape_v _dts "$1"; printf '%s' "$_dts"; }
# The shape into <var>: one find, read by the shell (it was `$(find | sort | tr)`,
# four processes on every lookup). find's own order, unsorted: an order that
# changes can only cost a re-walk, never a wrong answer.
_discovery_tree_shape_v() {   # <var> <root>
    local -n _dtsv_o="$1"
    local _dtsv_l
    _dtsv_o=""
    while IFS= read -r _dtsv_l; do _dtsv_o+="$_dtsv_l "; done \
        < <(find "$2" -maxdepth 3 -name 'manifest.yaml' -type f 2>/dev/null)
}
# ─── The file memo (ADR-065 §5) ──────────────────────────────────────────────
# The in-shell memo dies with a `$( )`, and callers resolve stages inside one,
# so a shell that never warmed it — a test sourcing the registry, a plugin
# process — walked and re-validated every manifest on every lookup (10,009
# programs in one test file). The walk's answer is also kept in a file under the
# run's state (or the data root), holding the key, the tree's shape and the
# answer. It is used only when the key and shape match and nothing under the
# plugins tree, the disabled list or the validator code is newer than it: an
# in-place edit re-walks, which the in-shell memo alone does not notice.
# discovery_cache_flush and ZBUILD_PLUGIN_DISCOVERY_CACHE=0 skip it.
# ZBUILD_DISCOVERY_MEMO_DIR, when set, wins: scripts/run-tests.sh points a whole
# suite run at one directory, so each test file does not pay its own first walk.
_discovery_memo_dir() {
    if [[ -n "${ZBUILD_DISCOVERY_MEMO_DIR:-}" ]]; then
        printf '%s' "$ZBUILD_DISCOVERY_MEMO_DIR"
    elif [[ -n "${ZBUILD_STATE_DIR:-}" && -d "${ZBUILD_STATE_DIR}" ]]; then
        printf '%s/runtime/discovery-memo' "$ZBUILD_STATE_DIR"
    else
        printf '%s/cache/discovery-memo' "${ZBUILD_DATA_ROOT:-${ZBUILD_STATE_ROOT:-$HOME/.zbuild}}"
    fi
}
# A memo's file is named by a checksum of its whole key, the engine root in it:
# two engines never share a memo, and no length of path makes two keys share a
# name (ADR-065 §5). The shell takes the checksum: no program runs.
_discovery_memo_file() {   # <key>
    local n; zb_digest_v n "$1"$'\034'"${_ZBUILD_ROOT:-}"
    printf '%s/memo-%s' "$(_discovery_memo_dir)" "$n"
}
_ZBUILD_DISCOVERY_MEMO_OUT=""
_discovery_memo_read() {   # <root> <key> <shape> → _ZBUILD_DISCOVERY_MEMO_OUT
    local root="$1" key="$2" shape="$3" mf body
    mf="$(_discovery_memo_file "$key")"
    [[ -s "$mf" ]] || return 1
    body="$(<"$mf")" || return 1
    [[ "${body%%$'\n'*}" == "$key"$'\034'"${_ZBUILD_ROOT:-}" ]] || return 1
    body="${body#*$'\n'}"
    [[ "${body%%$'\n'*}" == "$shape" ]] || return 1
    local -a watch=("$root")
    local d
    for d in "${_ZBUILD_ROOT:-}/core/plugin-registry" "${_ZBUILD_ROOT:-}/core/contract" \
             "${_ZBUILD_ROOT:-}/core/event-bus" "${_ZBUILD_ROOT:-}/core/router" "${ZBUILD_DISABLED_FILE:-}"; do
        [[ -n "$d" && -e "$d" ]] && watch+=("$d")
    done
    [[ -z "$(find "${watch[@]}" -newer "$mf" -print -quit 2>/dev/null)" ]] || return 1
    if [[ "$body" == *$'\n'* ]]; then _ZBUILD_DISCOVERY_MEMO_OUT="${body#*$'\n'}"; else _ZBUILD_DISCOVERY_MEMO_OUT=""; fi
    return 0
}
_discovery_memo_write() {   # <key> <shape> <out>
    local mf dir tmp
    mf="$(_discovery_memo_file "$1")"; dir="${mf%/*}"
    [[ -d "$dir" ]] || mkdir -p "$dir" 2>/dev/null || return 0
    tmp="$mf.tmp.$$.$RANDOM"
    { printf '%s\n%s\n%s' "$1"$'\034'"${_ZBUILD_ROOT:-}" "$2" "$3" > "$tmp"; } 2>/dev/null && mv -f "$tmp" "$mf" 2>/dev/null || rm -f "$tmp" 2>/dev/null
    return 0
}
_discovery_memo_drop() {   # [root] — drop root's memos, or all of them
    # The directory can be shared by a whole test run, so a flush for one root
    # must leave the others (review on #2403). A memo's first line is its key,
    # `<root>\034<disabled list>\034<engine root>`, read by the shell; a file
    # name is only a checksum of it, so it is not what decides.
    local dir f k; dir="$(_discovery_memo_dir)"
    [[ -d "$dir" ]] || return 0
    for f in "$dir"/*; do
        [[ -f "$f" ]] || continue
        if [[ -n "${1:-}" ]]; then
            k=""; IFS= read -r k 2>/dev/null < "$f" || true
            [[ "$k" == "$1"$'\034'* ]] || continue
        fi
        rm -f "$f" 2>/dev/null
    done
    return 0
}

discover_plugins() {
    local plugins_root="${1:-$_ZBUILD_ROOT/plugins}"
    if [[ "${ZBUILD_PLUGIN_DISCOVERY_CACHE:-1}" != "1" ]]; then
        _discover_plugins_walk "$plugins_root"
        return $?
    fi
    local _dck="${plugins_root}"$'\034'"${ZBUILD_DISABLED_FILE:-}"
    local _out _shape
    _discovery_tree_shape_v _shape "$plugins_root"
    if [[ -n "${_ZBUILD_DISCOVERY_CACHE[$_dck]+set}" \
        && "${_ZBUILD_DISCOVERY_SHAPE[$_dck]:-}" == "$_shape" ]]; then
        _out="${_ZBUILD_DISCOVERY_CACHE[$_dck]}"
    elif _discovery_memo_read "$plugins_root" "$_dck" "$_shape"; then
        _out="$_ZBUILD_DISCOVERY_MEMO_OUT"
        _ZBUILD_DISCOVERY_CACHE["$_dck"]="$_out"
        _ZBUILD_DISCOVERY_SHAPE["$_dck"]="$_shape"
    else
        local _wrc=0
        _out="$(_discover_plugins_walk "$plugins_root")" || _wrc=$?
        # Only a SUCCESSFUL walk is cached. Caching a failure would store "" and
        # hand every later call an empty list with rc=0 for the life of the
        # shell — a discovery outage that reads as "no plugins installed". The
        # uncached path above propagates the walk's rc; this one must too.
        if [[ $_wrc -ne 0 ]]; then
            [[ -n "$_out" ]] && printf '%s\n' "$_out"
            return "$_wrc"
        fi
        _ZBUILD_DISCOVERY_CACHE["$_dck"]="$_out"
        _ZBUILD_DISCOVERY_SHAPE["$_dck"]="$_shape"
        _discovery_memo_write "$_dck" "$_shape" "$_out"
    fi
    # Only when non-empty: a cached empty result must print nothing, not a bare
    # newline, or the caller's `while read` sees one phantom plugin dir.
    [[ -n "$_out" ]] && printf '%s\n' "$_out"
    return 0
}

# discover_plugins_into <array_name> [root] — the same list, delivered into a
# caller-owned array instead of stdout. Consumers read discovery through
# `< <(discover_plugins …)`; that process substitution is a subshell, so the
# memo it fills dies with it and the NEXT lookup walks again (#2105). Filling an
# array in the caller's shell makes the first direct call the last walk.
# The uncached path (ZBUILD_PLUGIN_DISCOVERY_CACHE=0) still walks every time.
discover_plugins_into() {
    local -n _dpi_out="$1"
    local plugins_root="${2:-$_ZBUILD_ROOT/plugins}"
    _dpi_out=()
    local _line _list=""
    local _wrc=0
    if [[ "${ZBUILD_PLUGIN_DISCOVERY_CACHE:-1}" == "1" ]]; then
        # Fill the memo in THIS shell (the call is not wrapped), then read it
        # back — a `$( )` around discover_plugins would fill a copy and lose it.
        # A failed walk propagates its rc with an EMPTY array: the memo keeps
        # only successful walks, so reading it here would hand back the
        # pre-failure list as if it were current.
        discover_plugins "$plugins_root" >/dev/null 2>&1 || _wrc=$?
        [[ $_wrc -eq 0 ]] || return "$_wrc"
        local _dck="${plugins_root}"$'\034'"${ZBUILD_DISABLED_FILE:-}"
        _list="${_ZBUILD_DISCOVERY_CACHE[$_dck]:-}"
    else
        _list="$(_discover_plugins_walk "$plugins_root" 2>/dev/null)" || _wrc=$?
        [[ $_wrc -eq 0 ]] || return "$_wrc"
    fi
    [[ -n "$_list" ]] || return 0
    while IFS= read -r _line; do
        [[ -n "$_line" ]] && _dpi_out+=("$_line")
    done <<< "$_list"
    return 0
}

# discovery_cache_flush [root] — drop the memo, mirroring yaml_cache_flush.
discovery_cache_flush() {
    _discovery_memo_drop "${1:-}"
    if [[ -n "${1:-}" ]]; then
        local k
        for k in "${!_ZBUILD_DISCOVERY_CACHE[@]}"; do
            [[ "$k" == "$1"$'\034'* ]] && unset "_ZBUILD_DISCOVERY_CACHE[$k]" "_ZBUILD_DISCOVERY_SHAPE[$k]"
        done
    else
        _ZBUILD_DISCOVERY_CACHE=()
        _ZBUILD_DISCOVERY_SHAPE=()
    fi
}

_discover_plugins_walk() {
    local plugins_root="${1:-$_ZBUILD_ROOT/plugins}"
    if [[ ! -d "$plugins_root" ]]; then
        emit_event "registry.discovery" "plugins_root=$plugins_root" "count=0"
        return 0
    fi
    local disabled=()
    if [[ -f "$ZBUILD_DISABLED_FILE" ]]; then
        while IFS= read -r line; do
            line="${line%%#*}"  # strip comments
            line="${line//[[:space:]]/}"
            [[ -n "$line" ]] && disabled+=("$line")
        done < "$ZBUILD_DISABLED_FILE"
    fi

    find "$plugins_root" -maxdepth 3 -name 'manifest.yaml' -type f 2>/dev/null | while IFS= read -r manifest; do
        local plugin_dir="${manifest%/*}"   # find prints "<root>/…/manifest.yaml"
        local plugin_id; yaml_get_v plugin_id "$manifest" "id"
        # Check disabled list
        local is_disabled=0
        for d in "${disabled[@]}"; do
            [[ "$d" == "$plugin_id" ]] && is_disabled=1
        done
        if [[ "$is_disabled" -eq 1 ]]; then
            continue
        fi
        if validate_manifest "$manifest" >/dev/null 2>&1; then
            echo "$plugin_dir"
        else
            warn "discover_plugins: skipping invalid manifest: $manifest"
        fi
    done
}

# ─── list_plugins_table ─────────────────────────────────────────────────────
# Human-readable listing for `zbuild plugin list`.
list_plugins_table() {
    local plugins_root="${1:-$_ZBUILD_ROOT/plugins}"
    local -a _lpt_dirs=()
    discover_plugins_into _lpt_dirs "$plugins_root"
    for plugin_dir in ${_lpt_dirs[@]+"${_lpt_dirs[@]}"}; do
        local manifest="$plugin_dir/manifest.yaml"
        local id name kind version
        yaml_get_v id "$manifest" "id"
        yaml_get_v name "$manifest" "name"
        yaml_get_v kind "$manifest" "kind"
        yaml_get_v version "$manifest" "version"
        printf "  %-20s %-12s %-10s %s\n" "$id" "$kind" "$version" "$name"
    done
}

# ─── lockfile_write / lockfile_validate ─────────────────────────────────────
# Lockfile format (one record per line):
#   <plugin_id> <manifest_sha>:<plugin_sh_sha> <manifest_path>
#
# Issue #290: hashing only the manifest leaves a tampered plugin.sh with
# unchanged manifest passing verification — and the engine then `source`s the
# tampered file, giving an attacker code execution. We now hash both files
# and reverify before sourcing (see verify_plugin_for_source).
#
# Legacy single-hash records (pre-#290) are detected and treated as a
# mismatch with a clearer message so users know to regenerate.

# ─── _hash_plugin_pair — emit "<manifest_sha>:<plugin_sh_sha>" ──────────────
_hash_plugin_pair() {
    local manifest="$1"
    local plugin_sh; plugin_sh="$(dirname "$manifest")/plugin.sh"
    local manifest_sha; manifest_sha="$(shasum -a 256 "$manifest" | cut -d' ' -f1)"
    local plugin_sh_sha
    if [[ -f "$plugin_sh" ]]; then
        plugin_sh_sha="$(shasum -a 256 "$plugin_sh" | cut -d' ' -f1)"
    else
        # Plugin has no plugin.sh (e.g., manifest-only data plugin). Use a
        # sentinel sha so absence is recorded explicitly and any later
        # appearance of plugin.sh becomes a detected change.
        plugin_sh_sha="0000000000000000000000000000000000000000000000000000000000000000"
    fi
    printf '%s:%s\n' "$manifest_sha" "$plugin_sh_sha"
}

lockfile_write() {
    local plugins_root="${1:-$_ZBUILD_ROOT/plugins}"
    local lockfile="${2:-$ZBUILD_LOCKFILE}"
    local lockdir; lockdir="$(dirname "$lockfile")"
    mkdir -p "$lockdir"
    # Use mktemp in the same directory (atomic rename) to avoid TOCTOU /
    # symlink attacks and collisions across concurrent runs that a
    # predictable "$lockfile.tmp" path would expose.
    local tmp; tmp="$(mktemp "${lockdir}/.lockfile.XXXXXX")"
    discover_plugins "$plugins_root" | sort | while IFS= read -r plugin_dir; do
        local manifest="$plugin_dir/manifest.yaml"
        local id; yaml_get_v id "$manifest" "id"
        local pair; pair="$(_hash_plugin_pair "$manifest")"
        echo "$id $pair $manifest"
    done > "$tmp"
    mv "$tmp" "$lockfile"
    emit_event "registry.lockfile.written" "lockfile=$lockfile"
}

lockfile_validate() {
    local lockfile="${1:-$ZBUILD_LOCKFILE}"
    if [[ ! -f "$lockfile" ]]; then
        return 0  # No lockfile yet; first run.
    fi
    local mismatches=0
    while IFS=' ' read -r id expected_pair manifest; do
        if [[ ! -f "$manifest" ]]; then
            warn "lockfile_validate: manifest missing for $id: $manifest"
            mismatches=$((mismatches + 1))
            continue
        fi
        # Detect legacy single-hash records (no colon → pre-#290 format).
        if [[ "$expected_pair" != *:* ]]; then
            warn "lockfile_validate: legacy single-hash record for $id; regenerate lockfile (\`zbuild plugin lock\`) to enable plugin.sh tamper detection (#290)"
            mismatches=$((mismatches + 1))
            continue
        fi
        local actual_pair; actual_pair="$(_hash_plugin_pair "$manifest")"
        if [[ "$actual_pair" != "$expected_pair" ]]; then
            local expected_manifest="${expected_pair%:*}"
            local expected_plugin_sh="${expected_pair#*:}"
            local actual_manifest="${actual_pair%:*}"
            local actual_plugin_sh="${actual_pair#*:}"
            if [[ "$actual_manifest" != "$expected_manifest" && "$actual_plugin_sh" != "$expected_plugin_sh" ]]; then
                warn "lockfile_validate: $id — BOTH manifest.yaml AND plugin.sh changed since lockfile"
            elif [[ "$actual_manifest" != "$expected_manifest" ]]; then
                warn "lockfile_validate: $id — manifest.yaml changed since lockfile"
            else
                warn "lockfile_validate: $id — plugin.sh changed since lockfile (possible tampering)"
            fi
            mismatches=$((mismatches + 1))
        fi
    done < "$lockfile"
    return $((mismatches > 0))
}

# ─── verify_plugin_for_source — pre-source tamper check (#290) ──────────────
# Returns 0 if plugin.sh is safe to source per the lockfile, 1 if tampered.
# When ZBUILD_STRICT_PLUGIN_LOCK=1, this is called from plugin_hook_call right
# before `source "$plugin_sh"`; mismatch refuses to source. When the env var
# is unset (default), behavior matches lockfile_validate: warn-only.
#
# If no lockfile entry exists for this plugin, returns 0 — the lockfile is
# the authority on what's pinned, and a brand-new plugin won't be there yet.
verify_plugin_for_source() {
    local manifest="$1"
    local lockfile="${2:-$ZBUILD_LOCKFILE}"
    [[ ! -f "$lockfile" ]] && return 0

    local id; yaml_get_v id "$manifest" "id"
    [[ -z "$id" ]] && return 0

    local expected_pair manifest_in_lock
    while IFS=' ' read -r lock_id pair lock_manifest; do
        if [[ "$lock_id" == "$id" ]]; then
            expected_pair="$pair"
            manifest_in_lock="$lock_manifest"
            break
        fi
    done < "$lockfile"

    # No entry — new plugin, no pin to enforce.
    [[ -z "${expected_pair:-}" ]] && return 0

    # Legacy single-hash record: insist on regeneration before enforcing.
    if [[ "$expected_pair" != *:* ]]; then
        warn "verify_plugin_for_source: $id has legacy single-hash lockfile entry; cannot verify plugin.sh (#290)"
        [[ "${ZBUILD_STRICT_PLUGIN_LOCK:-0}" == "1" ]] && return 1
        return 0
    fi

    local actual_pair; actual_pair="$(_hash_plugin_pair "$manifest")"
    if [[ "$actual_pair" != "$expected_pair" ]]; then
        # kind carried for the envelope (#1705): the tamper check runs during
        # discovery, outside plugin_hook_call's exported context. `:-unknown`
        # matches contracts.sh — a manifest that fails to parse is exactly the
        # case this check fires on, and an empty kind would leave the envelope
        # blank for the one event most worth attributing.
        local _kind; yaml_get_v _kind "$manifest" "kind" 2>/dev/null || true
        emit_event "plugin.tamper.detected" "plugin=$id" \
            "kind=${_kind:-unknown}" \
            "manifest=$manifest_in_lock"
        if [[ "${ZBUILD_STRICT_PLUGIN_LOCK:-0}" == "1" ]]; then
            error "verify_plugin_for_source: $id — file hash mismatch (lockfile: $expected_pair, actual: $actual_pair). plugin.sh or manifest.yaml has changed since lock; refusing to source under ZBUILD_STRICT_PLUGIN_LOCK=1."
            return 1
        fi
        warn "verify_plugin_for_source: $id — file hash mismatch (lockfile: $expected_pair, actual: $actual_pair). plugin.sh or manifest.yaml has changed since lock. Set ZBUILD_STRICT_PLUGIN_LOCK=1 to refuse to source on mismatch."
        return 0
    fi
    return 0
}

# ─── find_plugin_for_role ────────────────────────────────────────────────────
# Find a plugin directory providing the given role and backend alias.
# Usage: find_plugin_for_role <role> <backend_alias> [plugins_root]
# Output: prints plugin_dir on success; returns 1 if not found.
# Matches by: provides.role == <role> AND (id == <alias> OR provides.alias == <alias>)
find_plugin_for_role() {
    local role="$1"
    local alias="$2"
    local plugins_root="${3:-${ZBUILD_PLUGINS_ROOT:-${_ZBUILD_ROOT}/plugins}}"
    local plugin_dir manifest declared_role plugin_id declared_alias
    local -a _fpr_dirs=()
    discover_plugins_into _fpr_dirs "$plugins_root"

    for plugin_dir in ${_fpr_dirs[@]+"${_fpr_dirs[@]}"}; do
        manifest="$plugin_dir/manifest.yaml"
        [[ ! -f "$manifest" ]] && continue
        yaml_get_v declared_role "$manifest" "provides.role" 2>/dev/null || true
        [[ "$declared_role" != "$role" ]] && continue
        yaml_get_v plugin_id "$manifest" "id" 2>/dev/null || true
        yaml_get_v declared_alias "$manifest" "provides.alias" 2>/dev/null || true
        if [[ "$plugin_id" == "$alias" || "$declared_alias" == "$alias" ]]; then
            echo "$plugin_dir"
            return 0
        fi
    done
    return 1
}
