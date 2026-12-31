#!/usr/bin/env bash
# tests/integration/router-loop-stream-capture-test.sh — a model call killed at
# its wall clock still leaves the record of what it did (#2139, #2252).
#
# Why: the router asked the CLI for one JSON envelope at the END of the call. A
# call killed at its wall clock printed nothing, so every timeout left a 0-byte
# raw output — #1844 run 36969128968 had 12 of them (build 6 × 900 s, design
# 3 × 600 s) and no way to tell what the model was doing.
#
# The stub behaves like the CLI: with `--output-format json` it prints only at
# the end; with `stream-json` it prints each step as it happens.
#
# S1 [change] a killed call's raw output holds the steps made before the kill
# S2 [change] the diagnostic event says how many turns ran and the last tool
# S3 [guard]  a call that finishes is read as before: its final result ends the
#             loop (LOOP_COMPLETE)
# S4 [change] the single-call path (route_to_model) keeps a killed call's steps
#             too
# S5 [change] ...and its diagnostic event says how many turns ran and the last
#             tool (review on #2253)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "router loop: a killed call keeps its record (#2139)"
setup_test_env "router-loop-stream-capture"
# The kill under test comes at the limit: no call grace (#2517, ADR-021).
export ZBUILD_CALL_GRACE_S=0

export ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state" ZBUILD_ARTIFACT_DIR="$TEST_TEMP_DIR/state/artifacts"
export ZBUILD_RUN_ID="stream-capture-$$"
mkdir -p "$ZBUILD_ARTIFACT_DIR/stage-io"
mkdir -p "$HOME/.zbuild"; printf 'bootstrap' > "$HOME/.zbuild/scope-override-token"
REPO="$TEST_TEMP_DIR/repo"; mkdir -p "$REPO"
( cd "$REPO" && git init -q && git config user.email t@t && git config user.name t \
    && echo seed > seed.txt && git add seed.txt && git commit -q -m seed ) >/dev/null

# _stub <mode> — hang: three steps then hang; done: three steps then a result.
_stub() {
    cat > "$TEST_TEMP_DIR/bin/claude" <<MOCK
#!/usr/bin/env bash
cat >/dev/null
stream=0; for a in "\$@"; do [[ "\$a" == stream-json ]] && stream=1; done
step() { [[ \$stream -eq 1 ]] && printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"%s","input":{}}]}}\n' "\$1"; }
step Read; step Edit; step Bash
if [[ "$1" == hang ]]; then : > "$TEST_TEMP_DIR/hung"; sleep 600; exit 0; fi
printf '{"type":"result","subtype":"success","is_error":false,"result":"done\\\\nLOOP_COMPLETE","num_turns":3,"usage":{"input_tokens":1,"output_tokens":1}}\n'
MOCK
    chmod +x "$TEST_TEMP_DIR/bin/claude"
}
cat > "$TEST_TEMP_DIR/template.yaml" <<'YAML'
id: standard
name: Standard Pipeline
extends: null
stages:
  - id: build
    io:
      destinations: [file]
YAML
printf 'build prompt\n' > "$TEST_TEMP_DIR/prompt.txt"
# _timed <label> <cmd...> — runs <cmd> in the background on a fresh timer dir;
# a hung call's limit is fired as soon as the call hangs and its limit is armed
# (ADR-012 §3), never waited out; the run is waited for with a bound.
_timed() {
    export _ZB_TEST_TIMER_DIR="$TEST_TEMP_DIR/timer-$1"; mkdir -p "$_ZB_TEST_TIMER_DIR"; shift
    : > "$ZBUILD_EVENTS_JSONL"
    "$@" & local p=$!
    if [[ "$_MODE" == hang ]]; then
        wait_for_file "$TEST_TEMP_DIR/hung" && wait_for_file "$_ZB_TEST_TIMER_DIR/call.armed" && zb_test_timer_fire call
    fi
    wait_for_exit "$p" 400 >/dev/null 2>&1
    unset _ZB_TEST_TIMER_DIR
}
_drive() {
    (
        source "$REPO_ROOT/core/event-bus/event-bus.sh"
        source "$REPO_ROOT/core/pipeline/template.sh"
        source "$REPO_ROOT/core/output/stage-io.sh"
        source "$REPO_ROOT/core/router/route.sh"
        export ZBUILD_SCOPE_OVERRIDE=1 ZBUILD_ROUTER_TIMEOUT=600 ZBUILD_ROUTER_RETRIES=0
        load_template "$TEST_TEMP_DIR/template.yaml" >/dev/null 2>&1
        export ZBUILD_CURRENT_STAGE=build
        route_to_model_loop T2 "$TEST_TEMP_DIR/prompt.txt" "$REPO"
    ) >/dev/null 2>&1
}

print_test_section "S1/S2: a killed call"
_MODE=hang; _stub hang; _timed s1 _drive
DIAG="$(jq -c 'select(.type=="router.loop.iter.error.diagnostic")' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | tail -1)"
RAW="$(jq -r '.data.raw_json_path // empty' <<< "$DIAG" 2>/dev/null)"
assert_contains "fixture: the call was stopped at its limit" "$DIAG" '"rc":"124"'
assert_eq "[S1] the raw output holds the three steps made before the kill" "3" \
    "$(grep -c '"type":"assistant"' "$RAW" 2>/dev/null || true)"
assert_eq "[S2] the diagnostic says 3 turns ran" "3" "$(jq -r '.data.num_turns // empty' <<< "$DIAG" 2>/dev/null)"
assert_eq "[S2] ...and names the last tool" "Bash" "$(jq -r '.data.last_tool // empty' <<< "$DIAG" 2>/dev/null)"

print_test_section "S3: a call that finishes"
_MODE=done; _stub done; _timed s3 _drive
assert_contains "[S3] the final result still ends the loop" \
    "$(jq -c 'select(.type=="loop.complete")' "$ZBUILD_EVENTS_JSONL" 2>/dev/null)" "done_sentinel"

print_test_section "S4: the single-call path"
_single() {
(
    source "$REPO_ROOT/core/event-bus/event-bus.sh"
    source "$REPO_ROOT/core/pipeline/template.sh"
    source "$REPO_ROOT/core/output/stage-io.sh"
    source "$REPO_ROOT/core/router/route.sh"
    export ZBUILD_SCOPE_OVERRIDE=1 ZBUILD_ROUTER_TIMEOUT=600 ZBUILD_ROUTER_RETRIES=0
    load_template "$TEST_TEMP_DIR/template.yaml" >/dev/null 2>&1
    export ZBUILD_CURRENT_STAGE=build
    route_to_model T2 "judge this"
) >/dev/null 2>&1
}
_MODE=hang; _stub hang; _timed s4 _single
_SD="$(jq -c 'select(.type=="router.error.diagnostic")' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | tail -1)"
assert_eq "[S5] the single-call diagnostic says 3 turns ran" "3" "$(jq -r '.data.num_turns // empty' <<< "$_SD" 2>/dev/null)"
assert_eq "[S5] ...and names the last tool" "Bash" "$(jq -r '.data.last_tool // empty' <<< "$_SD" 2>/dev/null)"
assert_eq "[S4] the single-call raw output holds the three steps" "3" \
    "$(grep -c '"type":"assistant"' "$ZBUILD_ARTIFACT_DIR/stage-io/build-sync-error.raw-claude-output.json" 2>/dev/null || true)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
