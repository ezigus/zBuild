#!/usr/bin/env bash
# plugins/agent/build/lib/summary.sh — diff stats, numstat, and build-output.json helpers.
# Sourced by plugin.sh after shared libs (numstat-format.sh, etc.) are loaded.


# #2010: zbuild_engine_tmpdir names where engine code writes temp files.
# Lazy-sourced, same pattern lifecycle.sh uses for stage-scratch.sh: this
# file is sourced from several entry points and cannot assume helpers.sh
# arrived first. helpers.sh sources only compat.sh, so there is no cycle.
if ! declare -F zbuild_engine_tmpdir >/dev/null 2>&1; then
    # shellcheck source=../../../../scripts/lib/helpers.sh
    source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../../../../scripts/lib" && pwd)/helpers.sh" 2>/dev/null || true
fi

[[ -n "${_ZBUILD_BUILD_SUMMARY_LOADED:-}" ]] && return 0
_ZBUILD_BUILD_SUMMARY_LOADED=1
# The summary checks the design steps (#2565): its step library, loaded once.
# shellcheck source=steps.sh
source "${BASH_SOURCE[0]%/*}/steps.sh"
# #2460: a reply is read in whole units; loaded here too, for a caller that
# sources this file alone.
declare -F zb_reply_join_v >/dev/null 2>&1 \
    || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/reply-units.sh" 2>/dev/null || true
# Build's own findings, kept as every stage keeps a check's (#2678).
# shellcheck source=records.sh
source "${BASH_SOURCE[0]%/*}/records.sh"
# #2108: the false-completion guard spawns TESTFILEs under the same scrub the
# acceptance gate uses (env-scrub.sh sources nothing, so no cycle).
if ! declare -F _zbuild_make_fresh_shell >/dev/null 2>&1; then
    # shellcheck source=../../../../scripts/lib/env-scrub.sh
    source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../../../../scripts/lib" && pwd)/env-scrub.sh" 2>/dev/null || true
fi
# Keyed on _acceptance_file_timeout, not _acceptance_timeout_prefix: the latter
# lives in timeout-cmd.sh (#1752), which route.sh loads too, so it can be defined
# while acceptance-block.sh is not.
if ! declare -F _acceptance_file_timeout >/dev/null 2>&1; then
    # shellcheck source=../../../../scripts/lib/acceptance-block.sh
    source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../../../../scripts/lib" && pwd)/acceptance-block.sh" 2>/dev/null || true
fi

# _build_format_numstat — thin wrapper around format_numstat (#506).
_BUILD_NUMSTAT_MAX_LINES=50
_BUILD_NUMSTAT_FILES_COUNT=0
# #2187: router_reason_disposition names the cause of a failed router loop.
# shellcheck source=../../../../scripts/lib/router-rc-classify.sh
declare -F router_reason_disposition >/dev/null 2>&1 \
    || source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../../../../scripts/lib" && pwd)/router-rc-classify.sh"
# #2366: the result fields come from the one writer.
# shellcheck source=../../../../scripts/lib/stage-result.sh
declare -F stage_result_add >/dev/null 2>&1 \
    || source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../../../../scripts/lib" && pwd)/stage-result.sh"

_build_format_numstat() {
    local raw="$1"
    local allowed_name="$2"
    format_numstat "$raw" "$allowed_name" \
        --event-prefix "build" \
        --full-at "build-output.json"
    _BUILD_NUMSTAT_FILES_COUNT="$_NUMSTAT_FILES_COUNT"
    return 0
}

