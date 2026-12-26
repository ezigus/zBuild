#!/usr/bin/env bash
# tests/unit/stage-blocks-dispatch-test.sh — the engine hands every stage its
# three blocks at dispatch (ADR-067 §2, amended), whether or not it calls a
# model, and launches it without checking what it "needs" (ADR-067, amended).
#
#   D1 [change]: a dispatched stage sees ZBUILD_STAGE_BLOCKS with the three
#                blocks written: From the repo, Previous work, Rules
#   D2 [retired]: (#2363) the per-stage record of what moved since a stage ran
#                is gone; Previous work says once what the work has changed
#   D3 [change]: a stage is launched even when an output it once declared it
#                required is absent — a missing prerequisite is its own check
#   D4 [change]: a map member, a stage of its own (ADR-054), gets its own blocks
#                and its own notes file
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/event-bus/event-bus.sh
source "$REPO_ROOT/core/event-bus/event-bus.sh"
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
# shellcheck source=../../core/state/resume.sh
source "$REPO_ROOT/core/state/resume.sh"

print_test_header "stage blocks at dispatch — every stage, no required-input refusal"
setup_test_env "stage-blocks-dispatch"
unset ZBUILD_STAGE_INPUTS ZBUILD_STAGE_BLOCKS ZBUILD_INPUTS_FLOW \
      ZBUILD_RESTORED_ARTIFACTS_DIR 2>/dev/null || true
ZBUILD_ISSUE="$(zb_test_issue)"; export ZBUILD_ISSUE

PROOT="$TEST_TEMP_DIR/plugins"
STATE="$TEST_TEMP_DIR/state"
ART="$STATE/artifacts"
REPO="$(setup_git_temp_repo sb-target)"
mkdir -p "$ART" "$PROOT/tool/sb-producer" "$PROOT/tool/sb-tool"
init_state "$STATE/pipeline-state.json" run-sb 1 >/dev/null 2>&1

cat > "$PROOT/tool/sb-producer/manifest.yaml" <<'EOF'
id: sb-producer
name: SB Producer
kind: tool
version: 0.0.1
hooks:
  run: sbp_run
outputs:
  - id: sb_producer_out
    path: ${artifact_dir}/sb-producer-out.json
    type: json
    required: true
    primary: true
  - id: sb_producer_never
    path: ${artifact_dir}/sb-producer-never.json
    type: json
    required: false
  - id: sb_producer_summary
    path: ${artifact_dir}/sb-producer-summary.md
    type: markdown
    required: false
    summary: true
EOF
zb_test_stage_of "$PROOT/tool/sb-producer/manifest.yaml"
printf 'sbp_run() { return 0; }\n' > "$PROOT/tool/sb-producer/plugin.sh"

cat > "$PROOT/tool/sb-tool/manifest.yaml" <<'EOF'
id: sb-tool
name: SB Tool
kind: tool
version: 0.0.1
hooks:
  run: sbt_run
inputs:
  - id: sb_producer_never
    required: true
outputs:
  - id: sb_tool_out
    path: ${artifact_dir}/sb-tool-out.json
    type: json
    required: true
    primary: true
