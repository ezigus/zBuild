#!/usr/bin/env bash
# core/state/artifact-persist-remote.sh — the state branch's remote side and
# its way back: taking in the remote copy (#1921), pushing it (#1071),
# restoring a snapshot, putting it back (#1805) and dropping a run's own
# outputs (#2611). Split from artifact-persist.sh (ADR-065: under 500 lines),
# which sources it; the functions are moved as they were.
#
# Sourced library: no set -euo pipefail.

# The same lazy load artifact-persist.sh makes: zbuild_engine_tmpdir_v is
# helpers.sh's, and this file cannot assume it arrived first.
if ! declare -F zbuild_engine_tmpdir_v >/dev/null 2>&1; then
    # shellcheck source=../../scripts/lib/helpers.sh
    source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../../scripts/lib" && pwd)/helpers.sh" 2>/dev/null || true
fi

[[ -n "${_ZBUILD_ARTIFACT_PERSIST_REMOTE_LOADED:-}" ]] && return 0
_ZBUILD_ARTIFACT_PERSIST_REMOTE_LOADED=1

# ─── _artifact_persist_adopt_remote <issue> [repo_root] (#1921) ─────────────
# Point the LOCAL `refs/heads/<branch>` at the fetched remote-tracking ref, but
# ONLY when the local ref does not already exist.
#
# WHY: `_hydrate_fetch` updates `refs/remotes/origin/<branch>` and deliberately
# never touches `refs/heads`. On a CI runner refs/heads therefore never exists —
# so `_artifact_persist_snapshot` finds no parent (:229) and ROOTS a new history,
# and the `--force` push then orphans everything already on origin. The branch
# could never accumulate in CI, the `unchanged` short-circuit could never fire,
# and two concurrent runs could clobber each other with no common ancestor.
#
# ABSENT-ONLY IS THE POINT, not a micro-optimisation. hydrate's manifest states
# the invariant: a LOCAL snapshot wins on read when both exist, because it may
# carry work an earlier push never delivered. Adopting unconditionally would
# discard exactly that work.
_artifact_persist_adopt_remote() {
    _artifact_persist_reset_status
    local issue="${1:-0}" repo_root="${2:-$(git rev-parse --show-toplevel 2>/dev/null)}"

    _artifact_persist_has_identity "$issue" || {
        _ARTIFACT_PERSIST_LAST_STATUS="empty"
        _ARTIFACT_PERSIST_LAST_REASON="no identity to adopt under"
        return 0
    }

    local _gd=""
    [[ -n "$repo_root" ]] && _artifact_persist_git_dir_v _gd "$repo_root"
    if [[ -z "$repo_root" || ! -d "$_gd" ]]; then
        _ARTIFACT_PERSIST_LAST_STATUS="failed"
        _ARTIFACT_PERSIST_LAST_REASON="unresolvable repo: repo_root=[${repo_root:-<empty>}] git_dir=[${_gd:-<empty>}]"
        return 1
    fi

    local branch; _artifact_persist_branch_v branch "$issue"

    if GIT_DIR="$_gd" git rev-parse -q --verify "refs/heads/$branch" >/dev/null 2>&1; then
        _ARTIFACT_PERSIST_LAST_STATUS="kept"
        _ARTIFACT_PERSIST_LAST_REASON="local $branch already exists — left untouched"
        return 0
    fi

    local remote_tip
    if ! remote_tip="$(GIT_DIR="$_gd" git rev-parse -q --verify "refs/remotes/origin/$branch" 2>/dev/null)" \
            || [[ -z "$remote_tip" ]]; then
        _ARTIFACT_PERSIST_LAST_STATUS="empty"
        _ARTIFACT_PERSIST_LAST_REASON="no refs/remotes/origin/$branch to adopt (first run)"
        return 0
    fi

    local _ar_err; _ar_err="$(mktemp -u "$(zbuild_engine_tmpdir)/zbuild-adopt-err.XXXXXX" 2>/dev/null)" || _ar_err="/dev/null"
    [[ -n "$_ar_err" ]] || _ar_err="/dev/null"
    if ! GIT_DIR="$_gd" git update-ref "refs/heads/$branch" "$remote_tip" 2>"$_ar_err"; then
        local err; err="$(cat "$_ar_err" 2>/dev/null | tr '\n' ' ')"
        [[ "$_ar_err" != "/dev/null" ]] && rm -f "$_ar_err"
        _ARTIFACT_PERSIST_LAST_STATUS="failed"
        _ARTIFACT_PERSIST_LAST_REASON="git update-ref $branch failed: ${err:-<no stderr>} (git_dir=$_gd)"
        return 1
    fi
    [[ "$_ar_err" != "/dev/null" ]] && rm -f "$_ar_err"
    _ARTIFACT_PERSIST_LAST_STATUS="adopted"
    _ARTIFACT_PERSIST_LAST_REASON="adopted origin/$branch as the local snapshot parent"
    return 0
}

