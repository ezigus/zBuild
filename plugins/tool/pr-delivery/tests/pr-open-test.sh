#!/usr/bin/env bash
# Tests: plugins/tool/pr-delivery/lib/open.sh — PR opening, safety guards (issue #344)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"

# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "plugin: pr-open (draft PR, safety guards — issue #344)"

setup_test_env "plugin-pr-open"
# A review group ran (#2368: the engine's word pr-open requires).
export ZBUILD_STAGE_REQUIRES_MET=yes

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"

# ─── State and artifact setup ─────────────────────────────────────────────────
STATE_DIR="$TEST_TEMP_DIR/state"
ARTIFACTS_DIR="$STATE_DIR/artifacts"
STATE_FILE="$STATE_DIR/pipeline-state.json"
REVIEW_JSON="$ARTIFACTS_DIR/review.json"
PR_RESULT_JSON="$ARTIFACTS_DIR/pr-output.json"

mkdir -p "$ARTIFACTS_DIR"
# The engine's index (lifecycle.sh exports ZBUILD_STAGE_INPUTS for every
# dispatched stage): pr-open reads its declared inputs from it and nowhere else.
zb_test_stage_index "$STATE_DIR/stage-inputs.json" "$ARTIFACTS_DIR"
export ZBUILD_STAGE_INPUTS="$STATE_DIR/stage-inputs.json"
echo '{"schema_version":1,"run_id":"test-run","issue":"999","stage_statuses":{}}' > "$STATE_FILE"

# ─── Source plugin under test ─────────────────────────────────────────────────
PLUGIN_DIR="$REPO_ROOT/plugins/tool/pr-delivery"
# shellcheck source=../lib/open.sh
source "$PLUGIN_DIR/lib/open.sh"

# ─── Test 2 (#2366): retired — the review.json "block" path is gone; nothing
# produces a block, and the review.json it read was the retired review stage's.

# #1142: pr-open fails closed only when no review ran — neither review.json (the
# retired review stage) nor the engine's word from a review group
# (ZBUILD_STAGE_REQUIRES_MET, #2611). 2c covers the advisory path.
print_test_section "2b. Blocked when NO review ran"
unset ZBUILD_STAGE_REQUIRES_MET

REVIEW_REPORT_JSON="$ARTIFACTS_DIR/review-report.json"
rm -f "$PR_RESULT_JSON" "$REVIEW_JSON" "$REVIEW_REPORT_JSON"

# Mock git to return a safe non-main branch so we reach the review-signal check
git() {
    if [[ "${1:-} ${2:-}" == "rev-parse --abbrev-ref" ]]; then
        echo "zbuild/issue-999"
    else
        command git "$@"
    fi
}
export -f git

set +e
_pr_open_run_inner "$REVIEW_JSON" "$STATE_FILE" "$PR_RESULT_JSON" "999" 2> "$TEST_TEMP_DIR/2b.err"
rc=$?
set -e
# The reason names no stage; the log names the setting to look at (ADR-067 §3).
assert_contains "[#2873/RQ1] the log names the template's requires: setting" "$(cat "$TEST_TEMP_DIR/2b.err")" "requires:"

assert_exit_code "no review signal returns rc=0 (the refusal is the outcome, not an error)" "0" "$rc"
assert_file_exists "pr-output.json written when no review signal" "$PR_RESULT_JSON"

if [[ -f "$PR_RESULT_JSON" ]]; then
    pr_status="$(jq -r '.outcome' "$PR_RESULT_JSON" 2>/dev/null || echo "")"
    assert_eq "pr-output.json outcome=fail when no review signal (fail-closed)" "fail" "$pr_status"
    pr_reason="$(jq -r '.reason' "$PR_RESULT_JSON" 2>/dev/null || echo "")"
    if [[ "$pr_reason" == *requires* && "$pr_reason" == *"no PR was opened"* && "$pr_reason" != *stages* ]]; then
        assert_pass "pr-output.json reason says what this stage requires did not pass and no PR was opened, naming no stage"
    else
        assert_fail "pr-output.json reason says what this stage requires did not pass and no PR was opened, naming no stage" "reason was: $pr_reason"
    fi
fi

# ─── Test 2c: advisory-review mode — review.json absent, a review group ran
# (ZBUILD_STAGE_REQUIRES_MET=yes, #2611) → opens the PR (#1142, ADR-069) ─
print_test_section "2c. Advisory-review mode: a review group ran (no review.json) → opens PR"

