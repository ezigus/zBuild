#!/usr/bin/env bash
# plugins/tool/pr-delivery/lib/merge.sh — merges the pull request with
# `gh pr merge --squash --auto` (pr-delivery's code) when every loop passed;
# otherwise it falls back to opening it (open.sh).
# Safety constraints:
#   - Refuses if on main/master (rc=2)
#   - Falls back to PR path unless every loop passed (ZBUILD_RUN_LOOPS_PASSED=yes, #2368)
#   - Never opens a draft PR on the merge path
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_MERGE_LOADED:-}" ]] && return 0
_ZBUILD_MERGE_LOADED=1

# shellcheck source=../../../../scripts/lib/plugin-bootstrap.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../../scripts/lib/plugin-bootstrap.sh"
zbuild_plugin_bootstrap "${BASH_SOURCE[0]%/*}/../plugin.sh"
# shellcheck source=../../../../scripts/lib/stage-summary.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../../scripts/lib/stage-summary.sh"
# The pull request address's standard form (ADR-077, 2026-12-07).
# shellcheck source=../../../../scripts/lib/pr-url.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/pr-url.sh"
_MERGE_DIR="$_ZBUILD_PLUGIN_DIR"
_MERGE_ROOT="$_ZBUILD_PLUGIN_ROOT"
# shellcheck source=../../../../core/event-bus/event-bus.sh
source "$_MERGE_ROOT/core/event-bus/event-bus.sh"
# #2366 (ADR-054 §5): the one writer of a contract-3 result.
# shellcheck source=../../../../scripts/lib/stage-result.sh
source "$_MERGE_ROOT/scripts/lib/stage-result.sh"
# shellcheck source=../../../../scripts/lib/git-remote.sh
source "$_MERGE_ROOT/scripts/lib/git-remote.sh"
# shellcheck source=../../../../scripts/lib/run-branch.sh
source "$_MERGE_ROOT/scripts/lib/run-branch.sh"

# ─── merge_run ───────────────────────────────────────────────────────────────
# Entry point invoked by pr-delivery when _TPL_MERGE_POLICY == auto.
# Args: $1 = stage_id, $2 = state_file
merge_run() {
    local stage_id="${1:-pr}"; : "$stage_id"
    local state_file="${2:-}"

    if [[ -z "$state_file" ]]; then
        error "merge_run: state_file argument required"
        stage_summary_write "${ZBUILD_ARTIFACT_DIR:+$ZBUILD_ARTIFACT_DIR/pr-delivery-summary.md}" "pr-delivery" "error" \
            "the engine dispatched this stage with no state file, so it could not run" \
            "No work was attempted. This is an engine contract violation, not a fault in the change."
        return 1
    fi

    local state_dir; state_dir="$(dirname "$state_file")"
    local artifacts_dir="$state_dir/artifacts"
    mkdir -p "$artifacts_dir"

    # ADR-069 §9: the merge code's own result is the pr stage's working file,
    # kept in its scratch, never beside the stage's declared outputs.
    local merge_result_out="${ZBUILD_STAGE_SCRATCH:-$state_dir}/merge-result.json"
    # #2364: a caller reads this stage's result from here, never by its name.
    # shellcheck disable=SC2034  # read by the stage that called this one
    MERGE_RESULT_FILE="$merge_result_out"
    # Scratch is kept across tries: this try's result starts empty, so an
    # earlier try's word is never read back as this one's.
    [[ -e "$merge_result_out" ]] && : > "$merge_result_out"

    # #2368: the engine says whether every loop that ran passed. Anything but
    # "yes" (unset included) is not a pass.
    local gate_verdict=""
    [[ "${ZBUILD_RUN_LOOPS_PASSED:-}" == "yes" ]] && gate_verdict="pass"
    # #2652 (ADR-057): a delivery run has no loops; the run that handed off a
    # merge decided it, with its loops passed.
    [[ "${ZBUILD_PR_DELIVER:-}" == "merge" ]] && gate_verdict="pass"

    # Safety guard: fall back to PR when gate absent or verdict != pass
    if [[ "$gate_verdict" != "pass" ]]; then
        local _reason="loops_not_passed"
        _merge_pr_fallback "$stage_id" "$state_file" "$merge_result_out" "$_reason"
        return $?
    fi

    # ADR-054/#358 fail-closed: pr-open refuses to publish unless the stages it
    # requires passed. Mirror that on the auto-merge path — NEVER auto-merge a
    # branch the engine did not say passed them (ZBUILD_STAGE_REQUIRES_MET,
    # #2611); without it → route to the PR path (which itself fail-closes).
    if [[ "${ZBUILD_STAGE_REQUIRES_MET:-}" != yes ]]; then
        warn "merge_run: the stages pr requires were not shown to pass — fail-closed, routing to PR path (ADR-054/#358)"
        _merge_pr_fallback "$stage_id" "$state_file" "$merge_result_out" "review_absent"
        return $?
    fi

    _merge_run_inner "$stage_id" "$state_file" "$merge_result_out"
    return $?
}

