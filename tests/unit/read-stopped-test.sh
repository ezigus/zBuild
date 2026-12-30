#!/usr/bin/env bash
# tests/unit/read-stopped-test.sh — a stage stopped before its model call
# returns still has the run say a read result was redacted (#2660, ADR-004).
#
# A real stage is dispatched with plugin_hook_call and stopped by its time limit
# or by a signal; the router and its hooks run for real, and the stand-in claude
# (tests/lib/read-fence-fixture.sh) never returns. The secret is made here.
# shellcheck disable=SC2329  # _said and _unsaid are called by the name a case holds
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
# shellcheck source=../../core/pipeline/cycle-orchestrator.sh
source "$REPO_ROOT/core/pipeline/cycle-orchestrator.sh"
# shellcheck source=../lib/read-fence-fixture.sh
source "$REPO_ROOT/tests/lib/read-fence-fixture.sh"
print_test_header "a stopped stage's redacted reads are still reported (#2660)"
# The time limit under test comes with no call grace (#2517).
export ZBUILD_CALL_GRACE_S=0
setup_test_env "read-stopped"
zb_rf_setup

GH="gh""p_$(printf 'a%.0s' {1..36})"
export ZBUILD_STATE_DIR="$RF_T/state"; mkdir -p "$ZBUILD_STATE_DIR/artifacts"
STATE_FILE="$ZBUILD_STATE_DIR/pipeline-state.json"
jq -n '{schema_version:1, stage_statuses:{}}' > "$STATE_FILE"

PLUGIN="$(zb_rf_plugin reader 'read-files')"
cat > "$PLUGIN/plugin.sh" <<'PL'
f_run() { ZBUILD_ROUTER_TIMEOUT=600 route_to_model T1 "ping" --skip-precondition >/dev/null; }
PL
# The call never returns: the stand-in says it is there, then waits on nothing.
cat > "$RF_MOCK/during.sh" <<DURING
: > "$RF_MOCK/hung"
exec tail -f "$RF_MOCK/never"
DURING
: > "$RF_MOCK/never"

_post() {  # <content of the read result>
    jq -cn --arg c "$1" --arg d "$RF_R" --arg f "$RF_R/scripts/a.sh" \
        '{hook_event_name:"PostToolUse", tool_name:"Read", tool_input:{file_path:$f}, cwd:$d,
          tool_response:{type:"text", file:{filePath:$f, content:$c, numLines:2, startLine:1, totalLines:2}}}' \
        > "$RF_MOCK/post.json"
}
_leak=$'around the value\nthe CI value is '"$GH"
_fresh() {
    : > "$ZBUILD_EVENTS_JSONL"; rm -f "$RF_MOCK/stderr" "$RF_MOCK/hung" "$RF_MOCK/calls"
}
_events() { grep '"router\.read\.redacted"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true; }
_warned() { grep -i 'redacted' "$RF_MOCK/stderr" 2>/dev/null | grep -v 'router\.read\.redacted' || true; }
_reap() { pkill -KILL -f "tail -f $RF_MOCK/never" 2>/dev/null || true; }
_said() {  # <bracketed tag> <label>
    assert_contains "$1 $2: a router.read.redacted event" "$(_events)" "router.read.redacted"
    assert_contains_regex "$1 $2: a warning says a read result was redacted" "$(_warned)" "[Rr]ead"
    if grep -qF -e "$GH" -e "around the value" "$RF_MOCK/stderr" "$ZBUILD_EVENTS_JSONL" 2>/dev/null; then
        assert_fail "$1 $2: without the value"
    else assert_pass "$1 $2: without the value"; fi
}
_unsaid() {  # <tag> <label>
    assert_eq "$1 $2: no event" "" "$(_events)"
    assert_eq "$1 $2: no warning" "" "$(_warned)"
}

# ── DSKILL ──────────────────────────────────────────────────────────────────
TPL="$TEST_TEMP_DIR/tpl.yaml"
printf 'stages:\n  - reader\nreader:\n  timeout_s: 12\n' > "$TPL"
export _TPL_SOURCE_FILE="$TPL"
for _case in "$_leak|_said" "plain|_unsaid"; do
    _content="${_case%|*}" _expect="${_case##*|}"
    # Given — a stage whose call had a read result (redacted, or clean) and has not returned
    _fresh; _post "$_content"
    # When — the stage is stopped by its time limit
    ( ZBUILD_CURRENT_STAGE=reader plugin_hook_call "$PLUGIN" run reader "$STATE_FILE" ) \
        >/dev/null 2>"$RF_MOCK/stderr" || true
    # Then
    assert_contains "[#2660/DSKILL-1] the time limit stopped it" \
        "$(cat "$ZBUILD_EVENTS_JSONL")" "stage.time_limit.reached"
    assert_file_exists "[#2660/DSKILL-1] ${_expect#_}: the call had not returned when stopped" "$RF_MOCK/hung"
    "$_expect" "[#2660/DSKILL-1]" "time limit, ${_expect#_}"
    # Cleanup
    _reap
done
unset _TPL_SOURCE_FILE

# ── DSSGNL ──────────────────────────────────────────────────────────────────
# _signal <trap setup> — dispatch the stage in a shell with that trap and TERM
# the shell once the call is waiting.
_signal() {
    ( eval "$1"
      plugin_hook_call "$PLUGIN" run reader "$STATE_FILE" >/dev/null ) 2>"$RF_MOCK/stderr" &
    local sh=$!
    for _ in $(seq 1 600); do [[ -e "$RF_MOCK/hung" ]] && break; kill -0 "$sh" 2>/dev/null || break; sleep 0.1; done
    kill -TERM "$sh" 2>/dev/null || true
    for _ in $(seq 1 600); do kill -0 "$sh" 2>/dev/null || break; sleep 0.1; done
    kill -KILL "$sh" 2>/dev/null || true
    wait "$sh" 2>/dev/null || true
}
_runner="trap 'plugin_stop_running; exit 143' TERM"
_cycle='_CYCLE_TRAP_CYCLE_ID=c1; _CYCLE_TRAP_ITER=1; _cycle_install_traps'
for _case in "$_leak|_said|$_runner|run" "plain|_unsaid|$_runner|run" "$_leak|_said|$_cycle|cycle"; do
    _what="${_case##*|}"; _case="${_case%|*}"; _trap="${_case##*|}"; _case="${_case%|*}"
    _expect="${_case##*|}" _content="${_case%|*}"
    # Given — a stage no map lists, whose call had a read result and has not returned
    _fresh; _post "$_content"
    # When — a signal stops the run while it waits for the stage
    _signal "$_trap"
    # Then
    assert_file_exists "[#2660/DSSGNL-1] $_what signal, ${_expect#_}: the call had not returned when stopped" "$RF_MOCK/hung"
    "$_expect" "[#2660/DSSGNL-1]" "$_what signal, ${_expect#_}"
    # Cleanup
    _reap
done

cleanup_test_env
print_test_results
exit $((FAIL > 0))