rm -f "$PR_RESULT_JSON" "$REVIEW_JSON"
export ZBUILD_STAGE_REQUIRES_MET=yes
# Happy-path mocks (like Test 4): git accepts push/checkout; gh returns a PR URL.
git() {
    if [[ "${1:-} ${2:-}" == "rev-parse --abbrev-ref" ]]; then
        echo "zbuild/issue-999"
    else
        return 0
    fi
}
export -f git
# #1581: pr-open now checks `gh pr list --head` first — return empty so the
# create path (not the update path) is exercised here.
gh() {
    case "${1:-} ${2:-}" in
        "pr list") echo "" ;;
        *) echo "https://github.com/ezigus/zBuild/pull/999" ;;
    esac
    return 0
}
export -f gh

set +e
_pr_open_run_inner "$REVIEW_JSON" "$STATE_FILE" "$PR_RESULT_JSON" "999"
rc=$?
set -e
unset -f git gh
export ZBUILD_STAGE_REQUIRES_MET=yes

assert_exit_code "advisory mode (a review group ran) opens PR rc=0" "0" "$rc"
if [[ -f "$PR_RESULT_JSON" ]]; then
    assert_eq "advisory mode: outcome=pass (advisory review never refuses)" \
        "pass" "$(jq -r '.outcome' "$PR_RESULT_JSON" 2>/dev/null || echo "")"
fi

unset -f git

# ─── Test 3: blocked if current branch is main ───────────────────────────────
print_test_section "3. Blocked when current branch is main"

rm -f "$PR_RESULT_JSON"
# Write a passing review so the branch check is the only gate
cat > "$REVIEW_JSON" <<'JSON'
{"schema_version":1,"verdict":"approve","summary":"looks good"}
JSON

# Mock git to return "main" as current branch
git() {
    if [[ "${1:-} ${2:-}" == "rev-parse --abbrev-ref" ]]; then
        echo "main"
    else
        command git "$@"
    fi
}
export -f git

set +e
_pr_open_run_inner "$REVIEW_JSON" "$STATE_FILE" "$PR_RESULT_JSON" "999"
rc=$?
set -e

assert_exit_code "main branch returns rc=1 (infrastructure error, not verdict outcome)" "1" "$rc"
assert_file_exists "pr-output.json written for main branch guard" "$PR_RESULT_JSON"

if [[ -f "$PR_RESULT_JSON" ]]; then
    pr_status="$(jq -r '.outcome' "$PR_RESULT_JSON" 2>/dev/null || echo "")"
    assert_eq "pr-output.json outcome=broken for main branch" "broken" "$pr_status"
fi

unset -f git

# ─── Test 4: successful PR open ──────────────────────────────────────────────
print_test_section "4. Successful PR open with mocked git and gh"

rm -f "$PR_RESULT_JSON"
cat > "$REVIEW_JSON" <<'JSON'
{"schema_version":1,"verdict":"approve","summary":"looks good"}
JSON

# Mock git: returns safe branch name, silently accepts checkout
git() {
    if [[ "${1:-} ${2:-}" == "rev-parse --abbrev-ref" ]]; then
        echo "zbuild/issue-999"
    else
        # Silently accept checkout and other git commands
        return 0
    fi
}
export -f git

# Mock gh: no existing PR (pr list empty) → create path returns a fake PR URL
gh() {
    case "${1:-} ${2:-}" in
        "pr list") echo "" ;;
        *) echo "https://github.com/ezigus/zBuild/pull/999" ;;
    esac
    return 0
}
export -f gh

set +e
_pr_open_run_inner "$REVIEW_JSON" "$STATE_FILE" "$PR_RESULT_JSON" "999"
rc=$?
set -e

assert_exit_code "successful PR open returns rc=0" "0" "$rc"
assert_file_exists "pr-output.json written on success" "$PR_RESULT_JSON"
assert_file_exists "pr-url.txt written on success (ADR-027 canonical)" \
    "$(dirname "$PR_RESULT_JSON")/pr-url.txt"

if [[ -f "$PR_RESULT_JSON" ]]; then
    pr_result_json="$(cat "$PR_RESULT_JSON")"
    assert_json_key "pr-output.json data.status=opened" "$pr_result_json" '.data.status' "opened"
    pr_url="$(jq -r '.data.pr_url' "$PR_RESULT_JSON" 2>/dev/null || echo "")"
    if [[ -n "$pr_url" && "$pr_url" != "null" ]]; then
        assert_pass "pr-output.json data.pr_url is non-empty"
    else
        assert_fail "pr-output.json data.pr_url is non-empty" "data.pr_url was empty or null"
    fi
    assert_json_key "[SPEC-5] pr-output.json data.draft=false (non-draft default, _TPL_PR_DRAFT unset)" \
        "$pr_result_json" '.data.draft' "false"
    assert_json_key "pr-output.json data.branch=zbuild/issue-999" "$pr_result_json" '.data.branch' "zbuild/issue-999"
