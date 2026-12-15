#!/usr/bin/env bash
# plugins/agent/build/tests/build-test-is-wrong-run-test.sh — build's answer
# that a test is wrong reaches the stage that owns the test (ADR-068 §6,
# ADR-071 §1, amended 2026-10-31, #2441; #2677: build's answer to test-author's
# finding, kept in build's records, re-pointed to the test).
#
# TW1 [change] in a build try, build answers test-author's finding not-mine,
#              the test is wrong: the answer is kept in build's records, its
#              state not-mine, re-pointed to the test, naming the file and why
# TW2 [change] test-author is shown the answer beside its finding
# TW3 [change] a later try that writes nothing new keeps the answer
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "build: a 'test is wrong' answer reaches test-author (#2441)"
setup_test_env "plugin-build-test-is-wrong"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_RUN_ID="build-test-wrong-$$" ZBUILD_STAGE_TRY=1 ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
ZBUILD_ISSUE="$(zb_test_issue)"; export ZBUILD_ISSUE

# shellcheck source=../../../../plugins/agent/build/plugin.sh
source "$REPO_ROOT/plugins/agent/build/plugin.sh"
# ADR-078: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=build
# shellcheck source=../../../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
apply_scope_redaction() { cp "$1" "$2"; }
_route_loop_close_final_banner() { return 0; }
# Build's call writes MOCK_REPLY to its reply file.
MOCK_REPLY=""
route_to_model_loop() {
    _ROUTE_LOOP_ITERATIONS=1; _ROUTE_LOOP_TERMINATED_REASON="done_sentinel"; _ROUTE_LOOP_LAST_RESPONSE="LOOP_COMPLETE"
    printf '%s\n' "$MOCK_REPLY" > "$AD/build-reply.txt"; return 0
}
R="$TEST_TEMP_DIR/repo"; AD="$TEST_TEMP_DIR/art/artifacts"; mkdir -p "$R/tests" "$AD"
( cd "$R" && git init -q && git config user.email t@zbuild && git config user.name t \
  && echo seed > tests/seed.txt && git add -A && git commit -q -m seed ) >/dev/null 2>&1
export ZBUILD_REPO_ROOT="$R"
# test-author raises a finding for build, by its own writer.
_tf=""; zb_rec_new_v _tf "$AD/test-author-records.json" test-author finding TAFAIL "intake-result-test.sh fails on the new code" '{"about": "DSSTEP-1", "fix": "change"}' >/dev/null
_try() { zb_test_index_dir "$AD"; MOCK_REPLY="$1"; _build_stage_run_inner "" "" "$AD/diff.patch" "$AD/build-summary.json" "$AD" >/dev/null 2>&1 || true; }
_ans() { jq -r --arg i "$_tf" '[.answers[]? | select(.id == $i)][0] | "\(.state)|\(.fix // "")|\(.text)"' "$AD/build-records.json" 2>/dev/null; }

# ── TW1 ──────────────────────────────────────────────────────────────────────
print_test_section "TW1: build answers that a test is wrong"
_try "$_tf: not-mine — the test is wrong: plugins/agent/intake/tests/intake-result-test.sh: its fake skips every path holding intake-result"$'\nfix: test'
assert_contains "[TW1] the answer is kept in build's records, not-mine, re-pointed to the test" "$(_ans)" "not-mine|test|"
assert_contains "[TW1] ...naming the test file" "$(_ans)" "plugins/agent/intake/tests/intake-result-test.sh"
assert_contains "[TW1] ...and why" "$(_ans)" "its fake skips every path holding intake-result"

# ── TW2 ──────────────────────────────────────────────────────────────────────
print_test_section "TW2: test-author is shown it"
_m="$(zb_rec_message engine test-author "$_tf" "" "$AD/test-author-records.json" "$AD/build-records.json")"
assert_contains "[TW2] test-author's view of its finding holds build's answer" \
    "$(zb_rec_render_prompt "$_m" "$AD/test-author-records.json" "$AD/build-records.json")" "its fake skips every path holding intake-result"

# ── TW3 ──────────────────────────────────────────────────────────────────────
print_test_section "TW3: a later try keeps it"
_try "LOOP_COMPLETE"
assert_contains "[TW3] a try that writes nothing new keeps the answer" "$(_ans)" "not-mine|test|"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
