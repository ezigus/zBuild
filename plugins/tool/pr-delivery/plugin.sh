#!/usr/bin/env bash
# ╔═══════════════════════════════════════════════════════════════════════════╗
# ║  plugins/tool/pr-delivery — delivers the change as a pull request         ║
# ╚═══════════════════════════════════════════════════════════════════════════╝
#
# Stage: pr. No model call. Writes pr-output.json and pr-url.txt.
# Merges (lib/merge.sh) when the merge policy and the engine allow, else opens
# the pull request (lib/open.sh). No cleanup hook: it holds nothing open.
#
# legacy-citation: pipeline-stages-delivery.sh:81 (stage_pr)

[[ -n "${_ZBUILD_PR_LOADED:-}" ]] && return 0
_ZBUILD_PR_LOADED=1

# shellcheck source=../../../scripts/lib/plugin-bootstrap.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../scripts/lib/plugin-bootstrap.sh"
zbuild_plugin_bootstrap "${BASH_SOURCE[0]}"
# shellcheck source=../../../scripts/lib/stage-summary.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../scripts/lib/stage-summary.sh"
# The pull request address's standard form (ADR-077, 2026-12-07).
# shellcheck source=../../../scripts/lib/pr-url.sh
source "${BASH_SOURCE[0]%/*}/../../../scripts/lib/pr-url.sh"
# shellcheck source=../../../scripts/lib/stage-signal.sh
source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/../../../scripts/lib/stage-signal.sh"
_PR_ROOT="$_ZBUILD_PLUGIN_ROOT"
# shellcheck source=../../../core/event-bus/event-bus.sh
source "$_PR_ROOT/core/event-bus/event-bus.sh"
# #2366 (ADR-054 §5): the one writer of a contract-3 result.
# shellcheck source=../../../scripts/lib/stage-result.sh
source "$_PR_ROOT/scripts/lib/stage-result.sh"

# ─── result helpers ──────────────────────────────────────────────────────────
_PR_DELIVERY_ARTIFACTS_DIR=""

# _pr_delivery_write_result <artifacts_dir> <outcome> <reason> [pr_url] [handoff] [mode]
# Contract 3 (#2366, ADR-054 §5): one outcome; branch, PR URL, draft and how it
# was delivered (mode: merge or pr_fallback) ride under data.
_pr_delivery_write_result() {
    local _out_dir="$1" _outcome="$2" _reason="${3:-}" _pr_url="${4:-}" _handoff="${5:-}" _mode="${6:-}"
    local _draft="${_TPL_PR_DRAFT:-false}"
    [[ "$_draft" == "true" ]] || _draft="false"
    [[ -z "$_out_dir" ]] && return 1
    stage_result_write "${_out_dir}/pr-output.json" "$_outcome" "$_reason" \
        "$(jq -nc --arg pr_url "$_pr_url" --argjson draft "$_draft" \
            --arg branch "${ZBUILD_BRANCH:-unknown}" --arg handoff "$_handoff" --arg mode "$_mode" \
            '{branch:$branch, pr_url:$pr_url, draft:$draft} + (if $handoff != "" then {handoff:$handoff} else {} end)
             + (if $mode != "" then {mode:$mode} else {} end)')"
}

# _pr_delivery_merged <artifacts_dir> <policy> — the merge code returned 0: say
# what it did, from its own result. A run that did not pass opened a PR instead
# of merging (mode pr_fallback); never call that merged.
_pr_delivery_merged() {
    local ad="$1" policy="$2" mode="" url="" why="" mf="${MERGE_RESULT_FILE:-}"
    [[ -s "$mf" ]] && IFS=$'\x1f' read -r mode url why < <(jq -r '[.data.mode // "", .data.pr_url // "", .reason // ""] | map(tostring | gsub("[\u001f\r\n]"; " ")) | join("\u001f")' "$mf" 2>/dev/null) || true
    [[ -n "$url" || ! -s "$ad/pr-url.txt" ]] || IFS= read -r url < "$ad/pr-url.txt" || true
    if [[ "$mode" == pr_fallback ]]; then
        _pr_delivery_write_result "$ad" pass "opened a pull request instead of merging: ${why:-the run did not pass}" "$url" "" pr_fallback
        emit_event "pr.delivery.opened" "plugin=pr-delivery" "via=pr_fallback"
        stage_summary_write "$ad/pr-delivery-summary.md" "pr-delivery" "pass" \
            "opened a pull request instead of merging (policy: $policy): ${why:-the run did not pass}" \
            "- pr: ${url:-none}"
        return 0
    fi
    if [[ "$mode" == merge ]]; then
        _pr_delivery_write_result "$ad" pass "merged" "$url" "" merge
        emit_event "pr.delivery.opened" "plugin=pr-delivery" "via=merge"
        stage_summary_write "$ad/pr-delivery-summary.md" "pr-delivery" "pass" \
            "merged the change (policy: $policy)" "- pr: ${url:-none}"
        return 0
    fi
    # ADR-069 §9: what the merge code did is unknown, so it is never called merged.
    _pr_delivery_write_result "$ad" unavailable "the merge code's result could not be read; what it delivered is unknown" "$url"
    stage_summary_write "$ad/pr-delivery-summary.md" "pr-delivery" "unavailable" \
        "the merge code's result could not be read (policy: $policy); what it delivered is unknown" \
        "- pr: ${url:-none}"
    return 1
}

