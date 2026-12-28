#!/usr/bin/env bash
# scripts/lib/judge.sh — how a judging call works (#2464, ADR-067).
#
# A judge reads the code itself, read-only, and the code from before the change
# is a copy it can open (§1 §2). Each complaint quotes the text it is about, and
# the quote is checked (§3). #2679: no answer is kept: every judge's verdicts
# are records, and each judges every open item each run (ADR-077).
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_JUDGE_LOADED:-}" ]] && return 0
_ZBUILD_JUDGE_LOADED=1
_ZB_JUDGE_DIR="${BASH_SOURCE[0]%/*}"
# shellcheck source=reply-units.sh
source "$_ZB_JUDGE_DIR/reply-units.sh"
# shellcheck source=judge-quotes.sh
source "$_ZB_JUDGE_DIR/judge-quotes.sh"

# _judge_emit <type> [k=v]... — an event, when the event bus is loaded (#2466).
_judge_emit() { declare -F eb_emit_event >/dev/null 2>&1 && eb_emit_event "$@" 2>/dev/null; return 0; }

# ─── The code from before the change (§2) ───────────────────────────────────

# judge_base_path_v <var> — where the run's copy is, made or not (#2660): the one
# name of its path. rc 1, <var> empty, when there is no run folder.
judge_base_path_v() {
    local -n _jbp="$1"
    _jbp=""
    [[ -n "${ZBUILD_STATE_DIR:-}" ]] || return 1
    _jbp="${ZBUILD_STATE_DIR%/}/base-code"
}

# judge_base_dir_v <var> [repo_root] — the read-only copy of the base commit
# (the merge-base with the default branch), made the first time it is asked for
# and shared by the run: <state_dir>/base-code, outside the repository, on no
# branch. A new base commit gets a new copy. rc 1, <var> empty, when there is no
# run folder or no base commit.
judge_base_dir_v() {
    local -n _jbd="$1"
    local _judge__repo="${2:-${ZBUILD_REPO_ROOT:-$PWD}}" _judge__sd="${ZBUILD_STATE_DIR:-}" _judge__base="" _judge__dir
    _jbd=""
    [[ -n "$_judge__sd" ]] || { _judge_emit judge.base.failed "reason=no_state_dir"; return 1; }
    declare -F zbuild_resolve_merge_base >/dev/null 2>&1 \
        || source "$_ZB_JUDGE_DIR/merge-base.sh" 2>/dev/null || return 1
    _judge__base="$(zbuild_resolve_merge_base "$_judge__repo")"
    [[ -n "$_judge__base" ]] || { _judge_emit judge.base.failed "reason=no_base_commit"; return 1; }
    judge_base_path_v _judge__dir
    if [[ -d "$_judge__dir" && -f "$_judge__dir.sha" && "$(<"$_judge__dir.sha")" == "$_judge__base" ]]; then
        _jbd="$_judge__dir"; return 0
    fi
    judge_base_release "$_judge__sd" "$_judge__repo" new_base
    mkdir -p "$_judge__sd" 2>/dev/null || return 1
    git -C "$_judge__repo" worktree add --detach "$_judge__dir" "$_judge__base" >/dev/null 2>&1 \
        || { _judge_emit judge.base.failed "reason=worktree_add_failed"; return 1; }
    declare -F _zbuild_worktree_apply_sparse >/dev/null 2>&1 \
        && { _zbuild_worktree_apply_sparse "$_judge__dir" "$_judge__repo" >/dev/null 2>&1 || true; }
    # Read-only: nothing that runs in this run may change the code it is judged
    # against. Its folders stay writable, so whatever reclaims the run folder can
    # still delete it.
    find "$_judge__dir" -type f -exec chmod a-w {} + 2>/dev/null || true
    printf '%s' "$_judge__base" > "$_judge__dir.sha"
    _judge_emit judge.base.created "base=$_judge__base" "path=$_judge__dir"
    _jbd="$_judge__dir"
}

# judge_base_release [state_dir] [repo_root] [by] — remove the copy, and git's
# record of it. Teardown calls it on every exit path (ADR-054 §7); <by> says
# who, in the judge.base.released event (#2466).
judge_base_release() {
    local _judge__sd="${1:-${ZBUILD_STATE_DIR:-}}" _judge__repo="${2:-${ZBUILD_REPO_ROOT:-$PWD}}" _judge__dir _judge__by="${3:-teardown}"
    [[ -n "$_judge__sd" ]] || return 0
    _judge__dir="${_judge__sd%/}/base-code"
    [[ -e "$_judge__dir.sha" ]] && rm -f "$_judge__dir.sha" 2>/dev/null
    [[ -e "$_judge__dir" ]] || return 0
    chmod -R u+w "$_judge__dir" 2>/dev/null || true
    git -C "$_judge__repo" worktree remove --force "$_judge__dir" >/dev/null 2>&1 \
        || { rm -rf -- "$_judge__dir" 2>/dev/null; git -C "$_judge__repo" worktree prune >/dev/null 2>&1; }
    _judge_emit judge.base.released "path=$_judge__dir" "by=$_judge__by"
    return 0
}

# ─── Kept answers (§4) ───────────────────────────────────────────────────────

# judge_engine_v <var> — the engine a verdict was given under: an answer from
# another engine is not kept.
judge_engine_v() {
    local -n _jev="$1"
    _jev="${_RUNNER_ENGINE_SHA:-}"
    [[ -n "$_jev" ]] && return 0
    # Read by the shell, not jq: a stage in its own process has the state file.
    local _jev_s=""
    [[ -n "${ZBUILD_STATE_DIR:-}" && -f "$ZBUILD_STATE_DIR/pipeline-state.json" ]] \
        && { IFS= read -r -d '' _jev_s < "$ZBUILD_STATE_DIR/pipeline-state.json" || true; }
    [[ "$_jev_s" =~ \"engine_sha\"[[:space:]]*:[[:space:]]*\"([^\"]*)\" ]] && _jev="${BASH_REMATCH[1]}"
    : "${_jev:=unknown}"
    _RUNNER_ENGINE_SHA="$_jev"
}

# judge_fp_v <var> <text> — the fingerprint of what a judge was shown: its
# checksum and its length in bytes (cksum), which two different texts share by
# chance about once in four billion.
judge_fp_v() {
    local -n _jfp="$1"; local _jfp_c="" _jfp_n=""
    _jfp=""
    # A process substitution, not a temp file: one program, and nothing to remove
    # (review on #2465; ADR-065 §5 counts the rm a temp file needs).
    read -r _jfp_c _jfp_n < <(cksum <<< "$2" 2>/dev/null)
    [[ -n "$_jfp_c" ]] && _jfp="$_jfp_c-$_jfp_n"
    return 0
}