# _build_emit_changed_files_summary — post-loop numstat/discrepancy signal (#587).
# Args: $1=repo_root $2=terminated_reason $3=scope_violation $4=pre_zero_numstat
_build_emit_changed_files_summary() {
    local repo_root="$1"
    local terminated_reason="$2"
    local scope_violation="$3"
    local pre_zero_numstat="$4"

    local _stage_id_unused="${ZBUILD_CURRENT_STAGE:-build}"
    : "$_stage_id_unused"

    if ! git -C "$repo_root" rev-parse --verify HEAD >/dev/null 2>&1; then
        local reason="unknown"
        if [[ -d "$repo_root/.git/rebase-merge" || -d "$repo_root/.git/rebase-apply" ]]; then
            reason="rebase"
        elif [[ -f "$repo_root/.git/BISECT_LOG" ]]; then
            reason="bisect"
        elif [[ -f "$repo_root/.git/MERGE_HEAD" ]]; then
            reason="merge"
        elif ! git -C "$repo_root" symbolic-ref -q HEAD >/dev/null 2>&1; then
            reason="detached"
        else
            reason="unborn"
        fi
        emit_event "build.numstat.precondition_failed" "plugin=build" \
            "reason=$reason" "repo_root=$repo_root" >/dev/null 2>&1 || true
        warn "build: numstat skipped (git state $reason)" >&2 || true
        return 0
    fi

    local numstat_out=""
    local scope_violation_mode="false"
    if [[ "$scope_violation" == "true" ]]; then
        numstat_out="$pre_zero_numstat"
        scope_violation_mode="true"
    else
        numstat_out="$(git -C "$repo_root" diff HEAD --numstat 2>/dev/null || true)"
    fi

    local -a allowed_files=()
    local _csv="${_BUILD_PLAN_FILES_CSV:-}"
    if [[ -n "$_csv" ]]; then
        local IFS_save="$IFS"
        IFS=','
        # shellcheck disable=SC2206,SC2034
        allowed_files=( $_csv )
        IFS="$IFS_save"
    fi

    # One subshell, the count carried after the text: no temp file, cat or rm (ADR-065).
    local formatted files_count
    formatted="$(_build_format_numstat "$numstat_out" allowed_files; printf '\x1f%s' "$_BUILD_NUMSTAT_FILES_COUNT")"
    files_count="${formatted##*$'\x1f'}"; formatted="${formatted%$'\x1f'*}"
    while [[ "$formatted" == *$'\n' ]]; do formatted="${formatted%$'\n'}"; done   # as $( ) strips them
    [[ "$files_count" =~ ^[0-9]+$ ]] || files_count=0
    _BUILD_NUMSTAT_FILES_COUNT="$files_count"

    if [[ "$terminated_reason" == "done_sentinel" && "$files_count" -eq 0 \
          && "$scope_violation_mode" != "true" ]]; then
        emit_event "build.discrepancy.detected" "plugin=build" \
            "reason=loop_complete_no_changes" \
            "terminated_reason=$terminated_reason" \
            "files_changed=0" >/dev/null 2>&1 || true
        emit_event "build.diff.empty_after_done_sentinel" "plugin=build" \
            "terminated_reason=$terminated_reason" \
            "files_changed=0" >/dev/null 2>&1 || true
        warn "build: LLM signaled success but numstat shows 0 files changed" >&2 || true
    elif [[ "$files_count" -eq 0 && "$scope_violation_mode" != "true" ]]; then
        # #1769 (ADR-021 §4): a call that changed nothing is said, however it
        # ended — the event for the record, the warning for a reader of the log
        # when the event bus cannot take it.
        emit_event "build.discrepancy.detected" "plugin=build" \
            "reason=no_changes_on_incomplete_call" \
            "terminated_reason=${terminated_reason:-unknown}" \
            "files_changed=0" >/dev/null 2>&1 || true
        warn "build: the call ended on ${terminated_reason:-unknown} with 0 files changed" >&2 || true
    fi

    : "${formatted:-}"
    return 0
}

# _build_write_build_summary — extracted summary-assembly block from _build_stage_run_inner.
# Uses dynamic scoping: reads issue, scope_violation, scope_violations[],
# scope_violations_created[], files_changed_json, lines_added, lines_removed,
# files_changed_count, output_diff_patch, output_summary_json, iterations,
# terminated_reason, loop_input_tokens, loop_output_tokens, _feedback_body,
# plan_files_csv, router_rc from caller's locals.
# _build_write_rate_limited_summary <summary_json> <repo_root> <iterations>
# #2111: the router hit the account's rate limit — the stage says
# `unavailable` (the engine ends the run, resumable) with the reset text the
# router surfaced under data.rate_limit.message. Same shape as the SIGINT
# branch in plugin.sh; lives here to keep plugin.sh under its line cap.
_build_write_rate_limited_summary() {
    local out="$1" root="$2" iters="${3:-0}"
    warn "_build_stage_run_inner: route_to_model_loop rate-limited — writing unavailable summary"
    emit_event "build.aborted" "plugin=build" \
        "reason=router_rate_limited" "iterations=$iters" >/dev/null 2>&1 || true
    # #2754: its detail under data, in its one output file, its records kept.
    stage_result_write "$out" rate_limited "router_rate_limited" \
        "$(jq -nc --argjson iterations "$iters" --arg msg "${_ROUTE_LOOP_RATE_LIMIT_MESSAGE:-LLM rate-limited}" \
            '{schema_version: 4, iterations: $iterations, rate_limit: {message: $msg}}')" 2>/dev/null || true
    git -C "$root" reset -q 2>/dev/null || true
    if declare -F _route_loop_close_final_banner >/dev/null 2>&1; then
        _route_loop_close_final_banner || true
    fi
}

