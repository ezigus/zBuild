#!/usr/bin/env bash
# core/plugin-registry/yaml-get.sh — the minimal YAML readers a manifest is read
# with: yaml_get, yaml_get_v, yaml_get_list and their memo cache.
#
# Split from manifest-validation.sh, which sources it, to keep that file under
# 500 lines (ADR-076); moved as it was. Sourced library: inherits the caller's
# shell options.

[[ -n "${_ZBUILD_YAML_GET_LOADED:-}" ]] && return 0
_ZBUILD_YAML_GET_LOADED=1

# ─── yaml_get memoization (#1614) ───────────────────────────────────────────
# yaml_get spawned one awk per lookup and was called 6,338 times per pipeline
# run — 12.97s of a 27s run. The cache is process-scoped: manifests are static
# repo files and never change during a run.
#
# TWO arrays, not one packed string: a YAML value may legitimately contain any
# delimiter we might pick (a real manifest carries `a|b`), so there is nothing
# safe to join on.
#
# Values are cached for the process lifetime with NO mtime check. That is
# deliberate: a stamp read once and never re-compared is decorative invalidation
# — worse than none, because the next reader trusts it. Callers that deliberately
# rewrite a manifest mid-process must call yaml_cache_flush. ZBUILD_YAML_CACHE=0
# disables the cache entirely.
#
# Keys are full paths, so two plugins roots in one process (a fixture root plus
# the live tree — see tests/unit/persona-resolver-test.sh) can never collide.
# `-g` is load-bearing, not decoration: this file is sourced from INSIDE a
# function in at least one path (scripts/lib/manifest-graph.sh:289,
# _manifest_graph_ensure_yaml_get), and a bare `declare -A` inside a function
# creates a LOCAL that dies when that function returns. The arrays would then be
# undeclared at assignment time, where bash evaluates a string subscript
# ARITHMETICALLY to 0 — so every key would collide at index 0 and yaml_get would
# hand back some other key's value. Caught by
# tests/unit/runner-post-stage-capability-test.sh SPEC-2a/2b.
declare -gA _ZBUILD_YAML_OUT=()
declare -gA _ZBUILD_YAML_RC=()

# yaml_cache_flush [file] — drop cached entries for <file>, or the whole cache.
yaml_cache_flush() {
    if [[ -n "${1:-}" ]]; then
        local k f
        _manifest_path_key f "$1"   # the memo's key spelling (see yaml_get)
        for k in "${!_ZBUILD_YAML_RC[@]}"; do
            if [[ "$k" == "$f"$'\034'* ]]; then
                unset "_ZBUILD_YAML_RC[$k]" "_ZBUILD_YAML_OUT[$k]"
            fi
        done
    else
        _ZBUILD_YAML_OUT=()
        _ZBUILD_YAML_RC=()
    fi
    # #2152: the index and the input-resolve maps are filled from the same files;
    # a rewritten manifest drops all of them, whole (a rebuild is one fork).
    manifest_index_flush
    if declare -p _IR_BY_ID >/dev/null 2>&1; then _IR_BY_ID=(); _IR_SCAN_KEY=""; fi
}

# The key vocabulary the engine actually asks for — what prewarm populates.
# An unlisted key still works; it just takes the lazy path on first use.
_ZBUILD_YAML_PREWARM_KEYS=(
    id name kind version summary platform
    persona.role persona.perspective
    hooks.run hooks.cleanup
    provides.role provides.result_contract
    id_prefix
)