# ─── _merge_pr_fallback ───────────────────────────────────────────────────────
# Gate not pass → delegate to pr_open_run; the result says mode pr_fallback.
_merge_pr_fallback() {
    local stage_id="$1" state_file="$2" merge_result_out="$3" reason="$4"
    local pr_open_plugin="$_MERGE_DIR/lib/open.sh"
    if [[ -f "$pr_open_plugin" ]]; then
        # shellcheck source=open.sh
        source "$pr_open_plugin"
    fi
    local _rc=0
    pr_open_run "$stage_id" "$state_file" || _rc=$?
    if [[ $_rc -ne 0 ]]; then
        # The fallback's own failure is this stage's failure — never a pass.
        # pr-open already said how it stopped; carry its word, not a guess.
        local _pr_disp
        # pr-open's own ending: its outcome.
        _pr_disp="$(jq -r '.outcome // empty' "${PR_OPEN_RESULT_FILE:-}" 2>/dev/null || true)"
        # Keep pr-open's own ending only when it is one: a valid outcome other
        # than pass or fail. Anything else is a broken result.
        if ! outcome_is_valid "${_pr_disp:-}" || [[ "$_pr_disp" == pass || "$_pr_disp" == fail ]]; then
            _pr_disp=broken
        fi
        stage_result_write "$merge_result_out" "$_pr_disp" \
            "gate not pass — fallback to PR failed: $reason" '{"mode":"pr_fallback"}'
        return 1
    fi
    # The open code can refuse and still exit 0 (no review's word): its own
    # outcome is the answer, so a refusal is never a delivered PR.
    local _po; _po="$(jq -r '.outcome // empty' "${PR_OPEN_RESULT_FILE:-}" 2>/dev/null || true)"
    if [[ "$_po" != pass ]]; then
        outcome_is_valid "${_po:-}" || _po=broken
        stage_result_write "$merge_result_out" "$_po" \
            "gate not pass — the PR was not opened: $reason" '{"mode":"pr_fallback"}'
        return 1
    fi
    stage_result_write "$merge_result_out" pass \
        "gate not pass — fallback to PR: $reason" '{"mode":"pr_fallback"}'
    return 0
}

# _merge_gh_unreached <gh stderr> — rc 0 when gh got no lasting answer from
# GitHub: it could not reach it, GitHub failed or asked to try again later (a
# rate limit, secondary included), or gh said nothing. Resumable, not the setup's.
_merge_gh_unreached() {
    local e="${1,,}"
    [[ -z "${e//[[:space:]]/}" || "$e" == *"error connecting to"* || "$e" == *"timed out"* || "$e" == *timeout* \
        || "$e" == *"could not resolve host"* || "$e" == *"connection reset"* \
        || "$e" == *"rate limit"* || "$e" == *"try again"* || "$e" == *"something went wrong"* \
        || "$e" =~ http\ 5[0-9][0-9] ]]
}

