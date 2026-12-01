#!/usr/bin/env bash
# scripts/lib/test-order-cache.sh — the test order the harness learns from its
# own runs, kept outside git (#2684, ADR-065 §5).
#
# scripts/run-tests.sh starts the longest test files first. It reads this cache
# first, then the committed tests/test-durations.tsv (the seed for a fresh
# machine); a file in neither starts first. After each run it merges what it
# measured into the cache, so every environment orders by its own runs and
# nothing in the working tree changes.
#
# The cache is `<seconds>TAB<path>`, a path under the repository relative to
# it, seconds to the millisecond. It is keyed by the repository's git
# directory, so every worktree of a clone, and the test stage's copy (whose
# .git/commondir names it), shares one.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_TEST_ORDER_CACHE_LOADED:-}" ]] && return 0
_ZB_TEST_ORDER_CACHE_LOADED=1

# zb_test_order_cache_path_v <var> <repo_root> — the repository's cache file.
zb_test_order_cache_path_v() {
    local _zt_gd="" _zt_key
    _zt_gd="$(git -C "$2" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || _zt_gd=""
    [[ "$_zt_gd" == /* ]] || _zt_gd="$(cd "$2" 2>/dev/null && pwd -P)" || _zt_gd="$2"
    _zt_key="${_zt_gd//[^A-Za-z0-9._-]/_}"
    printf -v "$1" '%s' "${XDG_CACHE_HOME:-$HOME/.cache}/zbuild/test-order/${_zt_key}.tsv"
}

# zb_test_order_merge <timing-log> <cache> <repo_root> — merge the log's
# `file <ms> <path>` lines into the cache: the last line for a path wins, a
# path the log does not name keeps its time, a path that no longer exists drops
# out. Written to a temporary file and moved, so a reader never sees half.
zb_test_order_merge() {
    local _log="$1" _cache="$2" _root="${3%/}" _s _p _w _ms _k _sec _abs
    [[ -s "$_log" ]] || return 0
    local -A _zt_t=()
    local -a _zt_keys=()
    if [[ -f "$_cache" ]]; then
        while IFS=$'\t' read -r _s _p; do
            [[ -n "$_p" && "$_s" =~ ^[0-9]+([.][0-9]+)?$ ]] || continue
            [[ -n "${_zt_t[$_p]+x}" ]] || _zt_keys+=("$_p")
            _zt_t[$_p]="$_s"
        done < "$_cache"
    fi
    while read -r _w _ms _p; do
        [[ "$_w" == file && "$_ms" =~ ^[0-9]+$ && -n "$_p" ]] || continue
        _k="${_p#"$_root"/}"
        printf -v _sec '%d.%03d' $((10#$_ms / 1000)) $((10#$_ms % 1000))
        [[ -n "${_zt_t[$_k]+x}" ]] || _zt_keys+=("$_k")
        _zt_t[$_k]="$_sec"
    done < "$_log"
    mkdir -p "${_cache%/*}" 2>/dev/null || return 1
    local _tmp="$_cache.tmp.$$"
    for _k in "${_zt_keys[@]+"${_zt_keys[@]}"}"; do
        _abs="$_k"; [[ "$_k" == /* ]] || _abs="$_root/$_k"
        [[ -e "$_abs" ]] || continue
        printf '%s\t%s\n' "${_zt_t[$_k]}" "$_k"
    done > "$_tmp" || return 1
    mv -f "$_tmp" "$_cache"
}

# zb_test_order_prune_ids <key-prefix> <ref> — read `gh cache list --json
# id,key,ref,createdAt` on stdin; print the id of every entry of this prefix on
# this ref but the newest, one a line. Another prefix or ref is never named.
zb_test_order_prune_ids() {
    jq -r --arg p "$1" --arg r "$2" '
        [ .[] | select(.ref == $r and (.key | startswith($p))) ]
        | sort_by(.createdAt) | reverse | .[1:] | sort_by(.id) | .[].id'
}
