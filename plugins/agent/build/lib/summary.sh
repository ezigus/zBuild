#!/usr/bin/env bash
# plugins/agent/build/lib/summary.sh — diff stats, numstat, and build-summary.json helpers.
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
# #2527: build's answers are read by the one answer reader (ADR-068 §6).
# shellcheck source=../../../../scripts/lib/stage-answers.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/stage-answers.sh"
# Build's answers to the findings it is given (split from here, #2574).
# shellcheck source=answers.sh
source "${BASH_SOURCE[0]%/*}/answers.sh"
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
        --full-at "build-summary.json"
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

    local _fmt_tmp; _fmt_tmp="$(mktemp "$(zbuild_engine_tmpdir)/zb-numstat.XXXXXX")"
    _build_format_numstat "$numstat_out" allowed_files > "$_fmt_tmp"
    local formatted; formatted="$(cat "$_fmt_tmp")"
    rm -f "$_fmt_tmp"
    local files_count="$_BUILD_NUMSTAT_FILES_COUNT"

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
        # #1769 (ADR-054 §6a): a call that changed nothing is said, however it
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
    jq -n \
        --argjson schema_version 4 \
        --argjson iterations "$iters" \
        --arg msg "${_ROUTE_LOOP_RATE_LIMIT_MESSAGE:-LLM rate-limited}" \
        '{"schema_version":$schema_version,"iterations":$iterations,
          "data":{"rate_limit":{"message":$msg}}}' \
        | atomic_write "$out" 2>/dev/null \
        && stage_result_add "$out" rate_limited "router_rate_limited" 2>/dev/null || true
    git -C "$root" reset -q 2>/dev/null || true
    if declare -F _route_loop_close_final_banner >/dev/null 2>&1; then
        _route_loop_close_final_banner || true
    fi
}

# Writes build_verdict back to caller's scope (no `local` on it here).
# _build_not_reproduced <response_text> — the paths the model reported as not
# reproducing, one per line (#2183). Its own fact: it ran them and they passed.
# Read from build's answer `ANSWER … : wrong — not reproduced: <path>`
# (#2322), markdown and case allowed, and from the older `NOT_REPRODUCED: <path>`.
_build_not_reproduced() {
    local line seen="" restore re _joined
    # #2460: a wrapped answer is read whole.
    zb_reply_join_v _joined "${1:-}"
    re='^[[:space:]>*`_-]*(answer[[:space:]].*[[:space:]])?not[ _]reproduced[*`_]*[[:space:]]*:[[:space:]]*[*`]*([^[:space:]*`]+)'
    restore="$(shopt -p nocasematch)"
    shopt -s nocasematch
    while IFS= read -r line; do
        [[ "$line" =~ $re ]] || continue
        case "$seen" in *$'\n'"${BASH_REMATCH[2]}"$'\n'*) continue ;; esac
        seen+=$'\n'"${BASH_REMATCH[2]}"$'\n'
        printf '%s\n' "${BASH_REMATCH[2]}"
    done <<< "$_joined"
    eval "$restore"
}