# ─── _artifact_persist_push <issue> [repo_root] (#1071) ─────────────────────
# Push `zbuild/state/issue-<N>` to origin.
#
# WHY THIS DID NOT EXIST: this file has never contained a `git push`. It writes
# a LOCAL ref with plumbing and reads `refs/remotes/origin/<branch>` only as a
# restore fallback. The only state-branch push in the repository is a shell
# block inside `.github/workflows/zbuild-pipeline.yml`, which no local run
# executes — so ADR-021 §7's "push the state branch once at the end, pass or
# fail" was true of CI and of nothing else. #1921 measured the consequence.
#
# BEST-EFFORT BY CONTRACT. A failed push degrades to "state is local only",
# which is today's behaviour for every local run — so the fallback is already
# proven in production. It sets status/reason for the caller to REPORT; a silent
# failure here is precisely how #1921 went unnoticed for the life of the
# feature.
#
# `--force` matches the existing CI push: the state branch is a snapshot, not a
# history, and a snapshot that refuses to advance because it is not a
# fast-forward is a snapshot nobody can use. The concurrency hazard that creates
# is #1764's, and it is answered by ADR-059 §4's per-issue admission lock — not
# by making this a non-force push, which would simply fail instead.
_artifact_persist_push() {
    _artifact_persist_reset_status
    local issue="${1:-0}" repo_root="${2:-$(git rev-parse --show-toplevel 2>/dev/null)}"
    _artifact_persist_has_identity "$issue" || {
        _ARTIFACT_PERSIST_LAST_STATUS="empty"
        _ARTIFACT_PERSIST_LAST_REASON="no identity to push under (issue=${issue:-<empty>}, no goal)"
        return 0
    }
    local _gd=""
    [[ -n "$repo_root" ]] && _artifact_persist_git_dir_v _gd "$repo_root"
    if [[ -z "$repo_root" || ! -d "$_gd" ]]; then
        _ARTIFACT_PERSIST_LAST_STATUS="failed"
        _ARTIFACT_PERSIST_LAST_REASON="unresolvable repo: repo_root=[${repo_root:-<empty>}] git_dir=[${_gd:-<empty>}]"
        return 1
    fi

    local branch; _artifact_persist_branch_v branch "$issue"
    # The tip's tree, origin's tip, the tip and its parent, in one call:
    # "<name> missing" for none.
    local tip_tree parent tip tip_parent
    { IFS= read -r tip_tree; IFS= read -r parent; IFS= read -r tip; IFS= read -r tip_parent; } \
        < <(GIT_DIR="$_gd" git cat-file --batch-check='%(objectname)' 2>/dev/null \
        <<< "refs/heads/$branch^{tree}"$'\n'"refs/remotes/origin/$branch"$'\n'"refs/heads/$branch"$'\n'"refs/heads/$branch^")
    [[ "$parent" =~ ^[0-9a-f]{40,64}$ ]] || parent=""
    [[ "$tip_parent" =~ ^[0-9a-f]{40,64}$ ]] || tip_parent=""
    if ! [[ "$tip_tree" =~ ^[0-9a-f]{40,64}$ ]]; then
        _ARTIFACT_PERSIST_LAST_STATUS="empty"
        _ARTIFACT_PERSIST_LAST_REASON="no local branch $branch to push (nothing was snapshotted)"
        return 0
    fi
    # ADR-021 §7: what is pushed is scanned first, as it is pushed — the tip's
    # tree. A file the scan refuses is left out of the pushed commit, and
    # named; the rest is saved. A tip that is one commit on origin's own tip
    # goes as it is; any other is a new commit on origin's tip, so a local
    # snapshot never leaves unscanned, and the local branch moves to it.
    local commit found="" lo="" f rule _sc=0 out_f=""
    found="$(_artifact_persist_find_secret "$_gd" "$tip_tree" "$repo_root")" || _sc=$?
    if (( _sc > 1 )); then
        _ARTIFACT_PERSIST_LAST_STATUS="failed"
        _ARTIFACT_PERSIST_LAST_REASON="the secret scan could not run on $branch: nothing was pushed"
        return 1
    fi
    while IFS= read -r f; do
        [[ -n "$f" ]] || continue
        rule="${f##*:}"; f="${f%:*}"; out_f+="$f"$'\n'
        lo+="${lo:+, }$f ($rule)"
    done <<< "$found"
    commit=""
    [[ -z "$out_f" && "$tip_parent" == "$parent" ]] && commit="$tip"
    [[ -n "$commit" || -z "$out_f" ]] || _artifact_persist_tree_without_v tip_tree "$_gd" "$tip_tree" "$out_f" || {
        _ARTIFACT_PERSIST_LAST_STATUS="failed"
        _ARTIFACT_PERSIST_LAST_REASON="the files to leave out of $branch could not be taken out: nothing was pushed"
        return 1
    }
    [[ -n "$commit" ]] || commit="$(GIT_DIR="$_gd" git commit-tree "$tip_tree" ${parent:+-p "$parent"} \
        -m "zbuild: persist artifacts for #$issue [skip ci]" 2>/dev/null)" || commit=""
    if [[ -z "$commit" ]]; then
        _ARTIFACT_PERSIST_LAST_STATUS="failed"
        _ARTIFACT_PERSIST_LAST_REASON="git commit-tree failed for $branch: nothing was pushed"
        return 1
    fi
    local _p_err; _artifact_persist_tmp_name_v _p_err zbuild-push-err || _p_err=""
    if GIT_DIR="$_gd" git push --force origin \
            "$commit:refs/heads/$branch" 2>"${_p_err:-/dev/null}"; then
        # Named once the push saved the rest: a failed push left nothing out.
        _ARTIFACT_PERSIST_LEFT_OUT="$found"
        while IFS= read -r f; do
            [[ -n "$f" ]] && emit_event "artifact.save.left_out" "issue=$issue" "file=${f%:*}" "reason=${f##*:}" 2>/dev/null || true
        done <<< "$found"
        # The local branch becomes the commit origin holds: the CI hand-off
        # counts the state as on origin only when the two are one commit, so a
        # branch that cannot be moved is a failed save, in git's words.
        local uerr=""
        if [[ "$commit" != "$tip" ]] && ! GIT_DIR="$_gd" git update-ref "refs/heads/$branch" "$commit" 2>"${_p_err:-/dev/null}"; then
            [[ -n "$_p_err" ]] && { IFS= read -r uerr < "$_p_err" || true; }
            [[ -n "$_p_err" ]] && rm -f "$_p_err"
            _ARTIFACT_PERSIST_LAST_STATUS="failed"
            _ARTIFACT_PERSIST_LAST_REASON="pushed $branch to origin, but the local $branch could not be moved to it: ${uerr:-git update-ref failed}"
            return 1
        fi
        [[ -n "$_p_err" ]] && rm -f "$_p_err"
        _ARTIFACT_PERSIST_LAST_STATUS="saved"
        _ARTIFACT_PERSIST_LAST_REASON="pushed $branch to origin${lo:+; left out, holding what looks like a secret: $lo}"
        return 0
    fi
    local err=""; [[ -n "$_p_err" ]] && _artifact_persist_push_reason_v err "$_p_err"
    [[ -n "$_p_err" ]] && rm -f "$_p_err"
    # Asked only once a push fails: a repository with no origin has nowhere to push.
    if ! GIT_DIR="$_gd" git remote get-url origin >/dev/null 2>&1; then
        _ARTIFACT_PERSIST_LAST_STATUS="empty"
        _ARTIFACT_PERSIST_LAST_REASON="no origin remote configured"
        return 0
    fi
    _ARTIFACT_PERSIST_LAST_STATUS="failed"
    _ARTIFACT_PERSIST_LAST_REASON="git push $branch failed: ${err:-<no stderr>}"
    return 1
}