fi

unset -f git
unset -f gh

print_test_section "4b. A lens's notes: a comment on the PR and on the issue (audit C1)"
# The stage, run whole: a lens note in its input index (written by the records
# writer, as the lens writes one) reaches a comment on the PR and the issue.
# shellcheck source=../../../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
rm -f "$PR_RESULT_JSON"
NOTE_REC="$ARTIFACTS_DIR/lens-sre-output.json"
ZBUILD_RUN_ID=t4b ZBUILD_STAGE_TRY=1 zb_rec_new_v _i4b "$NOTE_REC" lens-sre finding LENOEV 'no event on failure — ACCEPTED IF: a failure is logged' \
    '{"type": "note", "severity": "high", "category": "ops", "introduced": false, "trigger": "a failure", "about": "DSSTEP-1", "fix": "change", "outcome": "no case of it happens", "quote": "core/y.sh | y=2"}' >/dev/null 2>&1
zb_test_stage_index "$STATE_DIR/stage-inputs-4b.json" "$ARTIFACTS_DIR"
GH4B_LOG="$TEST_TEMP_DIR/gh-4b.log"; : > "$GH4B_LOG"; export GH4B_LOG
git() {
    if [[ "${1:-} ${2:-}" == "rev-parse --abbrev-ref" ]]; then echo "zbuild/issue-999"; else return 0; fi
}
export -f git
# gh is the outside service: the stand-in keeps each call.
gh() {
    printf '%s\n' "$*" >> "$GH4B_LOG"
    [[ "${2:-}" == comment ]] && printf '%s\n' "$*" >> "$GH4B_LOG.comments"
    case "${1:-} ${2:-}" in
        "pr list") echo "" ;;
        *) echo "https://github.com/ezigus/zBuild/pull/999" ;;
    esac
    return 0
}
export -f gh
set +e
ZBUILD_STAGE_INPUTS="$STATE_DIR/stage-inputs-4b.json" _pr_open_run_inner "$REVIEW_JSON" "$STATE_FILE" "$PR_RESULT_JSON" "999" >/dev/null 2>&1
rc=$?
set -e
assert_exit_code "[4b] the PR opens" "0" "$rc"
_gh4b="$(cat "$GH4B_LOG")"
assert_contains "[4b] a comment on the PR it opened" "$_gh4b" "pr comment https://github.com/ezigus/zBuild/pull/999 --body"
assert_contains "[4b] ...and on the issue" "$_gh4b" "issue comment 999 --body"
# Audit D6: under its reason's heading (a note with no reason, not introduced).
assert_contains "[4b] ...naming the note, already there before the change" "$(cat "$GH4B_LOG.comments" 2>/dev/null)" "Already there before this change:"
assert_contains "[4b] ...the note itself" "$(cat "$GH4B_LOG.comments" 2>/dev/null)" "- sre lens, high: no event on failure"
# The same PR updated on a later run: the comment is not posted again.
: > "$GH4B_LOG"; : > "$GH4B_LOG.comments"
gh() {
    printf '%s\n' "$*" >> "$GH4B_LOG"
    [[ "${2:-}" == comment ]] && printf '%s\n' "$*" >> "$GH4B_LOG.comments"
    case "${1:-} ${2:-}" in
        "pr list") echo "999" ;;
        *) echo "https://github.com/ezigus/zBuild/pull/999" ;;
    esac
    return 0
}
export -f gh
set +e
ZBUILD_STAGE_INPUTS="$STATE_DIR/stage-inputs-4b.json" _pr_open_run_inner "$REVIEW_JSON" "$STATE_FILE" "$PR_RESULT_JSON" "999" >/dev/null 2>&1
set -e
assert_eq "[4b] a PR updated on a later run: no comment again" "" "$(cat "$GH4B_LOG.comments" 2>/dev/null)"
# A comment GitHub refuses: the PR still opens, and its result says so.
: > "$GH4B_LOG"; : > "$GH4B_LOG.comments"
gh() {
    printf '%s\n' "$*" >> "$GH4B_LOG"
    case "${1:-} ${2:-}" in
        "pr list") echo "" ;;
        "pr comment"|"issue comment") return 1 ;;
        *) echo "https://github.com/ezigus/zBuild/pull/999" ;;
    esac
    return 0
}
export -f gh
set +e
ZBUILD_STAGE_INPUTS="$STATE_DIR/stage-inputs-4b.json" _pr_open_run_inner "$REVIEW_JSON" "$STATE_FILE" "$PR_RESULT_JSON" "999" >/dev/null 2>&1
rc=$?
set -e
assert_exit_code "[4b] a refused comment: the PR still opens" "0" "$rc"
assert_contains "[4b] ...and its result says the comments were refused" \
    "$(jq -r '.data.comments_refused // ""' "$PR_RESULT_JSON" 2>/dev/null)" "issue #999"