# ─── _merge_run_inner ─────────────────────────────────────────────────────────
# Gate verdict == pass → checkout branch, push, create non-draft PR, squash-merge.
_merge_run_inner() {
    local stage_id="$1" state_file="$2" merge_result_out="$3"
    local state_dir; state_dir="$(dirname "$state_file")"
    local artifacts_dir="$state_dir/artifacts"

    # Refuse if on main/master
    local current_branch
    current_branch="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")"
    if [[ "$current_branch" == "main" || "$current_branch" == "master" ]]; then
        error "merge_run: refusing to merge from branch '${current_branch}' — use a feature branch"
        stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "error" \
            "refused to merge: already on ${current_branch}" \
            "No merge was attempted; merging from the trunk into itself is never correct."
        emit_event "plugin.result" "verdict=error" "plugin=merge" \
            "reason=branch_is_main" "branch=${current_branch}"
        stage_result_write "$merge_result_out" broken "refusing to merge from: $current_branch"
        return 1
    fi

    local issue_num target_branch
    issue_num="$(jq -r '.issue // "0"' "$state_file" 2>/dev/null || echo "0")"
    issue_num="${issue_num//\"/}"
    # #2367: the engine names the run's branch.
    target_branch="${ZBUILD_RUN_BRANCH:-}"
    [[ -n "$target_branch" ]] || target_branch="$(jq -r '.branch // empty' "$state_file" 2>/dev/null || true)"
    [[ "$target_branch" == "null" ]] && target_branch=""
    if [[ -z "$target_branch" ]]; then
        target_branch="zbuild/issue-${issue_num}"
    fi

    # #2264: a detached HEAD is the run's newest work — move the branch to it
    # rather than switch the tree back to a ref that may be behind (pr-open has
    # the same guard). Diverged: refuse rather than drop one side.
    if [[ "$current_branch" == "HEAD" ]]; then
        if zbuild_keep_head_on_branch "$PWD" "$target_branch"; then
            current_branch="$target_branch"
        elif [[ "$ZBUILD_HEAD_OUTCOME" == "diverged" ]]; then
            error "merge_run: HEAD and '${target_branch}' diverged — refusing to pick one and drop the other"
            emit_event "plugin.result" "verdict=error" "plugin=merge" \
                "reason=head_diverged_from_branch" "branch=${target_branch}"
            stage_result_write "$merge_result_out" broken "HEAD and the run branch diverged: $target_branch"
            return 1
        else
            error "merge_run: could not check whether HEAD is on '${target_branch}' (git error) — refusing"
            emit_event "plugin.result" "verdict=error" "plugin=merge" \
                "reason=head_check_failed" "branch=${target_branch}"
            stage_result_write "$merge_result_out" broken \
                "could not check whether HEAD is on the run branch: $target_branch"
            return 1
        fi
    fi

    # Checkout and push target branch (same plumbing as pr-open)
    if [[ "$current_branch" != "$target_branch" ]]; then
        git checkout -b "$target_branch" 2>/dev/null || git checkout "$target_branch" 2>/dev/null || {
            error "merge_run: failed to checkout branch '${target_branch}'"
            stage_result_write "$merge_result_out" broken "failed to checkout: $target_branch"
            return 1
        }
    fi

    # Reconcile origin/<branch> then push (Issue PR): tolerate already-pushed /
    # diverged remote and surface git's real stderr. The helper's guard also
    # covers the default branch (merge has no main/master guard of its own here).
    if ! zbuild_push_reconcile "$target_branch"; then
        error "merge_run: push reconcile failed for '${target_branch}': ${ZBUILD_PUSH_RECONCILE_ERR}"
        # disposition-ok: GitHub (git push) is not responding
        stage_result_write "$merge_result_out" unavailable \
            "failed to push: $target_branch: $ZBUILD_PUSH_RECONCILE_ERR"
        return 1
    fi

    local pr_title
    if [[ -n "$issue_num" && "$issue_num" != "0" ]]; then
        pr_title="zbuild: automated merge for issue #${issue_num}"
    else
        pr_title="zbuild: automated merge"
    fi

    # Create non-draft PR then immediately squash-merge. Include a Closes link so
    # the issue auto-closes on merge.
    local pr_body="Auto-merged by zBuild (merge_policy: auto)."
    if [[ -n "$issue_num" && "$issue_num" != "0" ]]; then
        pr_body="${pr_body}"$'\n\n'"Closes #${issue_num}"
    fi
    local gh_output
    if ! gh_output="$(gh pr create \
        --head "$target_branch" \
        --title "$pr_title" \
        --body "$pr_body" 2>&1)"; then
        error "merge_run: gh pr create failed: $gh_output"
        # disposition-ok: GitHub (gh pr create) is not responding
        stage_result_write "$merge_result_out" unavailable "${gh_output:-gh pr create failed}"
        return 1
    fi

    local pr_url
    pr_url="$(printf '%s' "$gh_output" | grep -Eo 'https://github\.com/[^[:space:]]+' | tail -1 || echo "")"
    [[ -z "$pr_url" ]] && pr_url="$(printf '%s' "$gh_output" | tail -1 | tr -d '[:space:]')"

    local pr_number
    pr_number="$(printf '%s' "$pr_url" | grep -Eo '[0-9]+$' || echo "0")"

    local merge_err
    # #2652 (ADR-057): a delivery run's merge is pinned to the commit the run
    # tested, so a later push to the branch is never merged by auto-merge.
    local -a _mg_pin=()
    [[ "${ZBUILD_PR_DELIVER:-}" == merge ]] && _mg_pin=(--match-head-commit "$(git rev-parse HEAD 2>/dev/null)")
    if ! merge_err="$(gh pr merge --squash --auto ${_mg_pin[@]+"${_mg_pin[@]}"} 2>&1 >/dev/null)"; then
        # #2582 (ADR-054 §5): GitHub answered and refused (auto-merge off, a
        # branch rule, no permission) — the setup's to fix, in gh's own words.
        # Only gh failing to reach GitHub leaves the merge unknown: unavailable.
        local merge_outcome=misconfigured
        _merge_gh_unreached "$merge_err" && merge_outcome=unavailable
        merge_err="${merge_err//[$'\n\r\t']/ }"; (( ${#merge_err} > 300 )) && merge_err="${merge_err:0:300}…"
        error "merge_run: gh pr merge failed: ${merge_err:-no error output}"
        # disposition-ok: GitHub refused the merge, or could not be reached
        stage_result_write "$merge_result_out" "$merge_outcome" \
            "gh pr merge: ${merge_err:-no error output}" \
            "$(jq -nc --arg pr_url "$pr_url" '{pr_url:$pr_url}')"
        return 1
    fi

    # Write pr-url.txt for downstream compatibility (ADR-027)
    local pr_url_out="$artifacts_dir/pr-url.txt"
    zb_pr_url_write "$pr_url" "$pr_url_out" || true

    stage_result_write "$merge_result_out" pass "squash-merged via gh pr merge" \
        "$(jq -nc --arg pr_url "$pr_url" --argjson pr_number "${pr_number:-0}" \
            --arg branch "$target_branch" --argjson issue "${issue_num:-0}" \
            '{mode:"merge", pr_url:$pr_url, pr_number:$pr_number, branch:$branch, issue:$issue}')"

    stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "pass" \
        "merged PR ${pr_number}" \
        "$(printf -- '- pr: %s' "${pr_url}")"
    emit_event "plugin.result" "plugin=merge" \
        "stage=pr" "pr_url=${pr_url}" "pr_number=${pr_number}"
    return 0
}

# ─── merge_cleanup ───────────────────────────────────────────────────────────
