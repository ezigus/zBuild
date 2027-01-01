#!/usr/bin/env bash
# ╔═══════════════════════════════════════════════════════════════════════════╗
# ║  zBuild core/state/artifact-persist — durable prior-run artifact store     ║
# ╚═══════════════════════════════════════════════════════════════════════════╝
#
# Issue #1581. Generic, STAGE-AGNOSTIC persistence of a run's artifact area onto a
# SEPARATE state branch (`zbuild/state/issue-<N>`), so a later run of the same
# issue can pick prior work back up — locally or on a fresh CI runner where
# state/ is ephemeral. The store is a sibling branch that is NEVER part of the
# work branch's history, so it can never merge to main and never pollutes the PR
# diff (see #1581 design). This module knows nothing about individual stages or
# what any artifact means; it snapshots whatever files live in the artifact area.
#
# Sourced library: inherits caller's pipefail settings; do NOT add set -euo here.
# All operations are best-effort: a failure returns non-zero but never aborts the
# run (callers treat persistence as advisory).


# #2010: zbuild_engine_tmpdir names where engine code writes temp files.
# Lazy-sourced, same pattern lifecycle.sh uses for stage-scratch.sh: this
# file is sourced from several entry points and cannot assume helpers.sh
# arrived first. helpers.sh sources only compat.sh, so there is no cycle.
if ! declare -F zbuild_engine_tmpdir_v >/dev/null 2>&1; then
    # shellcheck source=../../scripts/lib/helpers.sh
    source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../../scripts/lib" && pwd)/helpers.sh" 2>/dev/null || true
fi

[[ -n "${_ZBUILD_ARTIFACT_PERSIST_LOADED:-}" ]] && return 0
_ZBUILD_ARTIFACT_PERSIST_LOADED=1
# shellcheck source=artifact-persist-mask.sh
source "${BASH_SOURCE[0]%/*}/artifact-persist-mask.sh"

# #1931: zbuild_run_key, for a --goal run's own state branch. Guarded — this
# file is sourced from contexts that may not have scripts/lib on hand.
_ZBUILD_AP_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
if [[ -f "$_ZBUILD_AP_DIR/../../scripts/lib/identity.sh" ]]; then
    # shellcheck source=../../scripts/lib/identity.sh
    source "$_ZBUILD_AP_DIR/../../scripts/lib/identity.sh"
fi
# shellcheck source=../../scripts/lib/branch-commit.sh
[[ -f "$_ZBUILD_AP_DIR/../../scripts/lib/branch-commit.sh" ]] && source "$_ZBUILD_AP_DIR/../../scripts/lib/branch-commit.sh"

# _artifact_persist_code_commit_v <var> [repo_root] — the commit the run's code
# is at (ZBUILD_REPO_ROOT, else the given root, else the checkout the shell is
# in), read with no process; "" when none can be read. Each save keeps it as
# `code-commit`, so a later run can tell saved work taken at other code than its own
# (ADR-021 §7).
_artifact_persist_code_commit_v() {
    local -n _apcc="$1"; local _r="${ZBUILD_REPO_ROOT:-${2:-}}"
    _apcc=""
    if [[ -z "$_r" ]]; then _r="$PWD"; while [[ -n "$_r" && ! -e "$_r/.git" ]]; do _r="${_r%/*}"; done; fi
    [[ -n "$_r" ]] && declare -F zb_branch_commit_v >/dev/null && zb_branch_commit_v _apcc "$_r"
    return 0
}

# ─── Outcome channel (#1878) ─────────────────────────────────────────────────
# rc alone cannot distinguish "persisted", "nothing to persist" and "failed" —
# and it used to report the middle one as the first, so the runner emitted
# artifact.snapshot.saved for a snapshot that saved nothing. rc stays ∈ {0,1}
# (callers and existing tests depend on it); the detail rides these globals.
#
#   _ARTIFACT_PERSIST_LAST_STATUS  snapshot: saved | empty | unchanged | failed
#                                  restore:  restored | empty | failed
#   _ARTIFACT_PERSIST_LAST_REASON  on failed: the git op, its stderr, and the
#                                  resolved repo_root/git-dir (the two values a
#                                  silent failure used to hide)
#   _ARTIFACT_PERSIST_LAST_SKIPPED count of files skipped but not fatal
_ARTIFACT_PERSIST_LAST_STATUS=""
# #1921: WHERE a restore came from — "local" (refs/heads) or "remote"
# (refs/remotes/origin); empty for non-restore operations. "The branch exists"
# and "this run fetched it from origin" are different facts, and only the second
# answers whether a CI run started WARM. Without this the question can only be
# inferred from log lines.
_ARTIFACT_PERSIST_LAST_SOURCE=""
_ARTIFACT_PERSIST_LAST_REASON=""
_ARTIFACT_PERSIST_LAST_SKIPPED=0
# The files the last push left out, "<path>:<kind>" a line (ADR-021 §7).
_ARTIFACT_PERSIST_LEFT_OUT=""

