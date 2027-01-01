#!/usr/bin/env bash
# plugins/tool/hydrate/plugin.sh — Hydrate stage (#1074, ADR-021 §7, ADR-059 §3)
#
# Kind: tool  Tier: T0  (NO LLM calls — NEVER call route_to_model)
#
# Puts this issue's earlier outputs, saved on `zbuild/state/issue-<N>`, back in
# their LIVE places in the run's artifacts folder. First stage in the flow,
# before intake. A rerun of an issue continues it (ADR-021
# §6): an earlier run's output is that stage's latest output until the stage
# writes a newer one, so there is one place to read and no "restored" area.
# A file the run already has live is newer and is kept.
#
# A PARTIAL TREE IS NEVER PUT BACK. `git archive | tar` can fail mid-stream
# (disk full, permissions) leaving a half-extracted tree. PR #1880's review
# caught the engine adopting one. Extraction goes to a staging dir and only a
# complete one is copied into place.

[[ -n "${_ZBUILD_HYDRATE_LOADED:-}" ]] && return 0
_ZBUILD_HYDRATE_LOADED=1

# shellcheck source=../../../scripts/lib/plugin-bootstrap.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../scripts/lib/plugin-bootstrap.sh"
zbuild_plugin_bootstrap "${BASH_SOURCE[0]}"
# shellcheck source=../../../scripts/lib/stage-summary.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../scripts/lib/stage-summary.sh"
# #2366 (ADR-054 §5): the one result writer — contract 3, one outcome.
# shellcheck source=../../../scripts/lib/stage-result.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../scripts/lib/stage-result.sh"
_ZBUILD_HYDRATE_ROOT="$_ZBUILD_PLUGIN_ROOT"

# shellcheck source=../../../core/event-bus/event-bus.sh
source "$_ZBUILD_HYDRATE_ROOT/core/event-bus/event-bus.sh"
# shellcheck source=../../../core/state/artifact-persist.sh
source "$_ZBUILD_HYDRATE_ROOT/core/state/artifact-persist.sh"
# shellcheck source=../../../core/state/atomic.sh
source "$_ZBUILD_HYDRATE_ROOT/core/state/atomic.sh"
# shellcheck source=../../../core/output/stage-io.sh
source "$_ZBUILD_HYDRATE_ROOT/core/output/stage-io.sh"
# Audit D2/D3: hydrate reads the issue and keeps its texts (was intake's).
# shellcheck source=lib/issue.sh
source "$_ZBUILD_HYDRATE_ROOT/plugins/tool/hydrate/lib/issue.sh"
# shellcheck source=../../../scripts/lib/item-ids.sh
declare -F zb_stage_file_of_v >/dev/null 2>&1 || source "$_ZBUILD_HYDRATE_ROOT/scripts/lib/item-ids.sh"
_HYDRATE_SF=""; _HYDRATE_PX=""; zb_stage_file_of_v _HYDRATE_SF hydrate; zb_id_prefix_v _HYDRATE_PX "$_HYDRATE_SF"

# _hydrate_issue_or_stop <artifacts_dir> <issue> — the issue read and its texts
# kept (lib/issue.sh); a run on no issue (a --goal run) has none. Rc 1 when the
# run must stop, its result written saying why.
_hydrate_issue_or_stop() {
    _HYDRATE_ISSUE_JSON=""; _HYDRATE_PLACEHOLDER=""; _HYDRATE_READ=""
    if [[ -z "$2" || "$2" == 0 ]]; then
        # A --goal run: its goal is the run's text, kept as the issue's would be.
        [[ -n "${ZBUILD_GOAL:-}" ]] || return 0
        mkdir -p "$1" 2>/dev/null || true
        local _gm="" _grc=0 _gj
        _gj="$(jq -Rsc '{body: .}' <<< "$ZBUILD_GOAL")" || _grc=3
        (( _grc )) || _gm="$(_hydrate_texts_write "$1/hydrate-output.json" "$_gj" goal 2>&1)" || _grc=$?
        (( _grc == 0 )) && { _HYDRATE_READ=1; return 0; }
        _hydrate_write_result "$1" broken "the run's goal could not be kept in hydrate-output.json (rc $_grc)${_gm:+: ${_gm%%$'\n'*}}" "issue" 0
        return 1
    fi
    _hydrate_issue "$1" "$2" && { [[ -n "$_HYDRATE_PLACEHOLDER" ]] || _HYDRATE_READ=1; return 0; }
    _hydrate_write_result "$1" "$_HYDRATE_ISSUE_OUTCOME" "$_HYDRATE_ISSUE_WHY" "issue" 0
    return 1
}