# yaml_cache_prewarm [plugins_root] — fill the cache IN THE CALLING SHELL.
# This must run in the parent: 56 of 82 yaml_get call sites sit inside $( ), and
# an associative-array write inside a command substitution dies with the
# subshell — so a lazily-filled cache is never inherited and would save nothing.
# Prewarming calls the real reader rather than a bulk re-implementation, so
# equivalence is by construction and there is no second parser to keep in sync
# (yaml_get has quirks worth preserving: a block scalar returns the literal `|`).
# Cost: ~46 manifests x ~14 keys of awk once, versus 6,338 lookups per run.
# NOTE the process-substitution `< <(...)` — a pipe would put the loop body in a
# subshell and silently discard every cache write.
yaml_cache_prewarm() {
    [[ "${ZBUILD_YAML_CACHE:-1}" == "1" ]] || return 0
    local root="${1:-${ZBUILD_PLUGINS_ROOT:-${_ZBUILD_ROOT:-.}/plugins}}"
    [[ -d "$root" ]] || return 0
    # #2152 (ADR-065 §4): one find + one awk for the whole tree, then the memo
    # is written from the index — present → value + newline, absent → 0 bytes,
    # both rc 0, exactly the bytes the lazy path would have cached. The same
    # -maxdepth 3 set as before: a path deeper than root/kind/name/manifest.yaml
    # (a plugin's tests/ fixture) is left to the lazy path.
    manifest_index_load "$root"
    local nroot; _manifest_index_root_v nroot "$root"
    [[ -n "${_ZBUILD_MIDX_FILES[$nroot]+x}" ]] || return 0
    local manifest key rel ck
    while IFS= read -r manifest; do
        [[ -n "$manifest" ]] || continue
        rel="${manifest#"$nroot"/}"; rel="${rel//[^\/]/}"
        (( ${#rel} <= 2 )) || continue
        for key in "${_ZBUILD_YAML_PREWARM_KEYS[@]}"; do
            ck="${manifest}"$'\034'"${key}"
            _ZBUILD_YAML_OUT["$ck"]="${_ZBUILD_MIDX["$ck"]-}"
            _ZBUILD_YAML_RC["$ck"]=0
        done
    done <<< "${_ZBUILD_MIDX_FILES[$nroot]}"
}

# ─── yaml_get — minimal YAML reader (we control the schema; no full parser) ─
# Usage: yaml_get <yaml_file> <dotted_key>
# Supports: top-level scalars, single-level nested (e.g., hooks.init).
# Lists / multi-line scalars handled by yaml_get_list.
# Memoized (see above); _yaml_get_uncached holds the parsing itself.
yaml_get() {
    local file="$1" key="$2"
    if [[ "${ZBUILD_YAML_CACHE:-1}" != "1" ]]; then
        _yaml_get_uncached "$file" "$key"
        return $?
    fi
    local ck
    # One key per file however its path is spelled (`a//b` ≡ `a/b`, see
    # _manifest_index_root); the read itself still uses the path as given.
    if [[ "$file" == *//* ]]; then _manifest_path_key ck "$file"; else ck="$file"; fi
    ck+=$'\034'"${key}"
    if [[ -n "${_ZBUILD_YAML_RC[$ck]+set}" ]]; then
        printf '%s' "${_ZBUILD_YAML_OUT[$ck]}"
        return "${_ZBUILD_YAML_RC[$ck]}"
    fi
    # The \034 sentinel preserves BOTH the exact trailing bytes and the exit
    # status in one capture, with no extra fork. Needed because the observable
    # contract distinguishes three cases that `v="$(...)"` alone would flatten:
    # missing file -> rc=1 + 0 bytes; missing key -> rc=0 + 0 bytes;
    # a present-but-empty value (`key:`) -> rc=0 + exactly one newline.
    # `set +e`, in this subshell only, makes sure the sentinel printf runs. Cached
    # and uncached agree under `set -euo pipefail` (SPEC-11 pins the parity).
    local raw rc
    raw="$(set +e; _yaml_get_uncached "$file" "$key"; printf '\034%s' "$?")"
    rc="${raw##*$'\034'}"
    raw="${raw%$'\034'*}"
    # Defensive: `return` on a non-numeric is fatal. Unreachable while the
    # sentinel always fires; costs nothing to guarantee.
    [[ "$rc" =~ ^[0-9]+$ ]] || rc=0
    _ZBUILD_YAML_OUT[$ck]="$raw"
    _ZBUILD_YAML_RC[$ck]="$rc"
    printf '%s' "$raw"
    return "$rc"
}

# ─── yaml_get_v <var> <file> <key> — yaml_get into a variable, no subshell ──
# What `var="$(yaml_get <file> <key>)"` gives — the value with its trailing
# newlines stripped, and the same rc — without the `$( )`. That copy of the
# whole shell happens even on a cache hit, and a miss inside it cannot fill the
# cache for anyone (ADR-065 §3): here a miss fills it in the calling shell.
yaml_get_v() {
    local -n _ygv_out="$1"
    local _ygv_f="$2" _ygv_k="$3" _ygv_rc=0 _ygv_v
    if [[ "${ZBUILD_YAML_CACHE:-1}" != "1" ]]; then
        # With the cache off there is nowhere to read the value from but a
        # capture; the kill switch is not a hot path (review on #2403).
        _ygv_v="$(_yaml_get_uncached "$_ygv_f" "$_ygv_k")" || _ygv_rc=$?
        _ygv_out="$_ygv_v"
        return "$_ygv_rc"
    fi
    local _ygv_ck
    # yaml_get's key: `//` collapsed (see yaml_get).
    if [[ "$_ygv_f" == *//* ]]; then _manifest_path_key _ygv_ck "$_ygv_f"; else _ygv_ck="$_ygv_f"; fi
    _ygv_ck+=$'\034'"${_ygv_k}"
    [[ -n "${_ZBUILD_YAML_RC[$_ygv_ck]+set}" ]] || yaml_get "$_ygv_f" "$_ygv_k" >/dev/null 2>&1 || true
    _ygv_v="${_ZBUILD_YAML_OUT[$_ygv_ck]-}"
    while [[ "$_ygv_v" == *$'\n' ]]; do _ygv_v="${_ygv_v%$'\n'}"; done
    _ygv_out="$_ygv_v"
    return "${_ZBUILD_YAML_RC[$_ygv_ck]:-0}"
}

_yaml_get_uncached() {
    local file="$1"
    local key="$2"
    [[ -f "$file" && -r "$file" ]] || return 1
    # Read by the shell, rule for rule as the awk it replaced (ADR-065 §5); the
    # key is a pattern there too, so it is one here.
    local line v in_block=0 re_p re_c
    if [[ "$key" == *.* ]]; then
        # Nested key like hooks.init: find "<parent>:" then indented "<child>:"
        local parent="${key%.*}"
        local child="${key#*.}"
        re_p="^${parent}:"; re_c="^[[:space:]]+${child}:"
        while IFS= read -r line || [[ -n "$line" ]]; do
            if [[ "$line" =~ $re_p ]]; then in_block=1; continue; fi
            (( in_block )) && [[ "$line" =~ ^[a-zA-Z_] ]] && in_block=0
            (( in_block )) && [[ "$line" =~ $re_c ]] || continue
            [[ "$line" =~ ^[[:space:]]+[^:]+:[[:space:]]* ]]
            v="${line:${#BASH_REMATCH[0]}}"
            break
        done < "$file"
    else
        # Top-level scalar
        re_p="^${key}:"
        while IFS= read -r line || [[ -n "$line" ]]; do
            [[ "$line" =~ $re_p ]] || continue
            [[ "$line" =~ ^[^:]+:[[:space:]]* ]]
            v="${line:${#BASH_REMATCH[0]}}"
            break
        done < "$file"
    fi
    [[ -n "${v+set}" ]] || return 0
    if [[ "$v" == *#* ]]; then v="${v%%#*}"; v="${v%"${v##*[![:space:]]}"}"; fi
    v="${v#[\"\']}"; v="${v%[\"\']}"
    printf '%s\n' "$v"
}

# ─── yaml_get_list — extract a simple list value (inline or multi-line) ─────
# Usage: yaml_get_list <yaml_file> <key>
# Handles: key: [a, b, c]  OR  key:\n  - a\n  - b
yaml_get_list() {
    local file="$1"
    local key="$2"
    awk -v key="$key" '
    $0 ~ "^"key":[[:space:]]*\\[" {
        sub(/^[^[]*\[/, "")
        sub(/\].*$/, "")
        n = split($0, items, /,[[:space:]]*/)
        for (i = 1; i <= n; i++) {
            gsub(/^[[:space:]"'"'"']+|[[:space:]"'"'"']+$/, "", items[i])
            if (items[i] != "") print items[i]
        }
        exit
    }
    $0 ~ "^"key":[[:space:]]*$" { in_list = 1; next }
    in_list && /^[[:space:]]*-[[:space:]]/ {
        item = $0
        gsub(/^[[:space:]]*-[[:space:]]*/, "", item)
        gsub(/[[:space:]]*#.*/, "", item)
        gsub(/^["'"'"']|["'"'"']$/, "", item)
        gsub(/[[:space:]]*$/, "", item)
        if (item != "") print item
    }
    in_list && /^[a-zA-Z_]/ { exit }
    ' "$file" 2>/dev/null
}