# Reset the outcome channel. Called at the top of every public entry point so a
# caller can never read a stale status from a previous invocation.
_artifact_persist_reset_status() {
    _ARTIFACT_PERSIST_LAST_SOURCE=""
    _ARTIFACT_PERSIST_LAST_STATUS=""
    _ARTIFACT_PERSIST_LAST_REASON=""
    _ARTIFACT_PERSIST_LAST_SKIPPED=0
    _ARTIFACT_PERSIST_LEFT_OUT=""
}

# ─── _artifact_persist_find_secret <git_dir> <tree> [repo] (#2187) ──────────
# Echo "<path>:<kind>", a line each, for every text file of <tree> that looks
# like it carries a credential, rc 0; rc 1 when none does; rc 2 when the scan
# could not run. The ONE scan every push makes of what it pushes (ADR-021 §7),
# read from the tree itself: nothing is unpacked. The engine's own tokens are
# masked before the snapshot stages a file (#2588). Patterns:
# scripts/lib/secret-patterns.sh.
_artifact_persist_find_secret() {
    local gd="$1" tree="$2" repo="${3:-$PWD}" f kind base="" content out=""
    if ! declare -F zbuild_secret_rule_v >/dev/null 2>&1; then
        # shellcheck source=../../scripts/lib/secret-patterns.sh
        # No scanner, no proof the content is clean: refuse, never pass.
        source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd ../../scripts/lib 2>/dev/null && pwd)/secret-patterns.sh" 2>/dev/null || return 2
    fi
    # One grep over the tree, every pattern, case ignored, picks the text files
    # to read; each is then judged by the patterns as they are. Its exit status
    # comes last: 0 found, 1 none, any other the grep could not run.
    local -a cand=()
    mapfile -d '' -t cand < <(if GIT_DIR="$gd" git grep -I -l -z -i -E -e "$_ZB_SECRET_GH_RE" -e "$_ZB_SECRET_AWS_RE" \
        -e "$_ZB_SECRET_PEM_RE" -e "$_ZB_SECRET_CRED_RE" "$tree" -- 2>/dev/null; then printf '0\0'; else printf '%s\0' "$?"; fi)
    local n=${#cand[@]}
    case "${cand[n > 0 ? n - 1 : 0]:-2}" in 0) ;; 1) return 1 ;; *) return 2 ;; esac
    unset "cand[n-1]"
    for f in "${cand[@]}"; do
        f="${f#"$tree:"}"
        # A name a line list cannot hold is not scanned: the push stops. A name
        # is used as its bytes, never recomposed (macOS git's default).
        [[ "$f" != *$'\n'* ]] || return 2
        content="$(GIT_DIR="$gd" git -c core.precomposeunicode=false cat-file blob "$tree:$f" 2>/dev/null)" || return 2
        zbuild_secret_rule_v kind "$content" || continue
        [[ -n "$base" ]] || base="$(_artifact_persist_scan_base "$repo")"
        _artifact_persist_has_new_secret_line "$content" "$repo" "$base" || continue
        out+="$f:$kind"$'\n'
    done
    [[ -n "$out" ]] || return 1
    printf '%s' "$out"
}

# The merge-base the secret-scan gate diffs against, or "-" when none resolves.
# "-" (not empty) so the caller resolves it once per scan, not once per file.
_artifact_persist_scan_base() {
    if ! declare -F zbuild_resolve_merge_base >/dev/null 2>&1; then
        # shellcheck source=../../scripts/lib/merge-base.sh
        source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd ../../scripts/lib 2>/dev/null && pwd)/merge-base.sh" 2>/dev/null || true
    fi
    local b=""
    declare -F zbuild_resolve_merge_base >/dev/null 2>&1 && b="$(zbuild_resolve_merge_base "$1")"
    printf '%s' "${b:--}"
}

