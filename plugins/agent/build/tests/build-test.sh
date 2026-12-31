#!/usr/bin/env bash
# Tests: plugins/agent/build — build stage agent (issues #341, #467): its prompt, its diff, its summary, a test-folder edit
# (split from build-test.sh, ADR-065; the shared fixture is build-stage-fixture.sh).
# shellcheck disable=SC2034,SC2154  # the variables this file and build-stage-fixture.sh share: set in one, read in the other
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"

# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../../../tests/lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"

print_test_header "plugin: build — its prompt, its diff, its summary, a test-folder edit"

setup_test_env "plugin-build"
# shellcheck source=./build-stage-fixture.sh
source "$SCRIPT_DIR/build-stage-fixture.sh"

# ─── T_PROMPT_1: Prompt contents (ADR-027 Pattern 2) ─────────────────────────
print_test_section "T_PROMPT_1: prompt invites tools and declares scope + sentinel"

assert_exit_code "T_PROMPT_1 inner run returns rc=0" "0" "$rc_prompt"
assert_contains "prompt mentions Read/Edit/Write/Bash tools"  "$_captured_prompt" "Read, Edit, Write, and"
assert_contains "prompt mentions LOOP_COMPLETE sentinel"      "$_captured_prompt" "LOOP_COMPLETE"
# ADR-069 §5: build changes only files a design step's areas hold, and none in
# the test folders; a test that should change is "not mine".
assert_contains "prompt says which files build may change"    "$_captured_prompt" "You change only files a step's areas hold"
assert_contains "prompt says where design's steps are: their areas are their records', under Records" "$_captured_prompt" "the design-part records of type step, under Records"
assert_contains "prompt forbids edits in the test folders"    "$_captured_prompt" "and none in the test folders"
assert_contains "prompt says how to answer a test that should change" "$_captured_prompt" "answer not-mine, fix: test"

# ─── T_PROMPT_2: Real edit produces non-empty diff.patch ─────────────────────
print_test_section "T_PROMPT_2: agent edit → non-empty diff.patch"

diff_lines_prompt=0
[[ -f "$OUT_DIFF_PROMPT" ]] && diff_lines_prompt="$(grep -c . "$OUT_DIFF_PROMPT" 2>/dev/null || true)"
if [[ "$diff_lines_prompt" -gt 0 ]]; then
    assert_pass "diff.patch has lines > 0 ($diff_lines_prompt lines)"
else
    assert_fail "diff.patch unexpectedly empty after agent edit"
fi
assert_contains "diff.patch contains target file path" "$(cat "$OUT_DIFF_PROMPT")" "build-test-dummy.txt"

# ─── T_PROMPT_3: Prose-only (no edits) → empty diff, rc=0, build.empty_diff ──
print_test_section "T_PROMPT_3: prose-only response → empty diff.patch, rc=0"

ARTIFACT_DIR_PROSE="$TEST_TEMP_DIR/artifacts_prose"
mkdir -p "$ARTIFACT_DIR_PROSE"
PLAN_JSON_PROSE="$ARTIFACT_DIR_PROSE/plan.json"
cp "$PLAN_JSON_PROMPT" "$PLAN_JSON_PROSE"
OUT_DIFF_PROSE="$ARTIFACT_DIR_PROSE/diff.patch"
OUT_SUMMARY_PROSE="$ARTIFACT_DIR_PROSE/build-output.json"

REPO_PROSE="$(setup_build_repo "repo_prose")"
export ZBUILD_REPO_ROOT="$REPO_PROSE"
MOCK_LOOP_EDIT_FILE=""
MOCK_LOOP_EDIT_CONTENT=""
MOCK_LOOP_REPLY=""
MOCK_LOOP_REASON="no_done_sentinel"
MOCK_LOOP_ITERATIONS=1
MOCK_LOOP_RC=1

set +e
_build_stage_run_inner \
    "$SCOPE_MANIFEST" \
    "$PLAN_JSON_PROSE" \
    "$OUT_DIFF_PROSE" \
    "$OUT_SUMMARY_PROSE" \
    "$ARTIFACT_DIR_PROSE" >/dev/null 2>&1
rc_prose=$?
set -e

assert_exit_code "prose response returns rc=0" "0" "$rc_prose"
prose_size=0
[[ -f "$OUT_DIFF_PROSE" ]] && prose_size="$(wc -c < "$OUT_DIFF_PROSE" | tr -d ' ')"
if [[ "$prose_size" -eq 0 ]]; then
    assert_pass "diff.patch is empty when agent makes no edits"
else
    assert_fail "diff.patch unexpectedly non-empty for prose-only run ($prose_size bytes)"
fi
assert_event_emitted "build.empty_diff event fired" "$ZBUILD_EVENTS_JSONL" "build.empty_diff"
# #2124: the summary the engine ships downstream is headed by the verdict the
# stage actually reached — a call that never said it was done is unusable
# (#2366: the outcome; #2439: one call per try), and a heading that says `pass`
# tells the next prompt the opposite of build-output.json.
assert_eq "[#2124] build-summary.md heading carries the real outcome" \
    "## build — unusable" "$(head -1 "$ARTIFACT_DIR_PROSE/build-summary.md" 2>/dev/null)"

