#!/usr/bin/env bash
# acceptance-negctl.sh — Level-2 of the acceptance-contract gate (ADR-069, #922).
#
# Negative control: a SPEC-n's tagged test must FAIL when the implementation is
# reverted to the merge-base with the default branch, and PASS at HEAD. A test
# that passes at baseline is tautological (it does not depend on the change) and
# is rejected — this is what catches the #844-class "green but inert" defect.
#
# Mechanism (ADR-078 §5): the SPECs' test files run once on each side with the
# repository's run_some, then its results:
#   baseline — a detached `git worktree` at the merge-base, with the test files
#              overlaid from HEAD (impl reverted, tests current).
#   head     — the test files in repo_root (everything at HEAD).
#   valid control ⇔ the SPEC's result is failed at baseline and passed at head.
#
# Only a code requirement (`[code]`, the old `[change]`, or no tag) is checked
# this way (#2304, ADR-069 §6). A done requirement (`[done]`, the old `[guard]`)
# and a no-code one (`[no-code]`) have nothing on the old code to fail, so they
# are not run (§4): NEGCTL SKIP <id> already_done | no_code.
#
# Source-only; no `set -e` at top level (would mutate caller options).


# #2010: zbuild_engine_tmpdir names where engine code writes temp files.
# Lazy-sourced, same pattern lifecycle.sh uses for stage-scratch.sh: this
# file is sourced from several entry points and cannot assume helpers.sh
# arrived first. helpers.sh sources only compat.sh, so there is no cycle.
if ! declare -F zbuild_engine_tmpdir >/dev/null 2>&1; then
    # shellcheck source=./helpers.sh
    source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/helpers.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" helpers.sh"
fi

[[ -n "${_ACCEPTANCE_NEGCTL_LOADED:-}" ]] && return 0
_ACCEPTANCE_NEGCTL_LOADED=1

_ACCEPTANCE_NEGCTL_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
# shellcheck source=./acceptance-block.sh
source "$_ACCEPTANCE_NEGCTL_DIR/acceptance-block.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" acceptance-block.sh"
# shellcheck source=./acceptance-coverage.sh
source "$_ACCEPTANCE_NEGCTL_DIR/acceptance-coverage.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" acceptance-coverage.sh"
# shellcheck source=./merge-base.sh
source "$_ACCEPTANCE_NEGCTL_DIR/merge-base.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" merge-base.sh"
# The one writer of kept output, masked (zb_keep_output, ADR-004 §6).
# shellcheck source=./secret-patterns.sh
declare -F zb_keep_output >/dev/null 2>&1 || source "$_ACCEPTANCE_NEGCTL_DIR/secret-patterns.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" secret-patterns.sh"
# #1644: the sandbox below scrubs runner state via the SAME contract the test
# stage uses, instead of a second, partial hand-list that keeps falling behind.
# shellcheck source=env-scrub.sh
source "$_ACCEPTANCE_NEGCTL_DIR/env-scrub.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" env-scrub.sh"

# The paths it judges and the exit codes it reads: acceptance-negctl-paths.sh,
# split out to keep this file under 500 lines (ADR-065).
# shellcheck source=./acceptance-negctl-paths.sh
source "$_ACCEPTANCE_NEGCTL_DIR/acceptance-negctl-paths.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" acceptance-negctl-paths.sh"

# _negctl_bound_log <file> [max_bytes] — keep only the last max_bytes of a log so
# a runaway test cannot blow up the state dir. Default cap 64 KiB.
_negctl_bound_log() {
    local f="$1" cap="${2:-65536}"
    [[ -n "$f" && -f "$f" ]] || return 0
    local sz; sz="$(wc -c 2>/dev/null < "$f" || echo 0)"
    if [[ "$sz" =~ ^[0-9]+$ && "$sz" -gt "$cap" ]]; then
        tail -c "$cap" "$f" > "$f.tmp" 2>/dev/null && mv "$f.tmp" "$f" 2>/dev/null || true
    fi
}

