#!/usr/bin/env bash
# plugins/tool/pr-delivery/lib/open.sh — opens the pull request with
# `gh pr create` (pr-delivery's code). No model call.
# Safety constraints:
#   - Non-draft by default; set _TPL_PR_DRAFT=true (pr_draft: true in template) for draft mode
#   - Refuses (outcome fail, rc=0) when no review signal is present (fail-closed)
#   - Refuses if current branch is main or master (rc=1, verdict=error)
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_PR_OPEN_LOADED:-}" ]] && return 0
_ZBUILD_PR_OPEN_LOADED=1

# shellcheck source=../../../../scripts/lib/plugin-bootstrap.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../../scripts/lib/plugin-bootstrap.sh"
zbuild_plugin_bootstrap "${BASH_SOURCE[0]%/*}/../plugin.sh"
# shellcheck source=../../../../scripts/lib/stage-summary.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../../scripts/lib/stage-summary.sh"
# The pull request address's standard form (ADR-077, 2026-12-07).
# shellcheck source=../../../../scripts/lib/pr-url.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/pr-url.sh"
_PR_OPEN_DIR="$_ZBUILD_PLUGIN_DIR"
_PR_OPEN_ROOT="$_ZBUILD_PLUGIN_ROOT"
# #2364: earlier work is found by what it contains, never by which stage made it.
# shellcheck source=../../../../scripts/lib/earlier-output.sh
source "$_PR_OPEN_ROOT/scripts/lib/earlier-output.sh"
# shellcheck source=../../../../core/event-bus/event-bus.sh
source "$_PR_OPEN_ROOT/core/event-bus/event-bus.sh"
# #2366 (ADR-054 §5): the one writer of a contract-3 result.
# shellcheck source=../../../../scripts/lib/stage-result.sh
source "$_PR_OPEN_ROOT/scripts/lib/stage-result.sh"
# shellcheck source=../../../../scripts/lib/git-remote.sh
source "$_PR_OPEN_ROOT/scripts/lib/git-remote.sh"
# shellcheck source=../../../../scripts/lib/run-branch.sh
source "$_PR_OPEN_ROOT/scripts/lib/run-branch.sh"
# #1265: merge-base resolver for the 0-commit preflight (halt before push/gh).
# shellcheck source=../../../../scripts/lib/merge-base.sh
source "$_PR_OPEN_ROOT/scripts/lib/merge-base.sh"
# shellcheck source=body.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/body.sh"
# shellcheck source=unsettled.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/unsettled.sh"

# ─── pr_open_run ─────────────────────────────────────────────────────────────
# Entry point invoked by the pipeline runner.
# Args: $1 = stage_id, $2 = state_file
# _pr_open_existing_number <branch> — the number of the open PR for <branch>, or
# nothing. #2250: any non-numeric answer (a URL, an error line) is "no PR";
# taking it as a number made `--argjson pr_number` fail and left pr-output.json
# empty (#1844 run 36969128968).
_pr_open_existing_number() {
    local n
    n="$(gh pr list --head "$1" --state open --json number --jq '.[0].number' 2>/dev/null || true)"
    [[ "$n" =~ ^[0-9]+$ ]] && printf '%s' "$n"
    return 0
}