# Reset mock to default success
MOCK_LOOP_RC=0
MOCK_LOOP_REASON="done_sentinel"
MOCK_LOOP_ITERATIONS=1

# ─── Test 2: no work-steps file does not stop build (SPEC-5, #2445) ──────────
# The plan stage is gone; the work steps are design's, and a design may write
# none. Build's scope is the design's, so it runs without them (was: rc=1,
# broken, missing_plan_json).
print_test_section "T2: no work-steps file does not stop build (SPEC-5, #2445)"

ARTIFACT_DIR_T2="$TEST_TEMP_DIR/artifacts_t2"
mkdir -p "$ARTIFACT_DIR_T2"
NONEXISTENT_PLAN="$ARTIFACT_DIR_T2/does-not-exist.json"
OUT_DIFF_T2="$ARTIFACT_DIR_T2/diff.patch"
OUT_SUMMARY_T2="$ARTIFACT_DIR_T2/build-output.json"

set +e
_build_stage_run_inner \
    "$SCOPE_MANIFEST" \
    "$NONEXISTENT_PLAN" \
    "$OUT_DIFF_T2" \
    "$OUT_SUMMARY_T2" \
    "$ARTIFACT_DIR_T2" >/dev/null 2>&1
rc_t2=$?
set -e

: "$rc_t2"
assert_file_exists "[SPEC-5] build writes its result with no work-steps file" "$OUT_SUMMARY_T2"
_t2_reason="$(jq -r '.reason // ""' "$OUT_SUMMARY_T2" 2>/dev/null || echo "")"
if [[ "$_t2_reason" == *missing_plan* ]]; then
    assert_fail "[SPEC-5] ...and is not stopped for want of a plan" "reason: $_t2_reason"
else
    assert_pass "[SPEC-5] ...and is not stopped for want of a plan"
fi

# ─── Test 3: produces diff.patch + build-output.json via mocked loop ────────
print_test_section "T3: produces diff.patch and build-output.json with mocked loop"


OUT_DIFF_T3="$ARTIFACT_DIR_T3/diff.patch"
OUT_SUMMARY_T3="$ARTIFACT_DIR_T3/build-output.json"

REPO_T3="$(setup_build_repo "repo_t3")"
export ZBUILD_REPO_ROOT="$REPO_T3"
# #661: pin baseline ref for cumulative diff.patch (see T_PROMPT_2 comment).
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state_t3"
mkdir -p "$ZBUILD_STATE_DIR"
ZBUILD_RUN_START_COMMIT="$(git -C "$REPO_T3" rev-parse HEAD)"; export ZBUILD_RUN_START_COMMIT
MOCK_LOOP_EDIT_FILE="fixtures/build-test-dummy.txt"
MOCK_LOOP_EDIT_CONTENT="dummy content"
MOCK_LOOP_ITERATIONS=3
MOCK_LOOP_REASON="done_sentinel"
MOCK_LOOP_RC=0

set +e
_build_stage_run_inner \
    "$SCOPE_MANIFEST" \
    "$PLAN_JSON_T3" \
    "$OUT_DIFF_T3" \
    "$OUT_SUMMARY_T3" \
    "$ARTIFACT_DIR_T3" >/dev/null 2>&1
rc_t3=$?
set -e

assert_exit_code "mocked inner run returns rc=0" "0" "$rc_t3"
assert_file_exists "diff.patch artifact produced" "$OUT_DIFF_T3"
assert_file_exists "build-output.json artifact produced" "$OUT_SUMMARY_T3"

diff_content_t3="$(cat "$OUT_DIFF_T3")"
assert_contains "diff.patch contains diff --git header" "$diff_content_t3" "diff --git"
assert_contains "diff.patch contains target file" "$diff_content_t3" "build-test-dummy.txt"

summary_json_t3="$(cat "$OUT_SUMMARY_T3")"
if printf '%s' "$summary_json_t3" | jq empty >/dev/null 2>&1; then
    assert_pass "build-output.json is valid JSON"
else
    assert_fail "build-output.json is not valid JSON"
fi

# ─── Test 4: build-output.json schema_version=4 + new fields ────────────────
# #602 bumped schema_version to 4 (apply_check field dropped with the stash dance).
print_test_section "T4: build-output.json has schema_version=4 + loop fields + v2 contract (SPEC-23/24/22)"

assert_json_key "[SPEC-22] schema_version remains 4 (independent of result_contract)" "$summary_json_t3" ".data.schema_version" "4"
assert_json_key "outcome field present (#507, #2366)" "$summary_json_t3" ".outcome" "pass"
assert_json_key "[SPEC-23] output: 1 on normal-pass branch (done_sentinel + files changed)" "$summary_json_t3" ".output" "1"
assert_json_key "[SPEC-24] no verdict or disposition field on normal-pass branch (#2366)" "$summary_json_t3" 'has("verdict") or has("disposition")' "false"

files_changed_type="$(printf '%s' "$summary_json_t3" | jq -r '.data.files_changed | type' 2>/dev/null || echo "missing")"
assert_eq "files_changed is an array" "array" "$files_changed_type"