EOF
zb_test_stage_of "$PROOT/tool/sb-tool/manifest.yaml"
{
    printf '_SBT_SEEN=%q\n' "$TEST_TEMP_DIR/sbt-seen.txt"
    cat <<'FIXTURE'
sbt_run() {
    printf '{"verdict":"pass"}\n' > "${ZBUILD_STATE_DIR:?}/artifacts/sb-tool-out.json"
    {
        printf 'blocks=%s\n' "${ZBUILD_STAGE_BLOCKS-<unset>}"
        for f in from-repo previous-work rules; do
            printf '%s=%s\n' "$f" "$([[ -s "${ZBUILD_STAGE_BLOCKS:-/nonexistent}/$f.md" ]] && echo present || echo absent)"
        done
    } > "$_SBT_SEEN"
    [[ -n "${ZBUILD_STAGE_BLOCKS:-}" ]] && cp "$ZBUILD_STAGE_BLOCKS"/*.md "$(dirname "$_SBT_SEEN")/" 2>/dev/null
    return 0
}
FIXTURE
} > "$PROOT/tool/sb-tool/plugin.sh"

_TPL_STAGES=(sb-producer sb-tool)
printf '{"marker":"PRODUCED"}\n' > "$ART/sb-producer-out.json"
printf 'a line that quotes (verdict: pass) is no output\n' > "$ART/sb-producer-summary.md"
printf '# the issue\n' > "$STATE/intake.md"
_seen() { grep "^$1=" "$TEST_TEMP_DIR/sbt-seen.txt" 2>/dev/null | sed -n 1p | cut -d= -f2-; }

EVENTS="$TEST_TEMP_DIR/events.jsonl"
rc=0
ZBUILD_EVENTS_JSONL="$EVENTS" ZBUILD_STATE_DIR="$STATE" \
ZBUILD_REPO_ROOT="$REPO" ZBUILD_CURRENT_STAGE=sb-tool \
    plugin_hook_call "$PROOT/tool/sb-tool" run sb-tool "$STATE/pipeline-state.json" \
    >/dev/null 2>"$TEST_TEMP_DIR/d1.err" || rc=$?

assert_eq "[D3] launched although a once-required output is absent (rc=0)" "0" "$rc"
assert_file_exists "[D3] the stage ran" "$TEST_TEMP_DIR/sbt-seen.txt"
assert_eq "[D1] the stage saw its blocks directory" "$STATE/runtime/blocks/sb-tool" "$(_seen blocks)"
assert_eq "[D1] From the repo was written" "present" "$(_seen from-repo)"
assert_eq "[D1] Previous work was written" "present" "$(_seen previous-work)"
assert_eq "[D1] Rules were written" "present" "$(_seen rules)"
assert_contains "[D1] Previous work shows the producer's output" \
    "$(cat "$TEST_TEMP_DIR/previous-work.md" 2>/dev/null)" "An earlier output (verdict: "
assert_contains "[D1] the run's record counts the one earlier output Previous work carried (#2863)" \
    "$(grep -F stage.previous_work.written "$EVENTS" 2>/dev/null)" '"stages":"1"'
assert_contains "[D1] Rules: the per-call budget, the same for every stage" \
    "$(cat "$TEST_TEMP_DIR/rules.md" 2>/dev/null)" "Your budget: each model call has"
# #2519 (ADR-021): since #2517 a call at its limit writes its notes and gives
# its answer; it is not left with nothing.
assert_contains "[D1] Rules: at the limit, write the notes and give the answer" \
    "$(cat "$TEST_TEMP_DIR/rules.md" 2>/dev/null)" "write your notes and give your answer"
if grep -qF "returns nothing" "$TEST_TEMP_DIR/rules.md" 2>/dev/null; then
    assert_fail "[D1] ...and never that a call out of time returns nothing" "found: returns nothing"
else assert_pass "[D1] ...and never that a call out of time returns nothing"; fi
assert_file_not_exists "[D2] no per-stage record of what moved (#2363)" \
    "$ART/stage-context/sb-tool.txt"

# D4: a map member — the stage sb-alpha, running sb-tool
zb_test_stage_of "$PROOT/tool/sb-tool/manifest.yaml" sb-alpha
rm -f "$TEST_TEMP_DIR/sbt-seen.txt"
ZBUILD_EVENTS_JSONL="$EVENTS" ZBUILD_STATE_DIR="$STATE" \
ZBUILD_REPO_ROOT="$REPO" ZBUILD_CURRENT_STAGE=sb-alpha \
    plugin_hook_call "$PROOT/tool/sb-tool" run sb-alpha "$STATE/pipeline-state.json" \
    >/dev/null 2>&1 || true
assert_eq "[D4] a map member's own blocks" "$STATE/runtime/blocks/sb-alpha" "$(_seen blocks)"
assert_contains "[D4] … and its own notes file" \
    "$(cat "$TEST_TEMP_DIR/rules.md" 2>/dev/null)" "notes/sb-alpha.md"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