# rc 0 when <content> has a credential-shaped line the RUN introduced — the same
# scope as the secret-scan gate, which judges added lines only (#1835's run was
# refused over a test line on main since #1114). A line is excused when it
# carries the allow pragma or already exists verbatim at the merge-base. With no
# merge-base nothing can be excused: fail closed.
_artifact_persist_has_new_secret_line() {
    local content="$1" repo="$2" base="$3" line needle
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        zbuild_secret_line_allowlisted "$line" && continue
        [[ "$base" == "-" ]] && return 0
        # A diff's context marker is not part of the source line; a '+' line is
        # added by definition and will not be found at the base.
        needle="${line#[+ -]}"
        needle="${needle#"${needle%%[![:space:]]*}"}"
        git -C "$repo" grep -qF -e "$needle" "$base" -- 2>/dev/null || return 0
    done < <(zbuild_secret_matching_lines "$content")
    return 1
}

# ─── _artifact_persist_has_identity <issue> [goal] ───────────────────────────
# rc=0 when this run has an identity to persist UNDER — an issue number, or a
# goal (#1931). Replaces the `issue > 0` idiom, which predates goal identity and
# silently excluded every --goal run from the durable store.
#
# The guard must be the IDENTITY, not the issue number. Guarding on `issue > 0`
# and then deriving the branch means the derivation never runs for a goal run,
# so `zbuild/state/goal-<hash>` is computed correctly and never used — which is
# exactly the gap review found: the branch NAME was right and nothing pushed to
# it.
_artifact_persist_has_identity() {
    local issue="${1:-0}" goal="${2:-${ZBUILD_GOAL:-}}"
    [[ "$issue" =~ ^[0-9]+$ && "$issue" -gt 0 ]] && return 0
    [[ -n "${goal//[[:space:]]/}" ]] && declare -F zbuild_run_key >/dev/null 2>&1
}