# _artifact_persist_tree_without_v <var> <git_dir> <tree> <paths> — <tree>
# without each path of <paths> (a line each), in a throwaway index.
_artifact_persist_tree_without_v() {
    local -n _aptw="$1"; local _gd="$2" idx f t
    local -a rm=()
    while IFS= read -r f; do [[ -n "$f" ]] && rm+=("$f"); done <<< "$4"
    _artifact_persist_tmp_name_v idx zbuild-push-idx || return 1
    GIT_INDEX_FILE="$idx" GIT_DIR="$_gd" git read-tree "$3" 2>/dev/null \
        && GIT_INDEX_FILE="$idx" GIT_DIR="$_gd" git -c core.precomposeunicode=false update-index --force-remove -- "${rm[@]}" 2>/dev/null \
        && t="$(GIT_INDEX_FILE="$idx" GIT_DIR="$_gd" git write-tree 2>/dev/null)" || t=""
    rm -f "$idx"
    [[ -n "$t" ]] || return 1
    _aptw="$t"
}

# ─── _artifact_persist_restore <issue> <restored_dir> [repo_root] ───────────
# Extract the tip of the state branch into <restored_dir> (created if absent).
# Prefers a local refs/heads/<branch>; falls back to refs/remotes/origin/<branch>
# when only the fetched remote ref is present (CI). No-op (rc 0, empty dir) when
# no state branch exists. Never touches the working tree.
_artifact_persist_restore() {
    _artifact_persist_reset_status
    local issue="${1:-0}" restored_dir="$2" repo_root="${3:-$(git rev-parse --show-toplevel 2>/dev/null)}"
    # Resolve the SHARED git dir (see _artifact_persist_git_dir). Two reasons:
    #   1. refs must be read from the shared store, not a per-worktree view;
    #   2. the old guard tested `-d "$repo_root/.git"`, which is FALSE in a linked
    #      worktree because .git is a file there — restore would silently no-op and
    #      prior artifacts would never come back, with no error to notice.
    local _gd=""
    [[ -n "$repo_root" ]] && _artifact_persist_git_dir_v _gd "$repo_root"
    [[ -z "$restored_dir" ]] && { _ARTIFACT_PERSIST_LAST_STATUS="failed"
        _ARTIFACT_PERSIST_LAST_REASON="no restored_dir given"; return 2; }
    if [[ -z "$repo_root" || ! -d "$_gd" ]]; then
        _ARTIFACT_PERSIST_LAST_STATUS="failed"
        _ARTIFACT_PERSIST_LAST_REASON="unresolvable repo: repo_root=[${repo_root:-<empty>}] git_dir=[${_gd:-<empty>}] cwd=[$PWD]"
        return 1
    fi

    local branch; _artifact_persist_branch_v branch "$issue"
    local ref=""
    if GIT_DIR="$_gd" git rev-parse -q --verify "refs/heads/$branch" >/dev/null 2>&1; then
        ref="refs/heads/$branch"
        _ARTIFACT_PERSIST_LAST_SOURCE="local"
    elif GIT_DIR="$_gd" git rev-parse -q --verify "refs/remotes/origin/$branch" >/dev/null 2>&1; then
        ref="refs/remotes/origin/$branch"
        _ARTIFACT_PERSIST_LAST_SOURCE="remote"
    else
        # A first-ever run for this issue. Genuinely nothing to restore — the one
        # early return here that is NOT a failure.
        _ARTIFACT_PERSIST_LAST_STATUS="empty"
        _ARTIFACT_PERSIST_LAST_REASON="no $branch locally or on origin (first run)"
        return 0
    fi

    if ! mkdir -p "$restored_dir"; then
        _ARTIFACT_PERSIST_LAST_STATUS="failed"
        _ARTIFACT_PERSIST_LAST_REASON="mkdir -p $restored_dir failed"
        return 1
    fi
    # git archive streams the tree; tar unpacks it, no checkout / index change.
    # #1878: PIPESTATUS, not the pipeline rc — a failing `git archive` piped into
    # a happy `tar` yields rc=0, so a broken restore reported success.
    # PR #1880 review: guarded (see the _ct_err note above).
    local _ar_err; _ar_err="$(mktemp -u "$(zbuild_engine_tmpdir)/zbuild-restore-err.XXXXXX" 2>/dev/null)" || _ar_err="/dev/null"
    [[ -n "$_ar_err" ]] || _ar_err="/dev/null"
    GIT_DIR="$_gd" git archive "$ref" 2>"$_ar_err" | tar -x -C "$restored_dir" 2>>"$_ar_err"
    local _st=("${PIPESTATUS[@]}")
    if [[ "${_st[0]}" -ne 0 || "${_st[1]}" -ne 0 ]]; then
        local err; err="$(cat "$_ar_err" 2>/dev/null | tr '\n' ' ')"
        rm -f "$_ar_err"
        _ARTIFACT_PERSIST_LAST_STATUS="failed"
        _ARTIFACT_PERSIST_LAST_REASON="restore of $ref failed (archive rc=${_st[0]} tar rc=${_st[1]}): ${err:-<no stderr>}"
        return 1
    fi
    rm -f "$_ar_err"
    # PR #1880 review: "restored", NOT "saved". The same channel carries both
    # operations' outcomes, so reusing "saved" would let a caller checking
    # `== "saved"` to confirm a SNAPSHOT be satisfied by a restore that happened
    # to run first — the restore runs once at startup, before any snapshot.
    _ARTIFACT_PERSIST_LAST_STATUS="restored"
    _ARTIFACT_PERSIST_LAST_REASON="restored from $ref"
    return 0
}

