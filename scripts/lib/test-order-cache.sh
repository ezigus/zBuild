#!/usr/bin/env bash
# scripts/lib/test-order-cache.sh — the test order the harness learns from its
# own runs, kept outside git (#2684, ADR-065 §5).
#
# scripts/run-tests.sh starts the longest test files first. It reads this cache
# first, then the committed tests/test-durations.tsv (the seed for a fresh
# machine); a file in neither starts first. Each file run adds a line to the
# run's log (zb_test_order_note), and the run merges the log into the cache
# when it ends (zb_test_order_merge), so every environment orders by its own
# runs and nothing in the working tree changes.
#
# The cache is `<seconds>TAB<path>`, a path under the repository relative to
# it, seconds to the millisecond. It is keyed by the repository's git
# directory, so every worktree of a clone, and the test stage's copy (whose
# .git/commondir names it), shares one — which is why a merge never drops a
# file its own tree lacks: another worktree may have it.
#
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail.

[[ -n "${_ZB_TEST_ORDER_CACHE_LOADED:-}" ]] && return 0
_ZB_TEST_ORDER_CACHE_LOADED=1

_ZB_TOC_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
# shellcheck source=./compat.sh
declare -F zbuild_has_flock >/dev/null 2>&1 || source "$_ZB_TOC_DIR/compat.sh"

