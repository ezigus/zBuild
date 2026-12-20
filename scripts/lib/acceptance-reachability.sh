#!/usr/bin/env bash
# acceptance-reachability.sh — Level-3 of the acceptance-contract gate (ADR-069, #956).
#
# Reachability check: proves the declared WIRING file is load-bearing in the
# live production call-path. For each WIRING target:
#   - Create a detached git worktree at the merge-base.
#   - Overlay ALL files changed between merge-base and HEAD from HEAD, EXCEPT
#     the WIRING target (which stays at merge-base).
#   - Run the test files (found by their SPEC tags, #2508).
#   - If ≥1 test flips pass→fail (rc_reverted!=0, rc_head==0), the wiring is
#     load-bearing: REACHABILITY PASS <target>.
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
# #2109: the per-[SPEC-n] log scan is negctl's (#1969); one rule, two callers.
if ! declare -F _negctl_spec_log_check >/dev/null 2>&1; then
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


# A timeout leaves the run's true pass/fail unknown → INFRASTRUCTURE, never a
# flip (ADR-069 #1188): `timeout` exits 124 (TERM sent), 143 (child died of it),
# 137 when a -k kill-after SIGKILL lands or an external OOM kill (128+9).
_reachability_is_timeout_rc() { [[ "$1" -eq 124 || "$1" -eq 137 || "$1" -eq 143 ]]; }
# #2109: 126/127 = the runner could not execute the file at all — pass/fail
# unknown (negctl has classified this as infrastructure since #1670).
_reachability_is_harness_rc() { [[ "$1" -eq 126 || "$1" -eq 127 ]]; }

