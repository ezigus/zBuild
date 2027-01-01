#!/usr/bin/env bash
# plugins/tool/test/lib/results.sh — the suite through the repository's own
# commands, and what its result lines say (ADR-078 §4).
#
# Sourced by plugin.sh after suite.sh. Sourced library: no set -euo.

[[ -n "${_ZBUILD_TEST_RESULTS_LOADED:-}" ]] && return 0
_ZBUILD_TEST_RESULTS_LOADED=1

# shellcheck source=../../../../scripts/lib/repo-tests.sh
source "$_ZBUILD_TEST_STAGE_ROOT/scripts/lib/repo-tests.sh"
# shellcheck source=../../../../scripts/lib/acceptance-negctl-paths.sh
source "$_ZBUILD_TEST_STAGE_ROOT/scripts/lib/acceptance-negctl-paths.sh"   # _acceptance_is_production_path

_TS_OUT=""; _TS_RC=0; _TS_CMD=""; _TS_BUILD=""; _TS_BROKEN=""

# _test_suite <tmp> <timing_log> <pid_file> <pgid_file> <lines> [file...] — build,
# then run (or run_some with the files), then results into <lines>. Sets _TS_OUT
# (what the commands printed, for the log), _TS_RC (the run's exit code, kept for
# the log and never read for the result), _TS_CMD (the declared command that
# ran), _TS_BUILD (the build's output when it failed) and _TS_BROKEN (why the
# result is unusable). The commands were loaded by zb_repo_tests_load.
_test_suite() {
    local tmp="$1" tl="$2" pf="$3" gf="$4" lines="$5" c rc=0; shift 5
    _TS_OUT=""; _TS_RC=0; _TS_CMD=""; _TS_BUILD=""; _TS_BROKEN=""
    : > "$lines"
    zb_repo_tests_cmd_v c build
    if [[ -n "$c" ]]; then
        _TS_OUT="$(_test_spawn_suite "$tmp" "$c" "" "$pf" "$gf")" || rc=$?
        if (( rc != 0 )); then _TS_BUILD="$_TS_OUT"; _TS_RC=$rc; _TS_CMD="${ZB_RT[build]}"; return 0; fi
    fi
    if (( $# > 0 )); then
        zb_repo_tests_cmd_v c run_some "$@"; _TS_CMD="${ZB_RT[run_some]}"
    else
        zb_repo_tests_cmd_v c run; _TS_CMD="${ZB_RT[run]}"
    fi
    # results runs in the run's own shell, after it: one spawn, not two.
    local r lq rq; zb_repo_tests_cmd_v r results
    printf -v lq '%q' "$lines"; printf -v rq '%q' "$lines.rc"
    : > "$lines.rc"
    c+="; _zb_rc=\$?; { $r; } > $lq 2>/dev/null; printf '%s' \"\$?\" > $rq; exit \$_zb_rc"
    _TS_OUT+="$(_test_spawn_suite "$tmp" "$c" "$tl" "$pf" "$gf")" || _TS_RC=$?
    rc=""; [[ -f "$lines.rc" ]] && { IFS= read -r rc < "$lines.rc" || true; }
    if [[ -z "$rc" ]]; then
        _TS_BROKEN="the results command (${ZB_RT[results]}) never ran: the run stopped its shell"
    elif [[ "$rc" != 0 ]]; then
        _TS_BROKEN="the results command (${ZB_RT[results]}) exited $rc"
    elif ! zb_repo_tests_check "$lines"; then
        _TS_BROKEN="$ZB_RT_PROBLEM"
    elif (( ZB_RT_COUNT == 0 )); then
        _TS_BROKEN="the results command (${ZB_RT[results]}) printed no result line: no test ran"
    fi
    return 0
}

# _test_lines_counts_v <passed_var> <failed_var> <lines> — failed counts
# not-built too: a test that never ran did not pass.
_test_lines_counts_v() {
    local -n _tlp="$1" _tlf="$2"; local st _r
    _tlp=0; _tlf=0
    while IFS=$'\t' read -r st _r || [[ -n "$st" ]]; do
        case "$st" in passed) _tlp=$((_tlp + 1)) ;; failed|not-built) _tlf=$((_tlf + 1)) ;; esac
    done < "$3"
}

# _test_lines_checks_v <var> <lines> — the files of the suite's checks that are
# no test file (its lint, ADR-078 §3), each once: the acceptance check's
# put-back runs them for a file no test guards (ADR-069 §6).
_test_lines_checks_v() {
    local -n _tlc="$1"; local st f _r; local -A seen=()
    _tlc=""
    while IFS=$'\t' read -r st f _r || [[ -n "$st" ]]; do
        [[ -n "$f" && -z "${seen[$f]:-}" ]] || continue
        seen[$f]=1; _acceptance_is_production_path "$f" && _tlc+="${_tlc:+ }$f"
    done < "$2"
}

# _test_checks_kept_v <var> <lines> <run mode> — the suite's checks for the
# put-back (#2888): from a full run's lines, kept in the stage's scratch folder
# (ADR-058 §2); a run of only some test files names those its last full run named.
_test_checks_kept_v() {
    local -n _tck="$1"; local _k="${ZBUILD_STAGE_SCRATCH:-/nonexistent}/suite-checks.txt"
    if [[ "$3" == targeted ]]; then _tck=""; [[ -f "$_k" ]] && IFS= read -r _tck < "$_k"; return 0; fi
    _test_lines_checks_v "$1" "$2"; printf '%s\n' "$_tck" > "$_k" 2>/dev/null || true
}

