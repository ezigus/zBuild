#!/usr/bin/env bash
# scripts/lib/acceptance-run.sh — running a SPEC's test files with the
# repository's own commands, their time bound, the memo of a run already made
# (#2110), and a SPEC's result read from the result lines (ADR-078 §5).
# Split from acceptance-block.sh (#2525), which sources it: load that file, not
# this one.
#
# Sourced library: no set -euo pipefail.

# #2010: zbuild_engine_tmpdir names where engine code writes temp files (the
# run memo, #2110). Lazy-sourced: helpers.sh sources only compat.sh, so there
# is no cycle.
if ! declare -F zbuild_engine_tmpdir >/dev/null 2>&1; then
    # shellcheck source=./helpers.sh
    source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/helpers.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" helpers.sh"
fi
# shellcheck source=./secret-patterns.sh
declare -F zb_keep_output >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/secret-patterns.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" secret-patterns.sh"

# _acceptance_timeout_prefix lives in timeout-cmd.sh (#1752), loaded above —
# the one helper every timeout bound in core/, scripts/ and plugins/ uses.

# _acceptance_file_timeout <testfile_rel> <stage_bound_s>  (#2110)
# The bound for ONE run of ONE file: the stage value raised to 3x the time the
# test stage MEASURED for that file (artifacts/test-timing.log, `file <ms>
# <path>`), never lowered, clamped at the test stage's own per-file ceiling
# (ZBUILD_TEST_FILE_TIMEOUT, default 480). A flat 60s condemned a file the test
# stage had just accepted at 129s — all 18 SPECs read `timeout`, 68 minutes per
# gate pass (#1840). The timing log's paths point into a staging dir that no
# longer exists, so the match is on the repo-relative suffix. Unmeasured file
# (targeted reruns log only their subset) → stage value. ZBUILD_NEGCTL_TIMEOUT_MEASURED=0
# disables the raise. The log is the gate's declared `test_timing` input
# (ZBUILD_NEGCTL_TIMING_LOG, ADR-067 §1); this helper never rebuilds a path.
_acceptance_file_timeout() {
    local tf="$1" stage_s="$2"
    [[ "$stage_s" =~ ^[0-9]+$ ]] || stage_s=60
    [[ "${ZBUILD_NEGCTL_TIMEOUT_MEASURED:-1}" == "1" ]] || { printf '%s' "$stage_s"; return 0; }
    local log="${ZBUILD_NEGCTL_TIMING_LOG:-}"
    [[ -n "$tf" && -n "$log" && -f "$log" ]] || { printf '%s' "$stage_s"; return 0; }
    local ceiling="${ZBUILD_TEST_FILE_TIMEOUT:-480}"
    [[ "$ceiling" =~ ^[0-9]+$ && "$ceiling" -gt 0 ]] || ceiling=480
    local kind ms path best_ms=0
    while read -r kind ms path; do
        [[ ( "$kind" == "file" || "$kind" == "check" ) && "$ms" =~ ^[0-9]+$ ]] || continue   # a check of the suite, timed by its file (#2888)
        [[ "$path" == "$tf" || "$path" == */"$tf" ]] || continue
        (( ms > best_ms )) && best_ms=$ms
    done < "$log"
    local bound=$stage_s
    if (( best_ms > 0 )); then
        local measured_s=$(( (best_ms + 999) / 1000 ))
        (( measured_s * 3 > bound )) && bound=$(( measured_s * 3 ))
        (( bound > ceiling )) && bound=$ceiling
        (( bound < stage_s )) && bound=$stage_s
    fi
    printf '%s' "$bound"
}

# _acceptance_files_timeout <stage_bound_s> <file...> — one run's bound: each file's bound (above), added up.
_acceptance_files_timeout() {
    local stage_s="$1" f t sum=0; shift
    for f in "$@"; do t="$(_acceptance_file_timeout "$f" "$stage_s")"; sum=$((sum + t)); done
    (( sum > 0 )) || sum="$stage_s"
    printf '%s' "$sum"
}