# zb_test_order_cache_path_v <var> <repo_root> — the repository's cache file:
# the end of its git directory made readable, at most 80 characters so the name
# fits any file system, then a checksum of the exact path, so two different
# repositories never share a file. Empty — no cache — with no git (a copy with
# no git of its own would make a new file every run) or no HOME.
zb_test_order_cache_path_v() {
    local _zt_gd="" _zt_sum _zt_name
    printf -v "$1" '%s' ""
    [[ -n "${HOME:-}" ]] || return 0
    _zt_gd="$(git -C "$2" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || _zt_gd=""
    [[ "$_zt_gd" == /* ]] || return 0
    _zt_sum="$(printf '%s' "$_zt_gd" | cksum)"
    _zt_name="${_zt_gd//[^A-Za-z0-9._-]/_}"
    (( ${#_zt_name} > 80 )) && _zt_name="${_zt_name: -80}"
    # Under $HOME, never XDG_CACHE_HOME: a test's setup sandboxes HOME, so a
    # run a test starts can never reach a developer's cache.
    printf -v "$1" '%s' "$HOME/.cache/zbuild/test-order/${_zt_name}-${_zt_sum%% *}.tsv"
}

# zb_test_order_note <log> <t0> <file> — the file's wall-clock since <t0> (an
# EPOCHREALTIME value), in ms, as one `file <ms> <path>` line of <log>.
# Builtins only; a line under PIPE_BUF, so pool workers appending at once never
# interleave. Never fails the caller.
zb_test_order_note() {
    [[ -n "${1:-}" ]] || return 0
    local _a="${2/[.,]/}" _b="${EPOCHREALTIME/[.,]/}" _p="$3" _s
    local -a _seg=() _out=()
    # One key per file, wherever the run started: absolute, with `.` and `..`
    # resolved (builtins only), so the merge's filter sees where it really is.
    [[ "$_p" == /* ]] || _p="$PWD/$_p"
    IFS=/ read -r -a _seg <<< "$_p"
    for _s in "${_seg[@]}"; do
        case "$_s" in
            ''|.) ;;
            ..) (( ${#_out[@]} )) && unset '_out[-1]' ;;
            *) _out+=("$_s") ;;
        esac
    done
    _p=""; for _s in "${_out[@]+"${_out[@]}"}"; do _p+="/$_s"; done
    [[ -n "$_p" ]] || _p=/
    printf 'file %d %s\n' $(( (10#$_b - 10#$_a) / 1000 )) "$_p" >> "$1" 2>/dev/null || true
}

# zb_test_order_merge <timing-log> <cache> <repo_root> [inside] — merge the
# log's `file <ms> <path>` lines into the cache: the last line for a path wins,
# a path the log does not name keeps its time. With `inside` (the default
# cache), a path outside the repository is not taken. Held under <cache>.lock
# while it reads and replaces, so two runs ending at once both land; written to
# a temporary file beside the cache and moved, so a reader never sees half.
zb_test_order_merge() {
    local _log="$1" _cache="$2" _root="${3%/}" _inside="${4:-}"
    [[ -s "$_log" ]] || return 0
    if ! mkdir -p "${_cache%/*}" 2>/dev/null; then
        printf 'test-order-cache: could not make %s; this run'\''s times are not kept\n' "${_cache%/*}" >&2
        return 1
    fi
    if ! { : >> "$_cache.lock"; } 2>/dev/null; then
        printf 'test-order-cache: could not write %s; this run'\''s times are not kept\n' "$_cache" >&2
        return 1
    fi
    if zbuild_has_flock; then
        {
            flock -w 30 9 || { printf 'test-order-cache: could not lock %s; this run'\''s times are not kept\n' "$_cache" >&2; return 1; }
            _zb_test_order_merge_locked "$_log" "$_cache" "$_root" "$_inside"
        } 9>> "$_cache.lock"
    else
        _zb_test_order_merge_locked "$_log" "$_cache" "$_root" "$_inside"
    fi
}

_zb_test_order_merge_locked() {
    local _log="$1" _cache="$2" _root="$3" _inside="$4" _s _p _w _ms _k _sec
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
        [[ -n "$_inside" && "$_k" == /* ]] && continue
        printf -v _sec '%d.%03d' $((10#$_ms / 1000)) $((10#$_ms % 1000))
        [[ -n "${_zt_t[$_k]+x}" ]] || _zt_keys+=("$_k")
        _zt_t[$_k]="$_sec"
    done < "$_log"
    local _tmp="$_cache.$$.tmp"
    if ! { for _k in "${_zt_keys[@]+"${_zt_keys[@]}"}"; do
               printf '%s\t%s\n' "${_zt_t[$_k]}" "$_k"
           done > "$_tmp"; } 2>/dev/null || ! mv -f "$_tmp" "$_cache" 2>/dev/null; then
        rm -f "$_tmp" 2>/dev/null
        printf 'test-order-cache: could not write %s; this run'\''s times are not kept\n' "$_cache" >&2
        return 1
    fi
}

# zb_test_order_prune_ids <ref> — read `gh cache list --json id,key,ref,createdAt`
# on stdin; print the id of every test-order entry on <ref> but the newest of
# its OS and job (the key less its run id and attempt), by date, one a line.
# Another ref's entry, and any other cache, is never named.
zb_test_order_prune_ids() {
    jq -r --arg r "$1" '
        [ .[] | select(.ref == $r and (.key | test("^test-order-.+-[0-9]+-[0-9]+$")))
          | . + { group: (.key | sub("-[0-9]+-[0-9]+$"; "")) } ]
        | group_by(.group)
        | map(sort_by(.createdAt) | reverse | .[1:]) | add // []
        | map(.id) | sort | .[]'
}

# _zto_gh — the prune's one call out to GitHub (config/test-fake-wrappers.txt).
_zto_gh() { gh "$@"; }

# zb_test_order_prune <ref> — delete the test-order caches zb_test_order_prune_ids
# names on <ref>. Housekeeping only: a token that may not list or delete (a
# fork's pull request) is a warning on the run, never a failure.
zb_test_order_prune() {
    local _ref="$1" _list _ids _id _n=0
    local -a _lc=(cache list --key test-order- --ref "$_ref" --limit 100 --json "id,key,ref,createdAt")
    # The list alone (gh may print notices on stderr); its message only on failure.
    if ! _list="$(_zto_gh "${_lc[@]}" 2>/dev/null)"; then
        _list="$(_zto_gh "${_lc[@]}" 2>&1 >/dev/null)" || true
        printf '::warning::test-order-cache-prune: could not list caches on %s: %s\n' "$_ref" "${_list//$'\n'/ }"
        return 0
    fi
    if ! _ids="$(zb_test_order_prune_ids "$_ref" <<< "$_list" 2>&1)"; then
        printf '::warning::test-order-cache-prune: could not read the cache list on %s: %s\n' "$_ref" "${_ids//$'\n'/ }"
        return 0
    fi
    local _e
    while IFS= read -r _id; do
        [[ -n "$_id" ]] || continue
        if _e="$(_zto_gh cache delete "$_id" 2>&1 >/dev/null)"; then
            _n=$((_n + 1))
        else
            printf '::warning::test-order-cache-prune: could not delete cache %s: %s\n' "$_id" "${_e//$'\n'/ }"
        fi
    done <<< "$_ids"
    printf 'test-order-cache-prune: %s: %d older order cache(s) deleted\n' "$_ref" "$_n"
}