# _test_lines_passed_v <array_var> <lines> — the files that ran and passed
# (ADR-078 §3: it has tests, and every one passed): a failed, not-built or
# skipped line keeps its file out, so a file that stopped early is not one.
_test_lines_passed_v() {
    local -n _tlpv="$1"; local st f _r; local -A ok=()
    _tlpv=()
    while IFS=$'\t' read -r st f _r || [[ -n "$st" ]]; do
        [[ -n "$f" ]] || continue
        if [[ "$st" == passed ]]; then [[ -n "${ok[$f]:-}" ]] || ok[$f]=1; else ok[$f]=0; fi
    done < "$2"
    for f in "${!ok[@]}"; do [[ "${ok[$f]}" == 1 ]] && _tlpv+=("$f"); done
    return 0
}

# _test_lines_failing_files <lines> — the files of the failed and not-built
# tests, one per line, each once.
_test_lines_failing_files() {
    local st f _r; local -A seen=()
    while IFS=$'\t' read -r st f _r || [[ -n "$st" ]]; do
        [[ "$st" == failed || "$st" == not-built ]] || continue
        [[ -n "${seen[$f]:-}" ]] && continue
        seen[$f]=1; printf '%s\n' "$f"
    done < "$1"
}

# _test_lines_points <lines> <tree> — "<file>\t<path>" for each repository
# file a failing test's message names as path:line, staging prefix taken off;
# never the failing file itself, a missing file, or one outside the tree.
_test_lines_points() {
    local st f _id m p w tree="$2" logi phys; local -a ws
    [[ -d "$tree" ]] || return 0
    logi="$(cd "$tree" 2>/dev/null && pwd)"; phys="$(cd "$tree" 2>/dev/null && pwd -P)"
    while IFS=$'\t' read -r st f _id m || [[ -n "$st" ]]; do
        [[ "$st" == failed || "$st" == not-built ]] || continue
        IFS=' ' read -ra ws <<< "$m"
        for w in ${ws[@]+"${ws[@]}"}; do
            [[ "$w" =~ ^([^:]+):[0-9]+:?$ ]] || continue
            p="${BASH_REMATCH[1]}"; p="${p#"$tree"/}"; p="${p#"$logi"/}"; p="${p#"$phys"/}"
            [[ "$p" == /* || "$p" == *..* || "$p" == "$f" || ! -f "$tree/$p" ]] && continue
            printf '%s\t%s\n' "$f" "$p"
        done
    done < "$1"
}

# _test_lines_findings <lines> [tree] — one entry per failing file (the shape
# records.sh reads): each failed or not-built test is a check, its message the
# detail; finished when none of the file's tests is not-built.
_test_lines_findings() {
    local pts=""
    [[ -n "${2:-}" ]] && pts="$(_test_lines_points "$1" "$2")"
    jq -Rsc --arg pts "$pts" '
        ($pts | split("\n") | map(select(length > 0) | split("\t"))
            | reduce .[] as $p ({}; .[$p[0]] = ((.[$p[0]] // []) + [$p[1]] | unique))) as $pt
        | split("\n") | map(select(length > 0) | split("\t")
            | select(.[0] == "failed" or .[0] == "not-built")
            | {f: .[1], nb: (.[0] == "not-built"), check: (if .[0] == "not-built" then .[2] + " (not built)" else .[2] end), detail: (.[3:] | join(" "))})
        | group_by(.f)
        | map({file: .[0].f,
               reason: (.[0].check + (if .[0].detail != "" then " — " + .[0].detail else "" end)
                   + (if length > 1 then " (and \(length - 1) more failing test\(if length > 2 then "s" else "" end) in this file)" else "" end)),
               points_at: ($pt[.[0].f] // []), finished: (any(.nb) | not),
               checks: map({check, detail})})' "$1" 2>/dev/null || printf '[]'
}

# _test_build_findings <build_output> <rc> — the one finding of a failed build,
# about the config that declares it, quoting the end of its output.
_test_build_findings() {
    local tail="${1: -1500}"
    jq -nc --arg t "$tail" --arg rc "$2" --arg c "${ZB_RT[build]:-}" \
        '[{file: ".zbuild/config.yaml", reason: ("the project'"'"'s compile command (" + $c + ") failed with exit " + $rc + ": " + $t),
           points_at: [], finished: true, checks: [{check: "the project compiles", detail: $t}]}]'
}

# _test_lines_failing <lines> — the failed and not-built lines, as written.
_test_lines_failing() {
    local l
    [[ -f "$1" ]] || return 0
    while IFS= read -r l || [[ -n "$l" ]]; do
        [[ "$l" == failed$'\t'* || "$l" == not-built$'\t'* ]] && printf '%s\n' "$l"
    done < "$1"
    return 0
}

# _test_read_result <lines> [tree] — sets the caller's verdict, passed, failed,
# reason, _test_summary, _findings_json and _rel_paths from the last _test_suite.
# shellcheck disable=SC2034  # the caller's variables
_test_read_result() {
    passed=0; failed=0; reason=""; _findings_json="[]"; _rel_paths=""
    if [[ -n "$_TS_BUILD" ]]; then
        verdict=fail; failed=1; reason="build_failed"; _test_summary="the build failed (exit $_TS_RC)"
        _findings_json="$(_test_build_findings "$_TS_BUILD" "$_TS_RC")"
    elif [[ -n "$_TS_BROKEN" ]]; then
        verdict=error; reason="results_unusable: $_TS_BROKEN"; _test_summary="$_TS_BROKEN"
        passed=null; failed=null   # no usable result: no count is made up (#584)
    else
        _test_lines_counts_v passed failed "$1"
        _test_summary="${passed} passed, ${failed} failed"
        if (( failed > 0 )); then
            verdict=fail
            _findings_json="$(_test_lines_findings "$1" "${2:-}")"; _rel_paths="$(_test_lines_failing_files "$1")"
        else
            verdict=pass
        fi
    fi
}
