#!/usr/bin/env bash
# acceptance-reachability.sh — Level-3 of the acceptance-contract gate (ADR-069, #956).
#
# Reachability check: proves the declared WIRING file is load-bearing in the
# live production call-path. For each WIRING target:
#   - Create a detached git worktree at the merge-base.
#   - Overlay ALL files changed between merge-base and HEAD from HEAD, EXCEPT
#     the WIRING target (which stays at merge-base).
#   - Run the test files (found by their SPEC tags, #2508) with the
#     repository's run_some, then its results (ADR-078 §5).
#   - If ≥1 SPEC's result flips passed→failed, the wiring is load-bearing:
#     REACHABILITY PASS <target>.
#   - If no test flips: REACHABILITY FAIL inert_wiring <target> — gate hard-fails.
#
# Then every other changed code file (ADR-069, 2026-10-11), listed by git, is
# put back the same way: some test must fail without it, or
# REACHABILITY FAIL untested_change <file> (<file>@<step id> when that step
# names it, #2575). When the design has steps, a file it names nowhere is
# REACHABILITY FAIL unasked_change <file>. A file whose only changes are
# comments or blank lines, a deleted file, tests, docs/ and Markdown are skipped.
#
# WIRING: none → REACHABILITY EXEMPT none: no file is named for the first part;
# the second still runs. No WIRING section → the second part only.
#
# Source-only; no `set -e` at top level (would mutate caller options).

[[ -n "${_ACCEPTANCE_REACHABILITY_LOADED:-}" ]] && return 0
_ACCEPTANCE_REACHABILITY_LOADED=1

_ACCEPTANCE_REACHABILITY_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
# shellcheck source=./acceptance-block.sh
source "$_ACCEPTANCE_REACHABILITY_DIR/acceptance-block.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" acceptance-block.sh"
# shellcheck source=env-scrub.sh
source "$_ACCEPTANCE_REACHABILITY_DIR/env-scrub.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" env-scrub.sh"
# shellcheck source=./secret-patterns.sh
declare -F zb_keep_output >/dev/null 2>&1 || source "$_ACCEPTANCE_REACHABILITY_DIR/secret-patterns.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" secret-patterns.sh"
# The production-path rule is negctl's (acceptance-negctl-paths.sh).
if ! declare -F acceptance_negctl_check >/dev/null 2>&1; then
    # shellcheck source=acceptance-negctl.sh
    source "$_ACCEPTANCE_REACHABILITY_DIR/acceptance-negctl.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" acceptance-negctl.sh"
fi
# shellcheck source=./merge-base.sh
source "$_ACCEPTANCE_REACHABILITY_DIR/merge-base.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" merge-base.sh"
# #2575: what the design asks the change to touch.
# shellcheck source=./stage-readers.sh
source "$_ACCEPTANCE_REACHABILITY_DIR/stage-readers.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" stage-readers.sh"
zb_reader_load design-part || _ZBUILD_CONTRACT_LOAD_ERRORS+=" design-reader"

# #2010: zbuild_engine_tmpdir names where engine code writes temp files.
# Lazy-sourced, same pattern lifecycle.sh uses for stage-scratch.sh: this
# file is sourced from several entry points and cannot assume helpers.sh
# arrived first. helpers.sh sources only compat.sh, so there is no cycle.
if ! declare -F zbuild_engine_tmpdir >/dev/null 2>&1; then
    # shellcheck source=./helpers.sh
    source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/helpers.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" helpers.sh"
fi


# _reachability_bound_log <file> [max_bytes] — keep only the last max_bytes.
_reachability_bound_log() {
    local f="$1" cap="${2:-65536}"
    [[ -n "$f" && -f "$f" ]] || return 0
    local sz; sz="$(wc -c 2>/dev/null < "$f" || echo 0)"
    if [[ "$sz" =~ ^[0-9]+$ && "$sz" -gt "$cap" ]]; then
        tail -c "$cap" "$f" > "$f.tmp" 2>/dev/null && mv "$f.tmp" "$f" 2>/dev/null || true
    fi
}

