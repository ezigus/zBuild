#!/usr/bin/env bash
# plugins/tool/test/lib/run.sh — one test run: the suite, its checks, and the result (moved from plugin.sh, #2565:
# plugin.sh under 500 lines).
#
# Sourced by plugin.sh after its zbuild_plugin_bootstrap, which loads helpers.sh
# (zbuild_engine_tmpdir). Sourced library: no set -euo.

[[ -n "${_ZBUILD_TEST_RUN_LOADED:-}" ]] && return 0
_ZBUILD_TEST_RUN_LOADED=1

# <copy> gets its own HEAD and staged state over <repo>'s history (#2605, ADR-021 §4); rc 1: no git.
_test_own_git() {
    local repo="$1" copy="$2" out f c
    local -a l=()
    [[ -e "$copy/.git" || -L "$copy/.git" ]] && rm -rf "${copy:?}/.git"
    out="$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir --absolute-git-dir --show-prefix HEAD 2>/dev/null)" || return 1
    mapfile -t l <<< "$out"
    [[ ${#l[@]} -eq 4 && "${l[0]}" == /* && "${l[1]}" == /* && -z "${l[2]}" && "${l[3]}" =~ ^[0-9a-f]{40,64}$ ]] || return 1
    # The suite's nested-run fence (suite.sh) is made here, in the same mkdir.
    mkdir -p "$copy/.git/info" "$copy/.zbuild-nested-state" || return 1
    printf '%s\n' "${l[0]}" > "$copy/.git/commondir" || return 1
    printf '%s\n' "${l[3]}" > "$copy/.git/HEAD" || return 1
    # Not a failure of the copy's git: suite.sh makes the fence again when it is missing.
    printf '*\n' > "$copy/.zbuild-nested-state/.gitignore" 2>/dev/null || true
    # What the run's folder leaves out, the copy leaves out (legacy-DoNotUse/).
    for f in config.worktree info/sparse-checkout; do
        [[ -f "${l[1]}/$f" ]] || continue
        c=""; IFS= read -r -d '' c < "${l[1]}/$f" || true
        printf '%s' "$c" > "$copy/.git/$f"
    done
    return 0
}

# ─── _test_run_inner ──────────────────────────────────────────────────────────
# Core logic: rsync repo HEAD to a temp dir, run tests, write artifact.
# Always returns 0 — verdict is in the JSON.
# The suite runs on the repo as it stands; it needs nothing from the stage that
# made the change. $1 is kept in the call shape and not read (#2364: the guard
# that refused to run without a diff.patch is gone — Wave 12-C (#662) had
# already stopped applying it).
# Usage: _test_run_inner <unused> <repo_root> <output_json>
_test_run_inner() {
    local repo_root="$2"
    local output_json="$3"

    # ADR-069 / #846: read targeted-run control vars BEFORE mktemp / fresh-shell
    # so they're captured in the parent shell (not scrubbed by _zbuild_make_fresh_shell).
    local _zbtr_red_set="${ZBUILD_TEST_RED_SET:-}"
    local _zbtr_changed="${ZBUILD_TEST_CHANGED_FILES:-}"

    # #1058 Phase A: in-pipeline test-timing instrumentation. The artifact dir
    # is the dir of output_json. run-tests.sh appends `file <ms> <path>` and
    # `tier <ms> <name>` lines here when this var is set+non-empty. It must be
    # exported INSIDE the eval subshell (below), AFTER _zbuild_make_fresh_shell,
    # because that fresh shell scrubs the whole ZBUILD_* namespace — a plain
    # parent-level export would be wiped before the suite runs. Mirrors how
    # ZBUILD_TEST_RED_SET/CHANGED_FILES are re-supplied to the targeted-files
    # helper. The raw log is left as an
    # artifact; a `timing` summary is folded into test-output.json after the run.
    local _zbt_timing_log
    _zbt_timing_log="$(dirname "$output_json")/test-timing.log"
    # #2167: the log ACCUMULATES across runs — never rm'd. Each run's rows
    # are labelled with a `run <n> <mode>` line above them, so a later
    # targeted re-run adds its rows under the full run's and the suite's
    # numbers survive (the gate's measured bound reads the max per file; the
    # folded summary reads the last block only).

    local tmp
    tmp="$(mktemp -d "$(zbuild_engine_tmpdir)/zbuild-test-stage.XXXXXX")"
    # ADR-054 §7 (#1829): persist staging path + child PID so cleanup can find
    # them from a later stage (a different process). These live under
    # state_dir/runtime/, NOT artifacts/ — a PID and a mktemp path are live
    # process bookkeeping, not stage outputs, and their contents differ by
    # machine, which would break the local-vs-CI parity contract by construction.
    local _runtime_dir; _runtime_dir="$(_test_runtime_dir "$(dirname "$(dirname "$output_json")")")"
    mkdir -p "$_runtime_dir/scratch" 2>/dev/null || true
    local _staging_path_file="$_runtime_dir/test-staging-path"
    local _pid_file="$_runtime_dir/test-stage.pid"
    local _pgid_file="$_runtime_dir/test-stage.pgid"
    printf '%s' "$tmp" > "$_staging_path_file" 2>/dev/null || true
    # #1829: RETURN trap kills any lingering eval subshell PGID; does NOT
    # rm -rf the staging dir — that is test_cleanup(purge)'s responsibility.
    # shellcheck disable=SC2064
    # #2591: and the starting-code copy an already-failing check makes.
    trap "_test_kill_staging_pg '$_pid_file' '$_pgid_file'; rm -rf '$tmp-base'; trap - RETURN" RETURN
    local verdict="error"
    local exit_code=2
    local diff_applied=false
    local test_output=""

    # ── #497: open stage-io banner (input phase) ──────────────────────────────
    # Wraps git-apply + eval + verdict derivation; ADR-015 §v4 requires input
    # banner BEFORE the action and output banner AFTER. The input encodes
    # test_cmd via printf %q so _stage_io_render_command_argv can decode it
    # back into shell-readable form. Begin only fires past the missing-diff
    # guard (no test_cmd resolution attempted there). Every exit path below
    # MUST call _test_emit_io_end before _test_write_result so the pair closes.
    # Do NOT capture stage_io_begin via $(...) — the begin function's
    # associative-array side effects (pending input/kind/dests/start-ts) live
    # in the parent shell and are lost in a subshell, causing stage_io_end to
    # error out with "no matching stage_io_begin". Mirror the capture_stage_io
    # shim pattern: call directly, swallow the printed seq, then read it back
    # from _STAGE_IO_LAST_SEQ.
    local _test_seq=""
    local _test_t0_us="${EPOCHREALTIME/./}"

    # ── Copy repo to tmpdir; tests run against committed HEAD ────────────────
    # Wave 12-C (#662) + ADR-077 amendment §A: after Wave 1 #608 the build
    # commits each iter to HEAD, so the actual work is already in the source
    # repo HEAD. rsync brings it to the tmpdir; `git checkout HEAD -- .` +
    # `clean -fdq` resets any stray working-tree state so tests run against
    # exactly the committed state. diff.patch is not applied: the work is in HEAD.
    # #2605: the copy's git is its own, so it never moves the run's HEAD, branch
    # or staged state; reset builds its staged state and leaves out what the
    # run's folder leaves out. A cp fallback copies the run's .git;
    # _test_own_git removes it first.
    rsync -a --exclude=/.git "$repo_root/" "$tmp/" 2>/dev/null || \
        cp -R "$repo_root/." "$tmp/"
    _test_own_git "$repo_root" "$tmp" || warn "test: the tested copy has no git of its own; it is tested without git (#2605)"
    git -C "$tmp" reset -q --hard HEAD >/dev/null 2>&1 || true
    git -C "$tmp" clean -fdq >/dev/null 2>&1 || true
    # ADR-078 §4: the committed tree's own commands; the banner shows its run.
    local _cmds_ok=1 _test_input_argv
    zb_repo_tests_load "$tmp" || _cmds_ok=0
    _test_input_argv="$(printf '%q' "${ZB_RT[run]:-}")"
    if stage_io_begin --stage test --kind command \
            --input "$_test_input_argv" \
            --metadata "cwd=$tmp" >/dev/null 2>&1; then
        _test_seq="$_STAGE_IO_LAST_SEQ"
    fi
    # Wave 12-C (#662): diff_applied is now deprecated — no apply step runs
    # in any path, so the field stays `false` for the whole run. The JSON slot
    # is preserved for schema_version 1 back-compat (consumers may still read
    # it; review's redaction/prompt path is tolerant either way).
    diff_applied=false

    # ── ADR-078 §4: build, run (or run_some), results ───────────────────────
    # On iter 2+ (ADR-069 / #846) a red set or changed files pick the test files
    # for run_some; a passing subset is confirmed by the full run (#2144). The
    # verdict is the result lines', never the run's exit code or output.
    local run_mode="none" actual_test_cmd="" test_rc=0 raw_output="" _targeted_json=""   # run_mode: none until a suite runs
    local passed=0 failed=0 _test_summary="" reason="" _findings_json="[]" _rel_paths=""
    # The suite's lines outlast this try for the acceptance check (ADR-069 §6),
    # in scratch, which no upload takes: they hold what tests print.
    local _lines="$_runtime_dir/scratch/suite-lines" _target_files="" _zbt_tl_before=0 _reuse=""
    _test_suite_reuse_v _reuse "$_lines" "$repo_root"
    local -a _tfs=()
    _TS_OUT=""; _TS_RC=0; _TS_CMD=""; _TS_BUILD=""; _TS_BROKEN=""; _test_lines_checks_v ZB_SUITE_CHECK_FILES /dev/null   # none yet (#2888)
    _TEST_PASSED=(); _TEST_AG_DONE=""; _TEST_AG_QUICK_BASE=""; _TEST_AG_QUICK_CLEAN=""; _TEST_AG_QUICK_TRIED=""; _TEST_AG_QUICK_DESIGN=""
    if (( _cmds_ok == 0 )); then
        reason="test_commands_unusable: $ZB_RT_PROBLEM"; _test_summary="$ZB_RT_PROBLEM"
    elif [[ -n "$_reuse" ]]; then
        run_mode="reused"; _TS_CMD="${ZB_RT[run]:-}"
        _test_read_result "$_lines" "$tmp"
        _test_summary="${_test_summary:+$_test_summary — }the suite that passed on this commit, reused"
        _test_checks_kept_v ZB_SUITE_CHECK_FILES "$_lines" "$run_mode"
        _test_lines_passed_v _TEST_PASSED "$_lines"
    elif ! acceptance_quick_check "${ZBUILD_CURRENT_STAGE:-test}" "${output_json%/*/*}/pipeline-state.json" "$repo_root" >/dev/null 2>&1; then
        # ADR-069 §6: what the acceptance check sees with no test run comes
        # first; a problem there stops the try before the suite, and the check
        # has already written its result.
        verdict="fail"; _TEST_AG_DONE=1
        _test_summary="the suite did not run: the acceptance check found a problem that needs no test run to see"
    else
        run_mode="full"
        if [[ -n "$_zbtr_red_set" || -n "$_zbtr_changed" ]]; then
            _target_files="$(ZBUILD_TEST_RED_SET="$_zbtr_red_set" ZBUILD_TEST_CHANGED_FILES="$_zbtr_changed" \
                _test_compute_target_files "$tmp")"
            [[ -n "$_target_files" ]] && { mapfile -t _tfs <<< "$_target_files"; run_mode="targeted"; }
        fi
        [[ -f "$_zbt_timing_log" ]] && _zbt_tl_before="$(wc -c < "$_zbt_timing_log" | tr -d ' ')"
        _test_suite "$tmp" "$_zbt_timing_log" "$_pid_file" "$_pgid_file" "$_lines" ${_tfs[@]+"${_tfs[@]}"}
        _test_timing_mark_run "$_zbt_timing_log" "$run_mode" "$_zbt_tl_before"
        _test_read_result "$_lines" "$tmp"
        # #2591: a subset whose every failure already fails on the starting
        # code is confirmed by the full suite too — never passed on it alone.
        if [[ "$run_mode" == targeted && "$verdict" == pass ]] || _test_subset_excused "$tmp" "$repo_root" "$_pid_file" "$_pgid_file" "$_lines"; then
            _targeted_json="$(jq -cn --arg c "$_TS_CMD" --arg v "$verdict" --argjson p "$passed" --argjson f "$failed" '{test_cmd:$c, verdict:$v, passed:$p, failed:$f}' 2>/dev/null || true)"
            emit_event "test.targeted.confirming" "passed=${passed}" 2>/dev/null || true
            _zbt_tl_before="$(wc -c 2>/dev/null < "$_zbt_timing_log" | tr -d ' ')"; [[ "$_zbt_tl_before" =~ ^[0-9]+$ ]] || _zbt_tl_before=0
            _test_suite "$tmp" "$_zbt_timing_log" "$_pid_file" "$_pgid_file" "$_lines"
            _test_timing_mark_run "$_zbt_timing_log" "full" "$_zbt_tl_before"
            _test_read_result "$_lines" "$tmp"
            run_mode="targeted+full"
        fi
        raw_output="$_TS_OUT"; test_rc="$_TS_RC"; actual_test_cmd="$_TS_CMD"; _test_checks_kept_v ZB_SUITE_CHECK_FILES "$_lines" "$run_mode"
        [[ -n "$_TS_BUILD$_TS_BROKEN" ]] || _test_lines_passed_v _TEST_PASSED "$_lines"
    fi
    test_output="$(_zbuild_sanitize_test_output <<< "$raw_output")"
    test_output="${test_output:0:10240}"
    exit_code="$test_rc"

    # ── #2591 (ADR-021 §4): a failure that is not this change's ────────────
    # A failing file the branch did not change, whose failing tests fail on
    # the starting code too, does not send the round back.
    local -a _already=()
    local _already_json="[]"
    if [[ "$verdict" == "fail" && -n "$_rel_paths" && -z "$_TS_BUILD" ]]; then
        _test_already_failing_v _already "$tmp" "$repo_root" "$_pid_file" "$_pgid_file" "$_rel_paths" "$_lines"
    fi
    if (( ${#_already[@]} > 0 )); then
        _already_json="$(printf '%s\n' "${_already[@]}" | jq -Rnc '[inputs | select(. != "")]')"
        local -A _af_set=(); local _af _left=""
        for _af in "${_already[@]}"; do _af_set[$_af]=1; done
        while IFS= read -r _af; do
            [[ -n "$_af" && -z "${_af_set[$_af]:-}" ]] && _left+="$_af"$'\n'
        done <<< "$_rel_paths"
        _rel_paths="$_left"
        _findings_json="$(jq -c --argjson a "$_already_json" '[.[] | select((.file // "") as $f | $a | index($f) | not)]' <<< "$_findings_json" 2>/dev/null || printf '%s' "$_findings_json")"
        failed="$(jq 'map(.checks | length) | add // 0' <<< "$_findings_json" 2>/dev/null || echo "$failed")"
        if [[ -z "$_left" ]]; then
            verdict="pass"; reason="already_failing"
            _test_summary="${_test_summary:+$_test_summary — }all failing files already fail before this change"
        fi
    fi

    _test_emit_io_end "$_test_seq" "$_test_t0_us" "$verdict" "$exit_code" \
        "$passed" "$failed" "$_test_summary"

    # ── ADR-067 §8: publish this stage's summary ────────────────────────────
    # Pre-verdict-write, post-verdict-derivation. Written unconditionally — a
    # summary states what the stage DID, so a passing run reports its counts
    # rather than leaving the reader to guess whether the stage ran at all.
    local _tfs_path
    _tfs_path="$(dirname "$output_json")/test-failures-summary.md"
    # failures-summary expects a numeric `failed_count`; translate null→0 here.
    local _failed_for_summary="$failed"
    [[ "$_failed_for_summary" == "null" ]] && _failed_for_summary=0
    # `passed` is forwarded verbatim, "null" included: #584 forbids fabricating
    # a count the parser never recognised, and the summary says so plainly.
    # What to fix, per failing file (lib/findings.sh): the reason, and the repo
    # files its output points at — the latter become `about`, which the engine
    # resolves to an owner (#2180). Computed on a non-pass only.
    local _failing_text="${_TS_BUILD:-$(_test_lines_failing "$_lines")}"
    [[ -n "$_TS_BROKEN" ]] && _failing_text="$_TS_BROKEN"
    (( _cmds_ok == 1 )) || _failing_text="$ZB_RT_PROBLEM"
    _test_emit_failures_summary "$_tfs_path" "$verdict" "$_failed_for_summary" \
        "$exit_code" "$_failing_text" "$passed" "$(_test_findings_markdown "$_findings_json")"

    # #2180: keep the suite's OWN output. The summary above is an ~80-line
    # extraction; everything else was dropped. When a file fails only inside
    # this nested stage — per-run-state-isolation T4 on every suite of #1841 run
    # 35720879137, including the first, before the builder changed anything —
    # the extraction names the file and nothing explains it, and the run is
    # over before anyone can look. This is diagnostic, not prompt context: it is
    # uploaded with the run, never injected (no `summary:` on the declaration).
    _test_write_output_log "$(dirname "$output_json")/test-output.log" "$raw_output"

    # #2183: and the failing files' own output on the error channel, so the
    # stages that read this stage's summary see WHY a file failed rather than
    # only that it did. #1841 run 35802918016: every downstream stage was told
    # "expected: 0, got: 1" while the nested runner's stderr — the thing that
    # said why — was written and dropped.
    if [[ "$verdict" != "pass" ]] && declare -F stage_errors_append >/dev/null 2>&1; then
        local _te_block
        _te_block="$_failing_text"
        [[ -n "$_te_block" ]] && stage_errors_append "${ZBUILD_CURRENT_STAGE:-test}" "$_te_block"
    fi

    [[ "$run_mode" == none ]] || _test_write_red_set "$output_json" "$_rel_paths"   # #2591; kept when no suite ran

    # #1058 Phase A: parse the timing log into a compact `timing` object. Empty
    # when the log is absent/unparseable (the field is then omitted, never null).
    # The raw test-timing.log is left in the artifact dir as-is.
    local _timing_json=""
    _timing_json="$(_test_summarize_timing "$_zbt_timing_log")" || _timing_json=""

    # #1058 Phase B: only a FULL-suite run is an authoritative result for the
    # whole work-tree, so only then record the committed work-tree SHA so the
    # objective gate can safely reuse this result instead of re-running the suite
    # on the identical tree. Targeted/partial runs are NOT authoritative — leave
    # tree_sha empty so the gate fails closed (re-runs) for those. Empty on any
    # git failure → same fail-closed fallback.
    local _tree_sha=""
    if [[ "$run_mode" == "full" || "$run_mode" == "targeted+full" || "$run_mode" == reused ]]; then
        _tree_sha="$(git -C "$repo_root" rev-parse 'HEAD^{tree}' 2>/dev/null || echo)"
    fi
    [[ "$run_mode" == none || -n "$_TS_BUILD$_TS_BROKEN" ]] || _test_suite_hand_over "$_lines" "$repo_root" "$_tree_sha" "$verdict" "$test_rc"

    # ── ADR-069 / #1133: opt-in shared framework result ───────────────────────
    # When opted in, record lint + coverage + mutation alongside the suite
    # result so later read-out gates consume ONE result. lint/coverage run in
    # $tmp (the committed work-tree copy the suite ran against); mutation is
    # parsed from the suite output already captured (no extra run). Each block
    # is JSON or "" — empty (default) → omitted, keeping output byte-unchanged.
    local _fr_lint="" _fr_cov="" _fr_mut=""
    if _test_framework_enabled; then
        _fr_lint="$(cd "$tmp" 2>/dev/null && framework_run_lint)" || _fr_lint=""
        _fr_cov="$(cd "$tmp" 2>/dev/null && framework_run_coverage)" || _fr_cov=""
        _fr_mut="$(framework_parse_mutation "$raw_output")" || _fr_mut=""
    fi

    # Record the command that actually ran (targeted or full), not the base cmd.
    local _disposition
    _disposition="$(_test_disposition_from_rc "$exit_code" "$verdict")"
    _test_write_result "$output_json" \
        "$verdict" "$_disposition" "$exit_code" "$passed" "$failed" \
        "$test_output" "$diff_applied" "$actual_test_cmd" "$reason" "$run_mode" \
        "$_timing_json" "$_tree_sha" "$_fr_lint" "$_fr_cov" "$_fr_mut" "$_targeted_json" \
        "$_findings_json" "$_already_json"

    # #628: $tmp cleanup handled by RETURN trap installed at top of function.
    emit_event "plugin.result" "plugin=test" "verdict=${verdict}" "exit_code=${exit_code}" \
        "run_mode=${run_mode}"
    return 0
}

# _test_suite_reuse_v <var> <lines> <repo> — 1 into <var> when a suite that
# passed on <repo>'s commit can be reused, not run again (ADR-069 §6): its
# lines are stamped with the commit and verdict once it has run whole. Else
# the lines are emptied for this try's suite. The stamp is cleared either way.
_test_suite_reuse_v() {
    local -n _tsr="$1"; local _st_c="" _st_v="" _now=""
    _tsr=""
    declare -F zb_branch_commit_v >/dev/null 2>&1 || source "$_ZBUILD_TEST_STAGE_ROOT/scripts/lib/branch-commit.sh"
    if [[ -s "$2" && -s "$2.tree" ]]; then
        IFS=' ' read -r _st_c _st_v < "$2.tree" || true
        zb_branch_commit_v _now "$3"
        [[ "$_st_v" == pass && -n "$_st_c" && "$_st_c" == "$_now" ]] && _tsr=1
    fi
    [[ -n "$_tsr" ]] || : > "$2"
    : > "$2.tree"
    # shellcheck disable=SC2034  # read by the acceptance check (scripts/lib/acceptance-run.sh)
    { ZB_SUITE_LINES=""; ZB_SUITE_COMMIT=""; }
}

# _test_write_red_set <output_json> <rel_paths> — test-red-set.json beside the
# output (ADR-069, #846): the repo-relative paths of the files that failed, so
# the next round can run them without the full suite. Durable repo-relative
# paths, so a hint survives across rounds, each in a fresh folder (#1239); the
# shared reader (#2573) writes them relative to the staging copy however the
# suite spelled them. Written only when a file failed; a clean run clears a
# stale one (missing == empty).
_test_write_red_set() {
    local _red_set_path="${1%/*}/test-red-set.json"
    if [[ -n "$2" ]]; then
        printf '%s\n' "$2" \
            | jq -Rn '[inputs | select(. != "")]' 2>/dev/null \
            | atomic_write "$_red_set_path" 2>/dev/null || true
    else
        rm -f "$_red_set_path" 2>/dev/null || true
    fi
}

# _test_suite_hand_over <lines> <repo> <tree_sha> <verdict> <rc> — a suite that
# ran hands the check its lines, at the commit it ran on, read with no process;
# a whole one (a tree_sha, and its command exited 0: a tier that aborted
# leaves no lines) is also stamped for reuse (ADR-069 §6).
_test_suite_hand_over() {
    [[ -n "$_TS_CMD" && -s "$1" ]] || return 0
    # shellcheck disable=SC2034  # read by the acceptance check (scripts/lib/acceptance-run.sh)
    ZB_SUITE_LINES="$1"; zb_branch_commit_v ZB_SUITE_COMMIT "$2"
    [[ -z "$3" || -z "$ZB_SUITE_COMMIT" || "$5" != 0 ]] || printf '%s %s\n' "$ZB_SUITE_COMMIT" "$4" > "$1.tree"
}