# ─── _artifact_persist_put_back <from> <to> (#1805, ADR-021 §6.6) ───────────
# Copy every file under <from> to the same place under <to>, skipping any file
# <to> already has (no-clobber) and skipping stage-io/ records (model call logs,
# not stage output). Extracted from _hydrate_put_back so the runner's resume
# rehydration and the hydrate plugin share one implementation; a resume keeps
# the run's own hand-offs, and hydrate drops an earlier run's before this
# (_artifact_persist_drop_run_only, #2611).
_artifact_persist_put_back() {
    local from="$1" to="$2" f rel
    mkdir -p "$to" || return 1
    while IFS= read -r -d '' f; do
        rel="${f#"$from"/}"
        [[ "$rel" == stage-io/* || -e "$to/$rel" ]] && continue
        { [[ "$rel" != */* ]] || mkdir -p "$to/${rel%/*}"; } && cp -p "$f" "$to/$rel" || return 1
    done < <(find "$from" -type f -print0 2>/dev/null)
    return 0
}

# ─── _artifact_persist_drop_run_only <artifacts_dir> (#2611, ADR-021 §7) ────
# Remove what lives only within the run that wrote it from an earlier run's
# restored tree, before hydrate puts it back: its hand-offs (handoffs/, and the
# <kept>-handed-/-handoffs-<item> files saved before that folder), and the
# negctl and reachability logs saved before their folders (the gate empties the
# folders themselves). Only names at the top of <artifacts_dir> are matched.
_artifact_persist_drop_run_only() {
    local d="${1:?}" f
    [[ -d "$d" ]] || return 0
    rm -rf "${d:?}/handoffs" 2>/dev/null || true
    local -a gone=()
    for f in "$d"/*-handed-* "$d"/*-handoffs-* "$d"/negctl-*.log "$d"/reachability-*.log; do
        [[ -f "$f" ]] && gone+=("$f")
    done
    (( ${#gone[@]} )) && rm -f "${gone[@]}" 2>/dev/null
    return 0
}

# _artifact_persist_keep_numbering <artifacts dir> — a run that starts from
# nothing keeps each records file's numbering and nothing else of the saved
# work: no record, answer, result or other output, so no id is given twice
# (ADR-021 §7, ADR-077 §4). A records file is found by what it holds, whatever
# the run's flow: each top-level file the records library reads as one keeps its
# numbering. The rest goes with the tree, in one delete whatever its size.
_artifact_persist_keep_numbering() {
    local d="${1:?}" f c _w="" _r="${BASH_SOURCE[0]%/*}/../.."
    [[ -d "$d" ]] || return 0
    declare -F zb_rec_keep_numbering >/dev/null 2>&1 || source "$_r/scripts/lib/record-file.sh"
    if mkdir -p "$d.keep"; then
        for f in "$d"/*; do
            [[ -f "$f" && ! -L "$f" ]] || continue
            c=""; IFS= read -r -n1 c 2>/dev/null < "$f"
            [[ "$c" == "{" ]] || continue
            # Not a records file (1) goes; numbering read but not written (2) fails it.
            zb_rec_keep_numbering "$f" "$d.keep/${f##*/}" || (( $? == 1 )) || { _w=1; break; }
        done
        [[ -z "$_w" ]] && rm -rf "$d" && mv "$d.keep" "$d" && return 0
    fi
    # A trim that cannot finish leaves nothing to put back.
    rm -rf "$d" "$d.keep" 2>/dev/null
    return 1
}