# _reachability_strip_comments — stdin without blank lines and whole-line
# comments (`#`, `//`, `/*`). A `#!` line picks the interpreter: it is code.
_reachability_strip_comments() {
    awk '/^#!/ { print; next } !/^[[:space:]]*$/ && !/^[[:space:]]*(#|\/\/|\/\*)/'
}

# _reachability_code_changed <repo_root> <base_sha> <path> — rc 0 when the file
# changed in more than whole-line comments and blank lines (ADR-069, 2026-10-11:
# a mechanical rule, so no stage decides it).
_reachability_code_changed() {
    local repo="$1" base="$2" path="$3" a b
    a="$(git -C "$repo" show "$base:$path" 2>/dev/null | _reachability_strip_comments)"
    b="$(git -C "$repo" show "HEAD:$path" 2>/dev/null | _reachability_strip_comments)"
    [[ "$a" != "$b" ]]
}

# _reachability_revert_one <target> — put <target> back to the merge-base with
# every other changed file at HEAD, run the test files, and print one word:
#   flip | no_testfiles | interrupted | unusable <problem> | red <tf> | none | worktree_failed
# Reads the caller's repo_root, base_sha, design_md, changed_files[], testfiles[].
_reachability_revert_one() {
    local target="$1" cf tf
    local wt_dir; wt_dir="$(mktemp -d "$(zbuild_engine_tmpdir)/zb-reach.XXXXXX")"
    if ! git -C "$repo_root" worktree add --detach "$wt_dir" "$base_sha" >/dev/null 2>&1; then
        rm -rf "${wt_dir:?}" 2>/dev/null || true
        printf 'worktree_failed'
        return 0
    fi

    # Overlay ALL changed files from HEAD, EXCEPT the target.
    for cf in "${changed_files[@]:-}"; do
        [[ -z "$cf" ]] && continue
        [[ "$cf" == "$target" ]] && continue  # leave the target at merge-base
        mkdir -p "$wt_dir/$(dirname "$cf")"
        # Overlay HEAD version; if the file was DELETED at HEAD, git show fails —
        # remove it from the baseline overlay rather than leaving a truncated empty
        # file (which would corrupt the flip detection).
        if git -C "$repo_root" show "HEAD:$cf" > "$wt_dir/$cf.zbtmp" 2>/dev/null; then
            mv "$wt_dir/$cf.zbtmp" "$wt_dir/$cf"
            chmod +x "$wt_dir/$cf" 2>/dev/null || true
        else
            rm -f "${wt_dir:?}/${cf:?}.zbtmp" "${wt_dir:?}/${cf:?}" 2>/dev/null || true
        fi
    done

    # Ensure testfiles are overlaid from HEAD (may not be in changed_files if unchanged).
    # Never the target: overlaying it would undo the revert under test (#2429).
    for tf in "${testfiles[@]:-}"; do
        [[ -z "$tf" ]] && continue
        [[ "$tf" == "$target" ]] && continue
        mkdir -p "$wt_dir/$(dirname "$tf")"
        git -C "$repo_root" show "HEAD:$tf" > "$wt_dir/$tf" 2>/dev/null || true
        chmod +x "$wt_dir/$tf" 2>/dev/null || true
    done

    # Does any SPEC's result flip passed→failed with the target at the
    # merge-base? Judged per SPEC from the result lines (ADR-078 §5): a file
    # red at HEAD and a run that gave no usable result are each named for what
    # they are.
    local logfile="" lx="$wt_dir.lines" rr=0 rh=0 pr="" ph="" tsec _sid vh vr found_flip=0 red_at_head="" cut=0 passed_at_head=0
    local -a present=()
    if [[ -n "${ZBUILD_NEGCTL_ARTIFACT_DIR:-}" ]]; then
        # #2611 (ADR-021 §7): in their own folder, which the gate empties first.
        mkdir -p "$ZBUILD_NEGCTL_ARTIFACT_DIR/reachability" 2>/dev/null || true
        logfile="$ZBUILD_NEGCTL_ARTIFACT_DIR/reachability/reachability-${target//\//_}.log"
        : > "$logfile" 2>/dev/null || logfile=""
    fi
    for tf in "${testfiles[@]:-}"; do
        [[ -n "$tf" && -f "$wt_dir/$tf" ]] && present+=("$tf")
    done
    if [[ ${#present[@]} -gt 0 ]]; then
        mkdir -p "$lx"
        tsec="$(_acceptance_files_timeout "${ZBUILD_NEGCTL_TIMEOUT:-60}" "${present[@]}")"
        acceptance_spec_run "$wt_dir" "$lx/rev" "$logfile" "$tsec" "${present[@]}" || rr=$?; pr="$ACC_RUN_PROBLEM"
        acceptance_spec_run "$repo_root" "$lx/head" "$logfile" "$tsec" "${present[@]}" || rh=$?; ph="$ACC_RUN_PROBLEM"
        # A stopped run is judged by what its lines say; a SPEC they leave
        # unmeasured counts as cut off (ADR-078 §5).
        if [[ "$rr" -ne 1 && "$rh" -ne 1 ]]; then
            while IFS= read -r _sid; do
                [[ -n "$_sid" ]] || continue
                acceptance_spec_result_v vh "$lx/head" "$_sid" "" "$rh"
                [[ "$vh" == interrupted ]] && { cut=1; continue; }
                [[ "$vh" == failed && -z "$red_at_head" ]] && red_at_head="$ACC_SPEC_FAIL_FILE"
                [[ "$vh" == passed ]] || continue
                passed_at_head=1
                acceptance_spec_result_v vr "$lx/rev" "$_sid" "" "$rr"
                [[ "$vr" == interrupted ]] && { cut=1; continue; }
                [[ "$vr" == failed ]] && { found_flip=1; break; }
            done < <(acceptance_list_spec_ids "$design_md" 2>/dev/null || true)
        fi
        [[ -n "$logfile" ]] && { zb_keep_output "$logfile" append "$lx/rev" "$lx/head"; _reachability_bound_log "$logfile"; }
    fi

    # #2888 (ADR-069 §6): no test guards it, but a check of the suite that is
    # no test file (its lint, ADR-078 §3) may: one passing with the change and
    # failing without it guards it. Run only for a file no test guards, and
    # never for code: a lint sees a code file's form, not what it does.
    if (( ! found_flip )) && [[ -n "${ZB_SUITE_CHECK_FILES:-}" && -z "$red_at_head" && "$cut" -eq 0 && "$rr" -ne 1 && "$rh" -ne 1 ]] \
        && ! _acceptance_is_code_file "$repo_root/$target"; then
        _reachability_check_flip "$wt_dir" "$lx" "$logfile" "$target" "$repo_root"
        case $? in 0) found_flip=1 ;; 2) cut=1 ;; 3) rr=1; pr="$ACC_RUN_PROBLEM" ;; esac   # a stopped or unusable check says so
    fi

    git -C "$repo_root" worktree remove --force "$wt_dir" >/dev/null 2>&1 || true
    rm -rf "${wt_dir:?}" "${lx:?}" 2>/dev/null || true

    if [[ "$found_flip" -eq 1 ]]; then printf 'flip'   # a check guards it, test files or none
    elif [[ ${#present[@]} -eq 0 ]]; then printf 'no_testfiles'
    elif [[ "$rh" -eq 1 ]]; then printf 'unusable_head %s' "$ph"
    elif [[ "$rr" -eq 1 ]]; then printf 'unusable %s' "$pr"
    elif [[ -n "$red_at_head" ]]; then printf 'red %s' "$red_at_head"
    elif [[ "$cut" -eq 1 ]]; then printf 'interrupted'
    # No test passed on the new code: putting the file back shows nothing.
    elif [[ "$passed_at_head" -eq 0 ]]; then printf 'no_result'
    else printf 'none'
    fi
}

# _reachability_check_flip <worktree> <lines dir> <log> <target> <repo root> — rc 0 when a check in
# ZB_SUITE_CHECK_FILES (the suite's checks that are no test file, named by the
# test stage from its own result lines) fails in <worktree>, the file put back,
# and passes in the same tree with the file's new version laid back: only the
# file differs, so a check any put-back tree fails guards nothing. rc 1 none,
# 2 a run stopped, 3 a run unusable (ACC_RUN_PROBLEM); its lines go to <log>.
_reachability_check_flip() {
    local target="$4" repo_root="$5"
    local -a _cf=(); local -A _bad=(); local st f id _m t rc=0
    read -r -a _cf <<< "$ZB_SUITE_CHECK_FILES"; mkdir -p "$2"; : > "$2/chead"
    t="$(_acceptance_files_timeout "${ZBUILD_NEGCTL_TIMEOUT:-60}" "${_cf[@]}")"
    acceptance_spec_run "$1" "$2/crev" "$3" "$t" "${_cf[@]}" || rc=$?
    if (( rc == 0 )); then
        while IFS=$'\t' read -r st f id _m; do [[ "$st" == failed ]] && _bad["$f"$'\t'"$id"]=1; done < "$2/crev"
        (( ${#_bad[@]} )) || rc=-1
    fi
    if (( rc == 0 )); then
        [[ "$target" != */* ]] || mkdir -p "$1/${target%/*}" 2>/dev/null
        git -C "$repo_root" show "HEAD:$target" > "$1/$target" 2>/dev/null || rc=-1
    fi
    # The tree changed: never its cached run.
    (( rc == 0 )) && { _ACCEPTANCE_RUN_CACHE_DIR="" acceptance_spec_run "$1" "$2/chead" "$3" "$t" "${_cf[@]}" || rc=$?; }
    [[ -n "$3" ]] && zb_keep_output "$3" append "$2/crev" "$2/chead"
    case "$rc" in 1) return 3 ;; 2) return 2 ;; 0) ;; *) return 1 ;; esac
    while IFS=$'\t' read -r st f id _m; do [[ "$st" == passed && -n "${_bad["$f"$'\t'"$id"]:-}" ]] && return 0; done < "$2/chead"
    return 1
}

# _reachability_print <outcome> <file> <fail_word> [pass_prefix] — the verdict
# line for one put-back file. <fail_word> is the class when no test flipped.
_reachability_print() {
    local outcome="$1" f="$2" fail_word="$3" pass_prefix="${4:-}" fail_more="${5:-}"
    case "$outcome" in
        flip)            printf 'REACHABILITY PASS %s%s\n' "$pass_prefix" "$f"; return 0 ;;
        no_testfiles)    printf 'REACHABILITY FAIL no_testfiles %s\n' "$f" ;;
        interrupted)     printf 'REACHABILITY ERROR interrupted:%s\n' "$f" ;;
        unusable\ *)     printf 'REACHABILITY ERROR results_unusable putting %s back: %s\n' "$f" "${outcome#unusable }" ;;
        unusable_head\ *) printf 'REACHABILITY ERROR results_unusable on the new code: %s\n' "${outcome#unusable_head }" ;;
        no_result)       printf 'REACHABILITY FAIL no_result %s\n' "$f" ;;
        red\ *)          printf 'REACHABILITY FAIL not_passing_at_head %s %s\n' "$f" "${outcome#red }" ;;
        worktree_failed) printf 'REACHABILITY ERROR worktree_failed %s\n' "$f" ;;
        *)               printf 'REACHABILITY FAIL %s %s%s\n' "$fail_word" "$f" "$fail_more" ;;
    esac
    return 1
}

# acceptance_reachability_check <design_md> <repo_root>
# Two parts, each putting one file back to the merge-base at a time:
#   1. each file the design names under WIRING: — the change must reach the
#      program through it (#956);
#   2. every other changed code file, listed by `git diff` (ADR-069,
#      2026-10-11): putting it back must make some test fail. Nothing a stage
#      writes takes a file out of this list; `WIRING: none` only says part 1
#      names no file.
# Prints one verdict line per outcome:
#   REACHABILITY EXEMPT none          — WIRING: none declared (part 1 names no file)
#   REACHABILITY PASS <target>        — ≥1 testfile flips pass→fail; wiring load-bearing
#   REACHABILITY FAIL inert_wiring <target>  — no testfile flips; wiring is inert
#   REACHABILITY PASS change <file>   — ≥1 testfile flips with <file> put back
#   REACHABILITY FAIL untested_change <file>[@<step id>] — no testfile flips with
#                                       <file> put back (the step that names it)
#   REACHABILITY FAIL unasked_change <file>  — the same, and the design (which
#                                       has steps) names <file> nowhere (#2575)
#   REACHABILITY FAIL no_result <file> — no test passed on the new code, so
#                                       putting <file> back could not be checked
#   REACHABILITY SKIP no_code <file>  — only comments / blank lines changed
#   REACHABILITY ERROR <detail>       — worktree_failed, empty_wiring_targets,
#                                       interrupted:<target> (a run stopped
#                                       before its end), test_commands_unusable
#                                       <problem>, results_unusable <detail>
#   REACHABILITY SKIP no_impl_delta   — HEAD == merge-base; nothing to check
# Returns 0 when every file passes (or exempt/skip), 1 otherwise.
acceptance_reachability_check() {
    local design_md="${1:-}" repo_root="${2:-}"
    [[ -z "$design_md" || -z "$repo_root" ]] && { printf 'REACHABILITY ERROR bad_args\n'; return 1; }

    # Resolve baseline = merge-base with default branch.
    local base_sha; base_sha="$(zbuild_resolve_merge_base "$repo_root")"
    if [[ -z "$base_sha" ]]; then
        printf 'REACHABILITY ERROR baseline_resolve_failed\n'
        return 1
    fi
    local head_sha; head_sha="$(git -C "$repo_root" rev-parse HEAD 2>/dev/null || true)"
    if [[ -n "$head_sha" && "$base_sha" == "$head_sha" ]]; then
        printf 'REACHABILITY SKIP no_impl_delta\n'
        return 0
    fi

    # Was a WIRING section declared at all? (rc=0 even if every path is filtered)
    local wiring_declared=1
    acceptance_list_wiring "$design_md" >/dev/null 2>&1 || wiring_declared=0

    # Collect WIRING targets (path-traversal-unsafe paths are filtered out upstream).
    local -a wiring_targets=()
    local wt
    while IFS= read -r wt; do
        [[ -n "$wt" ]] && wiring_targets+=("$wt")
    done < <(acceptance_list_wiring "$design_md" 2>/dev/null || true)

    local rc=0
    if [[ "$wiring_declared" -eq 1 && ${#wiring_targets[@]} -eq 0 ]]; then
        # WIRING declared but every target was rejected (unsafe/empty) → FAIL CLOSED.
        # A gate must never silently skip because the author gave only bad paths.
        printf 'REACHABILITY ERROR empty_wiring_targets\n'
        rc=1
    elif [[ ${#wiring_targets[@]} -eq 1 && "${wiring_targets[0]}" == "none" ]]; then
        printf 'REACHABILITY EXEMPT none\n'
        wiring_targets=()
    fi

    # The test files: every SPEC's, found by its tag in the test folders
    # (#2508, ADR-069 §3).
    local -a testfiles=()
    local tf
    while IFS= read -r tf; do
        [[ -n "$tf" && -f "$repo_root/$tf" ]] && testfiles+=("$tf")
    done < <(acceptance_list_testfiles "$design_md" "$repo_root")

    # Every file changed between merge-base and HEAD. --no-renames lists a moved
    # file as its old path (deleted) and its new one (added).
    local -a changed_files=()
    local cf
    while IFS= read -r cf; do
        [[ -n "$cf" ]] && changed_files+=("$cf")
    done < <(git -C "$repo_root" diff --no-renames --name-only "$base_sha" HEAD 2>/dev/null || true)

    # An empty diff with head != base means the git call failed (shallow clone,
    # unresolvable base). Fail closed: without it every target reads as off-diff.
    if [[ ${#changed_files[@]} -eq 0 ]]; then
        printf 'REACHABILITY ERROR diff_failed\n'
        return 1
    fi

    # ADR-078 §5: the files run with the repository's own commands.
    if ! zb_repo_tests_load "$repo_root"; then
        printf 'REACHABILITY ERROR test_commands_unusable %s\n' "$ZB_RT_PROBLEM"
        return 1
    fi

    # #2110: one run on the new code across targets (acceptance_spec_run).
    _acceptance_run_cache_begin
    local _rc_owner="${_ACCEPTANCE_RUN_CACHE_OWNED:-0}"

    local target
    for target in ${wiring_targets[@]+"${wiring_targets[@]}"}; do
        # #1686: a target absent from this commit's diff was not changed here, so
        # reverting it is a no-op and no testfile can flip. Design named a file
        # unrelated to the change; only design can fix the declaration.
        local _t_norm="${target#./}" _in_diff=0 _cf
        for _cf in "${changed_files[@]}"; do
            [[ "${_cf#./}" == "$_t_norm" ]] && _in_diff=1 && break
        done
        if [[ "$_in_diff" -eq 0 ]]; then
            printf 'REACHABILITY FAIL wiring_not_on_path %s\n' "$target"
            rc=1
            continue
        fi
        _reachability_print "$(_reachability_revert_one "$target")" "$target" inert_wiring || rc=1
    done

    # Part 2: every other changed code file, put back on its own. #2575: one
    # no test checks that the design names nowhere is unasked
    # (zb_design_names_v). A design with no steps keeps the old rule.
    local _named _uw _um _cov
    local -a _asked_steps=(); local -A _asked_words=()
    zb_design_named_v _asked_steps _asked_words "$design_md"
    for cf in "${changed_files[@]}"; do
        _acceptance_is_production_path "$cf" || continue
        # Deleted here: nothing is left to test.
        git -C "$repo_root" cat-file -e "HEAD:$cf" 2>/dev/null || continue
        _named=0
        for target in ${wiring_targets[@]+"${wiring_targets[@]}"}; do
            [[ "${target#./}" == "${cf#./}" ]] && _named=1 && break
        done
        [[ "$_named" -eq 1 ]] && continue
        if ! _reachability_code_changed "$repo_root" "$base_sha" "$cf"; then
            printf 'REACHABILITY SKIP no_code %s\n' "$cf"
            continue
        fi
        _uw=untested_change; _um=""
        if [[ "${_ZB_DESIGN_STEP_COUNT:-0}" -gt 0 ]]; then
            zb_design_names_v _cov "$cf" _asked_steps _asked_words
            case "$_cov" in
                step:*) _um="@${_cov#step:}" ;;
                named) ;;
                *) _uw=unasked_change ;;
            esac
        fi
        _reachability_print "$(_reachability_revert_one "$cf")" "$cf" "$_uw" "change " "$_um" || rc=1
    done

    if [[ "$_rc_owner" -eq 1 ]]; then
        rm -rf "${_ACCEPTANCE_RUN_CACHE_DIR:?}" 2>/dev/null || true
        unset _ACCEPTANCE_RUN_CACHE_DIR
    fi
    return "$rc"
}
