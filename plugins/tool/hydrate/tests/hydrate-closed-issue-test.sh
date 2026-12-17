#!/usr/bin/env bash
# Tests: plugins/tool/hydrate — refuse-on-closed (ADR-015, #456). Split from
# intake-test.sh (#1837); hydrate reads the issue now, and refuses a closed one
# (audit D2/D3, decided with the user 2026-12-14). The process-boundary copy of
# the refusal lives in tests/integration/intake-refuse-on-closed-subprocess-test.sh.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"

# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "plugin: hydrate — refuse-on-closed issues (#456)"
setup_test_env "plugin-hydrate-closed"

_ZB_ID="$(zb_test_issue)"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events" ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_CURRENT_STAGE=hydrate ZBUILD_RESUME=0 ZBUILD_RUN_ID=run-closed ZBUILD_STAGE_TRY=1
STATE_DIR="$TEST_TEMP_DIR/state"; STATE_FILE="$STATE_DIR/pipeline-state.json"
export ZBUILD_ARTIFACT_DIR="$STATE_DIR/artifacts"; mkdir -p "$ZBUILD_ARTIFACT_DIR"
# shellcheck source=../../../../tests/lib/gh-issue-fake.sh
source "$REPO_ROOT/tests/lib/gh-issue-fake.sh"
# shellcheck source=../plugin.sh
source "$REPO_ROOT/plugins/tool/hydrate/plugin.sh"
# A repository with no remote: hydrate's fetch of saved work has nothing to do.
_HREPO="$(setup_git_temp_repo hydrate-closed-repo)"
_hydrate() { ( cd "$_HREPO" && hydrate_run hydrate "$STATE_FILE" ); }
# The issue as hydrate read it: its words, from its records (#2680: no copy in
# its result), or the stand-in it names for an offline smoke run.
_read() { ( unset ZBUILD_STAGE_INPUTS; source "$REPO_ROOT/scripts/lib/earlier-output.sh"
    _i=""; _g=""; _t=""; _p=""; earlier_issue_read_v _i _g _t _p "$ZBUILD_ARTIFACT_DIR" 2>/dev/null; printf '%s\n' "$_g" ); }

# ════════════════════════════════════════════════════════════════════════════
# Issue #456 — refuse-on-closed tests (T_456_a..j)
# ════════════════════════════════════════════════════════════════════════════

_reset_events() {
    : > "$ZBUILD_EVENTS_JSONL"
}

unset ZBUILD_GOAL 2>/dev/null || true
export ZBUILD_ISSUE="$_ZB_ID"

# ─── T_456_a: CLOSED/COMPLETED → refuse rc=2, event emitted ─────────────────
_set_gh_mock "Should not be read" "body" 0 CLOSED COMPLETED
_reset_events

set +e
t456a_err="$(_hydrate 2>&1 >/dev/null)"
rc=$?
set -e

assert_eq "[#1837/SPEC-1] T_456_a: CLOSED/COMPLETED returns rc=1" "1" "$rc"
assert_contains "T_456_a: stderr mentions the issue" "$t456a_err" "#$_ZB_ID"
assert_contains "T_456_a: stderr mentions CLOSED" "$t456a_err" "CLOSED"
assert_contains "T_456_a: stderr mentions COMPLETED" "$t456a_err" "COMPLETED"
assert_contains "T_456_a: stderr mentions ZBUILD_ALLOW_CLOSED_ISSUE" \
    "$t456a_err" "ZBUILD_ALLOW_CLOSED_ISSUE"
assert_contains "T_456_a: stderr contains issue URL" \
    "$t456a_err" "github.com/acme/zbuild/issues/$_ZB_ID"