# _pr_delivery_delegate_ending <result.json> — how a delegate (merge, pr-open)
# that returned non-zero ended: its outcome. A refusal (fail) stays fail
# (ADR-069 §9); a pass or an unreadable word is `unavailable`.
_pr_delivery_delegate_ending() {
    local w=""
    [[ -f "${1:-}" ]] && w="$(jq -r '.outcome // empty' "$1" 2>/dev/null || true)"
    if outcome_is_valid "$w" && [[ "$w" != pass ]]; then
        printf '%s' "$w"
    else
        printf 'unavailable'
    fi
}

# _pr_delivery_merge_failed <artifacts_dir> <rc> — the merge code returned
# non-zero: say what it did, from its own result (#2582, ADR-064). It may have
# opened the PR before the merge was refused; then pr keeps the link and says so.
_pr_delivery_merge_failed() {
    local ad="$1" rc="$2" disp url="" why="" mode="" mf="${MERGE_RESULT_FILE:-}"
    disp="$(_pr_delivery_delegate_ending "$mf")"
    if [[ -s "$mf" ]]; then
        # A unit separator, not a tab: tabs run together, so an empty link would take the reason.
        IFS=$'\x1f' read -r mode url why < <(jq -r '[.data.mode // "", .data.pr_url // "", .reason // ""] | map(tostring | gsub("[\u001f\r\n]"; " ")) | join("\u001f")' "$mf" 2>/dev/null) || true
    fi
    if [[ -n "$url" ]]; then
        # Refused is the setup's answer (misconfigured); anything else did not finish.
        local how="did not finish"; [[ "$disp" == misconfigured ]] && how="refused"
        zb_pr_url_write "$url" "$ad/pr-url.txt" || true
        _pr_delivery_write_result "$ad" "$disp" "PR opened $url; merge $how: ${why:-no reason given}" "$url" "" "$mode"
        stage_summary_write "$ad/pr-delivery-summary.md" "pr-delivery" "fail" \
            "opened PR $url; the merge $how: ${why:-no reason given}" \
            "$(printf -- '- pr: %s\n- merge: %s (%s)' "$url" "$how" "${why:-no reason given}")"
        return 0
    fi
    _pr_delivery_write_result "$ad" "$disp" "the merge did not complete: ${why:-no reason given}" "" "" "$mode"
    stage_summary_write "$ad/pr-delivery-summary.md" "pr-delivery" "fail" \
        "the merge did not complete (rc=$rc): ${why:-no reason given}" \
        "No PR was delivered."
}

# _pr_delivery_head_moved <artifacts_dir> <pr_url> — #2652 (ADR-057): in a
# delivery run that opened a PR, rc 0 (and a fail result) when its head is not
# the commit the run tested, or cannot be read. The merge route needs no such
# check: GitHub checks its named commit when it turns auto-merge on.
_PR_DELIVERY_TESTED=""
_pr_delivery_head_moved() {
    [[ -n "${ZBUILD_PR_DELIVER:-}" && -n "$_PR_DELIVERY_TESTED" ]] || return 1
    local h="" why=""
    if [[ -z "$2" ]] || ! h="$(gh pr view "$2" --json headRefOid -q .headRefOid 2>/dev/null)" || [[ -z "$h" ]]; then
        why="could not read the PR's head, so cannot tell it is the commit the run tested (${_PR_DELIVERY_TESTED})"
    elif [[ "$h" == "$_PR_DELIVERY_TESTED" ]]; then
        return 1
    else
        why="the PR's head (${h}) is not the commit the run tested (${_PR_DELIVERY_TESTED}): origin moved during delivery"
    fi
    _pr_delivery_write_result "$1" fail "$why" "$2"
    stage_summary_write "$1/pr-delivery-summary.md" "pr-delivery" "fail" \
        "the PR may be open on a commit the run did not test" "Check the PR's head before merging; close it, or rerun the issue so its tests run on what origin holds."
    return 0
}