# ─── _artifact_persist_branch <issue> ───────────────────────────────────────
# The state branch name for an issue. Sibling to the work branch; never merged.
# #1931: takes the goal text as an optional second argument so a `--goal` run
# gets its own durable branch instead of sharing `issue-0` with every other one.
# Callers that pass only an issue are unchanged.
_artifact_persist_branch() { local _apb; _artifact_persist_branch_v _apb "$@"; printf '%s' "$_apb"; }
# _artifact_persist_branch_v <var> [issue] [goal] — the same into <var>. A run
# snapshots after every stage, so a goal's key (a hash) is worked out once a
# shell (ADR-065 §5, round 9).
declare -gA _AP_BRANCH_MEMO=()
_artifact_persist_branch_v() {
    local -n _apbo="$1"
    local issue="${2:-0}" goal="${3:-${ZBUILD_GOAL:-}}"
    if [[ "$issue" =~ ^[0-9]+$ && "$issue" -gt 0 ]]; then
        _apbo="zbuild/state/issue-$issue"
        return 0
    fi
    local mk="$issue"$'\034'"$goal"
    if [[ -n "${_AP_BRANCH_MEMO[$mk]+x}" ]]; then _apbo="${_AP_BRANCH_MEMO[$mk]}"; return 0; fi
    local key=""
    if declare -F zbuild_run_key >/dev/null 2>&1; then
        key="$(zbuild_run_key "$issue" "$goal" 2>/dev/null || true)"
    fi
    if [[ -n "$key" ]]; then
        _apbo="zbuild/state/$key"
    else
        # Unchanged fallback: no issue and no goal is no identity.
        _apbo="zbuild/state/issue-$issue"
    fi
    _AP_BRANCH_MEMO[$mk]="$_apbo"
}
# _artifact_persist_tmp_name_v <var> <prefix> — a path in the engine's temp dir
# that does not exist yet, as `mktemp -u` names one, without starting it.
_artifact_persist_tmp_name_v() {
    local -n _aptn="$1"
    local _aptd _apti
    zbuild_engine_tmpdir_v _aptd
    for (( _apti = 0; _apti < 10; _apti++ )); do
        _aptn="$_aptd/$2.$BASHPID.$RANDOM$RANDOM"
        [[ -e "$_aptn" ]] || return 0
    done
    _aptn=""; return 1
}
# ─── _artifact_persist_git_dir <repo_root> ───────────────────────────────────
# Resolve the git dir to use for plumbing. NOT "$repo_root/.git": in a linked
# worktree that path is a FILE (`gitdir: …/.git/worktrees/<name>`), and while git
# does follow the pointer, it resolves to the PER-WORKTREE git dir. Objects are
# shared, so blobs and trees are safe — but refs are not: `update-ref
# refs/heads/zbuild/state/issue-N` would land in that worktree's ref view rather
# than the shared store, so the next run would not find the state branch.
# --git-common-dir returns the shared dir for both a main tree and a worktree.
_artifact_persist_git_dir() { local _apgd; _artifact_persist_git_dir_v _apgd "${1:-}"; printf '%s' "$_apgd"; }
# _artifact_persist_git_dir_v <var> <repo_root> — the same into <var>, asked of
# git once per repo per shell: the shared git dir does not move (ADR-065 §5).
declare -gA _AP_GIT_DIR_MEMO=()
_artifact_persist_git_dir_v() {
    local -n _apgv="$1"
    local repo_root="${2:-}" d
    if [[ -n "${_AP_GIT_DIR_MEMO[$repo_root]:-}" ]]; then _apgv="${_AP_GIT_DIR_MEMO[$repo_root]}"; return 0; fi
    if ! d="$(git -C "$repo_root" rev-parse --git-common-dir 2>/dev/null)"; then
        _apgv="$repo_root/.git"; return 0   # not remembered: a failure may pass
    fi
    # --git-common-dir may be relative to repo_root (commonly ".git").
    case "$d" in
        /*) _apgv="$d" ;;
        *)  _apgv="$repo_root/$d" ;;
    esac
    _AP_GIT_DIR_MEMO[$repo_root]="$_apgv"
}

# ─── _artifact_persist_stage_batch <git_dir> <index> (#2249) ─────────────────
# Stage _abs[] (paths) / _rel[] (names in the tree) into <index> in two git
# calls. The two arrays are NOT parameters: they are the caller's locals, read
# through bash dynamic scope, so only _artifact_persist_snapshot (which fills
# them) may call this. A tab inside a path is safe: --index-info takes the path
# as everything after the first tab (artifact-persist-batch-test B4).
# rc 1 — nothing trusted — when either call fails, a path holds a newline
# (stdin is line-delimited), or the blob count does not match.
_artifact_persist_stage_batch() {
    local gd="$1" idx="$2" paths="" blobs info="" i b
    (( ${#_abs[@]} > 0 )) || return 1
    for (( i = 0; i < ${#_abs[@]}; i++ )); do
        [[ "${_abs[$i]}" == *$'\n'* || "${_rel[$i]}" == *$'\n'* ]] && return 1
        paths+="${_abs[$i]}"$'\n'
    done
    blobs="$(GIT_DIR="$gd" git hash-object -w --stdin-paths 2>/dev/null <<< "${paths%$'\n'}")" || return 1
    local -a _b=()
    mapfile -t _b <<< "$blobs"
    (( ${#_b[@]} == ${#_abs[@]} )) || return 1
    for (( i = 0; i < ${#_b[@]}; i++ )); do
        b="${_b[$i]}"
        [[ "$b" =~ ^[0-9a-f]{40,64}$ ]] || return 1
        info+="100644 $b"$'\t'"${_rel[$i]}"$'\n'
    done
    GIT_INDEX_FILE="$idx" GIT_DIR="$gd" git update-index --index-info 2>/dev/null <<< "${info%$'\n'}"
}

# ─── _artifact_persist_snapshot <state_dir> <issue> [repo_root] ─────────────
# Commit the current artifact area onto the state branch WITHOUT touching the
# working tree or the real index (uses a throwaway GIT_INDEX_FILE + plumbing).
# Snapshots state/artifacts/** plus a few top-level state docs if present.
# Returns 0 on success (or clean no-op when there is nothing to snapshot), 1 on
# any git failure. Never disturbs the caller's checkout.
_artifact_persist_snapshot() {
    _artifact_persist_reset_status
    local state_dir="$1" issue="${2:-0}" repo_root="${3:-$(git rev-parse --show-toplevel 2>/dev/null)}"
    # #1921: "amend" replaces the branch tip instead of committing on top of it.
    # persist must snapshot twice — the first snapshot cannot contain the result
    # file that describes it — and a second commit whose only delta is a status
    # file is the commit spam ADR-021 §7 rules out. Callers pass this ONLY when
    # they created the current tip themselves this invocation; amending a tip
    # written by someone else would discard a legitimate boundary snapshot.
    local mode="${4:-}"
    # Resolve the SHARED git dir before the guard uses it. The guard previously
    # tested `-d "$repo_root/.git"`, which is FALSE in a linked worktree (.git is
    # a file there), so persistence would silently no-op inside a worktree.
    local _gd=""
    [[ -n "$repo_root" ]] && _artifact_persist_git_dir_v _gd "$repo_root"
    # #1878: this is NOT "nothing to do" — it means we could not resolve a repo to
    # persist INTO, which is a real failure the caller must be able to see. It
    # used to `return 0`, which the runner reported as a successful snapshot.
    if [[ -z "$repo_root" || ! -d "$_gd" ]]; then
        _ARTIFACT_PERSIST_LAST_STATUS="failed"
        _ARTIFACT_PERSIST_LAST_REASON="unresolvable repo: repo_root=[${repo_root:-<empty>}] git_dir=[${_gd:-<empty>}] cwd=[$PWD]"
        return 1
    fi
    local art_dir="$state_dir/artifacts"
    if [[ ! -d "$art_dir" ]]; then
        _ARTIFACT_PERSIST_LAST_STATUS="empty"
        _ARTIFACT_PERSIST_LAST_REASON="no artifact dir at $art_dir"
        return 0
    fi

    local branch; _artifact_persist_branch_v branch "$issue"
    # A NON-existent path: git initializes a fresh index there. A pre-created
    # empty file (plain mktemp) is rejected as "index file smaller than expected".
    local tmp_index
    if ! _artifact_persist_tmp_name_v tmp_index zbuild-persist-idx; then
        _ARTIFACT_PERSIST_LAST_STATUS="failed"
        _ARTIFACT_PERSIST_LAST_REASON="no free name for the throwaway index (TMPDIR=${TMPDIR:-/tmp})"
        return 1
    fi

    # Build a tree from the artifact files under a stable prefix (artifacts/…),
    # plus a couple of top-level state docs, in a throwaway index.
    #
    # #1878: SKIP a file we cannot stage, do not abort the snapshot. This loop
    # used to `break` on the first failure, discarding every artifact already
    # staged — while the `extra` loop below has always skipped-and-continued. A
    # file that vanished mid-scan (the artifact area has live writers) or is
    # unreadable must cost us that one file, not the whole snapshot.
    local added=0 skipped=0 f rel blob first_skip="" n
    local -a _abs=() _rel=()
    # #2588: the engine's own tokens are masked before a file is staged, so the
    # commit that is pushed never holds one (review of #2588).
    _artifact_persist_mask_secrets "$state_dir"
    while IFS= read -r -d '' f; do
        _abs+=("$f"); _rel+=("artifacts/${f#"$art_dir"/}")
    done < <(find "$art_dir" -type f -print0 2>/dev/null)
    # Include a handful of top-level state docs when present (scope manifest etc.).
    local extra
    for extra in scope-manifest.md intake.md; do
        [[ -f "$state_dir/$extra" ]] || continue
        _abs+=("$state_dir/$extra"); _rel+=("$extra")
    done
    # Outside the run (CI's backstop save, from the main checkout) the commit is
    # the run's own worktree's, as the runner recorded it.
    local _code="" _wt=""
    [[ -z "${ZBUILD_REPO_ROOT:-}" && -s "$state_dir/run-worktree.txt" ]] && IFS= read -r _wt < "$state_dir/run-worktree.txt"
    _artifact_persist_code_commit_v _code "${_wt:-$repo_root}"
    if (( ${#_abs[@]} > 0 )) && [[ -n "$_code" ]] && printf '%s\n' "$_code" > "$state_dir/code-commit" 2>/dev/null; then
        _abs+=("$state_dir/code-commit"); _rel+=("code-commit")
    fi
    # The run that saved it: a resume carries on only its own (ADR-021 §6).
    if (( ${#_abs[@]} > 0 )) && [[ -n "${ZBUILD_RUN_ID:-}" ]] && printf '%s\n' "$ZBUILD_RUN_ID" > "$state_dir/run-id" 2>/dev/null; then
        _abs+=("$state_dir/run-id"); _rel+=("run-id")
    fi

    # #2249: two git calls for the whole set — `hash-object --stdin-paths` and
    # `update-index --index-info` — instead of two per file (a run snapshots
    # after every stage, over hundreds of files). Any failure in the batch (an
    # unreadable file aborts hash-object) falls back to the per-file loop below,
    # so #1878's rule holds: a file we cannot stage costs only that file.
    if _artifact_persist_stage_batch "$_gd" "$tmp_index"; then
        added=${#_abs[@]}
    else
        rm -f "$tmp_index"
        for (( n = 0; n < ${#_abs[@]}; n++ )); do
            f="${_abs[$n]}"; rel="${_rel[$n]}"
            if ! blob="$(GIT_DIR="$_gd" git hash-object -w "$f" 2>/dev/null)"; then
                skipped=$((skipped + 1)); [[ -z "$first_skip" ]] && first_skip="$rel (hash-object)"
                continue
            fi
            # #1878: a refused entry is a skip, never counted as staged.
            if ! GIT_INDEX_FILE="$tmp_index" GIT_DIR="$_gd" \
                    git update-index --add --cacheinfo "100644,$blob,$rel" 2>/dev/null; then
                skipped=$((skipped + 1)); [[ -z "$first_skip" ]] && first_skip="$rel (update-index)"
                continue
            fi
            added=$((added + 1))
        done
    fi

    _ARTIFACT_PERSIST_LAST_SKIPPED="$skipped"

    # Nothing staged at all. If files were SKIPPED that is a failure (we had work
    # and lost it); if there were simply no files, it is an honest empty.
    if [[ "$added" -eq 0 ]]; then
        rm -f "$tmp_index"
        if [[ "$skipped" -gt 0 ]]; then
            _ARTIFACT_PERSIST_LAST_STATUS="failed"
            _ARTIFACT_PERSIST_LAST_REASON="all $skipped file(s) unstageable, first: $first_skip"
            return 1
        fi
        _ARTIFACT_PERSIST_LAST_STATUS="empty"
        _ARTIFACT_PERSIST_LAST_REASON="no files under $art_dir"
        return 0
    fi

    # #1878: capture stderr from the terminal ops. They used to be 2>/dev/null
    # followed by a bare `return 1`, so a failure named itself and destroyed its
    # own explanation — the #1631 anti-pattern, and the reason this defect went
    # undiagnosed for the life of the feature.
    local tree parent commit err
    if ! tree="$(GIT_INDEX_FILE="$tmp_index" GIT_DIR="$_gd" git write-tree 2>"$tmp_index.err")"; then
        err="$(cat "$tmp_index.err" 2>/dev/null | tr '\n' ' ')"
        rm -f "$tmp_index" "$tmp_index.err"
        _ARTIFACT_PERSIST_LAST_STATUS="failed"
        _ARTIFACT_PERSIST_LAST_REASON="git write-tree failed: ${err:-<no stderr>} (git_dir=$_gd)"
        return 1
    fi
    rm -f "$tmp_index" "$tmp_index.err"

    local tip; tip="$(GIT_DIR="$_gd" git rev-parse -q --verify "refs/heads/$branch" 2>/dev/null || true)"

    # Unchanged is judged against the TIP in both modes: it asks "does the branch
    # already say this?", which amending does not change.
    if [[ -n "$tip" ]]; then
        local tip_tree; tip_tree="$(GIT_DIR="$_gd" git rev-parse -q --verify "$tip^{tree}" 2>/dev/null || true)"
        if [[ "$tip_tree" == "$tree" ]]; then
            _ARTIFACT_PERSIST_LAST_STATUS="unchanged"
            _ARTIFACT_PERSIST_LAST_REASON="tree identical to $branch tip"
            _artifact_persist_keep_saved "$state_dir"
            return 0
        fi
    fi

    if [[ "$mode" == "amend" && -n "$tip" ]]; then
        # Parent is the tip's parent, so the new commit REPLACES the tip. Empty
        # when the tip is a root commit, which correctly yields a new root.
        parent="$(GIT_DIR="$_gd" git rev-parse -q --verify "${tip}^" 2>/dev/null || true)"
    else
        parent="$tip"
    fi

    local msg="zbuild: persist artifacts for #$issue [skip ci]"
    # PR #1880 review: guard the mktemp. An unguarded one leaves _ct_err empty,
    # `2>""` then fails to open, and commit-tree fails for the WRONG reason with
    # no captured stderr — a silent failure inside the code whose whole purpose is
    # to stop silent failures. /dev/null is the honest fallback: we lose the
    # stderr detail but still report the real git failure.
    local _ct_err; _artifact_persist_tmp_name_v _ct_err zbuild-persist-err || _ct_err="/dev/null"
    if [[ -n "$parent" ]]; then
        commit="$(GIT_DIR="$_gd" git commit-tree "$tree" -p "$parent" -m "$msg" 2>"$_ct_err")" || commit=""
    else
        commit="$(GIT_DIR="$_gd" git commit-tree "$tree" -m "$msg" 2>"$_ct_err")" || commit=""
    fi
    if [[ -z "$commit" ]]; then
        err="$(cat "$_ct_err" 2>/dev/null | tr '\n' ' ')"
        rm -f "$_ct_err"
        _ARTIFACT_PERSIST_LAST_STATUS="failed"
        # A missing committer identity lands here — the most likely cause on a
        # fresh runner, and previously indistinguishable from every other failure.
        _ARTIFACT_PERSIST_LAST_REASON="git commit-tree failed: ${err:-<no stderr>} (git_dir=$_gd)"
        return 1
    fi
    rm -f "$_ct_err"

    # PR #1880 review: guarded (see the _ct_err note above).
    local _ur_err; _artifact_persist_tmp_name_v _ur_err zbuild-persist-err || _ur_err="/dev/null"
    if ! GIT_DIR="$_gd" git update-ref "refs/heads/$branch" "$commit" 2>"$_ur_err"; then
        err="$(cat "$_ur_err" 2>/dev/null | tr '\n' ' ')"
        rm -f "$_ur_err"
        _ARTIFACT_PERSIST_LAST_STATUS="failed"
        _ARTIFACT_PERSIST_LAST_REASON="git update-ref $branch failed: ${err:-<no stderr>} (git_dir=$_gd)"
        return 1
    fi
    rm -f "$_ur_err"

    _ARTIFACT_PERSIST_LAST_STATUS="saved"
    _ARTIFACT_PERSIST_LAST_REASON="staged $added file(s), skipped $skipped"
    _artifact_persist_keep_saved "$state_dir"
    return 0
}

# _artifact_persist_keep_saved <state_dir> — #2677 (ADR-067 §4, decided with
# the user 2026-12-04): once the branch holds the outputs, each records file
# (<stage>-output.json, #2754) is kept as it was saved in <state_dir>/saved, outside
# the outputs (so it never changes what the next save holds). The status
# comment shows an id only once this copy holds it. Read by the shell; one mv
# a records file, so a reader never sees half a copy.
_artifact_persist_keep_saved() {
    local _sd="$1" _f _c _s _r="${BASH_SOURCE[0]%/*}/../.."; local -a _rf=("$1"/artifacts/*-output.json)
    [[ -e "${_rf[0]}" ]] || return 0   # none: no load, no process
    _rf=()
    # The run's records files, never any *-output.json (audit C2).
    declare -F zb_run_records_files_v >/dev/null 2>&1 || source "$_r/core/pipeline/loop-waits.sh" 2>/dev/null || return 0
    zb_run_records_files_v _rf "${ZBUILD_PLUGINS_ROOT:-${_ZBUILD_ROOT:-$_r}/plugins}" "$_sd"   # the runner's spelling, so its index memo holds
    for _f in ${_rf[@]+"${_rf[@]}"}; do
        [[ -f "$_f" ]] || continue
        [[ -d "$_sd/saved" ]] || mkdir -p "$_sd/saved" 2>/dev/null || return 0
        _c=""; IFS= read -r -d '' _c < "$_f" || true
        # A copy that already holds it as it is is left alone: no process.
        _s=""; [[ -f "$_sd/saved/${_f##*/}" ]] && { IFS= read -r -d '' _s < "$_sd/saved/${_f##*/}" || true; }
        [[ -f "$_sd/saved/${_f##*/}" && "$_s" == "$_c" ]] && continue
        printf '%s' "$_c" > "$_sd/saved/${_f##*/}.tmp" && mv -f "$_sd/saved/${_f##*/}.tmp" "$_sd/saved/${_f##*/}" 2>/dev/null || true
    done
    return 0
}

# Taking in the remote copy, pushing, restoring, putting back and dropping a
# run's own outputs: artifact-persist-remote.sh (split out to keep this file
# under 500 lines, ADR-065; moved as is).
# shellcheck source=artifact-persist-remote.sh
source "${BASH_SOURCE[0]%/*}/artifact-persist-remote.sh"
