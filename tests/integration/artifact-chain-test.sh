#!/usr/bin/env bash
# Tests: 2-plugin sequential chain (intake → the security review lens). #2681:
# the output stage that read the lens's findings files is removed — findings
# are records.
# #2548: the middle stage was the security-lens plugin, which no template ran; it
# is now the review-lens stage running as its security lens.
# Verifies artifact handoffs, event emission, and ordering.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

source "$REPO_ROOT/scripts/lib/helpers.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "artifact chain — intake → review-lens (security) (2-plugin sequential)"

setup_test_env "artifact-chain"

# #1921 follow-up: reserved test identity — the QUOTED assignment form.
# These were real issue numbers used as run identity.
_ZB_ID="$(zb_test_issue)"

ZBUILD_TEST_TMP="$TEST_TEMP_DIR"
STATE_DIR="$TEST_TEMP_DIR/state"
ARTIFACTS_DIR="$STATE_DIR/artifacts"
EVENTS_DIR="$TEST_TEMP_DIR/events"
EVENTS_JSONL="$EVENTS_DIR/events.jsonl"

export ZBUILD_STATE_DIR="$STATE_DIR"
export ZBUILD_EVENTS_DIR="$EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$EVENTS_JSONL"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
export ZBUILD_RUN_ID="chain-test-run-$$"
export ZBUILD_ISSUE="$_ZB_ID"
export ZBUILD_GOAL="Test artifact chain"
export ZBUILD_OUTPUT_GH_COMMENT=0
export ZBUILD_OUTPUT_GH_CHECK_RUN=0
export NO_GITHUB=true

mkdir -p "$STATE_DIR" "$ARTIFACTS_DIR" "$EVENTS_DIR"

# ─── Mock claude to return a valid findings JSON ─────────────────────────────
# #476: envelope-aware via the shared helper.
# A lens finding quotes a real line of a real file (ADR-067 §6).
install_envelope_mock_claude \
    "$(zb_test_lens_lines '{"score":8,"findings":[{"file":"scripts/lib/helpers.sh","category":"injection","severity":"low","message":"m","quote":"_ZBUILD_HELPERS_LOADED=1","accepted_if":"the change no longer does this","trigger":"a caller sources helpers.sh twice","introduced":false,"fix":"code"}]}' "LYCODE: open —")"

# ─── Write a minimal scope manifest so redaction passes ──────────────────────
# Decision: a lens whose check cannot be used is not judged (ADR-068 §6), so the
# model answers the check as a model would: confirmed on each finding it is shown.
mv "$TEST_TEMP_DIR/bin/claude" "$TEST_TEMP_DIR/bin/claude-lens"
cat > "$TEST_TEMP_DIR/bin/claude" <<'MOCK'
#!/usr/bin/env bash
p="$(cat)"
if [[ "$p" == *"Your job: for each finding marked answer this under Records"* ]]; then
    r="$(awk '/^### / { on = (index($0, "### finding:") == 1) } on && /^- [A-Z0-9]+-[0-9]+ \([^)]*answer this/ { print $2 ": confirmed — it can happen\n" }' <<< "$p")"
    jq -n --arg r "$r" '{type:"result",subtype:"success",result:$r,usage:{input_tokens:0,output_tokens:0},tool_uses:[]}'
else
    printf '%s' "$p" | exec "${0%/*}/claude-lens" "$@"
fi
MOCK
chmod +x "$TEST_TEMP_DIR/bin/claude"

printf '+ ./\n' | atomic_write "$STATE_DIR/scope-manifest.md"

# Create a minimal platforms.json so intake does not fail
jq -n '{schema_version:1, detected:["generic"], overrides:[], updated_at:"2026-01-01T00:00:00Z"}' \
    > "$STATE_DIR/platforms.json"

# Initialize state file
STATE_FILE="$STATE_DIR/pipeline-state.json"
jq -n \
    --arg run_id "$ZBUILD_RUN_ID" \
    --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{schema_version:1, run_id:$run_id, issue:1, stage_statuses:{},
      current_iteration:0, self_heal_count:{}, scope_manifest_hash:"",
      cost_ledger_pointer:0, claim_lease_id:"", plugin_state:{},
      updated_at:$now}' > "$STATE_FILE"