# ─── _hydrate_fetch <issue> ──────────────────────────────────────────────────
# Make origin's copy of the state branch available locally.
#
# WHY: `_artifact_persist_restore` reads `refs/heads/<branch>` first and
# `refs/remotes/origin/<branch>` second. On a fresh clone — which every CI
# runner is — NEITHER exists until something fetches, so restore reports "first
# run" for an issue that has plenty of prior work. That is the half of ADR-021
# that only ever worked because the CI workflow fetched the branch itself in a
# `run:` block; doing it here is what makes local and CI one mechanism.
#
# Fetch updates the REMOTE-TRACKING ref only. It never moves `refs/heads`, so a
# local snapshot that was never pushed survives this untouched — which is the
# point: preferring origin over unpushed local work would lose that work.
_hydrate_fetch() {
    local issue="$1"
    local branch; branch="$(_artifact_persist_branch "$issue")"
    git remote get-url origin >/dev/null 2>&1 || return 0
    git fetch --quiet --no-tags origin \
        "+refs/heads/${branch}:refs/remotes/origin/${branch}" 2>/dev/null
}

# ─── _hydrate_put_back <from> <to> ───────────────────────────────────────────
# Delegate to _artifact_persist_put_back (canonical hardened implementation in
# core/state/artifact-persist.sh) so the hydrate plugin and the runner's resume
# rehydration path share one implementation with the same traversal guards.
_hydrate_put_back() {
    _artifact_persist_put_back "$1" "$2"
}

