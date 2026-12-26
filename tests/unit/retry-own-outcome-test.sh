#!/usr/bin/env bash
# tests/unit/retry-own-outcome-test.sh — a stage run again by the engine's retry
# sees its own last try's outcome (ADR-067 §1, #2627).
#
# H13 [change] (#2627, ADR-067 §1; review) a stage run again after a try that
#              timed out is shown that try's outcome as its own; its first try
#              the verdict the engine recorded. Moved here from
#              no-change-handoff-test.sh when the hand-off went (#2679
#              follow-up): this is the engine's retry, not the hand-off.
#              #2681: the stage takes only `ask` and its result names no
#              topic — a stage is shown its own output whatever it takes.
# H14 [change] (#2773, ADR-067 §1) a stage run again after a try that was
#              unusable is shown why that try could not be used, so it does not
#              make the same mistake again
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck source=../../core/pipeline/verdict.sh
source "$REPO_ROOT/core/pipeline/verdict.sh"
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
# shellcheck source=../../core/pipeline/state_helpers.sh
source "$REPO_ROOT/core/pipeline/state_helpers.sh"
print_test_header "a retried stage sees its own last outcome"
setup_test_env "retry-own-outcome"

export ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR"
unset ZBUILD_CYCLE_ITER ZBUILD_DISPOSITION_REDISPATCH

TPL="$TEST_TEMP_DIR/t.yaml"
cat > "$TPL" <<'YAML'
id: t
name: retry
defaults:
  strategy: fanout
flow:
  - ans
ans:
  retry: 2
YAML
load_template "$TPL" >/dev/null 2>&1

# A stage that ends with the next word of $OUTCOMES (the last repeats), changes
# its work file each try, and writes the Previous work each try is shown.
P="$TEST_TEMP_DIR/plugins/agent/answerer"; mkdir -p "$P"
cat > "$P/manifest.yaml" <<'MF'
id: answerer
name: Answerer
kind: agent
version: 0.0.1
takes:
  - topic: ask
    for: the issue
hooks:
  run: answerer_run
provides:
  role: answerer
  output: 1
outputs:
  - id: answerer_result
    path: ${artifact_dir}/answerer-output.json
    type: json
    required: true
    primary: true
  - id: answerer_work
    path: ${artifact_dir}/answerer-work.txt
    type: text
    required: false
MF
zb_test_stage_of "$P/manifest.yaml" ans   # the stage the test dispatches (ADR-054)
cat > "$P/plugin.sh" <<'PL'
answerer_run() {
    local art; art="$(dirname "$2")/artifacts"; mkdir -p "$art"
    local n=0; [[ -f "$art/runs.$1" ]] && n="$(cat "$art/runs.$1")"
    n=$(( n + 1 )); printf '%s' "$n" > "$art/runs.$1"
    local -a w=(${OUTCOMES:-pass}); local i=$(( n - 1 ))
    (( i >= ${#w[@]} )) && i=$(( ${#w[@]} - 1 ))
    printf 'run %s' "$n" > "$art/answerer-work.txt"
    _TPL_STAGES=("$1"); _stage_block_previous_work "$1" "$(dirname "$2")" "$PW_ROOT" \
        "$(_inputs_resolve_stage "$1" "$PW_ROOT" "$(dirname "$2")")" "$(dirname "$2")" > "$PW_OUT.$n" 2>/dev/null
    source "@RESULT_LIB@"
    stage_result_write "$art/answerer-output.json" "${w[$i]}" "try $n" '{}'
    [[ "${w[$i]}" == pass || "${w[$i]}" == fail ]] && return 0
    return 1
}
PL
sed -i.bak "s|@RESULT_LIB@|$REPO_ROOT/scripts/lib/stage-result.sh|" "$P/plugin.sh"

S="$TEST_TEMP_DIR/state"; A="$S/artifacts"; mkdir -p "$A"
printf '{"schema_version":1}' > "$S/pipeline-state.json"
export ZBUILD_STATE_DIR="$S" ZBUILD_ARTIFACT_DIR="$A"

# ── H13 ──────────────────────────────────────────────────────────────────────
print_test_section "H13: a try after one that timed out sees that try's outcome as its own"
# The engine's record from the stage's last finish: it passed.
_update_stage_status "$S/pipeline-state.json" ans complete >/dev/null 2>&1
_zbuild_state_set_stage_verdict "$S/pipeline-state.json" ans pass >/dev/null 2>&1
PW_OUT="$TEST_TEMP_DIR/pw" PW_ROOT="$TEST_TEMP_DIR/plugins" OUTCOMES="timed_out pass" \
    plugin_hook_call "$P" run ans "$S/pipeline-state.json" >/dev/null 2>&1
assert_eq "[H13] try 1 timed out and was run again" "2" "$(cat "$A/runs.ans" 2>/dev/null || echo 0)"
assert_contains "[H13] try 2's own header gives try 1's outcome" "$(cat "$TEST_TEMP_DIR/pw.2" 2>/dev/null)" "### Your last output (verdict: timed_out)"
assert_contains "[H13] try 1's gives the verdict the engine recorded" "$(cat "$TEST_TEMP_DIR/pw.1" 2>/dev/null)" "### Your last output (verdict: pass)"

# ── H14 ──────────────────────────────────────────────────────────────────────
print_test_section "H14: a try after an unusable one is shown why it could not be used"
rm -f "$A/runs.ans" "$TEST_TEMP_DIR"/pw.*
PW_OUT="$TEST_TEMP_DIR/pw" PW_ROOT="$TEST_TEMP_DIR/plugins" OUTCOMES="unusable pass" \
    plugin_hook_call "$P" run ans "$S/pipeline-state.json" >/dev/null 2>&1
assert_eq "[H14] try 1 was unusable and was run again" "2" "$(cat "$A/runs.ans" 2>/dev/null || echo 0)"
assert_contains "[H14] try 2 is shown why try 1 could not be used" "$(cat "$TEST_TEMP_DIR/pw.2" 2>/dev/null)" \
    "Why your last try could not be used:
try 1"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