unset -f git
unset -f gh
rm -f "$NOTE_REC"

# Test 6 removed in #2001 (ADR-054 §7): pr_open_cleanup's entire body was
# `return 0`. The engine now reclaims by reading the process group recorded
# at dispatch, so a no-op per-stage hook has nothing left to assert.

# ─── Test 7: redaction chokepoint regression guard (issue #360) ──────────────
# Per ADR-004 every LLM-bound prompt must pass through apply_scope_redaction.
# pr-open is a T0 tool: it builds a PR body from on-disk artifacts and shells
# out to `gh`. It MUST NOT call route_to_model or emit `model.route` events.
#
# FINDING (issue #360): pr-open does not currently invoke the chokepoint
# because it has no LLM call. That is the correct design for a T0 tool. The
# safety risk is that someone could *add* an LLM call to this plugin later
# (e.g. "use Claude to summarize the diff in the PR body") without routing
# the prompt through apply_scope_redaction. This section catches that
# regression by asserting no model.route event was emitted across all the
# successful runs above. If a future change adds an LLM call without
# redaction, this assertion fails and forces the author to either:
#   (a) route through apply_scope_redaction first, OR
#   (b) keep pr-open T0 and move the LLM work to a different plugin.
print_test_section "7. pr-open is T0: no model.route without redaction (issue #360)"

if [[ -f "$ZBUILD_EVENTS_JSONL" ]]; then
    model_route_count="$(jq -c 'select(.type == "model.route" and .plugin == "pr-open")' \
        "$ZBUILD_EVENTS_JSONL" 2>/dev/null | grep -c . || true)"
    if [[ "$model_route_count" -eq 0 ]]; then
        assert_pass "no model.route events from pr-open (T0 invariant holds)"
    else
        assert_fail "pr-open emitted $model_route_count model.route event(s) — must redact first per ADR-004"
    fi

    # If a future change ever emits a model.route from pr-open, mirror the
    # router's C6 precondition (core/router/route.sh): the most recent event
    # for that run_id, at the moment of the model.route, must be
    # redaction.applied. A bare "any redaction.applied in the same run" check
    # is too loose — a stale redaction from an earlier plugin invocation, or
    # a route ordered *before* its redaction, would falsely pass it
    # (Copilot review on PR #376).
    #
    # Algorithm: walk events.jsonl in order. For every model.route with
    # plugin=pr-open, the immediately-preceding event for the same run_id
    # must be type=redaction.applied. Otherwise the route is unredacted.
    unredacted="$(jq -rs '
        # Per-run last-event-type tracker, then count pr-open model.routes
        # whose preceding event for their run_id was not redaction.applied.
        reduce .[] as $e (
            {last: {}, bad: 0};
            if ($e.type == "model.route" and $e.plugin == "pr-open") then
                .bad += (if (.last[$e.run_id] // "") == "redaction.applied" then 0 else 1 end)
                | .last[$e.run_id] = $e.type
            else
                .last[$e.run_id] = $e.type
            end
        ) | .bad
    ' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || echo 0)"

    if [[ "${unredacted:-0}" -eq 0 ]]; then
        # Either no pr-open model.route events exist (vacuously true today),
        # or every one was immediately preceded by redaction.applied for the
        # same run_id — matching the router's C6 invariant exactly.
        assert_pass "ADR-004 invariant: every pr-open model.route immediately preceded by redaction.applied (same run_id)"
    else
        assert_fail "$unredacted pr-open model.route event(s) not immediately preceded by redaction.applied for same run_id"
    fi
else
    assert_fail "redaction chokepoint guard: events.jsonl not found"
fi

# ─── Test 8: _TPL_PR_DRAFT=true → gh called with --draft, draft=true in output ─
print_test_section "8. _TPL_PR_DRAFT=true: --draft passed to gh; pr-output.json draft=true"

rm -f "$PR_RESULT_JSON"
cat > "$REVIEW_JSON" <<'JSON'
{"schema_version":1,"verdict":"approve","summary":"looks good"}
JSON

# Mock git: returns safe branch name
git() {
    if [[ "${1:-} ${2:-}" == "rev-parse --abbrev-ref" ]]; then
        echo "zbuild/issue-999"
    else
        return 0
    fi
}
export -f git

# Mock gh: capture args to detect --draft flag
GH_ARGS_FILE="$TEST_TEMP_DIR/gh-args.txt"
rm -f "$GH_ARGS_FILE"
gh() {
    printf '%s\n' "$@" >> "$GH_ARGS_FILE"
    case "${1:-} ${2:-}" in
        "pr list") echo "" ;;
        *) echo "https://github.com/ezigus/zBuild/pull/999" ;;
    esac
    return 0
}
export -f gh

