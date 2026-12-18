#!/usr/bin/env bash
# tests/integration/pipeline-preflight-missing-stage-test.sh
# ADR-077 (#496) keystone test.
#
# Invokes a real subprocess against a template that breaks the contract: its
# `no-summary` stage's plugin declares no summary output (ADR-067 §8). The
# pre-flight validator MUST refuse it (SUMMARY_MISSING) before any stage runs. (A stage
# missing from the flow — this test's original case — is no longer a violation:
# stages declare no inputs, ADR-067 §1, amended 2026-10-12. The filename is
# kept for history.)
#
# Assertions:
#   - rc=1 from the runner (validator returns 1, runner propagates it;
#     #1850, ADR-054 §4 — it was 2; status=preflight_failed says why)
#   - intake's `plugin.run.start` event is NOT emitted (halts BEFORE any stage)
#   - structured error on stderr names SUMMARY_MISSING and no-summary
#   - `pipeline.preflight.fail` event in events.jsonl
#
# Assertions with the old ZBUILD_CONTRACT_VALIDATOR=warn set (audit F25: the
# switch is gone, so it changes nothing):
#   - rc=1, the violation named, the preflight_failed stub written
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "pipeline pre-flight keystone — the runner halts on a contract violation (#496, ADR-077)"
setup_test_env "preflight-keystone"

# #1921 follow-up: reserved goal text, so the zbuild/state/goal-<hash> ref this
# run produces is traceable to a test. No repo isolation needed here — the driver
# already runs inside OVERLAY_REPO, and the template resolves through THAT repo's
# .zbuild overlay, so a cd of our own would break template resolution.
_ZB_GOAL="$(zb_test_goal preflight-keystone)"

# ── Pre-conditions: a fixture template that breaks the contract ─────────────
# #1270: install the fixture as a per-repo `.zbuild/templates/` overlay in a temp
# repo. The DRIVER runs with CWD = that repo (below) so the resolver reads the
# overlay from $PWD; nothing lands in the tracked config/templates/, and the temp
# repo is reaped by the master trap (no source-tree leak on early exit).
OVERLAY_REPO="$(setup_git_temp_repo tpl-overlay-repo)"
install_template_overlay "$OVERLAY_REPO" broken-contract-summary
# The shipped plugins plus one, `no-summary`, that declares no summary output —
# the contract violation the fixture template's stage triggers (#2368). The
# copies source ../../../{core,scripts}, so those sit beside them as links.
mkdir -p "$TEST_TEMP_DIR/plugins"; cp -R "$REPO_ROOT/plugins/." "$TEST_TEMP_DIR/plugins/"
for _d in core scripts config; do ln -s "$REPO_ROOT/$_d" "$TEST_TEMP_DIR/$_d"; done
_ns_dir="$(mock_plugin_factory "no-summary" "tool" 0 "")"
# The factory's stage states what it did; this one must not (the violation).
sed -i.bak '/^  - id: no_summary_summary$/,/^    summary: true$/d' "$_ns_dir/manifest.yaml"
zb_test_stage_of "$_ns_dir/manifest.yaml"
export ZBUILD_PLUGINS_ROOT="$TEST_TEMP_DIR/plugins"

# Shared environment: route state into the temp dir so the run is hermetic.
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"
export ZBUILD_STATE_FILE="$ZBUILD_STATE_DIR/pipeline-state.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/events/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_RUN_ID="preflight-keystone-$$"
mkdir -p "$ZBUILD_STATE_DIR" "$ZBUILD_EVENTS_DIR"

# The runner has a check that ZBUILD_STATE_FILE must be valid JSON if it
# exists; keep it absent so the runner initializes fresh state.
rm -f "$ZBUILD_STATE_FILE"

# ── Drive the runner via a tiny subshell harness (avoids the full CLI
# wrapper which sets up scope detection, gh fetch, etc., which require
# real network access). We call `main` from runner.sh directly.
DRIVER="$TEST_TEMP_DIR/driver.sh"
cat > "$DRIVER" <<DRV
set +e
# Source the runner (set -euo pipefail is inherited) and invoke main().
source "$REPO_ROOT/core/pipeline/runner.sh"
set +e
main --goal "$_ZB_GOAL" --template broken-contract-summary
_rc=\$?
set -e
echo "EXIT_CODE=\$_rc"
exit \$_rc
DRV
chmod +x "$DRIVER"