_pr_delivery_on_signal() {
    local _disp="${1:-interrupted}" _reason="${2:-signal_interrupt}"
    _pr_delivery_write_result "$_PR_DELIVERY_ARTIFACTS_DIR" "$_disp" "$_reason"
    exit 1
}

# ─── run ────────────────────────────────────────────────────────────────────
pr_stage_run() {
    local state_file="${2:-}"
    if [[ -z "$state_file" ]]; then
        error "pr_stage_run: state_file argument required"
        _PR_DELIVERY_ARTIFACTS_DIR="${ZBUILD_ARTIFACT_DIR:-}"
        _pr_delivery_write_result "$_PR_DELIVERY_ARTIFACTS_DIR" misconfigured "missing_state_file"
        stage_summary_write "${ZBUILD_ARTIFACT_DIR:+$ZBUILD_ARTIFACT_DIR/pr-delivery-summary.md}" \
            "pr-delivery" "error" \
            "the engine dispatched this stage with no state file, so it could not run" \
            "No work was attempted. This is an engine contract violation, not a fault in the change."
        return 1
    fi
    # Thread the real state_file through — pr-open reads .issue from it, and the
    # runner passes it as $2, NOT via ZBUILD_STATE_FILE (which is unset here).
    _pr_stage_run_inner "$state_file"
}