assert_json_key "issue matches ZBUILD_ISSUE" "$summary_json_t3" ".data.issue" "$_ZB_ID"
assert_json_key "iterations == 3"               "$summary_json_t3" ".data.iterations" "3"
assert_json_key "terminated_reason == done_sentinel" "$summary_json_t3" ".data.terminated_reason" "done_sentinel"
assert_json_key "scope_violation == false"      "$summary_json_t3" ".data.scope_violation" "false"
assert_json_key "loop_input_tokens == 100"      "$summary_json_t3" ".data.loop_input_tokens" "100"
assert_json_key "loop_output_tokens == 50"      "$summary_json_t3" ".data.loop_output_tokens" "50"

diff_patch_path_val="$(printf '%s' "$summary_json_t3" | jq -r '.data.diff_patch_path // empty' 2>/dev/null || echo "")"
[[ -n "$diff_patch_path_val" ]] && assert_pass "diff_patch_path field is present and non-empty" \
    || assert_fail "diff_patch_path field missing or empty"

notes_val="$(printf '%s' "$summary_json_t3" | jq -r '.data.notes // empty' 2>/dev/null || echo "")"
[[ -n "$notes_val" ]] && assert_pass "notes field is present and non-empty" \
    || assert_fail "notes field missing or empty"

scope_violations_type="$(printf '%s' "$summary_json_t3" | jq -r '.data.scope_violations | type' 2>/dev/null || echo "missing")"
assert_eq "scope_violations is an array" "array" "$scope_violations_type"

# ─── Test 6: an edit in the test folders → build.scope.violation + empty diff ─
# #2508 (ADR-069 §5): build may change no file in the test folders; the change
# is put back and reported.
print_test_section "T6: test-folder edit → scope_violation=true, empty diff.patch, rc=0"

ARTIFACT_DIR_T6="$TEST_TEMP_DIR/artifacts_t6"
mkdir -p "$ARTIFACT_DIR_T6"
# The design build works from, as design writes it: a put-back edit is about its step (audit D5/F22).
PLAN_JSON_T6="$(zb_test_design "$ARTIFACT_DIR_T6" $'DSSAFE: proposed — core/safe.sh is changed\ntype: spec\ntag: code\nrequirements: RQSAFE-1\nparts: When: build runs\nparts: Then: core/safe.sh changes\n\nDSSTEP: proposed — change core/safe.sh\ntype: step\nareas: core/safe.sh\nserves: DSSAFE-1\nwork: the change — serves DSSAFE-1')"
OUT_DIFF_T6="$ARTIFACT_DIR_T6/diff.patch"
OUT_SUMMARY_T6="$ARTIFACT_DIR_T6/build-output.json"

REPO_T6="$(setup_build_repo "repo_t6")"
export ZBUILD_REPO_ROOT="$REPO_T6"
MOCK_LOOP_EDIT_FILE="tests/weakened-test.sh"
MOCK_LOOP_EDIT_CONTENT="leaked"
MOCK_LOOP_ITERATIONS=1
MOCK_LOOP_REASON="done_sentinel"
MOCK_LOOP_RC=0

set +e
_build_stage_run_inner \
    "$SCOPE_MANIFEST" \
    "$PLAN_JSON_T6" \
    "$OUT_DIFF_T6" \
    "$OUT_SUMMARY_T6" \
    "$ARTIFACT_DIR_T6" >/dev/null 2>&1
rc_t6=$?
set -e

assert_exit_code "scope violation returns rc=0 (review verdicts)" "0" "$rc_t6"
t6_size=0
[[ -f "$OUT_DIFF_T6" ]] && t6_size="$(wc -c < "$OUT_DIFF_T6" | tr -d ' ')"
assert_eq "diff.patch is empty on scope violation (0 bytes)" "0" "$t6_size"

summary_t6="$(cat "$OUT_SUMMARY_T6")"
assert_json_key "scope_violation == true" "$summary_t6" ".data.scope_violation" "true"
assert_json_key "[SPEC-3] output: 1 on scope_violation branch" "$summary_t6" ".output" "1"
assert_json_key "[SPEC-4] outcome:fail on scope_violation branch — scope_violation and its finding carry it (#2187, #2366, #2508)" "$summary_t6" ".outcome" "fail"

t6_violation_count="$(printf '%s' "$summary_t6" | jq '.data.scope_violations | length' 2>/dev/null || echo 0)"
if [[ "$t6_violation_count" -ge 1 ]]; then
    assert_pass "scope_violations array lists offending path"
else
    assert_fail "scope_violations array is empty"
fi
assert_event_emitted "build.scope.violation event fired" "$ZBUILD_EVENTS_JSONL" "build.scope.violation"
assert_eq "the test-folder file build created is removed" "no" "$([[ -e "$REPO_T6/tests/weakened-test.sh" ]] && echo yes || echo no)"

# ─── Teardown ────────────────────────────────────────────────────────────────
_test_cleanup_hook() { cleanup_test_env; }
cleanup_test_env
print_test_results
exit $((FAIL > 0))
