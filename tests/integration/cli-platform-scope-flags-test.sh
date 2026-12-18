#!/usr/bin/env bash
# Tests: --platform-override (issue #202), and that there is no --scope (ADR-069 §2)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "CLI --platform-override, and no --scope"

setup_test_env "cli-platform-scope-flags"

STATE_DIR="$TEST_TEMP_DIR/state"
REPO_DIR="$TEST_TEMP_DIR/repo"
export ZBUILD_STATE_DIR="$STATE_DIR"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/events/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_PLUGINS_ROOT="$TEST_TEMP_DIR/plugins"
mkdir -p "$STATE_DIR" "$REPO_DIR" "$TEST_TEMP_DIR/events" "$TEST_TEMP_DIR/plugins"

# Source the detect module directly for unit-level tests
source "$REPO_ROOT/core/detect/platforms.sh"

# ─── Test 1: --platform-override short-circuits detection ────────────────────
# With ZBUILD_PLATFORM_OVERRIDE set, detect_platforms must return only that value.
export ZBUILD_PLATFORM_OVERRIDE="ios"
result="$(detect_platforms "$REPO_DIR" "$STATE_DIR" 2>/dev/null)"
assert_contains "ZBUILD_PLATFORM_OVERRIDE=ios → output contains ios" "$result" "ios"
if grep -qF "generic" <<< "$result"; then
    assert_fail "override set: generic should NOT appear"
else
    assert_pass "override set: generic does not appear"
fi
line_count="$(echo "$result" | grep -c . || true)"
assert_eq "override produces exactly one platform line" "1" "$line_count"
unset ZBUILD_PLATFORM_OVERRIDE
rm -f "$STATE_DIR/platforms.json"

# ─── Test 2: platforms.json written with single platform on override ──────────
export ZBUILD_PLATFORM_OVERRIDE="ios"
detect_platforms "$REPO_DIR" "$STATE_DIR" >/dev/null 2>&1
assert_file_exists "platforms.json written when override is set" "$STATE_DIR/platforms.json"
json_content="$(cat "$STATE_DIR/platforms.json")"
assert_json_key "platforms.json schema_version is 1" "$json_content" ".schema_version" "1"
detected="$(echo "$json_content" | jq -r '.detected[]' 2>/dev/null)"
assert_eq "detected array contains only override platform" "ios" "$detected"
unset ZBUILD_PLATFORM_OVERRIDE
rm -f "$STATE_DIR/platforms.json"

# ─── Test 3: override works for an arbitrary platform name ───────────────────
export ZBUILD_PLATFORM_OVERRIDE="android"
result="$(detect_platforms "$REPO_DIR" "$STATE_DIR" 2>/dev/null)"
assert_contains "ZBUILD_PLATFORM_OVERRIDE=android → output contains android" "$result" "android"
line_count="$(echo "$result" | grep -c . || true)"
assert_eq "android override produces exactly one platform line" "1" "$line_count"
unset ZBUILD_PLATFORM_OVERRIDE
rm -f "$STATE_DIR/platforms.json"

# ─── S1: there is no --scope (ADR-069 §2) ─────────────────────────────────────
# What a change may touch comes from the issue and intake, never a list of paths
# on the command line: the flag that once took one is refused, and not offered.
set +e
_s1="$(cd "$REPO_DIR" && bash "$REPO_ROOT/scripts/zbuild" pipeline start --goal "x" --scope src/ --dry-run 2>&1)"; _s1rc=$?
set -e
if [[ "$_s1rc" -ne 0 ]]; then assert_pass "[S1] pipeline start --scope is refused"
else assert_fail "[S1] pipeline start --scope is refused" "rc=0: $_s1"; fi
assert_contains "[S1] ...as an argument it does not know" "$_s1" "Unknown argument: --scope"
_help="$(bash "$REPO_ROOT/scripts/zbuild" help 2>&1 || true)"
if grep -qF -- "--scope" <<< "$_help"; then assert_fail "[S1] zbuild help offers no --scope" "$_help"
else assert_pass "[S1] zbuild help offers no --scope"; fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