# ─── Stage 1: run intake plugin ──────────────────────────────────────────────
# The engine names every stage's artifact dir (core/plugin-registry/lifecycle.sh);
# intake no longer guesses one beside the state file (#1837).
export ZBUILD_ARTIFACT_DIR="$STATE_DIR/artifacts"
source "$REPO_ROOT/plugins/agent/intake/plugin.sh"
set +e
intake_run "intake" "$STATE_FILE" 2>/dev/null
intake_rc=$?
set -e
assert_eq "intake plugin exits 0" "0" "$intake_rc"
assert_file_exists "intake.md created" "$STATE_DIR/intake.md"
assert_file_exists "scope-manifest.md created" "$STATE_DIR/scope-manifest.md"

# ─── Stage 2: run the security review lens ───────────────────────────────────
# Emit redaction.applied so the router C6 precondition is met
jq -cn \
    --arg rid "$ZBUILD_RUN_ID" \
    '{ts:"2026-01-01T00:00:00Z", run_id:$rid, issue:1, type:"redaction.applied",
      plugin:"", kind:"", data:{}, schema_version:1}' \
    >> "$EVENTS_JSONL"

source "$REPO_ROOT/core/event-bus/event-bus.sh"
source "$REPO_ROOT/core/router/route.sh"
source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh"
# Build's change to the quoted file, as a run has before the lenses: what the
# lens finding is about (audit D5/F22).
zb_test_change_record "$ARTIFACTS_DIR" scripts/lib/helpers.sh > /dev/null
# Its inputs and the engine's blocks, as its dispatch writes them (ADR-067 §2).
zb_test_index_dir "$ARTIFACTS_DIR"; ZBUILD_CURRENT_STAGE=lens-security zb_test_dispatch_blocks lens-security "$STATE_DIR" intake build > /dev/null

set +e
( export ZBUILD_CURRENT_STAGE=lens-security ZBUILD_REPO_ROOT="$REPO_ROOT"
  cd "$REPO_ROOT" && review_lens_run lens-security "$STATE_FILE" ) 2>/dev/null
sl_rc=$?
set -e
assert_eq "review-lens (security) exits 0" "0" "$sl_rc"

# Assert the lens's result artifact exists
findings_file="$ARTIFACTS_DIR/lens-security-output.json"
assert_file_exists "lens-security-output.json artifact created after the security lens" "$findings_file"

# Assert at least one finding exists (#2679: in its records)
if [[ -f "$findings_file" ]]; then
    finding_count="$(jq '[.records // [] | .[] | select(.kind == "finding")] | length' "$findings_file" 2>/dev/null || echo 0)"
    assert_gt "lens-security-output.json has at least 1 finding" "$finding_count" "0"
fi

# ─── Assert redaction.applied event exists in log ────────────────────────────
redaction_count="$(grep -c '"redaction.applied"' "$EVENTS_JSONL" 2>/dev/null || true)"
assert_gt "redaction.applied event in events log" "$redaction_count" "0"

# ─── Assert plugin.result events appear in intake → review-lens order ─
intake_pos="$(grep -n '"plugin.result"' "$EVENTS_JSONL" 2>/dev/null \
    | grep '"intake"' | sed -n 1p | cut -d: -f1 || echo 0)"
sl_pos="$(grep -n '"plugin.result"' "$EVENTS_JSONL" 2>/dev/null \
    | grep '"review-lens"' | sed -n 1p | cut -d: -f1 || echo 0)"

if [[ -n "$intake_pos" && -n "$sl_pos" && "$intake_pos" -gt 0 && "$sl_pos" -gt 0 ]]; then
    if [[ "$intake_pos" -lt "$sl_pos" ]]; then
        assert_pass "[SPEC-2] event ordering: intake plugin.result before review-lens"
    else
        assert_fail "event ordering: intake plugin.result before review-lens" \
            "intake line=$intake_pos sl line=$sl_pos"
    fi
else
    # plugin.result events emitted — verify via grep count
    intake_complete="$(grep '"plugin.result"' "$EVENTS_JSONL" 2>/dev/null \
        | grep -c '"intake"' || true)"
    sl_complete="$(grep '"plugin.result"' "$EVENTS_JSONL" 2>/dev/null \
        | grep -c '"review-lens"' || true)"
    assert_gt "intake plugin.result emitted" "$intake_complete" "0"
    assert_gt "review-lens plugin.result emitted" "$sl_complete" "0"
fi

_test_cleanup_hook() { cleanup_test_env; }
cleanup_test_env
print_test_results
exit $((FAIL > 0))