# ── Run 1: enforce mode ────────────────────────────────────────────────────
err1="$TEST_TEMP_DIR/run1.err"
out1="$TEST_TEMP_DIR/run1.out"
( cd "$OVERLAY_REPO" && bash "$DRIVER" ) >"$out1" 2>"$err1" || true
exit_code1="$(grep -E '^EXIT_CODE=' "$out1" 2>/dev/null | tail -1 | cut -d= -f2 || echo "")"

if [[ "$exit_code1" == "1" ]]; then
    assert_pass "enforce: runner exits rc=1 on a contract violation"
else
    assert_fail "enforce: runner exits rc=1 on a contract violation" \
        "got exit code '$exit_code1'; stderr-tail: $(tail -10 "$err1" 2>/dev/null | tr '\n' ' ')"
fi

if grep -q "Pipeline cannot start" "$err1" 2>/dev/null; then
    assert_pass "enforce: structured error printed on stderr"
else
    assert_fail "enforce: structured error printed on stderr" \
        "no 'Pipeline cannot start' in stderr; err-tail: $(tail -5 "$err1" 2>/dev/null)"
fi

if grep -qE "no-summary: SUMMARY_MISSING" "$err1" 2>/dev/null; then
    assert_pass "enforce: stderr names the violation and the stage"
else
    assert_fail "enforce: stderr names the violation and the stage" \
        "no 'no-summary: SUMMARY_MISSING' in stderr"
fi

# Pre-flight halts BEFORE intake runs — no plugin.run.start event for intake.
if [[ -f "$ZBUILD_EVENTS_JSONL" ]]; then
    if jq -e 'select(.type == "plugin.run.start" and .stage == "intake")' \
        "$ZBUILD_EVENTS_JSONL" >/dev/null 2>&1; then
        assert_fail "enforce: NO stage run before pre-flight failure" \
            "found plugin.run.start for intake — runner did not halt at pre-flight"
    else
        assert_pass "enforce: NO plugin.run.start before pre-flight failure"
    fi
    if jq -e 'select(.type == "pipeline.preflight.fail")' "$ZBUILD_EVENTS_JSONL" >/dev/null 2>&1; then
        assert_pass "enforce: pipeline.preflight.fail event emitted"
    else
        assert_fail "enforce: pipeline.preflight.fail event emitted" \
            "event not found in $ZBUILD_EVENTS_JSONL"
    fi
else
    assert_fail "enforce: events.jsonl exists" "no events file written"
fi

# State stub written
if [[ -f "$ZBUILD_STATE_FILE" ]]; then
    status_val="$(jq -r '.status' "$ZBUILD_STATE_FILE" 2>/dev/null || echo "")"
    if [[ "$status_val" == "preflight_failed" ]]; then
        assert_pass "enforce: state stub status=preflight_failed"
    else
        assert_fail "enforce: state stub status=preflight_failed" \
            "got status='$status_val'"
    fi
else
    assert_fail "enforce: state stub written" "no state file"
fi

# ── Run 2: the old warn setting changes nothing (audit F25: no switch) ─────
rm -f "$ZBUILD_STATE_FILE" "$ZBUILD_EVENTS_JSONL"
mkdir -p "$ZBUILD_EVENTS_DIR"

err2="$TEST_TEMP_DIR/run2.err"
rc2=0
( cd "$OVERLAY_REPO" && ZBUILD_CONTRACT_VALIDATOR=warn bash "$DRIVER" ) >/dev/null 2>"$err2" || rc2=$?
assert_eq "warn setting: the runner still refuses (rc=1)" "1" "$rc2"
assert_contains "warn setting: the structured error names the violation" "$(cat "$err2")" "no-summary: SUMMARY_MISSING"
assert_eq "warn setting: the state stub is written" "preflight_failed" \
    "$(jq -r '.status // empty' "$ZBUILD_STATE_FILE" 2>/dev/null)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