# ADR-027 Pattern 1 (one-shot): verdict guard → dry-run/pr-open → done.
_pr_stage_run_inner() {
    local state_file="$1"
    local state_dir; state_dir="$(dirname "$state_file")"
    local artifacts_dir="$state_dir/artifacts"
    mkdir -p "$artifacts_dir"
    _PR_DELIVERY_ARTIFACTS_DIR="$artifacts_dir"
    local pr_url_out="$artifacts_dir/pr-url.txt"
    local pr_result_out="$artifacts_dir/pr-output.json"

    local _policy="${_TPL_MERGE_POLICY:-auto_unless_flagged}"

    # #2368: the engine says whether every loop that ran passed; anything but
    # "yes" is not a pass.
    local _gate_verdict_early=""
    [[ "${ZBUILD_RUN_LOOPS_PASSED:-}" == "yes" ]] && _gate_verdict_early="pass"

    # ADR-069 §8 (#1844): the review is advisory and never blocks delivery. A
    # report that needs attention keeps auto_unless_flagged from MERGING (below);
    # the change is still delivered as a PR by pr-open.

    # Signal guard over everything that can write a result, the dry run included
    # (#2225 §2, ADR-021 §4).
    stage_signal_begin _pr_delivery_on_signal

    # Dry-run mode: write sentinel artifacts without calling gh
    if [[ "${ZBUILD_DRY_RUN:-0}" == "1" ]]; then
        zb_pr_url_write 'https://github.com/mock/repo/pull/0' "$pr_url_out" || true
        stage_signal_end
        _pr_delivery_write_result "$artifacts_dir" pass "dry run: no PR opened, gh not called"
        emit_event "pr.delivery.dry_run" "plugin=pr-delivery"
        stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "skip" \
            "dry run — no PR was opened and gh was not called" \
            "Nothing was delivered. This verdict asserts nothing about a real PR."
        return 0
    fi

    # #2652 (ADR-057): in CI a job of its own delivers, with a token minted for
    # it — the run's token starts no checks, and one minted before the run has
    # expired by its end. The run records what it would do; that job does it.
    # Merge only what the merge code would merge here: every loop passed (its own
    # gate), and under auto_unless_flagged the stages pr requires passed too.
    local _route=open
    if [[ "$_gate_verdict_early" == pass && ( "$_policy" == auto || ( "$_policy" == auto_unless_flagged \
          && "${ZBUILD_STAGE_REQUIRES_MET:-}" == yes ) ) ]]; then _route=merge; fi
    if [[ -n "${ZBUILD_PR_DELIVER:-}" ]]; then
        # The run's hand-off, passed by its job (never read back from saved state,
        # which an earlier run's hand-off can still be).
        _route="$ZBUILD_PR_DELIVER"
        if [[ "$_route" != merge && "$_route" != open ]]; then
            stage_signal_end
            _pr_delivery_write_result "$artifacts_dir" fail \
                "no hand-off to carry out: ZBUILD_PR_DELIVER is '${_route}', not merge or open, so nothing was pushed"
            stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "fail" \
                "the delivery run was given no hand-off it knows, so it delivered nothing" \
                "No PR was opened. The run's hand-off is merge or open."
            return 1
        fi
        # Origin's branch ahead of the commit the run tested: delivering it would
        # open (and maybe merge) commits no loop of the run passed.
        # A tip this clone has not seen is fetched first; any answer but "not
        # ahead" (rc 1) — ahead, or one git cannot give — refuses.
        local _dg="${ZBUILD_REPO_ROOT:-.}" _db="${ZBUILD_RUN_BRANCH:-${ZBUILD_BRANCH:-}}" _dl="" _dr="" _drc=0 _dahead=no _dls=""
        _dl="$(git -C "$_dg" rev-parse -q --verify "refs/heads/${_db}" 2>/dev/null || true)"
        _PR_DELIVERY_TESTED="$_dl"
        # No tested commit here, or a failed answer from origin: a refusal. An
        # empty answer is no such branch on origin. ls-remote matches by the end
        # of a ref's name, so only the branch's own ref is origin's tip.
        local _dsha _dref
        if [[ -z "$_dl" ]]; then
            _dahead=absent
        elif ! _dls="$(git -C "$_dg" ls-remote origin "refs/heads/${_db}" 2>/dev/null)"; then
            _dahead=unknown
        else
            while read -r _dsha _dref; do
                [[ "$_dref" == "refs/heads/${_db}" ]] && _dr="$_dsha"
            done <<< "$_dls"
        fi
        if [[ "$_dahead" == no && -n "$_dl" && -n "$_dr" && "$_dr" != "$_dl" ]]; then
            git -C "$_dg" cat-file -e "${_dr}^{commit}" 2>/dev/null \
                || git -C "$_dg" fetch -q origin "refs/heads/${_db}" >/dev/null 2>&1 || true
            git -C "$_dg" merge-base --is-ancestor "$_dl" "$_dr" 2>/dev/null || _drc=$?
            [[ "$_drc" == 1 ]] || { [[ "$_drc" == 0 ]] && _dahead=yes || _dahead=unknown; }
        fi
        if [[ "$_dahead" != no ]]; then
            local _dwhy="origin's ${_db} is ahead of the commit the run tested: its newer commits were not tested"
            local _dsum="origin's work branch holds commits the run did not test, so nothing was delivered"
            local _dfix="No PR was opened. Rerun the issue so its tests run on what origin holds."
            if [[ "$_dahead" == unknown ]]; then
                _dwhy="could not tell whether origin's ${_db} is ahead of the commit the run tested"
                _dsum="the delivery run could not read origin's ${_db}, so nothing was delivered"
                _dfix="No PR was opened. Check origin can be reached, then rerun the issue."
            fi
            if [[ "$_dahead" == absent ]]; then
                _dwhy="the branch to deliver ('${_db}') is not here, so there is no tested commit"
                _dsum="the delivery run has no branch to deliver, so nothing was delivered"
                _dfix="No PR was opened. Check the branch the deliver job fetched against the one the run names."
            fi
            stage_signal_end
            _pr_delivery_write_result "$artifacts_dir" fail "${_dwhy}, so nothing was delivered"
            stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "fail" "$_dsum" "$_dfix"
            return 1
        fi
        # The run decided; this run's own policy and loops (it has none) do not.
        if [[ "$_route" == merge ]]; then _policy=auto; else _policy=manual; fi
    elif [[ "${ZBUILD_PR_HANDOFF:-}" == 1 ]]; then
        # Fail-closed as pr-open is (ADR-054, ADR-021 §2): no hand-off unless the
        # stages pr requires passed.
        if [[ "${ZBUILD_STAGE_REQUIRES_MET:-}" != yes ]]; then
            error "pr-delivery: no hand-off — the template gives pr no requires:, or what it requires was not shown to pass (fail-closed per ADR-054)"
            stage_signal_end
            _pr_delivery_write_result "$artifacts_dir" fail \
                "no hand-off: what this stage requires did not pass, so there is nothing to deliver"
            stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "fail" \
                "handed nothing off: what this stage requires did not pass" "No PR will be opened."
            return 1
        fi
        local _will="open the PR"; [[ "$_route" == merge ]] && _will="open the PR and merge it when its checks pass"
        # No PR is open yet: no address is written (pr-url.txt@1 holds only one).
        zb_pr_url_write "" "$pr_url_out" || true
        stage_signal_end
        _pr_delivery_write_result "$artifacts_dir" pass "handed off to the delivery job, which will $_will" "" "$_route"
        emit_event "pr.delivery.handed_off" "plugin=pr-delivery" "route=$_route"
        stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "pass" \
            "handed delivery off to the delivery job, which will $_will" \
            "Nothing was pushed and no PR was opened here."
        return 0
    fi

    # Auto-merge path (ADR-069 §9 / I9-B #1050)
    if [[ "$_policy" == "auto" ]]; then
        local merge_plugin="$_PR_ROOT/plugins/tool/pr-delivery/lib/merge.sh"
        if [[ -f "$merge_plugin" ]]; then
            # shellcheck source=lib/merge.sh
            source "$_PR_ROOT/plugins/tool/pr-delivery/lib/merge.sh"
            if type merge_run >/dev/null 2>&1; then
                local _rc=0
                merge_run "pr" "$state_file" || _rc=$?
                if [[ $_rc -ne 0 ]]; then
                    stage_signal_end
                    _pr_delivery_merge_failed "$artifacts_dir" "$_rc"
                    return 1
                fi
                stage_signal_end
                _pr_delivery_merged "$artifacts_dir" auto
                return $?
            fi
        fi
    # Auto-unless-flagged path (ADR-069 §9 / I9-C #1051)
    elif [[ "$_policy" == "auto_unless_flagged" ]]; then
        # #2611: a lens that did not pass leaves its loop unpassed, so the loops'
        # word already says it; the stages pr requires must also have passed
        # (ZBUILD_STAGE_REQUIRES_MET). Anything else is not a clean review.
        if [[ "$_gate_verdict_early" == "pass" && "${ZBUILD_STAGE_REQUIRES_MET:-}" == "yes" ]]; then
            local merge_plugin="$_PR_ROOT/plugins/tool/pr-delivery/lib/merge.sh"
            if [[ -f "$merge_plugin" ]]; then
                # shellcheck source=lib/merge.sh
                source "$_PR_ROOT/plugins/tool/pr-delivery/lib/merge.sh"
                if type merge_run >/dev/null 2>&1; then
                    local _rc=0
                    merge_run "pr" "$state_file" || _rc=$?
                    if [[ $_rc -ne 0 ]]; then
                        stage_signal_end
                        _pr_delivery_merge_failed "$artifacts_dir" "$_rc"
                        return 1
                    fi
                    stage_signal_end
                    _pr_delivery_merged "$artifacts_dir" auto_unless_flagged
                    return $?
                fi
            fi
        fi
        # Conditions not met — fall through to pr_open_run (ADR-054/#358 fail-closed)
    fi

    # Invoke pr-open tool plugin via the plugin registry
    local pr_open_plugin="$_PR_ROOT/plugins/tool/pr-delivery/lib/open.sh"
    if [[ -f "$pr_open_plugin" ]]; then
        # shellcheck source=lib/open.sh
        source "$_PR_ROOT/plugins/tool/pr-delivery/lib/open.sh"
        if type pr_open_run >/dev/null 2>&1; then
            local _rc=0
            # An earlier try's output is never read back as this try's.
            [[ -e "$pr_result_out" ]] && : > "$pr_result_out"
            pr_open_run "pr" "$state_file" || _rc=$?
            if [[ $_rc -ne 0 ]]; then
                local _po_disp
                _po_disp="$(_pr_delivery_delegate_ending "$pr_result_out")"
                stage_signal_end
                # The open code's own reason is kept: it says why (a push, a refusal, gh).
                local _po_why=""
                [[ -s "$pr_result_out" ]] && _po_why="$(jq -r '.reason // empty' "$pr_result_out" 2>/dev/null || true)"
                _pr_delivery_write_result "$artifacts_dir" "$_po_disp" "the pull request was not opened: ${_po_why:-the open code did not complete (rc=$_rc)}"
                stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "$_po_disp" \
                    "the pull request was not opened: ${_po_why:-the open code did not complete (rc=$_rc)}" \
                    "No PR was delivered."
                return 1
            fi
            # #2250: pr-open REFUSES with rc=0 and outcome fail (no review signal
            # — ADR-054 fail-closed). Its outcome says what happened.
            local _po_verdict="" _po_reason=""
            if [[ -s "$pr_result_out" ]]; then
                _po_verdict="$(jq -r '.outcome // empty' "$pr_result_out" 2>/dev/null || true)"
                _po_reason="$(jq -r '.reason // empty' "$pr_result_out" 2>/dev/null || true)"
            fi
            if [[ "$_po_verdict" == "fail" ]]; then
                stage_signal_end
                _pr_delivery_write_result "$artifacts_dir" fail \
                    "pr-open refused to open a PR: ${_po_reason:-no reason given}"
                emit_event "pr.delivery.blocked" "plugin=pr-delivery" "detail=${_po_reason:-blocked}"
                stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "fail" \
                    "pr-open refused to open a PR: ${_po_reason:-blocked}" \
                    "No PR was opened."
                emit_event "plugin.result" "verdict=fail" "plugin=pr-delivery" \
                    "reason=pr_open_blocked" "detail=${_po_reason:-blocked}"
                return 1
            fi
            local _po_url=""
            [[ -f "$pr_url_out" ]] && _po_url="$(head -1 "$pr_url_out" 2>/dev/null || true)"
            stage_signal_end
            _pr_delivery_head_moved "$artifacts_dir" "$_po_url" && return 1
            _pr_delivery_write_result "$artifacts_dir" pass "PR opened by pr-open: ${_po_url:-url not reported}" "$_po_url" "" pr
            emit_event "pr.delivery.opened" "plugin=pr-delivery" "via=pr-open"
            stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "pass" \
                "delivered the change: opened the pull request" "- pr: ${_po_url:-none}"
            return 0
        fi
    fi

    # Fallback: direct gh pr create
    local branch="${ZBUILD_BRANCH:-$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo 'unknown')}"
    local title="${ZBUILD_ISSUE_TITLE:-"[#${ZBUILD_ISSUE:-0}] Automated PR"}"
    local _fb_draft="${_TPL_PR_DRAFT:-false}"
    [[ "$_fb_draft" == "true" ]] || _fb_draft="false"
    local -a _fb_gh_args=()
    [[ "${_fb_draft}" == "true" ]] && _fb_gh_args+=("--draft")
    _fb_gh_args+=(--title "$title" --body "")
    local pr_url _fb_err="$artifacts_dir/.gh-pr-create.err"
    if pr_url="$(gh pr create "${_fb_gh_args[@]}" 2>"$_fb_err")"; then
        rm -f "$_fb_err"
        zb_pr_url_write "$pr_url" "$pr_url_out" || true
        stage_signal_end
        _pr_delivery_write_result "$artifacts_dir" pass "PR opened directly with gh: $pr_url" "$pr_url" "" pr
        emit_event "pr.delivery.opened" "plugin=pr-delivery" "via=gh"
        stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "pass" \
            "opened a PR directly via gh (fallback path)" \
            "$(printf -- '- pr: %s\n- branch: %s' "$pr_url" "$branch")"
        return 0
    else
        stage_signal_end
        # gh's own words, so the failure says what went wrong (review on #2285).
        local _fb_detail; _fb_detail="$(tr '\n' ' ' 2>/dev/null < "$_fb_err" || true)"; rm -f "$_fb_err"
        # disposition-ok: GitHub (gh pr create) is not responding
        _pr_delivery_write_result "$artifacts_dir" unavailable "gh pr create failed: ${_fb_detail:-no error output}"
        stage_summary_write "$artifacts_dir/pr-delivery-summary.md" "pr-delivery" "fail" \
            "could not open a PR for branch $branch" \
            "No PR was delivered. The direct gh fallback failed."
        return 1
    fi
}

# ─── cleanup ────────────────────────────────────────────────────────────────