pr_open_run() {
    local stage_id="${1:-pr}"; : "$stage_id"  # consumed by pipeline runner; unused in body
    local state_file="${2:-}"

    if [[ -z "$state_file" ]]; then
        error "pr_open_run: state_file argument required"
        stage_summary_write "${ZBUILD_ARTIFACT_DIR:+$ZBUILD_ARTIFACT_DIR/pr-delivery-summary.md}" "pr-delivery" "error" \
            "the engine dispatched this stage with no state file, so it could not run" \
            "No work was attempted. This is an engine contract violation, not a fault in the change."
        return 1
    fi

    # #888: every other git-mutating stage resolves its tree from
    # ZBUILD_REPO_ROOT; pr-open was the one that did not, running bare
    # `git checkout` / push / `gh pr create` in $PWD. That is already wrong for
    # anyone who sets ZBUILD_REPO_ROOT today, and it is the failure that would
    # make per-run worktrees silently push the WRONG branch — the whole point of
    # the isolation. Anchor the stage to the target tree once, here, rather than
    # converting every call site to `git -C` and hoping none is missed later.
    #
    # Absolutise state_file BEFORE the cd: it may be passed relative, and every
    # later read of it (and of state_dir/artifacts_dir derived from it) would
    # otherwise resolve against the new working directory.
    if [[ "$state_file" != /* ]]; then
        # Check the subshell: this library has no `set -e`, so a failing `cd`
        # (directory not yet created) would leave state_file as "/<basename>" —
        # an accidental root-relative path, read and written silently in the
        # wrong place.
        local _abs_dir
        if ! _abs_dir="$(cd "$(dirname "$state_file")" 2>/dev/null && pwd)"; then
            error "pr_open_run: cannot resolve state_file directory: $(dirname "$state_file")"
            return 1
        fi
        state_file="$_abs_dir/$(basename "$state_file")"
    fi
    if [[ -n "${ZBUILD_REPO_ROOT:-}" ]]; then
        if [[ -d "$ZBUILD_REPO_ROOT" ]]; then
            cd "$ZBUILD_REPO_ROOT" || {
                error "pr_open_run: cannot cd to ZBUILD_REPO_ROOT=$ZBUILD_REPO_ROOT"
                return 1
            }
        else
            error "pr_open_run: ZBUILD_REPO_ROOT=$ZBUILD_REPO_ROOT is not a directory"
            return 1
        fi
    fi

    local state_dir; state_dir="$(dirname "$state_file")"
    local artifacts_dir="$state_dir/artifacts"
    local review_json_path=""   # #2364: retired; kept as the inner call's first argument
    local output_pr_result_json="$artifacts_dir/pr-output.json"
    # #2364: a caller reads this stage's result from here, never by its name.
    # shellcheck disable=SC2034  # read by the stage that called this one
    PR_OPEN_RESULT_FILE="$output_pr_result_json"

    # Read issue number from state file
    local issue_num
    issue_num="$(jq -r '.issue // "0"' "$state_file" 2>/dev/null || echo "0")"
    # Strip quotes if the value was stored as a string
    issue_num="${issue_num//\"/}"

    mkdir -p "$artifacts_dir"

    _pr_open_run_inner "$review_json_path" "$state_file" "$output_pr_result_json" "$issue_num"
}


# ─── _pr_open_run_inner ───────────────────────────────────────────────────────
# Inner logic, separated for testability.
# Args:
#   $1 = review_json_path
#   $2 = state_file
#   $3 = output_pr_result_json
#   $4 = issue_num
_pr_open_run_inner() {
    local review_json_path="$1"
    local state_file="$2"
    local output_pr_result_json="$3"
    local issue_num="$4"

    local artifacts_dir="."; [[ "$output_pr_result_json" == */* ]] && artifacts_dir="${output_pr_result_json%/*}"
    mkdir -p "$artifacts_dir"

    # Normalize to a strict JSON boolean literal: only "true" stays true; any
    # other value (unset, empty, or a bogus env-injected string that bypassed
    # the template validator) collapses to "false". Guarantees `--argjson draft`
    # and printf %s never receive non-boolean input.
    local _draft_bool="${_TPL_PR_DRAFT:-false}"
    [[ "$_draft_bool" == "true" ]] || _draft_bool="false"

    # ADR-067 §1: declared inputs reach this plugin through the engine's index
    # and nowhere else. lifecycle.sh exports ZBUILD_STAGE_INPUTS for every
    # dispatched stage — pr-delivery, which sources this plugin, included — so
    # the index names the caller's inputs (plan, test_results).
    # #2364: the work plan and the test run, found by what they are.
    local plan_json test_results_json
    plan_json="$(earlier_work_plan "${artifact_dir:-${artifacts_dir:-${art:-}}}" "${state_dir:-}" 2>/dev/null || true)"
    test_results_json="$(earlier_test_run "${artifact_dir:-${artifacts_dir:-${art:-}}}" "${state_dir:-}" 2>/dev/null || true)"

    # #1799 (ADR-068 fall-through): a run whose work did not settle still opens
    # its PR, as a draft, saying why at the top (lib/unsettled.sh). Line 1 of the
    # answer is the short reason; the rest is the description's warning block.
    local _unsettled _draft_reason="" _unsettled_block="" _forced_draft=false
    _unsettled="$(_pr_open_unsettled "$state_file")"
    if [[ -n "$_unsettled" ]]; then
        _draft_reason="${_unsettled%%$'\n'*}"
        _unsettled_block="${_unsettled#*$'\n'}"
        [[ "$_draft_bool" == "true" ]] || _forced_draft=true
        _draft_bool="true"
    fi

    # ── Safety check 1: refuse if on main or master ──────────────────────────
    local current_branch
    current_branch="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")"
    if [[ "$current_branch" == "main" || "$current_branch" == "master" ]]; then
        error "pr_open: refusing to open PR from branch '${current_branch}' — use a feature branch"
        stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "error" \
            "refused to open a PR from ${current_branch}" \
            "No PR was opened; a PR from the trunk into itself is never correct."
        emit_event "plugin.result" "verdict=error" "plugin=pr-delivery" \
            "reason=branch_is_main" "branch=${current_branch}"
        stage_result_write "$output_pr_result_json" broken "refusing to open PR from branch: $current_branch"
        return 1
    fi

    # ── Safety check 2/3: what the template requires must have passed ──────────
    # Fail-closed (ADR-054/#358): a PR opens only when the engine says the
    # stages this one requires passed (#2611: `requires:`, ZBUILD_STAGE_REQUIRES_MET;
    # the shipped templates require every stage before it, the review loop among them). A
    # template that requires nothing never opens one. The refusal is this
    # stage's judgement: outcome fail, rc 0.
    if [[ "${ZBUILD_STAGE_REQUIRES_MET:-}" != yes ]]; then
        error "pr_open: refusing to open PR — the template gives pr no requires:, or what it requires was not shown to pass (fail-closed per ADR-054)"
        stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "fail" \
            "what this stage requires was not shown to pass, so no PR was opened" \
            "No PR was opened. Fail-closed: a run the engine did not say passed what this stage requires is not approval."
        emit_event "plugin.result" "verdict=fail" "plugin=pr-delivery" \
            "reason=review_signal_missing"
        stage_result_write "$output_pr_result_json" fail "what this stage requires was not shown to pass, so no PR was opened"
        return 0
    fi

    # ── Determine target branch ───────────────────────────────────────────────
    # The run's branch, else the legacy zbuild/issue-N form.
    local target_branch=""
    # #2367: the engine names the run's branch.
    target_branch="${ZBUILD_RUN_BRANCH:-}"
    [[ -n "$target_branch" ]] || target_branch="$(jq -r '.branch // empty' "$state_file" 2>/dev/null || true)"
    [[ "$target_branch" == "null" ]] && target_branch=""
    if [[ -z "$target_branch" ]]; then
        target_branch="zbuild/issue-${issue_num}"
        emit_event "pr.delivery.branch_fallback_used" \
            "plugin=pr-delivery" "branch=${target_branch}" "reason=no_state_branch"
    fi
    # #2264: a detached HEAD is the run's newest work, not a reason to switch the
    # tree back to the branch ref — that ref can be behind it (#1844 run
    # 37066147994 checked out a ref three commits stale and lost the PR). Move
    # the branch to HEAD when that drops nothing; when the two diverged, refuse
    # rather than pick one and lose the other.
    if [[ "$current_branch" == "HEAD" ]]; then
        if zbuild_keep_head_on_branch "$PWD" "$target_branch"; then
            current_branch="$target_branch"
        elif [[ "$ZBUILD_HEAD_OUTCOME" == "diverged" ]]; then
            error "pr_open: HEAD and '${target_branch}' diverged — refusing to pick one and drop the other"
            stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "error" \
                "HEAD and the run branch diverged, so it is unclear which commits to ship" \
                "No PR was opened. Neither line of commits was moved or pushed."
            emit_event "plugin.result" "verdict=error" "plugin=pr-delivery" \
                "reason=head_diverged_from_branch" "branch=${target_branch}"
            stage_result_write "$output_pr_result_json" broken "HEAD and the run branch diverged: $target_branch"
            return 1
        else
            error "pr_open: could not check whether HEAD is on '${target_branch}' (git error) — refusing"
            stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "error" \
                "could not check whether HEAD is on the run branch" \
                "No PR was opened."
            emit_event "plugin.result" "verdict=error" "plugin=pr-delivery" \
                "reason=head_check_failed" "branch=${target_branch}"
            stage_result_write "$output_pr_result_json" broken \
                "could not check whether HEAD is on the run branch: $target_branch"
            return 1
        fi
    fi
    if [[ "$current_branch" != "$target_branch" ]]; then
        git checkout -b "$target_branch" 2>/dev/null || git checkout "$target_branch" 2>/dev/null || {
            error "pr_open: failed to create or switch to branch '${target_branch}'"
            stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "error" \
                "could not check out the branch to open a PR from" \
                "No PR was opened."
            emit_event "plugin.result" "verdict=error" "plugin=pr-delivery" \
                "reason=branch_checkout_failed" "branch=${target_branch}"
            stage_result_write "$output_pr_result_json" broken "failed to checkout branch: $target_branch"
            return 1
        }
    fi

    # ── #1265: 0-commit preflight (BEFORE push + gh pr create) ────────────────
    # If the branch has no commits ahead of the merge-base, there is nothing to
    # PR: pushing then `gh pr create` fails with "No commits between main and
    # branch" only AFTER a wasted push (the #1214 dogfood, ~38 min in). Halt
    # terminally here instead. Belt-and-suspenders for non-cycle paths + a clear
    # reason. Consistent with #1208: a legit empty_diff converge with 0 real
    # commits genuinely has nothing to ship, so halting is correct (not a regress).
    #
    # #1655: an EMPTY merge-base skips this preflight entirely — a deliberate
    # degrade, not an oversight. Without a baseline there is no honest ahead-count,
    # and refusing to open a PR on an unknown is worse than letting `gh pr create`
    # answer it. Since #1655 removed the HEAD~1 guess, empty is reachable (shallow
    # clone / unresolvable trunk) where it previously never was, so the guard
    # genuinely does not fire there.
    local _merge_base _ahead_count
    _merge_base="$(zbuild_resolve_merge_base 2>/dev/null || true)"
    if [[ -n "$_merge_base" ]]; then
        _ahead_count="$(git rev-list --count "${_merge_base}..HEAD" 2>/dev/null || echo -1)"
        if [[ "$_ahead_count" == "0" ]]; then
            # ADR-021 (#1581): local HEAD has nothing ahead of the merge-base.
            # Before refusing, check the REMOTE work branch — a prior run may have
            # committed + pushed the work while this run cold-started (e.g. intake
            # couldn't adopt the branch). If origin/<branch> carries commits, the
            # work IS shippable: zbuild_push_reconcile below no-ops when the remote
            # is strictly ahead (never clobbers), and the PR reuse/create still
            # opens/updates the PR against origin's tip. Only refuse when there is
            # genuinely nothing to ship anywhere (local AND remote both empty).
            local _remote_ahead="-1"
            if git rev-parse --verify --quiet "refs/remotes/origin/${target_branch}" >/dev/null 2>&1; then
                _remote_ahead="$(git rev-list --count "${_merge_base}..refs/remotes/origin/${target_branch}" 2>/dev/null || echo -1)"
            fi
            if [[ "$_remote_ahead" =~ ^[0-9]+$ && "$_remote_ahead" -gt 0 ]]; then
                warn "pr_open: local HEAD has no new commits, but origin/${target_branch} carries ${_remote_ahead} commit(s) — the work is already on origin; opening/updating the PR against it (not re-shipping, not overwriting)."
                emit_event "pr.delivery.preflight_remote_has_work" "plugin=pr-delivery" \
                    "branch=${target_branch}" "remote_ahead=${_remote_ahead}"
                # fall through to push (no-op on strictly-ahead remote) + PR reuse
            else
                error "pr_open: refusing to open PR — no commits between merge-base and '${current_branch}', and origin/${target_branch} has no prior work either (nothing to ship anywhere)"
                stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "error" \
                    "there are no committed changes to open a PR for" \
                    "No PR was opened. The change has no commit."
                emit_event "plugin.result" "verdict=error" "plugin=pr-delivery" \
                    "reason=no_committed_changes" "branch=${current_branch}"
                stage_result_write "$output_pr_result_json" broken "no committed changes on branch or origin"
                return 1
            fi
        fi
    fi

    # ── Push branch so gh pr create can find it ───────────────────────────────
    # zbuild_push_reconcile tolerates an already-pushed / diverged remote branch
    # (push / fast-forward / safe force-with-lease) and surfaces git's real
    # stderr in ZBUILD_PUSH_RECONCILE_ERR (Issue PR). It never force-pushes the
    # default branch — that plus the main/master refusal above is defense-in-depth.
    if ! zbuild_push_reconcile "$target_branch"; then
        error "pr_open: push reconcile failed for '${target_branch}': ${ZBUILD_PUSH_RECONCILE_ERR}"
        stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "error" \
            "could not push the branch to the remote" \
            "No PR was opened."
        emit_event "plugin.result" "verdict=error" "plugin=pr-delivery" \
            "reason=branch_push_failed" "branch=${target_branch}"
        # disposition-ok: GitHub (git push) is not responding
        stage_result_write "$output_pr_result_json" unavailable \
            "failed to push branch: $target_branch: $ZBUILD_PUSH_RECONCILE_ERR"
        return 1
    fi

    # ── Open draft PR via gh ──────────────────────────────────────────────────
    local pr_title
    if [[ -n "$issue_num" && "$issue_num" != "0" ]]; then
        pr_title="zbuild: automated PR for issue #${issue_num}"
    else
        pr_title="zbuild: automated draft PR"
    fi

    # #2368: the body says what the PR is for — the issue, the goal and work
    # items, the files changed since the default branch, the test result.
    local test_verdict="" files_changed=""
    if [[ -n "$test_results_json" && -f "$test_results_json" ]]; then
        test_verdict="$(jq -r '.outcome // ""' "$test_results_json" 2>/dev/null || true)"
    fi
    [[ -n "$_merge_base" ]] && files_changed="$(git diff --name-only "$_merge_base" HEAD 2>/dev/null || true)"

    # #2433: the review findings that did not send the change back.
    local _review_lines="" _lens_f
    local -a _lens_files=()
    while IFS= read -r _lens_f; do [[ -n "$_lens_f" ]] && _lens_files+=("$_lens_f"); done \
        < <(earlier_review_findings "${artifact_dir:-${artifacts_dir:-${art:-}}}" "${state_dir:-}" 2>/dev/null)
    [[ ${#_lens_files[@]} -gt 0 ]] && _review_lines="$(_pr_open_review_findings "${_lens_files[@]}")"
    local pr_body _questions; _questions="$(_pr_open_questions)"
    pr_body="$(_pr_open_compose_body "$issue_num" "$plan_json" "$test_verdict" "$files_changed" \
        "$_unsettled_block" "$_forced_draft" "$_review_lines" "$_questions")"

    local -a _gh_args=()
    [[ "${_draft_bool}" == "true" ]] && _gh_args+=("--draft")
    # #2264: name the branch; gh infers it from an upstream a re-run's push may
    # not have set.
    _gh_args+=(--head "$target_branch" --title "$pr_title" --body "$pr_body")

    # ── Check for existing open PR on this branch ────────────────────────────────
    local existing_pr_number
    existing_pr_number="$(_pr_open_existing_number "$target_branch")"

    local gh_output pr_url pr_number _draft_note=""
    if [[ -n "$existing_pr_number" ]]; then
        # PR already exists: update it instead of creating. #1799: first bring
        # its draft state in line with this run (it reads the OLD description).
        _draft_note="$(_pr_open_sync_draft "$existing_pr_number" "$_draft_bool")"
        if ! gh_output="$(gh pr edit "$existing_pr_number" --title "$pr_title" --body "$pr_body" 2>&1)"; then
            error "pr_open: gh pr edit failed: $gh_output"
            stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "error" \
                "could not update the existing PR" \
                "The PR exists but its body or title is not current."
            emit_event "plugin.result" "verdict=error" "plugin=pr-delivery" \
                "reason=gh_pr_edit_failed"
            # disposition-ok: GitHub (gh pr edit) is not responding
            stage_result_write "$output_pr_result_json" unavailable "${gh_output:-the GitHub call failed}"
            return 1
        fi
        # Get PR URL from existing PR
        pr_url="$(gh pr view "$existing_pr_number" --json url --jq .url 2>/dev/null || echo "")"
        pr_number="$existing_pr_number"
    else
        # No existing PR: create a new one
        if ! gh_output="$(gh pr create "${_gh_args[@]}" 2>&1)"; then
            # Check if the failure was due to a race condition (PR created after list)
            if grep -qi "pull request already exists" <<< "$gh_output"; then
                # Retry detection in case PR was created between list and create
                existing_pr_number="$(_pr_open_existing_number "$target_branch")"
                if [[ -n "$existing_pr_number" ]]; then
                    # Re-update the PR and treat as updated (#1799: draft state too)
                    _draft_note="$(_pr_open_sync_draft "$existing_pr_number" "$_draft_bool")"
                    if ! gh_output="$(gh pr edit "$existing_pr_number" --title "$pr_title" --body "$pr_body" 2>&1)"; then
                        error "pr_open: gh pr edit (race recovery) failed: $gh_output"
                        stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "error" \
                            "could not update the existing PR" \
                            "The PR exists but its body or title is not current."
                        emit_event "plugin.result" "verdict=error" "plugin=pr-delivery" \
                            "reason=gh_pr_edit_failed"
                        # disposition-ok: GitHub (gh pr edit) is not responding
                        stage_result_write "$output_pr_result_json" unavailable "${gh_output:-the GitHub call failed}"
                        return 1
                    fi
                    pr_url="$(gh pr view "$existing_pr_number" --json url --jq .url 2>/dev/null || echo "")"
                    pr_number="$existing_pr_number"
                else
                    error "pr_open: gh pr create failed and race recovery found no PR: $gh_output"
                    stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "error" \
                        "could not create the PR" \
                        "No PR was opened."
                    emit_event "plugin.result" "verdict=error" "plugin=pr-delivery" \
                        "reason=gh_pr_create_failed"
                    # disposition-ok: GitHub (gh pr create) is not responding
                    stage_result_write "$output_pr_result_json" unavailable "${gh_output:-the GitHub call failed}"
                    return 1
                fi
            else
                error "pr_open: gh pr create failed: $gh_output"
                stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "error" \
                    "could not create the PR" \
                    "No PR was opened."
                emit_event "plugin.result" "verdict=error" "plugin=pr-delivery" \
                    "reason=gh_pr_create_failed"
                # disposition-ok: GitHub (gh pr create) is not responding
                stage_result_write "$output_pr_result_json" unavailable "${gh_output:-the GitHub call failed}"
                return 1
            fi
        else
            # New PR created successfully
            pr_url="$(printf '%s' "$gh_output" | grep -Eo 'https://github\.com/[^[:space:]]+' | tail -1 || echo "")"
            if [[ -z "$pr_url" ]]; then
                # gh sometimes outputs the URL as the entire stdout line
                pr_url="$(printf '%s' "$gh_output" | tail -1 | tr -d '[:space:]')"
            fi
            pr_number="$(printf '%s' "$pr_url" | grep -Eo '[0-9]+$' || echo "0")"
        fi
    fi

    # ── Determine PR status (opened vs updated) ───────────────────────────────
    local pr_status
    if [[ -n "$existing_pr_number" ]]; then
        pr_status="updated"
    else
        pr_status="opened"
    fi
    # What the run left for a person, once: when the PR is opened (audit C1).
    _PR_OPEN_COMMENTS_REFUSED=""
    [[ "$pr_status" == opened ]] && _pr_open_person_comment "$pr_url" "$issue_num" "$_review_lines" "$_questions"

    # ── Write pr-output.json ──────────────────────────────────────────────────
    # Write canonical pr-url.txt (ADR-027 artifact) and richer pr-output.json.
    # #507: pr-url.txt is the manifest-declared primary output — written via
    # atomic_write to satisfy the primary-output atomicity guard test.
    zb_pr_url_write "$pr_url" "$artifacts_dir/pr-url.txt" || true

    stage_result_write "$output_pr_result_json" pass "PR $pr_status" \
        "$(jq -nc \
            --arg status "$pr_status" \
            --arg pr_url "$pr_url" \
            --argjson pr_number "$([[ "${pr_number:-}" =~ ^[0-9]+$ ]] && printf '%s' "$pr_number" || printf '0')" \
            --argjson draft "${_draft_bool}" \
            --arg branch "$target_branch" \
            --argjson issue "${issue_num:-0}" \
            --arg draft_reason "$_draft_reason" \
            --arg refused "$_PR_OPEN_COMMENTS_REFUSED" \
            '{"status":$status,"pr_url":$pr_url,"pr_number":$pr_number,"draft":$draft,"branch":$branch,"issue":$issue}
             + (if $draft_reason != "" then {draft_reason:$draft_reason} else {} end)
             + (if $refused != "" then {comments_refused:$refused} else {} end)')"

    stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "pass" \
        "opened PR ${pr_number}${_draft_reason:+ as a draft: the run did not settle}" \
        "$(printf -- '- pr: %s' "${pr_url}")${_draft_reason:+$'\n'"- draft because: ${_draft_reason}"}${_draft_note:+$'\n'"- note: ${_draft_note}"}${_PR_OPEN_COMMENTS_REFUSED:+$'\n'"- the comment for a person was refused on: ${_PR_OPEN_COMMENTS_REFUSED}"}"
    emit_event "plugin.result" "plugin=pr-delivery" \
        "stage=pr" "pr_url=${pr_url}" "pr_number=${pr_number}" "action=${pr_status}" \
        "draft=${_draft_bool}" ${_draft_reason:+"draft_reason=${_draft_reason}"}
    return 0
}

# ─── pr_open_cleanup ─────────────────────────────────────────────────────────