# _negctl_emit_whole_run_skip <design_md> <reason> — #1715: a whole-run skip's
# reason is run-wide but the roster of unverified SPECs is not, so emit one line
# per declared SPEC. Falls back to the pre-#1715 bare line when the roster cannot
# be read: emitting nothing would turn "we verified nothing, here is what" into
# silence, which reads identically to the check never having run.
_negctl_emit_whole_run_skip() {
    local design_md="$1" reason="$2" spec_id emitted=0
    while IFS= read -r spec_id; do
        [[ -z "$spec_id" ]] && continue
        printf 'NEGCTL SKIP %s %s\n' "$spec_id" "$reason"
        emitted=1
    done < <(acceptance_list_spec_ids "$design_md" 2>/dev/null || true)
    [[ "$emitted" -eq 0 ]] && printf 'NEGCTL SKIP %s\n' "$reason"
    return 0
}

# acceptance_negctl_check <design_md> <repo_root>
# Prints one verdict line per SPEC-n:
#   NEGCTL PASS <spec_id>      — its result is failed at baseline, passed at HEAD
#   NEGCTL FAIL <spec_id> <reason>   reason ∈ {tautology, not_passing_at_head,
#                                no_testfile, no_result_at_base <why>,
#                                no_result_at_head <why>}; <why> is skipped or untested
#   NEGCTL ERROR <detail>      — baseline_resolve_failed, worktree_failed,
#                                interrupted:<spec_id> (a run stopped before
#                                its end), test_commands_unusable <problem>,
#                                results_unusable <side>: <problem>
#   NEGCTL SKIP <spec_id> <detail> — no negative control possible for that SPEC
#                                (no_impl_delta, no_prod_delta). #1715: the
#                                reason is run-wide but the roster is not, so
#                                these emit once per declared SPEC.
#   NEGCTL SKIP <detail>       — same, when the SPEC roster is unavailable
#   NEGCTL SKIP <spec_id> already_done — a done requirement: not run (ADR-069 §6)
#   NEGCTL SKIP <spec_id> doc          — a doc requirement: no test (#2525)
#   NEGCTL SKIP <spec_id> no_code      — a no-code requirement: not run (ADR-069 §6)
#
# Returns 0 when every SPEC-n passes (or is legitimately skipped), 1 otherwise.
acceptance_negctl_check() {
    local design_md="${1:-}" repo_root="${2:-}"
    [[ -z "$design_md" || -z "$repo_root" ]] && { printf 'NEGCTL ERROR bad_args\n'; return 1; }

    # Resolve baseline = merge-base with default branch.
    local base_sha; base_sha="$(zbuild_resolve_merge_base "$repo_root")"
    if [[ -z "$base_sha" ]]; then
        printf 'NEGCTL ERROR baseline_resolve_failed\n'
        return 1
    fi
    local head_sha; head_sha="$(git -C "$repo_root" rev-parse HEAD 2>/dev/null || true)"
    if [[ -n "$head_sha" && "$base_sha" == "$head_sha" ]]; then
        # No commits ahead of the default branch → no implementation delta to
        # control against. Skip (not a failure): cannot prove load-bearing.
        _negctl_emit_whole_run_skip "$design_md" no_impl_delta
        return 0
    fi

    # Test-only diff: every changed path is under tests/ or a plugin's own
    # plugins/<kind>/<id>/tests/ (#2300) → no production code to revert, so the
    # baseline worktree would be byte-identical for all impl paths.
    # Tautology-fail would be a false positive; skip instead.
    local -a _nd_paths=()
    local _nd_p
    while IFS= read -r _nd_p; do
        [[ -n "$_nd_p" ]] && _nd_paths+=("$_nd_p")
    done < <(git -C "$repo_root" diff --name-only "$base_sha" HEAD 2>/dev/null || true)
    if [[ "${#_nd_paths[@]}" -gt 0 ]]; then
        local _nd_all_test=1
        for _nd_p in "${_nd_paths[@]}"; do
            if ! _acceptance_is_test_path "$_nd_p"; then
                _nd_all_test=0; break
            fi
        done
        if [[ "$_nd_all_test" -eq 1 ]]; then
            _negctl_emit_whole_run_skip "$design_md" no_prod_delta
            return 0
        fi
    fi

    # Each SPEC's status, read once (ADR-069 §3). With no code requirement
    # there is nothing to run, and no worktree is made.
    local -A _statuses=()
    local -a _sid_order=()
    local _blk _sid _any_code=0
    _blk="$design_md"; zb_design_load "$design_md" || true
    while IFS= read -r _sid; do
        [[ -n "$_sid" ]] || continue
        _acceptance_spec_line "$_blk" "$_sid" || _ACC_SPEC_STATUS=""
        _statuses[$_sid]="$_ACC_SPEC_STATUS"
        _sid_order+=("$_sid")
        [[ "$_ACC_SPEC_STATUS" == "done" || "$_ACC_SPEC_STATUS" == "no-code" || "$_ACC_SPEC_STATUS" == "doc" ]] || _any_code=1
    done < <(acceptance_list_spec_ids "$design_md" 2>/dev/null || true)
    if [[ "$_any_code" -eq 0 && ${#_sid_order[@]} -gt 0 ]]; then
        for _sid in "${_sid_order[@]}"; do
            case "${_statuses[$_sid]}" in
                done) printf 'NEGCTL SKIP %s already_done\n' "$_sid" ;;
                doc)  printf 'NEGCTL SKIP %s doc\n' "$_sid" ;;
                *)    printf 'NEGCTL SKIP %s no_code\n' "$_sid" ;;
            esac
        done
        return 0
    fi

    # ADR-078 §5: the files run with the repository's own commands.
    if ! zb_repo_tests_load "$repo_root"; then
        printf 'NEGCTL ERROR test_commands_unusable %s\n' "$ZB_RT_PROBLEM"
        return 1
    fi

    # #2508 (ADR-069 §3): each SPEC's test files, found once by its tag in the
    # test folders at HEAD — design names none. Only a code SPEC's are run
    # (ADR-069 §6); in one order, so a run of the same files on the new code is
    # made once (the memo, #2110).
    local -A _spec_files=()
    acceptance_spec_files_v _spec_files "$design_md" "$repo_root"
    local -a testfiles=()
    local tf _tf_all="" _sf_id
    for _sf_id in "${!_spec_files[@]}"; do
        case "${_statuses[$_sf_id]:-}" in done|no-code|doc) continue ;; esac
        for tf in ${_spec_files[$_sf_id]}; do
            [[ " $_tf_all " == *" $tf "* ]] || _tf_all+="${_tf_all:+ }$tf"
        done
    done
    _acceptance_sort_words_v _tf_all "$_tf_all"
    read -ra testfiles <<< "$_tf_all"

    # Detached worktree at baseline; overlay each TESTFILE from HEAD.
    local wt_dir; wt_dir="$(mktemp -d "$(zbuild_engine_tmpdir)/zb-negctl.XXXXXX")"
    # #2110: one run per side per pass — the memo lives for this check (or for
    # the plugin's whole gate pass when it created the directory).
    _acceptance_run_cache_begin
    local _rc_rm=""; [[ "${_ACCEPTANCE_RUN_CACHE_OWNED:-0}" -eq 1 ]] && _rc_rm="rm -rf '${_ACCEPTANCE_RUN_CACHE_DIR:-}' 2>/dev/null; unset _ACCEPTANCE_RUN_CACHE_DIR;"
    # shellcheck disable=SC2064
    trap "git -C '$repo_root' worktree remove --force '$wt_dir' >/dev/null 2>&1 || true; rm -rf '$wt_dir' '$wt_dir.lines' 2>/dev/null || true; $_rc_rm trap - RETURN" RETURN
    if ! git -C "$repo_root" worktree add --detach "$wt_dir" "$base_sha" >/dev/null 2>&1; then
        printf 'NEGCTL ERROR worktree_failed\n'
        return 1
    fi
    for tf in ${testfiles[@]+"${testfiles[@]}"}; do
        mkdir -p "$wt_dir/$(dirname "$tf")"
        git -C "$repo_root" show "HEAD:$tf" > "$wt_dir/$tf" 2>/dev/null || true
        chmod +x "$wt_dir/$tf" 2>/dev/null || true
    done

    # One run on each side. The logs (opt-in via ZBUILD_NEGCTL_ARTIFACT_DIR) are
    # in their own folder, which the gate empties first (#2611, ADR-021 §7).
    local lx="$wt_dir.lines" logb="" logh="" rb=0 rh=0 pb="" ph="" tsec
    mkdir -p "$lx"
    if [[ -n "${ZBUILD_NEGCTL_ARTIFACT_DIR:-}" ]] && mkdir -p "$ZBUILD_NEGCTL_ARTIFACT_DIR/negctl" 2>/dev/null; then
        logb="$ZBUILD_NEGCTL_ARTIFACT_DIR/negctl/negctl-base.log"; logh="$ZBUILD_NEGCTL_ARTIFACT_DIR/negctl/negctl-head.log"
        : > "$logb"; : > "$logh"
    fi
    if [[ ${#testfiles[@]} -gt 0 ]]; then
        tsec="$(_acceptance_files_timeout "${ZBUILD_NEGCTL_TIMEOUT:-60}" "${testfiles[@]}")"
        acceptance_spec_run "$wt_dir" "$lx/base" "$logb" "$tsec" "${testfiles[@]}" || rb=$?; pb="$ACC_RUN_PROBLEM"
        acceptance_spec_run "$repo_root" "$lx/head" "$logh" "$tsec" "${testfiles[@]}" || rh=$?; ph="$ACC_RUN_PROBLEM"
        if [[ -n "$logb" ]]; then
            zb_keep_output "$logb" append 65536 "$lx/base"; zb_keep_output "$logh" append 65536 "$lx/head"
            _negctl_bound_log "$logb"; _negctl_bound_log "$logh"
        fi
        if [[ "$rb" -eq 1 || "$rh" -eq 1 ]]; then
            [[ "$rb" -ne 1 ]] || printf 'NEGCTL ERROR results_unusable on the code from before this change: %s\n' "$pb"
            [[ "$rh" -ne 1 ]] || printf 'NEGCTL ERROR results_unusable on the new code: %s\n' "$ph"
            return 1
        fi
    fi

    # Per SPEC: failed on the old code and passed on the new is a control.
    local spec_id rc=0 vb vh
    while IFS= read -r spec_id; do
        [[ -z "$spec_id" ]] && continue
        # #2304 (ADR-069 §6): only a code requirement has something on the old
        # code to fail. A done or no-code one is not run.
        case "${_statuses[$spec_id]:-}" in
            done)    printf 'NEGCTL SKIP %s already_done\n' "$spec_id"; continue ;;
            no-code) printf 'NEGCTL SKIP %s no_code\n' "$spec_id"; continue ;;
            # #2525 (ADR-069 §4): a doc has no test; issue-acceptance reads it.
            doc)     printf 'NEGCTL SKIP %s doc\n' "$spec_id"; continue ;;
        esac
        if [[ -z "${_spec_files[$spec_id]:-}" ]]; then printf 'NEGCTL FAIL %s no_testfile\n' "$spec_id"; rc=1; continue; fi
        # A run stopped before its end measured only what its lines say (ADR-078 §5).
        acceptance_spec_result_v vb "$lx/base" "$spec_id" "" "$rb"
        acceptance_spec_result_v vh "$lx/head" "$spec_id" "" "$rh"
        if [[ "$vb" == failed && "$vh" == passed ]]; then printf 'NEGCTL PASS %s\n' "$spec_id"; continue; fi
        rc=1
        # What one side decides stands, though the other side was stopped.
        if [[ "$vb" == passed ]]; then printf 'NEGCTL FAIL %s tautology\n' "$spec_id"
        elif [[ "$vh" == failed ]]; then printf 'NEGCTL FAIL %s not_passing_at_head\n' "$spec_id"
        elif [[ "$vb" == interrupted || "$vh" == interrupted ]]; then printf 'NEGCTL ERROR interrupted:%s\n' "$spec_id"
        # No result is never a pass, on either side.
        elif [[ "$vb" != failed ]]; then printf 'NEGCTL FAIL %s no_result_at_base %s\n' "$spec_id" "$vb"
        else printf 'NEGCTL FAIL %s no_result_at_head %s\n' "$spec_id" "$vh"; fi
    done < <(acceptance_list_spec_ids "$design_md" 2>/dev/null || true)

    return "$rc"
}