set +e
_TPL_PR_DRAFT=true _pr_open_run_inner "$REVIEW_JSON" "$STATE_FILE" "$PR_RESULT_JSON" "999"
rc=$?
set -e

assert_exit_code "[SPEC-6] _TPL_PR_DRAFT=true: open returns rc=0" "0" "$rc"

if [[ -f "$GH_ARGS_FILE" ]]; then
    if grep -q -- '--draft' "$GH_ARGS_FILE"; then
        assert_pass "[SPEC-6] _TPL_PR_DRAFT=true: --draft passed to gh pr create"
    else
        assert_fail "[SPEC-6] _TPL_PR_DRAFT=true: --draft passed to gh pr create" \
            "gh args: $(cat "$GH_ARGS_FILE")"
    fi
else
    assert_fail "[SPEC-6] _TPL_PR_DRAFT=true: gh was called" "gh args file missing"
fi

if [[ -f "$PR_RESULT_JSON" ]]; then
    pr_result_json8="$(cat "$PR_RESULT_JSON")"
    assert_json_key "[SPEC-6] _TPL_PR_DRAFT=true: pr-output.json data.draft=true" \
        "$pr_result_json8" '.data.draft' "true"
else
    assert_fail "[SPEC-6] _TPL_PR_DRAFT=true: pr-output.json written" "artifact absent"
fi

unset -f git
unset -f gh

# ─── Test 9: existing open PR is updated, not recreated (#1581) ───────────────
print_test_section "9. Existing open PR is reused/updated instead of aborting (#1581)"

rm -f "$PR_RESULT_JSON"
cat > "$REVIEW_JSON" <<'JSON'
{"schema_version":1,"verdict":"approve","summary":"looks good"}
JSON

git() {
    if [[ "${1:-} ${2:-}" == "rev-parse --abbrev-ref" ]]; then
        echo "zbuild/issue-999"
    else
        return 0
    fi
}
export -f git

# gh: an open PR (#42) already exists for the head branch. `pr create` must
# NEVER be called; `pr edit` updates the existing PR.
GH9_ARGS="$TEST_TEMP_DIR/gh9-args.txt"; rm -f "$GH9_ARGS"
gh() {
    printf '%s\n' "$*" >> "$GH9_ARGS"
    case "${1:-} ${2:-}" in
        "pr list")   echo "42" ;;
        "pr view")   echo "https://github.com/ezigus/zBuild/pull/42" ;;
        "pr edit")   return 0 ;;
        "pr create") echo "SHOULD-NOT-BE-CALLED"; return 1 ;;
        *)           return 0 ;;
    esac
    return 0
}
export -f gh

set +e
_pr_open_run_inner "$REVIEW_JSON" "$STATE_FILE" "$PR_RESULT_JSON" "999"
rc=$?
set -e

assert_exit_code "existing PR: returns rc=0 (no abort)" "0" "$rc"
if [[ -f "$PR_RESULT_JSON" ]]; then
    pr_result_json9="$(cat "$PR_RESULT_JSON")"
    assert_json_key "existing PR: data.status=updated" "$pr_result_json9" '.data.status' "updated"
    assert_json_key "existing PR: data.pr_number=42" "$pr_result_json9" '.data.pr_number' "42"
fi
if grep -q "pr edit" "$GH9_ARGS"; then
    assert_pass "existing PR: gh pr edit was called"
else
    assert_fail "existing PR: gh pr edit was called" "gh calls: $(cat "$GH9_ARGS" 2>/dev/null)"
fi
if grep -q "pr create" "$GH9_ARGS"; then
    assert_fail "existing PR: gh pr create NOT called" "create was invoked"
else
    assert_pass "existing PR: gh pr create NOT called"
fi

unset -f git
unset -f gh

# ─── Teardown ─────────────────────────────────────────────────────────────────
cleanup_test_env
print_test_results
exit $((FAIL > 0))