_build_write_build_summary() {
    local _sum_violations_json="[]"

    # #2366 (ADR-054 §6): one outcome. `pass` / `fail` when the loop finished;
    # otherwise how it stopped, from the one shared mapping (#2187). build_verdict
    # carries the outcome word to the caller (summary, events, commit).
    build_verdict="pass"
    local build_reason="" build_data_kind=""
    if [[ "${scope_violation:-false}" == "true" ]]; then
        # #2508 (ADR-030 §8): build changed the test folders; that was put back,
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
        _inert_failing_testfile="$(_build_guard_false_completion \
            "$_acceptance_testfiles" "${repo_root:-}" 2>/dev/null || true)"
        if [[ -n "$_inert_failing_testfile" ]]; then
            # #2460 (ADR-054 §6a): build's own work is unfinished — it said done,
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

    # #2565 (ADR-071, ADR-072 §3): a finished try answers every design step; a
    # step refused or unanswered makes it unusable, and build goes round again.
    _BUILD_STEP_FINDINGS=() _BUILD_STEP_LINES=() _BUILD_STEP_NOTE="" _BUILD_STEP_DISP=""
    # The answers — this try's and those an earlier try's result carries — read
    # once: the summary keeps them and the trace check reads them (#2629).
    local _sum_answers_json="[]" _sum_afj="{}"
    _build_answers_json_v _sum_answers_json _sum_afj
    # #2677: its answers to records are kept in build-records.json; a records
    # file it cannot write ends the try broken, in the library's words.
    local _sum_build_reason=""
    _build_records_answers "${artifact_dir:-}" || { build_verdict="broken"; build_reason="records_unwritable"; _sum_build_reason="$_BUILD_REC_FAIL"; }
    if [[ "$build_verdict" == pass ]]; then
        # shellcheck disable=SC2154  # repo_root, artifact_dir, tier from caller scope
        _build_steps_check "${_ROUTE_LOOP_LAST_RESPONSE:-}" "${repo_root:-}" "${artifact_dir:-}" "${tier:-T2}"
        # #2629 (ADR-075 §2): every file the round changed traces to a step or
        # to a finding answered done.
        local _sum_n_steps=${#_BUILD_STEP_FINDINGS[@]} _sum_files=""
        if [[ "$_BUILD_STEP_RC" -ne 130 && -z "$_BUILD_STEP_DISP" ]]; then
            if (( ${#_BUILD_STEP_DESC[@]} > 0 )); then _build_trace_files_v _sum_files "${repo_root:-}" "${_BUILD_ROUND_BASE:-HEAD}"; fi
            _build_trace_check "$_sum_files" "${repo_root:-}"
        fi
        if [[ "$_BUILD_STEP_RC" -eq 130 ]]; then build_verdict="interrupted"; build_reason="sigint"
        # ADR-072 §3: a judging call that could not run is no pass.
        elif [[ -n "$_BUILD_STEP_DISP" ]]; then build_verdict="$_BUILD_STEP_DISP"; build_reason="design_steps_check_failed"
        elif [[ $_sum_n_steps -gt 0 ]]; then build_verdict="unusable"; build_reason="design_steps_not_done"
        elif [[ ${#_BUILD_STEP_FINDINGS[@]} -gt 0 ]]; then build_verdict="unusable"; build_reason="untraced_change"
        # #2574 (ADR-072 §5): a step handed to another stage is open — no pass —
        # and nothing more build can do this round: the round ends, so the
        # stage it was handed to runs.
        elif [[ ${#_BUILD_STEP_WAITING[@]} -gt 0 ]]; then build_verdict="fail"; build_reason="design_steps_handed_on"; fi
    fi

    # shellcheck disable=SC2154  # scope_violations[] injected via dynamic scope from caller
    if [[ ${#scope_violations[@]} -gt 0 ]]; then
        _sum_violations_json="$(printf '%s\n' "${scope_violations[@]}" \
            | jq -R . | jq -sc . 2>/dev/null || echo '[]')"
    fi

    # #2565: the step lines, one a line, joined in the shell.
    local _sum_step_f="" _sum_step_a=""
    # Set only once steps.sh is loaded; a caller without it has no steps.
    [[ -n "${_BUILD_STEP_FINDINGS[*]:-}" ]] && printf -v _sum_step_f '%s\n' "${_BUILD_STEP_FINDINGS[@]}"
    [[ -n "${_BUILD_STEP_LINES[*]:-}" ]] && printf -v _sum_step_a '%s\n' "${_BUILD_STEP_LINES[@]}"
    # #2574 (R1): a step handed to another stage, waiting for it: its finding
    # stays, and the round ends (ends_round).
    local _sum_step_w="" _sum_reg="{}" _sum_code="${_BUILD_FCODE:-}" _sum_out="" _sum_r=""
    [[ -n "${_BUILD_STEP_WAITING[*]:-}" ]] && printf -v _sum_step_w '%s\n' "${_BUILD_STEP_WAITING[@]}"
    # shellcheck disable=SC2154  # output_summary_json from the caller's scope
    zb_findings_reg_v _sum_reg "${output_summary_json%/*}" "$_sum_code" || _sum_code=""
    local _sum_issue="${issue:-0}"
    [[ "$_sum_issue" =~ ^[0-9]+$ ]] || _sum_issue=0

    # shellcheck disable=SC2154  # all remaining vars injected via dynamic scope from caller
    # -c: the summary is one line, and the id record after it (review on #2574:
    # without it the record came out as a quoted string and was never kept).
    _sum_out="$(jq -nc \
        --arg step_waiting "$_sum_step_w" --arg build_reason "${build_reason:-}" --arg reg "$_sum_reg" --arg code "$_sum_code" --argjson afj "$_sum_afj" \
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
        --argjson not_reproduced "$(_build_not_reproduced "${_ROUTE_LOOP_LAST_RESPONSE:-}" | jq -R . | jq -sc . 2>/dev/null || echo '[]')" \
        --argjson answers "$_sum_answers_json" \
        --argjson findings_shown "${_ZB_ANS_SHOWN:-0}" \
        --arg unanswered "${_ZB_ANS_MISSING:-}" \
        --arg failing_acceptance_testfile "${_inert_failing_testfile:-}" \
        --arg notes "Build stage completed. Diff written to artifact; not applied." \
        --arg build_data_kind "${build_data_kind:-}" \
        --arg step_findings "$_sum_step_f" \
        --arg step_answers "$_sum_step_a" \
        --argjson round "$(_build_round_json "${iterations:-0}" 2>/dev/null || printf 'null')" \
        "$_ZB_FINDING_IDS_JQ"'
        # #2508 (ADR-030 §8): its change to the test folders, or to a file that
        # is off limits, was put back. #2565: one findings list — each step
        # refused, a still-failing test (#2460), and the changes put back —
        # numbered together, so none replaces another; #2574: each with its id.
        ( ($offl | split("\n") | map(select(length > 0))) as $fl
          | ($scope_violations - $fl) as $tv
          | ( (if ($tv | length) > 0 then [
                "you changed \($tv | join(", ")) in the test folders, which only the stage that writes the tests may change; it was put back — change the code instead, or, if a test should change, answer its finding: not mine — the test must change: <test file>: <why>"] else [] end)
            + (if ($fl | length) > 0 then [
                "you changed \($fl | join(", ")), which no stage may change (outside the repository, inside .git/, or listed in .zbuild/private-paths); it was put back — do the work without it"] else [] end) ) as $tx
          | ( ($step_findings | split("\n") | map(select(length > 0)))
            + (if $failing_acceptance_testfile != "" then [
                "you said the work was done but changed no file, and \($failing_acceptance_testfile) still fails — make it pass by changing the code"] else [] end)
            + $tx | map({text: .}) )
            + ($step_waiting | split("\n") | map(select(length > 0) | {text: .})) ) as $items
        | (if $code != "" and ($items | length) > 0 then ($items | zb_fids($reg; $code)) else {out: $items, r: null} end) as $z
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
        # `.data` is composed ONCE (review #2184). As two `+` terms each read
        # `.data` from the expression INPUT — null under `jq -n` — not from the
        # accumulating object, so the later term replaced the earlier one and
        # dropped not_reproduced on exactly the empty-diff build the report is
        # made from.
        + ( ( (if $build_data_kind != "" then {build_kind: $build_data_kind} else {} end)
            + (if ($not_reproduced | length) > 0 then {not_reproduced: $not_reproduced} else {} end)
            # #2464 (ADR-068 §6, ADR-072 §5): what build did about each finding it
            # received — a `wrong` sends that finding back to its judge.
            + (if ($answers | length) > 0 then {answers: $answers} else {} end)
            + {findings_shown: $findings_shown}
            # #2565: the answer to each design step, and each step refused.
            + ($step_answers | split("\n") | map(select(length > 0)) | if length > 0 then {steps: .} else {} end)
            + (if $unanswered != "" then {unanswered: ($unanswered | split("\n"))} else {} end)
            # #2574: the text of each finding it answered travels with the answer.
            + (if ($afj | length) > 0 then {answer_findings: $afj} else {} end)
            + (if ($z.out | length) > 0 then {findings: [$z.out | to_entries[] | {n: (.key + 1)} + .value]} else {} end)
            + (if ($step_waiting | length) > 0 and $build_reason == "design_steps_handed_on" then {ends_round: true} else {} end)
            ) as $d | if ($d | length) > 0 then {data: $d} else {} end )),
          (if $z.r then $z.r else "-" end)
        ')"
    _sum_r="${_sum_out##*$'\n'}"; _sum_out="${_sum_out%$'\n'*}"
    [[ "$_sum_r" == "{"* ]] && zb_findings_reg_put "${output_summary_json%/*}" "$_sum_code" "$_sum_r"
    [[ "$_sum_out" == "{"* ]] && atomic_write "$output_summary_json" <<< "$_sum_out" \
        && stage_result_add "$output_summary_json" "$build_verdict" "${_sum_build_reason:-${build_reason:-unknown}}"
}

# ─── _build_restore_authored_testfiles <artifact_dir> <repo_root> ────────────
# #2163: the acceptance testfiles are read-only for this stage. If a previous
# iteration changed one anyway (the deny is a spawn setting; Bash/Write can
# reach past it), restore the authored bytes from the record's copies BEFORE
# this iteration starts — the build owns writes to the repo, so the restore
# happens here, mechanically, not by asking a model to undo its own edit.
# Prints the number of files restored. Emits build.authored_testfiles.restored.
_build_restore_authored_testfiles() {
    local repo_root="$2" copies="$1/authored-testfiles" n=0 f rel
    [[ -d "$copies" ]] || { printf '0'; return 0; }
    while IFS= read -r f; do
        [[ -n "$f" ]] || continue
        rel="${f#"$copies"/}"
        [[ -f "$repo_root/$rel" ]] || continue
        cmp -s "$f" "$repo_root/$rel" && continue
        cp -p "$f" "$repo_root/$rel" 2>/dev/null || continue
        n=$((n + 1))
        declare -F eb_emit_event >/dev/null 2>&1 \
            && eb_emit_event "build.authored_testfiles.restored" "plugin=build" "file=$rel" 2>/dev/null || true
    done < <(find "$copies" -type f 2>/dev/null)
    printf '%s' "$n"
}

# _build_guard_false_completion <acceptance_testfiles_nl> <repo_root> (#1532)
# Probes each declared acceptance TESTFILE at HEAD. Returns the first failing
# path on stdout (repo-relative) and exits 1 if any testfile fails; exits 0
# when all pass or the testfile list is empty. Called only when build_verdict
# is empty_diff — never on pass or other paths. The timeout bound mirrors the
# negctl gate so a slow testfile cannot stall the stage loop indefinitely.
_build_guard_false_completion() {
    local testfiles="$1" repo_root="$2"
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
        _dup=0; for tf in "${_seen[@]+"${_seen[@]}"}"; do [[ "$tf" == "$_tfp" ]] && { _dup=1; break; }; done
        [[ $_dup -eq 1 ]] && continue
        _seen+=("$_tfp"); _probe+=("$_tfp")
    done <<< "$testfiles"
    # #2142: the measurement reaches this probe the way it reaches the gate —
    # through the DECLARED test_timing input (ADR-055 §1), not an ambient var.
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
