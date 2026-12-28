#!/usr/bin/env bash
# tests/unit/route-time-up-not-done-test.sh — a call its hook told that its time
# is up does not end done, whatever its reply says (ADR-021, amended
# 2026-11-14, #2543; ADR-054 §5).
#
# Why: on #1700 run 43617030653 test-author's calls in rounds 1 and 2 reached
# their time limit, were told "give your final reply now", replied
# LOOP_COMPLETE, and the stage passed having written no test. Two rounds were
# lost before the test stage found the tests missing.
#
# T1 [change] a call told its time is up, ending with its done word, ends
#             router_timeout — timed_out — so the engine runs the next try
# T2 [guard]  a call never told, ending with its done word, ends done_sentinel
# T3 [change] a call killed at its grace that was told, its reply ending with its
#             done word, ends router_timeout too (no longer honoured as done)
# T4 [change] (#2888) the router reads the mark the hook writes when it refuses
#             a tool for time, and only then: never words in the stream
# T5 [change] the refusal shown as a list of text blocks is found too
# T6 [change] (#2888) a call that only read the hook's words (a tool result
#             holding them: it read tool-hook.sh) was never told: it ends done
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a call told its time is up is not done (#2543)"
setup_test_env "route-time-up-not-done"

export ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/events/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"
mkdir -p "$ZBUILD_EVENTS_DIR" "$ZBUILD_STATE_DIR/artifacts/stage-io"
export HOME="$TEST_TEMP_DIR/home"; mkdir -p "$HOME/.zbuild"
printf '%s' "bootstrap" > "$HOME/.zbuild/scope-override-token"
export ZBUILD_SCOPE_OVERRIDE=1
unset ZBUILD_RUN_ID ZBUILD_ROUTER_RETRIES 2>/dev/null || true

REPO="$(setup_git_temp_repo "time-up")"

# The refusal the hook really writes once a call's deadline has passed.
REFUSAL="$(bash "$REPO_ROOT/core/router/tool-hook.sh" --done-word LOOP_COMPLETE 1 "" \
    <<< '{"tool_name":"Bash","tool_input":{"command":"ls"}}' | jq -r '.hookSpecificOutput.permissionDecisionReason')"
export REFUSAL

mkdir -p "$TEST_TEMP_DIR/bin"
# The model, at its outside edge (ADR-012): a fake Claude Code that, for a tool
# call, runs the PreToolUse hook its --settings name, as Claude Code does, at
# the moment the call's time limit has passed (its deadline argument set to a
# past second), and shows the hook's refusal as the tool's result; then a final
# result whose text ends with the done word.
# MOCK_TOLD: none | hook | blocks (the hook's refusal as text blocks) | read (a
# tool result that only holds the hook's words: no hook runs). MOCK_RC: the
# exit code (124: killed).
cat > "$TEST_TEMP_DIR/bin/claude" <<'MOCK'
#!/usr/bin/env bash
_set=""; while (( $# )); do [[ "$1" == --settings ]] && _set="$2"; shift; done
_refuse() { local c; c="$(jq -r '.hooks.PreToolUse[0].hooks[0].command' "$_set")"; eval "set -- $c"
    local -a a=("$@"); a[${#a[@]}-2]=1
    "${a[@]}" <<< '{"tool_name":"Bash","tool_input":{"command":"ls"}}' | jq -r '.hookSpecificOutput.permissionDecisionReason'; }
case "${MOCK_TOLD:-none}" in
    hook)   jq -cn --arg c "$(_refuse)" '{type:"user", message:{role:"user", content:[{type:"tool_result", tool_use_id:"t1", is_error:true, content:$c}]}}' ;;
    blocks) jq -cn --arg c "$(_refuse)" '{type:"user", message:{role:"user", content:[{type:"tool_result", tool_use_id:"t1", is_error:true, content:[{type:"text", text:$c}]}]}}' ;;
    read)   jq -cn --arg c "$REFUSAL" '{type:"user", message:{role:"user", content:[{type:"tool_result", tool_use_id:"t1", content:("why=\"" + $c + "\"")}]}}' ;;
esac
jq -cn --arg r $'I wrote my notes.\nLOOP_COMPLETE' '{type:"result", subtype:"success", is_error:false, result:$r, usage:{input_tokens:1, output_tokens:1}}'
exit "${MOCK_RC:-0}"
MOCK
chmod +x "$TEST_TEMP_DIR/bin/claude"
export PATH="$TEST_TEMP_DIR/bin:$PATH"

# shellcheck source=../../core/router/route.sh
source "$REPO_ROOT/core/router/route.sh"
# shellcheck source=../../scripts/lib/router-rc-classify.sh
source "$REPO_ROOT/scripts/lib/router-rc-classify.sh"

PROMPT="$TEST_TEMP_DIR/prompt.txt"; echo "do the work" > "$PROMPT"
_try() {   # <told> [rc]
    _ROUTE_LOOP_TERMINATED_REASON=""
    MOCK_TOLD="$1" MOCK_RC="${2:-0}" route_to_model_loop T2 "$PROMPT" "$REPO" >/dev/null 2>&1
    _RC=$?
}

print_test_section "T1: told its time is up, it is not done"
_try hook
assert_eq "[T1] the try ends router_timeout" "router_timeout" "${_ROUTE_LOOP_TERMINATED_REASON:-}"
assert_eq "[T1] ...which is timed_out" "timed_out" "$(router_reason_disposition router_timeout)"
assert_eq "[T1] ...and returns 0, as a timeout does" "0" "$_RC"

print_test_section "T2: never told, its done word is taken"
_try none
assert_eq "[T2] the try ends done_sentinel" "done_sentinel" "${_ROUTE_LOOP_TERMINATED_REASON:-}"

print_test_section "T3: killed after being told, it is not done"
_try hook 124
assert_eq "[T3] the try ends router_timeout" "router_timeout" "${_ROUTE_LOOP_TERMINATED_REASON:-}"
_try none 124
assert_eq "[T3] killed but never told, its done word is still taken" "done_sentinel" "${_ROUTE_LOOP_TERMINATED_REASON:-}"

print_test_section "T4: the router reads the hook's own mark"
_mk="$TEST_TEMP_DIR/told.mark"; : > "$_mk"
bash "$REPO_ROOT/core/router/tool-hook.sh" --told "$_mk" "$(( $(date +%s) + 3600 ))" "" <<< '{"tool_name":"Bash","tool_input":{"command":"ls"}}' > /dev/null
_before="$([[ -s "$_mk" ]] && echo marked || echo clear)"
bash "$REPO_ROOT/core/router/tool-hook.sh" --told "$_mk" 1 "" <<< '{"tool_name":"Bash","tool_input":{"command":"ls"}}' > /dev/null
assert_eq "[T4] the hook marks the call only when it refuses a tool for time" "clear|marked" "$_before|$([[ -s "$_mk" ]] && echo marked || echo clear)"

print_test_section "T5: the refusal as text blocks"
_try blocks
assert_eq "[T5] the try ends router_timeout" "router_timeout" "${_ROUTE_LOOP_TERMINATED_REASON:-}"

print_test_section "T6: a call that only read the hook's words was never told"
_try read
assert_eq "[T6] the try ends done_sentinel" "done_sentinel" "${_ROUTE_LOOP_TERMINATED_REASON:-}"
_try read 124
assert_eq "[T6] ...killed, its done word is still taken" "done_sentinel" "${_ROUTE_LOOP_TERMINATED_REASON:-}"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