# _artifact_persist_drop_outdated_records <artifacts dir> — a restored record
# of a kind its maker's stage file no longer creates is not put back: its maker
# could not write to its file again (audit D-2: intake's old issue-text records
# broke intake on every later run of an issue). The file and its numbering are
# kept, so no id is given twice (D-3). The files are the run's records outputs
# (zb_run_records_files_v), never found by a file name. One its maker cannot
# use at all (the form before A2), or cannot trim, is not put back, said so.
_artifact_persist_drop_outdated_records() {
    local d="${1:?}" f by kinds k m cr bad _r="${BASH_SOURCE[0]%/*}/../.."
    local -a fs=()
    [[ -d "$d" ]] || return 0
    declare -F zb_manifest_records_v >/dev/null 2>&1 || source "$_r/scripts/lib/manifest-records.sh"
    declare -F _inputs_stage_manifest_v >/dev/null 2>&1 || source "$_r/core/plugin-registry/manifest-index.sh"
    declare -F zb_run_records_files_v >/dev/null 2>&1 || source "$_r/core/pipeline/loop-waits.sh"
    declare -F zb_rec_keep_kinds >/dev/null 2>&1 || source "$_r/scripts/lib/record-file.sh"
    zb_run_records_files_v fs "${ZBUILD_PLUGINS_ROOT:-$_r/plugins}" "${d%/*}"
    for f in ${fs[@]+"${fs[@]}"}; do
        IFS=$'\t' read -r by kinds < <(jq -r '"\(.by // "")\t\([.records[]?.kind] | unique | join(" "))"' "$f" 2>/dev/null) || continue
        [[ -n "$by" && -n "$kinds" ]] || continue
        m=""; _inputs_stage_manifest_v m "$by" || continue
        cr=""; zb_manifest_records_v cr "$m" creates || continue   # unread: nothing known, kept
        bad=0
        for k in $kinds; do
            [[ " $cr " == *" $k "* ]] || { read -ra k <<< "$cr"; zb_rec_keep_kinds "$f" "${k[@]}" || bad=1; break; }
        done
        (( bad )) || zb_rec_list "$f" > /dev/null 2>&1 || bad=1
        (( bad )) || continue
        rm -f "$f" && printf 'restore: %s is not put back: %s cannot use it\n' "$f" "$by" >&2
    done
    return 0
}