# _reachability_run <testfile_abs> <cwd> [logfile] [spec_id]  → returns the test's rc.
# When <logfile> is given the combined output is appended for diagnosability.
_reachability_run() {
    local testfile="$1" cwd="$2" logfile="${3:-}" spec="${4:-}"
    local timeout_s="${ZBUILD_NEGCTL_TIMEOUT:-60}"
    # #2110: raise to the file's measured time; the HEAD run is memoised across
    # WIRING targets (the reverted runs differ per target and are not).
    timeout_s="$(_acceptance_file_timeout "${testfile#"$cwd"/}" "$timeout_s")"
    local -a runner=(); _acceptance_runner_v runner "$testfile" "$spec"
    _acceptance_timeout_prefix "$timeout_s"
    # #2563 (ADR-059): the run gets its own process group, killed after it
    # (zb_timeout_run in the _run_once below, which reads this prefix). The
    # prefix is read unguarded, as before: a timeout helper that did not load
    # leaves it unset, and under set -u the check stops there — nothing run is
    # nothing checked (ADR-069, the gate fails closed; a test is never run
    # unbounded).
    local -a _acc_run_tout=()
    if [[ ${#_ACCEPTANCE_TOUT[@]} -gt 0 ]]; then _acc_run_tout=("${_ACCEPTANCE_TOUT[@]}"); fi
    local key; _acceptance_run_key_v key "$testfile" "$spec"
    _acceptance_run_cached "$key" "$logfile" _reachability_run_once "$cwd" "${runner[@]}"
}

# _reachability_run_once <cwd> <runner...> — the un-memoised execution (#2110).
_reachability_run_once() {
    local cwd="$1"; shift
    local -a runner=("$@")
    (
        cd "$cwd" || exit 2
        # #2108 (closes #1782): the same scrub negctl has taken since #1644 —
        # every ZBUILD_*/_TPL_* name, fd 3, and stdin. A TESTFILE that fails
        # only because ZBUILD_RUN_ID leaked into it read as rc_head≠0 →
        # `inert_wiring`; the two gate runners must execute a file in ONE
        # environment or their verdicts cannot be compared (and, later, shared).
        _zbuild_make_fresh_shell
        zb_timeout_run _acc_run_tout "${runner[@]}"
    )
}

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

# _reachability_judge_run <tf> <spec_id or ""> — run <tf> (only <spec_id>'s tests,
# with the repository's own command) put back and at HEAD, and fold what it
# shows into the caller's found_flip, saw_timeout, saw_harness, red_at_head.
_reachability_judge_run() {
    local tf="$1" one="$2" _sid
    local rc_reverted=0 rc_head=0 _cap_rev _cap_head
    _cap_rev="$(mktemp "$(zbuild_engine_tmpdir)/zb-reach-rev.XXXXXX")" || _cap_rev=""
    _cap_head="$(mktemp "$(zbuild_engine_tmpdir)/zb-reach-head.XXXXXX")" || _cap_head=""
    _reachability_run "$wt_dir/$tf" "$wt_dir" "$_cap_rev" "$one" || rc_reverted=$?
    _reachability_run "$repo_root/$tf" "$repo_root" "$_cap_head" "$one" || rc_head=$?
    if [[ -n "$logfile" ]]; then
        printf '### %s reverted %s%s\n' "$target" "$tf" "${one:+ $one}" >> "$logfile"
        [[ -n "$_cap_rev" ]] && cat "$_cap_rev" >> "$logfile" 2>/dev/null
        printf '### %s head %s%s\n' "$target" "$tf" "${one:+ $one}" >> "$logfile"
        [[ -n "$_cap_head" ]] && cat "$_cap_head" >> "$logfile" 2>/dev/null
    fi
    # A timeout on EITHER run leaves the flip verdict unknown → INFRA;
    # do not treat it as a flip or as an untested file.
    if _reachability_is_timeout_rc "$rc_reverted" || _reachability_is_timeout_rc "$rc_head"; then
        rm -f "$_cap_rev" "$_cap_head" 2>/dev/null; saw_timeout=1; return 0
    fi
    if _reachability_is_harness_rc "$rc_reverted" || _reachability_is_harness_rc "$rc_head"; then
        rm -f "$_cap_rev" "$_cap_head" 2>/dev/null
        [[ -z "$saw_harness" ]] && saw_harness="$tf"; return 0
    fi
    # Per-SPEC evidence (acceptance_spec_verdict): 0 = failed, 1 = passed, 2 =
    # none. A side with no verdict for the SPEC falls back to the file's rc —
    # the rule negctl uses (#1969): a file that dies before printing, because
    # the file it needs was put back, failed.
    local _any_verdict=0 _lv_h _lv_r _h_ok _r_bad
    local -a _sids=("$one")
    [[ -n "$one" ]] || _sids=(${_spec_ids[@]+"${_spec_ids[@]}"})
    for _sid in ${_sids[@]+"${_sids[@]}"}; do
        acceptance_spec_verdict "$_cap_head" "$rc_head" "$_sid" && _lv_h=0 || _lv_h=$?
        acceptance_spec_verdict "$_cap_rev" "$rc_reverted" "$_sid" && _lv_r=0 || _lv_r=$?
        [[ "$_lv_h" -ne 2 || "$_lv_r" -ne 2 ]] && _any_verdict=1
        [[ "$_lv_h" -eq 2 && "$_lv_r" -eq 2 ]] && continue
        _h_ok=0; { [[ "$_lv_h" -eq 1 ]] || { [[ "$_lv_h" -eq 2 ]] && [[ "$rc_head" -eq 0 ]]; }; } && _h_ok=1
        _r_bad=0; { [[ "$_lv_r" -eq 0 ]] || { [[ "$_lv_r" -eq 2 ]] && [[ "$rc_reverted" -ne 0 ]]; }; } && _r_bad=1
        if [[ "$_h_ok" -eq 1 && "$_r_bad" -eq 1 ]]; then found_flip=1; break; fi
        [[ "$_lv_h" -eq 0 && -z "$red_at_head" ]] && red_at_head="$tf"
    done
    rm -f "$_cap_rev" "$_cap_head" 2>/dev/null
    [[ "$found_flip" -eq 1 ]] && return 0
    # No tagged evidence at all (untagged file, a run that died): file rc.
    if [[ "$_any_verdict" -eq 0 ]]; then
        if [[ "$rc_reverted" -ne 0 && "$rc_head" -eq 0 ]]; then found_flip=1; return 0; fi
        [[ "$rc_head" -ne 0 && -z "$red_at_head" ]] && red_at_head="$tf"
    fi
    return 0
}

# _reachability_revert_one <target> — put <target> back to the merge-base with
# every other changed file at HEAD, run the test files, and print one word:
#   flip | no_testfiles | timeout | harness <tf> | red <tf> | none | worktree_failed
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

    # Check if any testfile flips pass→fail when the target is at merge-base.
    # #2109: judged per [SPEC-n] line (the #1969 rule negctl already has),
    # file rc only where the captures carry no verdict; a file that is red
    # at HEAD, a run the harness could not execute, and a roster with no
    # file on disk are each named for what they are.
    local found_flip=0 saw_timeout=0 saw_harness="" red_at_head="" ran_any=0
    local logfile=""
    if [[ -n "${ZBUILD_NEGCTL_ARTIFACT_DIR:-}" ]]; then
        # #2611 (ADR-021 §7): in their own folder, which the gate empties first.
        mkdir -p "$ZBUILD_NEGCTL_ARTIFACT_DIR/reachability" 2>/dev/null || true
        # sanitize the target path into a flat log filename
        local _safe_target="${target//\//_}"
        logfile="$ZBUILD_NEGCTL_ARTIFACT_DIR/reachability/reachability-${_safe_target}.log"
        : > "$logfile" 2>/dev/null || logfile=""
    fi
    local -a _spec_ids=()
    local _sid
    while IFS= read -r _sid; do
        [[ -n "$_sid" ]] && _spec_ids+=("$_sid")
    done < <(acceptance_list_spec_ids "$design_md" 2>/dev/null || true)
    # The repository's own command runs one SPEC's tests at a time (ADR-069 §6):
    # each run is one SPEC of the file; the default runner runs the file once.
    local -A _rsf=()
    [[ -n "${ZBUILD_ACCEPTANCE_RUN_CMD:-}" ]] && acceptance_spec_run_files_v _rsf "$design_md" "$repo_root"
    local _run
    for tf in "${testfiles[@]:-}"; do
        [[ -z "$tf" ]] && continue
        [[ ! -f "$wt_dir/$tf" ]] && continue
        ran_any=1
        local -a _runs=("")
        if [[ -n "${ZBUILD_ACCEPTANCE_RUN_CMD:-}" ]]; then
            _runs=()
            for _sid in ${_spec_ids[@]+"${_spec_ids[@]}"}; do
                [[ " ${_rsf[$_sid]:-} " == *" $tf "* ]] && _runs+=("$_sid")
            done
        fi
        for _run in ${_runs[@]+"${_runs[@]}"}; do
            _reachability_judge_run "$tf" "$_run"
            [[ "$found_flip" -eq 1 ]] && break 2
        done
    done
    _reachability_bound_log "$logfile"

    git -C "$repo_root" worktree remove --force "$wt_dir" >/dev/null 2>&1 || true
    rm -rf "${wt_dir:?}" 2>/dev/null || true

    if [[ "$found_flip" -eq 1 ]]; then printf 'flip'
    elif [[ "$ran_any" -eq 0 ]]; then printf 'no_testfiles'
    elif [[ "$saw_timeout" -eq 1 ]]; then printf 'timeout'
    elif [[ -n "$saw_harness" ]]; then printf 'harness %s' "$saw_harness"
    elif [[ -n "$red_at_head" ]]; then printf 'red %s' "$red_at_head"
    else printf 'none'
    fi
}

# _reachability_print <outcome> <file> <fail_word> [pass_prefix] — the verdict
# line for one put-back file. <fail_word> is the class when no test flipped.
_reachability_print() {
    local outcome="$1" f="$2" fail_word="$3" pass_prefix="${4:-}" fail_more="${5:-}"
    case "$outcome" in
        flip)            printf 'REACHABILITY PASS %s%s\n' "$pass_prefix" "$f"; return 0 ;;
        no_testfiles)    printf 'REACHABILITY FAIL no_testfiles %s\n' "$f" ;;
        timeout)         printf 'REACHABILITY ERROR timeout:%s\n' "$f" ;;
        harness\ *)      printf 'REACHABILITY ERROR harness:%s %s\n' "$f" "${outcome#harness }" ;;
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
#   REACHABILITY SKIP no_code <file>  — only comments / blank lines changed
#   REACHABILITY ERROR <detail>       — infrastructure failure (worktree_failed,
#                                       empty_wiring_targets, timeout:<target>)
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

    # #2110: memoise the HEAD run across targets (see _acceptance_run_cached).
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