# ─── _hydrate_code_moved <staging> ───────────────────────────────────────────
# rc 0 when the outputs the save put in <staging> were not taken at the commit
# the branch is at now, with _HYDRATE_CODE_MOVED saying why: saved work is put
# back only when both commits are known and the same (ADR-021 §7). Newer
# commits, a rebase, an amend, a commit that never reached this branch, or a
# save that records no commit all start fresh. No process.
_hydrate_code_moved() {
    local _saved="" _now=""; local -a _any
    _HYDRATE_CODE_MOVED=""
    _any=("$1"/artifacts/*); [[ -e "${_any[0]}" ]] || return 1
    _artifact_persist_code_commit_v _now
    [[ -s "$1/code-commit" ]] && IFS= read -r _saved < "$1/code-commit"
    [[ "$_saved" =~ ^[0-9a-f]{40,64}$ ]] || _saved=""
    [[ -n "$_now" && "$_now" == "$_saved" ]] && return 1
    if [[ -z "$_saved" ]]; then
        _HYDRATE_CODE_MOVED="the saved work records no commit, so the code it was taken at is unknown"
    elif [[ -z "$_now" ]]; then
        _HYDRATE_CODE_MOVED="the branch's commit cannot be read, so the saved work (taken at ${_saved:0:12}) cannot be matched to it"
    else
        _HYDRATE_CODE_MOVED="the saved work was taken at other code (saved at ${_saved:0:12}, the branch is at ${_now:0:12})"
    fi
    _HYDRATE_CODE_MOVED+=": earlier work not put back"
    return 0
}

# _hydrate_take_back <saved dir> <artifacts dir> — every file the save holds,
# taken out of the run's folder: one find, and one rm for each it finds there.
_hydrate_take_back() {
    local f; local -a fs
    mapfile -d '' fs < <(cd "$1" 2>/dev/null && find . -type f -print0 2>/dev/null)
    for f in ${fs[@]+"${fs[@]}"}; do
        f="${f#./}"; [[ -n "$f" && "$f" != *..* && -e "$2/$f" ]] && rm -f "${2:?}/$f"
    done
    return 0
}

# ─── hydrate_run <stage_id> <state_file> ─────────────────────────────────────
hydrate_run() {
    local _stage_id="${1:-hydrate}"
    local _state_file="${2:-}"

    local _issue="${ZBUILD_ISSUE_NUMBER:-${ZBUILD_ISSUE:-0}}"
    local _state_dir
    if [[ -n "$_state_file" ]]; then
        _state_dir="$(dirname "$_state_file")"
    else
        _state_dir="${ZBUILD_STATE_DIR:-}"
    fi
    local _artifacts_dir="${ZBUILD_ARTIFACT_DIR:-$_state_dir/artifacts}"

    emit_event "hydrate.start" "stage=$_stage_id" "issue=$_issue" 2>/dev/null || true

    if ! _artifact_persist_has_identity "$_issue"; then
        # Neither an issue nor a goal: no identity, so nothing to hydrate from.
        # A --goal run DOES have one (#1931) and no longer lands here.
        _hydrate_write_result "$_artifacts_dir" "pass" \
            "no identity — neither an issue nor a goal" "skipped" 0
        emit_event "hydrate.complete" "stage=$_stage_id" "issue=$_issue" \
            "restored=0" "reason=no_issue" 2>/dev/null || true
        return 0
    fi

    # The engine derives and exports this; we only fill it. Recomputing the same
    # expression here rather than inventing one keeps the two halves from
    # drifting — a boundary whose halves disagree about where something lives is
    # not a boundary (#1809).
    # #2225: --no-resume recreates — nothing from a prior run is restored. The
    # saved history is still fetched and adopted (below), so the next snapshot
    # extends it rather than force-pushing a new one over it (review #2229).
    if [[ "${ZBUILD_RESUME:-1}" == "0" ]]; then
        if ! _hydrate_fetch "$_issue"; then
            emit_event "hydrate.fetch.failed" "stage=$_stage_id" "issue=$_issue" 2>/dev/null || true
        fi
        if ! _artifact_persist_adopt_remote "$_issue"; then
            emit_event "hydrate.adopt.failed" "stage=$_stage_id" "issue=$_issue" \
                "reason=${_ARTIFACT_PERSIST_LAST_REASON:-unknown}" 2>/dev/null || true
        fi
        _hydrate_issue_or_stop "$_artifacts_dir" "$_issue" || return 1
        _hydrate_write_result "$_artifacts_dir" "pass" \
            "fresh start (--no-resume): prior work not restored; the saved history is kept" "skipped" 0
        emit_event "hydrate.complete" "stage=$_stage_id" "issue=$_issue" \
            "restored=0" "reason=no_resume" 2>/dev/null || true
        return 0
    fi

    local _staging="$_state_dir/hydrate.staging"

    if ! _hydrate_fetch "$_issue"; then
        # Not fatal, and not silent. An offline developer still hydrates from a
        # local snapshot; a CI runner does not, and needs to see why.
        emit_event "hydrate.fetch.failed" "stage=$_stage_id" "issue=$_issue" 2>/dev/null || true
    fi

    rm -rf "$_staging" 2>/dev/null || true
    # #2366: pass, or fail when prior work exists but could not be put back.
    local _verdict="pass" _reason="" _status="empty" _count=0 _source=""
    _HYDRATE_CODE_MOVED=""

    if _artifact_persist_restore "$_issue" "$_staging"; then
        _status="${_ARTIFACT_PERSIST_LAST_STATUS:-unknown}"
        # Read the source BEFORE anything else touches the outcome channel:
        # _artifact_persist_adopt_remote below resets it. #1921.
        _source="${_ARTIFACT_PERSIST_LAST_SOURCE:-}"
    else
        _status="failed"
        _verdict="fail"
        # PATH-FREE on purpose. The library's reason embeds absolute paths
        # (`repo_root=… git_dir=… cwd=…`), which differ between two runs of the
        # same pipeline — the parity test caught exactly that. ADR-027 also
        # lists path leakage as mandatory: a result artifact can be quoted into
        # a GitHub comment. The detail still reaches the operator, on the event
        # and the warn below, which stay local.
        _reason="restore failed (see hydrate.restore.failed)"
        emit_event "hydrate.restore.failed" "stage=$_stage_id" "issue=$_issue" \
            "reason=${_ARTIFACT_PERSIST_LAST_REASON:-unknown}" 2>/dev/null || true
        warn "hydrate: restore failed: ${_ARTIFACT_PERSIST_LAST_REASON:-unknown}"
    fi

    # Put back ONLY a complete extraction. On failure the staging tree is
    # discarded whole — a half-restored artifact set seeded into a stage is
    # worse than no prior work at all (PR #1880 review). No-clobber: a live
    # file is this run's own, and newer.
    # #2611 (ADR-021 §7): an earlier run's hand-offs and old per-item logs are
    # that run's alone — dropped before anything is counted or put back.
    # ADR-021 §7: saved work taken at other code is not put back: a plan, a
    # test's fingerprints or a stage's answers there may describe code that is
    # not the branch's.
    if [[ "$_status" != "failed" ]] && _hydrate_code_moved "$_staging"; then
        _status="code_moved"; _reason="$_HYDRATE_CODE_MOVED"
        # A resume before this finished may have laid the same files down:
        # hydrate runs first, so any of them in the run's folder came from it.
        _hydrate_take_back "$_staging/artifacts" "$_artifacts_dir"
        rm -rf "${_staging:?}/artifacts" 2>/dev/null || true
    fi
    [[ "$_status" != "failed" ]] && _artifact_persist_drop_run_only "$_staging/artifacts"
    # A records file its maker could no longer write to is started over (audit D-2).
    [[ "$_status" != "failed" ]] && _artifact_persist_drop_outdated_records "$_staging/artifacts"
    if [[ "$_status" != "failed" && -d "$_staging/artifacts" ]] \
       && [[ -n "$(ls -A "$_staging/artifacts" 2>/dev/null)" ]]; then
        _count="$(find "$_staging/artifacts" -type f 2>/dev/null | /usr/bin/grep -c . || true)"
        if _artifact_persist_put_back "$_staging/artifacts" "$_artifacts_dir"; then
            [[ -n "$_reason" ]] || _reason="restored $_count artifact(s) from zbuild/state/issue-$_issue"
        else
            _verdict="fail"
            _reason="restored tree could not be put in place"
            _count=0
        fi
    else
        [[ -n "$_reason" ]] || _reason="no prior work for issue $_issue (first run)"
    fi
    rm -rf "${_staging:?}" 2>/dev/null || true

    # Give the snapshot a parent to chain onto. A fetch only ever writes
    # refs/remotes/origin/<branch>, so on a CI runner refs/heads never exists —
    # _artifact_persist_snapshot then roots a new history and the force-push
    # orphans everything already on origin (#1921). Adopt is absent-only, so the
    # unpushed-local-work invariant above is untouched. Deliberately AFTER the
    # restore, whose source we captured before this resets the channel.
    if ! _artifact_persist_adopt_remote "$_issue"; then
        emit_event "hydrate.adopt.failed" "stage=$_stage_id" "issue=$_issue" \
            "reason=${_ARTIFACT_PERSIST_LAST_REASON:-unknown}" 2>/dev/null || true
    fi

    # The issue after the restore: its texts are set against the ones put back.
    _hydrate_issue_or_stop "$_artifacts_dir" "$_issue" || return 1
    _hydrate_write_result "$_artifacts_dir" "$_verdict" "$_reason" "$_status" "$_count" "$_source"
    emit_event "hydrate.complete" "stage=$_stage_id" "issue=$_issue" \
        "restored=$_count" "status=$_status" "source=${_source:-none}" \
        ${_HYDRATE_CODE_MOVED:+"reason=code_moved"} 2>/dev/null || true
    # 0 unless the issue stopped the run (above). Prior work is an
    # optimisation: a run that cannot find any still has everything it needs.
    return 0
}

_hydrate_write_result() {
    local _dir="$1" _verdict="$2" _reason="$3" _status="$4" _count="$5" _src="${6:-}"
    mkdir -p "$_dir" 2>/dev/null || true
    local _file="$_dir/hydrate-output.json"
    # #2680: the issue's words are hydrate's records, never copied here. The
    # result says whether this run read them (issue_read), so a run whose read
    # failed never goes on with an earlier run's text; a stand-in it made for an
    # offline smoke run is named.
    local _rd=false; [[ -n "${_HYDRATE_READ:-}" ]] && _rd=true
    if ! stage_result_write "$_file" "$_verdict" "${_reason:-no detail}" \
            "$(jq -nc --arg s "$_status" --argjson c "${_count:-0}" --arg src "$_src" --arg ph "${_HYDRATE_PLACEHOLDER:-}" \
                --argjson rd "$_rd" \
                '{status: $s, restored: $c, source: (if $src == "" then null else $src end), issue_read: $rd}
                 + (if $ph != "" then {placeholder: $ph} else {} end)')"; then
        emit_event "hydrate.result.write_failed" "file=$_file" 2>/dev/null || true
    fi
    # ADR-067 §8: every hydrate terminal funnels through here, and the real
    # counts are already in hand.
    stage_summary_write "$_dir/hydrate-summary.md" "hydrate" "$_verdict" \
        "restored ${_count:-0} artifact(s) from prior runs (${_status:-unknown})" \
        "$(printf -- '- source: %s\n- detail: %s' "${_src:-none}" "${_reason:-none}")"
}