# Writes build_verdict back to caller's scope (no `local` on it here).
_build_write_build_summary() {
    local _sum_violations_json="[]"

    # #2366 (ADR-054 §5): one outcome. `pass` / `fail` when the loop finished;
    # otherwise how it stopped, from the one shared mapping (#2187). build_verdict
    # carries the outcome word to the caller (summary, events, commit).
    build_verdict="pass"
    local build_reason="" build_data_kind=""
    if [[ "${scope_violation:-false}" == "true" ]]; then
        # #2508 (ADR-069 §5): build changed the test folders; that was put back,
        # and the next try is told so (a finding below).
        build_verdict="fail"
        build_reason="scope_violation"
    elif [[ "${terminated_reason:-error}" == "router_timeout" || "${terminated_reason:-error}" == "error" ]]; then
        build_verdict="$(router_reason_disposition "${terminated_reason:-error}")"
        build_reason="${terminated_reason:-error}"
    elif [[ "${terminated_reason:-}" == "done_sentinel" \
          && "${files_changed_count:-0}" -eq 0 ]]; then
        build_reason="build_complete_no_changes"
        build_data_kind="empty_diff"
    elif [[ "${terminated_reason:-}" == "done_sentinel" ]]; then
        build_reason="build_complete"
    else
        # Any other terminated_reason (no_done_sentinel, a failed call): did not finish.
        build_verdict="$(router_reason_disposition "${terminated_reason:-unknown}")"
        build_reason="${terminated_reason:-unknown}"
    fi

    # #1532: when done_sentinel + 0-diff but a declared acceptance TESTFILE still
    # fails at HEAD, the build falsely signals completion — override to inert_build.
    # shellcheck disable=SC2154  # _acceptance_testfiles, repo_root from caller scope
    local _inert_failing_testfile=""
    if [[ "$build_data_kind" == "empty_diff" && -n "${_acceptance_testfiles:-}" ]]; then
        # A test whose finding build answered not-mine, fix: test, is the test
        # writer's to fix, not build's unfinished work (ADR-069 §5).
        local _handed=""; _build_handed_tests_v _handed "${artifact_dir:-}/build-output.json"
        _inert_failing_testfile="$(_build_guard_false_completion \
            "$_acceptance_testfiles" "${repo_root:-}" "$_handed" 2>/dev/null || true)"
        if [[ -n "$_inert_failing_testfile" ]]; then
            # #2460 (ADR-021 §4): build's own work is unfinished — it said done,
            # changed nothing, and its test is still red. The try is `unusable`,
            # with that as its finding, and the engine runs build again.
            build_verdict="unusable"
            build_reason="false_completion_detected"
            build_data_kind="inert_build"
            emit_event "build.inert_build" "plugin=build" \
                "failing_testfile=$_inert_failing_testfile" >/dev/null 2>&1 || true
            warn "build: inert_build — LOOP_COMPLETE 0-diff but acceptance testfile still red: $_inert_failing_testfile"
        fi
    fi

    # #2565 (ADR-068, ADR-067 §6): a finished try answers every design step; a
    # step refused or unanswered makes it unusable, and build goes round again.
    _BUILD_STEP_FINDINGS=() _BUILD_STEP_ABOUT=() _BUILD_STEP_LINES=() _BUILD_STEP_NOTE="" _BUILD_STEP_DISP="" _BUILD_STEP_RAN=0 _BUILD_STEP_VAL=0
    # #2677: its findings close only when its checks ran to the end (all).
    local _sum_build_reason="" _sum_scope=add
    # #2678: a reply that could not be used, even when asked again, is the try's.
    if [[ "$build_verdict" == pass && -n "${_BUILD_TAKE_FAIL:-}" ]]; then
        build_verdict="$_BUILD_TAKE_FAIL"; build_reason="reply_unusable${_BUILD_TAKE_WHY:+: $_BUILD_TAKE_WHY}"
        [[ "$_BUILD_TAKE_FAIL" == broken ]] && build_reason="${_BUILD_TAKE_WHY:-broken}"
    fi
    if [[ "$build_verdict" == pass ]]; then
        # shellcheck disable=SC2154  # repo_root, artifact_dir, tier from caller scope
        _build_steps_check "${repo_root:-}" "${artifact_dir:-}" "${tier:-T2}"
        # #2629 (ADR-069 §3): every file the round changed traces to a step or
        # to a finding answered done.
        local _sum_n_steps=${#_BUILD_STEP_FINDINGS[@]} _sum_files=""
        if [[ "$_BUILD_STEP_RC" -ne 130 && -z "$_BUILD_STEP_DISP" ]]; then
            if (( ${#_BUILD_STEP_DESC[@]} > 0 )); then _build_trace_files_v _sum_files "${repo_root:-}" "${_BUILD_ROUND_BASE:-HEAD}"; fi
            _build_trace_check "$_sum_files" "${repo_root:-}"
            _sum_scope=all
        fi
        if [[ "$_BUILD_STEP_RC" -eq 130 ]]; then build_verdict="interrupted"; build_reason="sigint"
        # ADR-067 §6: a judging call that could not run is no pass.
        elif [[ -n "$_BUILD_STEP_DISP" ]]; then build_verdict="$_BUILD_STEP_DISP"; build_reason="design_steps_check_failed"
        elif [[ $_sum_n_steps -gt 0 || $_BUILD_STEP_VAL -gt 0 ]]; then build_verdict="unusable"; build_reason="design_steps_not_done"
        elif [[ ${#_BUILD_STEP_FINDINGS[@]} -gt 0 ]]; then build_verdict="unusable"; build_reason="untraced_change"
        # #2574 (ADR-067 §7): a step handed to design is open — no pass — and
        # nothing more build can do this round: the round ends, so design runs.
        elif [[ " ${_BUILD_STEP_LINES[*]:-} " == *"(waits on the design)"* ]]; then build_verdict="fail"; build_reason="design_steps_handed_on"; fi
    fi

    # shellcheck disable=SC2154  # scope_violations[] injected via dynamic scope from caller
    if [[ ${#scope_violations[@]} -gt 0 ]]; then
        _sum_violations_json="$(printf '%s\n' "${scope_violations[@]}" \
            | jq -R . | jq -sc . 2>/dev/null || echo '[]')"
    fi

    # #2565: the step lines, one a line, joined in the shell; each step finding
    # "<about><US><text>".
    local _sum_step_f="" _sum_step_a="" _sum_i
    for _sum_i in "${!_BUILD_STEP_FINDINGS[@]}"; do _sum_step_f+="${_BUILD_STEP_ABOUT[_sum_i]:-}"$'\x1f'"${_BUILD_STEP_FINDINGS[_sum_i]}"$'\n'; done
    [[ -n "${_BUILD_STEP_LINES[*]:-}" ]] && printf -v _sum_step_a '%s\n' "${_BUILD_STEP_LINES[@]}"
    local _sum_out="" _sum_items=""
    local _sum_issue="${issue:-0}"
    [[ "$_sum_issue" =~ ^[0-9]+$ ]] || _sum_issue=0

    # Each value handed to jq is one JSON text, whatever its reader met: the
    # summary is written on every exit path (ADR-054 §4).
    # shellcheck disable=SC2154  # all remaining vars injected via dynamic scope from caller
    # -c: the summary is one line, and its findings after it, one line (#2677).
    _sum_out="$(jq -nc \
        --arg build_reason "${build_reason:-}" \
        --argjson schema_version 4 \
        --argjson issue "$_sum_issue" \
        --argjson files_changed "${files_changed_json:-[]}" \
        --argjson lines_added "${lines_added:-0}" \
        --argjson lines_removed "${lines_removed:-0}" \
        --arg diff_patch_path "${output_diff_patch:-}" \
        --argjson iterations "${iterations:-0}" \
        --arg terminated_reason "${terminated_reason:-error}" \
        --argjson scope_violation "$([[ "${scope_violation:-false}" == "true" ]] && echo true || echo false)" \
        --argjson scope_violations "$_sum_violations_json" \
        --arg offl "${_BUILD_VSCP_OFF_LIMITS_NL:-}" \
        --argjson loop_input_tokens "${loop_input_tokens:-0}" \
        --argjson loop_output_tokens "${loop_output_tokens:-0}" \
        --arg failing_acceptance_testfile "${_inert_failing_testfile:-}" \
        --arg notes "Build stage completed. Diff written to artifact; not applied.${_BUILD_TAKE_NOTES:+ Left out of its reply (F14): ${_BUILD_TAKE_NOTES//$'\n'/; }}" \
        --arg build_data_kind "${build_data_kind:-}" \
        --arg step_findings "$_sum_step_f" \
        --arg step_answers "$_sum_step_a" \
        --argjson round "$(_build_round_json "${iterations:-0}" 2>/dev/null || printf 'null')" \
        '
        # #2508 (ADR-069 §5): its change to the test folders, or to a file that
        # is off limits, was put back. #2565: each step refused, a still-failing
        # test (#2460), and the changes put back are findings of build (#2678:
        # "<about><US><text>", kept by the shared writer).
        ( ($offl | split("\n") | map(select(length > 0))) as $fl
          | ($scope_violations - $fl) as $tv
          | ( (if ($tv | length) > 0 then [
                "you changed \($tv | join(", ")) in the test folders, which are not yours to change; it was put back — change the code instead, or, if a test should change, answer its finding: not-mine, fix: test, saying why"] else [] end)
            + (if ($fl | length) > 0 then [
                "you changed \($fl | join(", ")), which no stage may change (outside the repository, inside .git/, or listed in .zbuild/private-paths); it was put back — do the work without it"] else [] end)
            + (if $failing_acceptance_testfile != "" then [
                "you said the work was done but changed no file, and \($failing_acceptance_testfile) still fails — make it pass by changing the code"] else [] end)
            | map("\u001f" + .) ) as $tx
          | ([$step_findings | split("\n")[] | select(length > 0)] + $tx) | join("\n") ) as $items
        | ({
            schema_version: $schema_version,
            issue: $issue,
            files_changed: $files_changed,
            lines_added: $lines_added,
            lines_removed: $lines_removed,
            diff_patch_path: $diff_patch_path,
            iterations: $iterations,
            terminated_reason: $terminated_reason,
            scope_violation: $scope_violation,
            scope_violations: $scope_violations,
            loop_input_tokens: $loop_input_tokens,
            loop_output_tokens: $loop_output_tokens,
            notes: $notes
        }
        + (if $failing_acceptance_testfile != "" then {failing_acceptance_testfile: $failing_acceptance_testfile} else {} end)
        # #2323: the round, so a re-dispatch in the same round continues it.
        + (if $round != null then {passes: $round.passes, round: $round} else {} end)
        # `.data` is composed ONCE (review #2184): two `+` terms would each read
        # `.data` from the expression INPUT — null under `jq -n`.
        + ( ( (if $build_data_kind != "" then {build_kind: $build_data_kind} else {} end)
            # #2464 (ADR-068 §4, ADR-067 §7): what build did about each finding it
            # received — a `wrong` sends that finding back to its judge.
            # #2565: the answer to each design step (its change records).
            + ($step_answers | split("\n") | map(select(length > 0)) | if length > 0 then {steps: .} else {} end)
            + (if $build_reason == "design_steps_handed_on" then {ends_round: true} else {} end)
            # #2754: all of it is data in the one output file, flat.
            ) as $d | $d )),
          $items
        ')"
    _sum_items="$(jq -r '.' <<< "${_sum_out##*$'\n'}" 2>/dev/null)"; _sum_out="${_sum_out%$'\n'*}"
    # #2677, #2678: its own findings, as every stage keeps a check's; only a try
    # whose checks ran to the end closes one it no longer finds.
    if [[ "$_sum_scope" == all || -n "$_sum_items" ]]; then
        _build_findings_set "${artifact_dir:-}" "$_sum_scope" "$_sum_items" \
            || { build_verdict="broken"; _sum_build_reason="$_BUILD_REC_FAIL"; }
    fi
    # #2754 (ADR-054 §5): the summary is build's data, in its one output file,
    # after its verdict and before its records. A verdict that cannot be
    # written is a broken try: the stage exits 1.
    _BUILD_OUT_FAIL=""
    # shellcheck disable=SC2154  # output_summary_json from the caller's scope
    if [[ "$_sum_out" != "{"* ]] || ! stage_result_write "$output_summary_json" "$build_verdict" \
        "${_sum_build_reason:-${build_reason:-unknown}}" "$_sum_out"; then
        _BUILD_OUT_FAIL=1; build_verdict="broken"
    fi
}

# ─── _build_restore_authored_testfiles <artifact_dir> <repo_root> ────────────
# #2163: the acceptance testfiles are read-only for this stage. If a previous
# iteration changed one anyway (the deny is a spawn setting; Bash/Write can
# reach past it), restore the authored bytes from the record's copies BEFORE
# this iteration starts — the build owns writes to the repo, so the restore
# happens here, mechanically, not by asking a model to undo its own edit.
# Prints the number of files restored. Emits build.authored_testfiles.restored.
_build_restore_authored_testfiles() {
    local repo_root="$2" copies="$1/authored-testfiles" n=0 f rel a b _gs
    _BUILD_RESTORED=0
    [[ -d "$copies" ]] || { printf '0'; return 0; }
    # Bash alone walks and compares (test files are text): no process per file (ADR-065).
    _gs="$(shopt -p globstar nullglob dotglob)"; shopt -s globstar nullglob dotglob
    for f in "$copies"/**; do
        [[ -f "$f" ]] || continue
        rel="${f#"$copies"/}"
        [[ -f "$repo_root/$rel" ]] || continue
        a=""; b=""; IFS= read -r -d '' a < "$f"; IFS= read -r -d '' b < "$repo_root/$rel"
        [[ "$a" == "$b" ]] && continue
        cp -p "$f" "$repo_root/$rel" 2>/dev/null || continue
        n=$((n + 1))
        declare -F eb_emit_event >/dev/null 2>&1 \
            && eb_emit_event "build.authored_testfiles.restored" "plugin=build" "file=$rel" 2>/dev/null || true
    done
    eval "$_gs"
    _BUILD_RESTORED="$n"; printf '%s' "$n"
}

# _build_handed_tests_v <var> <build records> — test files every live finding on which build handed to their writer (ADR-069 §5).
_build_handed_tests_v() {
    local -n _bht="$1"; local _m; local -a _fs=()
    _bht=""
    zb_stage_msg_v _m _fs "" "" "$2" 2>/dev/null || return 0
    _zb_rec_view_run 'def viewtail: (map({key: .id, value: .}) | from_entries) as $ix
        | def recfiles: ((.fields.files // []) + [.fields.file // empty]) | map(strings);
        def handed: [.answers[] | select(.by == "build" and .current)] | last | (.state == "not-mine" and any(.fix // "" | splits(" +"); . == "test"));
        def named: recfiles + ([.fields.about // empty] | map(strings | $ix[.] // empty | recfiles) | add // []);
        [.[] | select(rec_isfinding and rec_live)] as $live
        | ([$live[] | select(handed) | named] | add // []) - ([$live[] | select(handed | not) | named] | add // [])
        | unique | join("\n");' \
        -- "${_fs[@]}" 2>/dev/null || return 0
    _bht="$_ZB_REC_VIEW_OUT"
}

# _build_guard_false_completion <acceptance_testfiles_nl> <repo_root> [handed] (#1532)
# Probes each declared acceptance TESTFILE at HEAD. Returns the first failing
# path on stdout (repo-relative) and exits 1 if any testfile fails; exits 0
# when all pass or the testfile list is empty. Called only when build_verdict
# is empty_diff — never on pass or other paths. The timeout bound mirrors the
# negctl gate so a slow testfile cannot stall the stage loop indefinitely.
_build_guard_false_completion() {
    local testfiles="$1" repo_root="$2" handed="${3:-}"
    local timeout_s="${ZBUILD_NEGCTL_TIMEOUT:-60}"
    local failing=""
    # #2138: probe each file once (#2508: the list is found by tag, one path a
    # line; an old binding prefix is still stripped).
    local -a _probe=() _seen=()
    local _raw _tfp _dup tf rc
    while IFS= read -r _raw; do
        _tfp="${_raw%$'\r'}"
        [[ "$_tfp" =~ ^${_ACCEPTANCE_ID_ERE}:[[:space:]]+(.*)$ ]] && _tfp="${BASH_REMATCH[1]}"
        _tfp="${_tfp#"${_tfp%%[![:space:]]*}"}"
        [[ -z "$_tfp" || "$_tfp" == WIRING:* || "$_tfp" == TESTFILES:* ]] && continue
        [[ -n "$handed" && $'\n'"$handed"$'\n' == *$'\n'"$_tfp"$'\n'* ]] && continue
        _dup=0; for tf in "${_seen[@]+"${_seen[@]}"}"; do [[ "$tf" == "$_tfp" ]] && { _dup=1; break; }; done
        [[ $_dup -eq 1 ]] && continue
        _seen+=("$_tfp"); _probe+=("$_tfp")
    done <<< "$testfiles"
    # #2142: the measurement reaches this probe the way it reaches the gate —
    # through the DECLARED test_timing input (ADR-067 §1), not an ambient var.
    # A local, so _acceptance_file_timeout (same shell, dynamic scope) sees it
    # and nothing after this function does.
    local ZBUILD_NEGCTL_TIMING_LOG="${ZBUILD_NEGCTL_TIMING_LOG:-}"
    if [[ -z "$ZBUILD_NEGCTL_TIMING_LOG" && -n "${ZBUILD_STAGE_INPUTS:-}" && -s "${ZBUILD_STAGE_INPUTS}" ]]; then
        local _tl; _tl="$(earlier_test_timing "${artifact_dir:-${artifacts_dir:-${art:-}}}" "${state_dir:-}" 2>/dev/null || true)"
        [[ -n "$_tl" && -s "$_tl" ]] && ZBUILD_NEGCTL_TIMING_LOG="$_tl"
    fi
    # #2142: with no measurement for a file (iteration 1 of a fresh run) the
    # bound is the file-timeout ceiling, not the 60 s stage default — this
    # probe runs only on a "done with no diff" claim, and being right is worth
    # minutes: at 60 s it was killed on a 139 s file and a red testfile went
    # unreported. A measured file keeps its tighter 3× bound (#2110).
    local _probe_floor="${ZBUILD_TEST_FILE_TIMEOUT:-480}"
    [[ "$_probe_floor" =~ ^[0-9]+$ ]] || _probe_floor=480
    local _bound
    for tf in "${_probe[@]+"${_probe[@]}"}"; do
        local abs="$repo_root/$tf"
        [[ -f "$abs" ]] || continue
        # #2138: bounded by what the test stage MEASURED for this file (#2110)
        # where a measurement exists; a run killed at its bound is UNKNOWN,
        # never "red" — a false inert_build blocks a good build.
        _bound="$(_acceptance_file_timeout "$tf" "$timeout_s")"
        (( _bound == timeout_s && _bound < _probe_floor )) && _bound=$_probe_floor
        _acceptance_timeout_prefix "$_bound"
        rc=0
        # #2108: stdin is this loop's TESTFILE list — a file that reads it
        # would eat the rest of the roster; the fresh shell hands it /dev/null.
        ( _zbuild_make_fresh_shell; zb_timeout_run _ACCEPTANCE_TOUT bash "$abs" ) >/dev/null 2>&1 || rc=$?
        case "$rc" in
            0) ;;
            124|137|143) warn "build: false-completion probe of $tf hit its bound (rc=$rc) — inconclusive, not red" ;;
            *) failing="$tf"; break ;;
        esac
    done
    if [[ -n "$failing" ]]; then
        printf '%s' "$failing"
        return 1
    fi
    return 0
}