# acceptance_spec_run <repo> <out> <log> <timeout_s> <file...> — run_some, then results into <out>; rc 0 usable, 1 unusable, 2 stopped (ACC_RUN_PROBLEM: why).
acceptance_spec_run() {
    local repo="$1" out="$2" log="${3:-/dev/null}" tsec="$4" c r lq rq rc=0 rrc="" id="" dir="${_ACCEPTANCE_RUN_CACHE_DIR:-}"
    shift 4
    ACC_RUN_PROBLEM=""
    if [[ -n "$dir" && -d "$dir" ]]; then
        local k; printf -v k '%s\x1f' "$repo" "$@"; id="$(printf '%s' "$k" | cksum)"
        id="${id%% *}-${#repo}-$#"
        if [[ -f "$dir/$id.rc" ]]; then
            IFS=$'\t' read -r rc ACC_RUN_PROBLEM < "$dir/$id.rc" || true
            cat "$dir/$id.out" > "$out" 2>/dev/null
            return "${rc:-1}"
        fi
    fi
    if _acceptance_suite_lines "$repo" "$out" "$@"; then   # kept as a run's is: read once per key (ADR-065)
        [[ -z "$id" ]] || { cat "$out" > "$dir/$id.out" 2>/dev/null; printf '0\t\n' > "$dir/$id.rc"; }
        return 0
    fi
    zb_repo_tests_cmd_v c run_some "$@"; zb_repo_tests_cmd_v r results
    printf -v lq '%q' "$out"; printf -v rq '%q' "$out.rc"
    : > "$out"; : > "$out.rc"
    # results runs in the run's own shell, after it, as the test stage runs it.
    c+="; _zb_rc=\$?; { $r; } > $lq 2>/dev/null; printf '%s' \"\$?\" > $rq; exit \$_zb_rc"
    _acceptance_timeout_prefix "$tsec" "" acceptance
    # The prefix is read unguarded: a timeout helper that did not load leaves
    # it unset, and under set -u the check stops there — a test is never run
    # unbounded (ADR-069, the gate fails closed).
    local -a _acc_run_tout=()
    if [[ ${#_ACCEPTANCE_TOUT[@]} -gt 0 ]]; then _acc_run_tout=("${_ACCEPTANCE_TOUT[@]}"); fi
    # #1644: every ZBUILD_* variable, fd 3 and stdin scrubbed, as the test stage does.
    # What it prints reaches <log> by the one writer of kept output, masked and
    # cut to 64 KiB (ADR-004 §6); output no log keeps is not written.
    local olog=/dev/null; [[ "$log" == /dev/null || -z "$log" ]] || olog="$out.log"
    ( cd "$repo" || exit 2; _zbuild_make_fresh_shell; zb_timeout_run _acc_run_tout bash -c "$c" ) \
        > "$olog" 2>&1 3>&- < /dev/null || rc=$?
    zb_keep_output "$log" append 65536 "$olog"
    IFS= read -r rrc < "$out.rc" || true
    case "$rc" in
        124|130|137|143)
            ACC_RUN_PROBLEM="the run_some command (${ZB_RT[run_some]:-}) was stopped before its end: it exited $rc"; rc=2
            # What its runner wrote before it was stopped is still read, in a
            # shell of its own: only what that leaves unmeasured is lost.
            : > "$out"; _acceptance_timeout_prefix "${ZBUILD_NEGCTL_TIMEOUT:-60}" "" negctl
            _acc_run_tout=(${_ACCEPTANCE_TOUT[@]+"${_ACCEPTANCE_TOUT[@]}"})
            if ! ( cd "$repo" || exit 2; _zbuild_make_fresh_shell; zb_timeout_run _acc_run_tout bash -c "$r" ) \
                    > "$out" 2> "$olog" 3>&- < /dev/null \
                || ! zb_repo_tests_check "$out"; then : > "$out"; fi
            zb_keep_output "$log" append 65536 "$olog" ;;
        *)
            rc=1
            if [[ -z "$rrc" ]]; then ACC_RUN_PROBLEM="the results command (${ZB_RT[results]:-}) never ran: the run stopped its shell"
            elif [[ "$rrc" != 0 ]]; then ACC_RUN_PROBLEM="the results command (${ZB_RT[results]:-}) exited $rrc"
            elif ! zb_repo_tests_check "$out"; then ACC_RUN_PROBLEM="$ZB_RT_PROBLEM"
            elif (( ZB_RT_COUNT == 0 )); then ACC_RUN_PROBLEM="the results command (${ZB_RT[results]:-}) printed no result line: no test ran"
            else rc=0; fi ;;
    esac
    if [[ -n "$id" ]]; then
        cat "$out" > "$dir/$id.out" 2>/dev/null
        printf '%s\t%s\n' "$rc" "${ACC_RUN_PROBLEM//$'\n'/ }" > "$dir/$id.rc"
    fi
    return "$rc"
}

# acceptance_spec_result_v <var> <lines> <spec_id> [file] [run_rc] — failed, passed, skipped or untested (ADR-078 §5); interrupted when run_rc 2 left it unmeasured.
# _acceptance_suite_lines <repo> <out> <file>... — the lines of the given test
# files from the suite that just ran (ZB_SUITE_LINES, at commit ZB_SUITE_COMMIT, read with no process),
# when <repo> holds that tree with nothing uncommitted and the suite ran every
# file asked for (ADR-069 §6). Returns 1, writing nothing, otherwise.
_acceptance_suite_lines() {
    local repo="$1" out="$2" tree="" st f id m; shift 2
    [[ -n "${ZB_SUITE_LINES:-}" && -s "$ZB_SUITE_LINES" && -n "${ZB_SUITE_COMMIT:-}" && $# -gt 0 ]] || return 1
    declare -F zb_branch_commit_v >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/branch-commit.sh"
    zb_branch_commit_v tree "$repo"; [[ "$tree" == "$ZB_SUITE_COMMIT" ]] || return 1
    [[ -z "$(git -C "$repo" status --porcelain --untracked-files=no 2>/dev/null)" ]] || return 1
    local -A want=() seen=(); for f in "$@"; do want[$f]=1; done
    local kept=""
    while IFS=$'\t' read -r st f id m || [[ -n "$st" ]]; do
        [[ -n "${want[$f]:-}" ]] || continue
        seen[$f]=1; kept+="$st"$'\t'"$f"$'\t'"$id${m:+$'\t'$m}"$'\n'
    done < "$ZB_SUITE_LINES"
    (( ${#seen[@]} == ${#want[@]} )) || return 1
    printf '%s' "$kept" > "$out"; ACC_RUN_PROBLEM=""
    return 0
}

acceptance_spec_result_v() {
    local -n _asr="$1"; local st f id _m t hit p=0 s=0 x=0 nb=0
    local -a mk=(); acceptance_spec_tags_v mk "$3"
    ACC_SPEC_FAIL_FILE=""
    while IFS=$'\t' read -r st f id _m || [[ -n "$st" ]]; do
        [[ -z "${4:-}" || "$f" == "$4" ]] || continue
        hit=0
        for t in "${mk[@]}"; do [[ "$id" == *"$t"* ]] && { hit=1; break; }; done
        (( hit )) || continue
        case "$st" in
            failed) x=1; [[ -n "$ACC_SPEC_FAIL_FILE" ]] || ACC_SPEC_FAIL_FILE="$f" ;;
            not-built) nb=1; [[ -n "$ACC_SPEC_FAIL_FILE" ]] || ACC_SPEC_FAIL_FILE="$f" ;;
            passed) p=1 ;;
            *) s=1 ;;
        esac
    done < "$2"
    # In a stopped run only a failed test is final: the stop may have cut any
    # other SPEC's remaining tests, and no line says which.
    if [[ "${5:-0}" == 2 ]] && (( ! x )); then _asr=interrupted; return 0; fi
    if (( x || nb )); then _asr=failed; elif (( s )); then _asr=skipped; elif (( p )); then _asr=passed; else _asr=untested; fi
}

# _acceptance_run_cache_begin — ensure a memo dir exists for this check. Sets
# _ACCEPTANCE_RUN_CACHE_OWNED=1 when this call created it (the caller removes
# it on return), 0 when it joined one the plugin already opened. A global, not
# stdout: the directory must be set in the CALLER's shell, and `$( )` would
# lose it.
_acceptance_run_cache_begin() {
    _ACCEPTANCE_RUN_CACHE_OWNED=0
    if [[ -n "${_ACCEPTANCE_RUN_CACHE_DIR:-}" && -d "$_ACCEPTANCE_RUN_CACHE_DIR" ]]; then
        return 0
    fi
    _ACCEPTANCE_RUN_CACHE_DIR="$(mktemp -d "$(zbuild_engine_tmpdir)/zb-accept-runs.XXXXXX" 2>/dev/null || true)"
    export _ACCEPTANCE_RUN_CACHE_DIR
    [[ -n "$_ACCEPTANCE_RUN_CACHE_DIR" ]] && _ACCEPTANCE_RUN_CACHE_OWNED=1
    return 0
}