refused_count=$(grep -c '"hydrate.refused.issue_closed"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true)
assert_gt "T_456_a: hydrate.refused.issue_closed event emitted" "$refused_count" "0"
state_reason_field="$(grep '"hydrate.refused.issue_closed"' "$ZBUILD_EVENTS_JSONL" \
    | jq -r 'select(.type=="hydrate.refused.issue_closed") | .data.state_reason // empty' | tail -1)"
assert_eq "T_456_a: event has state_reason=COMPLETED" "COMPLETED" "$state_reason_field"
assert_file_exists "[#1837/SPEC-2] T_456_a: hydrate-output.json written on closed-issue refusal" \
    "$ZBUILD_ARTIFACT_DIR/hydrate-output.json"

# ─── T_456_b: CLOSED/NOT_PLANNED ────────────────────────────────────────────
_set_gh_mock "x" "y" 0 CLOSED NOT_PLANNED
_reset_events

set +e
t456b_err="$(_hydrate 2>&1 >/dev/null)"
rc=$?
set -e

assert_eq "[#1837/SPEC-1] T_456_b: CLOSED/NOT_PLANNED returns rc=1" "1" "$rc"
assert_contains "T_456_b: stderr mentions NOT_PLANNED" "$t456b_err" "NOT_PLANNED"

# ─── T_456_c: CLOSED/DUPLICATE ──────────────────────────────────────────────
_set_gh_mock "x" "y" 0 CLOSED DUPLICATE
_reset_events

set +e
t456c_err="$(_hydrate 2>&1 >/dev/null)"
rc=$?
set -e

assert_eq "[#1837/SPEC-1] T_456_c: CLOSED/DUPLICATE returns rc=1" "1" "$rc"
assert_contains "T_456_c: stderr mentions DUPLICATE" "$t456c_err" "DUPLICATE"

# ─── T_456_d: CLOSED with empty stateReason ─────────────────────────────────
_set_gh_mock "x" "y" 0 CLOSED ""
_reset_events

set +e
t456d_err="$(_hydrate 2>&1 >/dev/null)"
rc=$?
set -e

assert_eq "[#1837/SPEC-1] T_456_d: CLOSED/empty-reason returns rc=1" "1" "$rc"
assert_contains "T_456_d: stderr says <not specified>" "$t456d_err" "<not specified>"
if grep -q 'reason: null' <<< "$t456d_err"; then
    assert_fail "T_456_d: stderr must not literal-contain 'reason: null'"
else
    assert_pass "T_456_d: stderr does not contain literal 'reason: null'"
fi
if grep -q '(null)' <<< "$t456d_err"; then
    assert_fail "T_456_d: stderr must not contain '(null)'"
else
    assert_pass "T_456_d: stderr does not contain '(null)'"
fi

# ─── T_456_e: OPEN/REOPENED → pass through, the issue read ─────────────────────
_set_gh_mock "Reopened title" "Reopened body" 0 OPEN REOPENED
_reset_events
rm -f "$ZBUILD_ARTIFACT_DIR/hydrate-output.json"

set +e
_hydrate >/dev/null 2>&1
rc=$?
set -e

assert_eq "T_456_e: OPEN/REOPENED returns rc=0" "0" "$rc"
assert_file_exists "T_456_e: the result written" "$ZBUILD_ARTIFACT_DIR/hydrate-output.json"
assert_contains "T_456_e: the issue read has its title" \
    "$(_read)" "Reopened title"
assert_contains "T_456_e: the issue read has its body" \
    "$(_read)" "Reopened body"

# ─── T_456_f: OPEN with null/empty stateReason ──────────────────────────────
_set_gh_mock "Open title" "Open body" 0 OPEN ""
_reset_events
rm -f "$ZBUILD_ARTIFACT_DIR/hydrate-output.json"

set +e
_hydrate >/dev/null 2>&1
rc=$?
set -e

assert_eq "T_456_f: OPEN/null-reason returns rc=0" "0" "$rc"
assert_file_exists "T_456_f: the result written" "$ZBUILD_ARTIFACT_DIR/hydrate-output.json"

# ─── T_456_g: override ZBUILD_ALLOW_CLOSED_ISSUE=1 + CLOSED ─────────────────
_set_gh_mock "Allowed title" "Allowed body" 0 CLOSED COMPLETED
_reset_events
rm -f "$ZBUILD_ARTIFACT_DIR/hydrate-output.json"
export ZBUILD_ALLOW_CLOSED_ISSUE=1

set +e
t456g_err="$(_hydrate 2>&1 >/dev/null)"
rc=$?
set -e

unset ZBUILD_ALLOW_CLOSED_ISSUE
assert_eq "T_456_g: override + CLOSED returns rc=0" "0" "$rc"
assert_contains "T_456_g: stderr warn mentions ZBUILD_ALLOW_CLOSED_ISSUE" \
    "$t456g_err" "ZBUILD_ALLOW_CLOSED_ISSUE"
assert_file_exists "T_456_g: the result written" "$ZBUILD_ARTIFACT_DIR/hydrate-output.json"
assert_contains "T_456_g: the issue read has its title" \
    "$(_read)" "Allowed title"
override_count=$(grep -c '"hydrate.override.closed_issue_allowed"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true)
assert_gt "T_456_g: override event emitted" "$override_count" "0"

# ─── T_456_h: INVERTED — =true does NOT bypass; refusal still fires ─────────
_set_gh_mock "x" "y" 0 CLOSED COMPLETED
_reset_events
export ZBUILD_ALLOW_CLOSED_ISSUE=true

set +e
_hydrate >/dev/null 2>&1
rc=$?
set -e

unset ZBUILD_ALLOW_CLOSED_ISSUE
assert_eq "[#1837/SPEC-1] T_456_h: ZBUILD_ALLOW_CLOSED_ISSUE=true STILL refuses rc=1 (strict =1)" "1" "$rc"

# ─── T_456_i: gh issue view rc=1 → the STATE check falls through ────────────
# What this case is about is the state check: an unreadable issue must not be
# refused as if it were CLOSED. #1804 changed what happens next — the run now
# fails closed on the missing goal rather than fabricating one — so the
# assertion moves to the message, which is what distinguishes "could not read
# the issue" from "refused a closed issue". Asserting rc alone would no longer
# tell those two apart.
_set_gh_mock "" "" 1
_reset_events
rm -f "$ZBUILD_ARTIFACT_DIR/hydrate-output.json"

set +e
t456i_err="$(_hydrate 2>&1 >/dev/null)"
rc=$?
set -e

assert_eq "[#1837/SPEC-1] T_456_i: gh fail → hydrate fails closed on the goal rc=1 (#1804)" "1" "$rc"
assert_contains "T_456_i: and it is the FETCH failure, not a closed-issue refusal" \
    "$t456i_err" "could not read issue"
grep -qiE 'closed|not in an actionable state' <<< "$t456i_err" \
    && assert_fail "T_456_i: the state check did NOT refuse it" "$t456i_err" \
    || assert_pass "T_456_i: the state check passed it through"

# And with the opt-in, the fall-through still yields the placeholder it used to.
_set_gh_mock "" "" 1
rm -f "$ZBUILD_ARTIFACT_DIR/hydrate-output.json"
set +e
ZBUILD_ISSUE_ALLOW_PLACEHOLDER=1 _hydrate >/dev/null 2>&1
rc=$?
set -e
assert_eq "T_456_i: opt-in restores the pass-through path, rc=0" "0" "$rc"
assert_contains "T_456_i: the placeholder under the opt-in" \
    "$(_read)" "GitHub issue #$_ZB_ID"
# The reader says it is the stand-in in its own variable, read from the
# result by its one jq, never by matching the issue's JSON as text (review).
_ph="$( source "$REPO_ROOT/scripts/lib/earlier-output.sh"
    _i=""; _g=""; _t=""; _p=""; earlier_issue_read_v _i _g _t _p "$ZBUILD_ARTIFACT_DIR" 2>/dev/null; printf '%s|%s' "$_p" "$_g" )"
assert_eq "T_456_i: the reader names the stand-in as one" "1|GitHub issue #$_ZB_ID" "$_ph"

# ─── T_456_j: MOCK_GH_REPO_RC=1 + CLOSED still refuses cleanly ──────────────
_set_gh_mock "x" "y" 0 CLOSED COMPLETED
export MOCK_GH_REPO_RC=1
_reset_events

set +e
t456j_err="$(_hydrate 2>&1 >/dev/null)"
rc=$?
set -e

unset MOCK_GH_REPO_RC
assert_eq "[#1837/SPEC-1] T_456_j: repo view fail + CLOSED returns rc=1" "1" "$rc"
assert_contains "T_456_j: stderr still mentions CLOSED" "$t456j_err" "CLOSED"
if grep -q '//issues/' <<< "$t456j_err"; then
    assert_fail "T_456_j: stderr must not contain malformed //issues/ token"
else
    assert_pass "T_456_j: stderr has no malformed //issues/ token"
fi


_clear_gh_mock


# ─── Teardown ────────────────────────────────────────────────────────────────
cleanup_test_env
print_test_results
exit $((FAIL > 0))
