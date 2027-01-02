#!/usr/bin/env bash
# tests/unit/read-stopped-test.sh — a stage stopped before its model call
# returns still has the run say a read result was redacted or withheld (#2660,
# ADR-004).
#
# A real stage is dispatched with plugin_hook_call, or a real map with
# map_group_run, and stopped by its time limit or by a signal; the router and its hooks run for real, and the stand-in claude
# (tests/lib/read-fence-fixture.sh) never returns. The secret is made here.
# shellcheck disable=SC2329  # _said, _held and _unsaid are called by the name a case holds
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
# shellcheck source=../../core/orch/contract.sh
source "$REPO_ROOT/core/orch/contract.sh"
# shellcheck source=../../core/pipeline/strategies/map.sh
source "$REPO_ROOT/core/pipeline/strategies/map.sh"
# shellcheck source=../lib/read-fence-fixture.sh
source "$REPO_ROOT/tests/lib/read-fence-fixture.sh"
print_test_header "a stopped stage's redacted and withheld reads are still reported (#2660)"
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
# Each case is a run of its own: no record an earlier case left is found.
_fresh() {
    rm -rf "${ZBUILD_STATE_DIR:?}"; mkdir -p "$ZBUILD_STATE_DIR/artifacts"
    jq -n '{schema_version:1, stage_statuses:{}}' > "$STATE_FILE"
    : > "$ZBUILD_EVENTS_JSONL"; rm -f "$RF_MOCK/stderr" "$RF_MOCK/hung" "$RF_MOCK/calls"
}
_events() { grep '"router\.read\.redacted"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true; }
# The warning's lines that say <word>, the event's own name aside.
_warned() { grep -i "$1" "$RF_MOCK/stderr" 2>/dev/null | grep -v 'router\.read\.redacted' || true; }
_reap() { pkill -KILL -f "tail -f $RF_MOCK/never" 2>/dev/null || true; rm -rf "${RF_MOCK:?}/badjq"; }
# A check that cannot run: what the read returned is withheld.
_bad_jq() { mkdir -p "$RF_MOCK/badjq"; printf '#!/usr/bin/env bash\nexit 5\n' > "$RF_MOCK/badjq/jq"; chmod +x "$RF_MOCK/badjq/jq"; }
_no_value() {  # <tag> <label>
    if grep -qF -e "$GH" -e "around the value" "$RF_MOCK/stderr" "$ZBUILD_EVENTS_JSONL" 2>/dev/null; then
        assert_fail "$1 $2: without any of the result"
    else assert_pass "$1 $2: without any of the result"; fi
}
_said() {  # <bracketed tag> <label> — redacted
    # A withheld result has the same event type, so the event must not say that.
    if [[ "$(_events)" != *router.read.redacted* || "$(_events)" == *withheld* ]]; then
        assert_fail "$1 $2: a router.read.redacted event saying redacted, not withheld" "$(_events)"
    else assert_pass "$1 $2: a router.read.redacted event saying redacted, not withheld"; fi
    assert_contains_regex "$1 $2: a warning says a result was redacted" "$(_warned redacted)" "[Rr]ead"
    _no_value "$1" "$2"
}
_held() {  # <bracketed tag> <label> — withheld
    assert_contains "$1 $2: a router.read.redacted event saying it was withheld" "$(_events)" "withheld"
    assert_contains_regex "$1 $2: a warning says a result was withheld" "$(_warned withheld)" "[Rr]ead"
    _no_value "$1" "$2"
}
_unsaid() {  # <tag> <label>
    assert_eq "$1 $2: no event" "" "$(_events)"
    assert_eq "$1 $2: no warning" "" "$(_warned redacted)$(_warned withheld)"
}

# ── DSKILL ──────────────────────────────────────────────────────────────────
TPL="$TEST_TEMP_DIR/tpl.yaml"
# No retry: a retried stage waits out the limit a second time, which doubles each
# case and changes nothing it checks.
printf 'stages:\n  - reader\nreader:\n  timeout_s: 8\n  retry: 0\n' > "$TPL"
export _TPL_SOURCE_FILE="$TPL"
# _timed_out <tag> <label> <expect> — stop the stage by its time limit.
_timed_out() {
    # When — the stage is stopped by its time limit
    ( ZBUILD_CURRENT_STAGE=reader plugin_hook_call "$PLUGIN" run reader "$STATE_FILE" ) \
        >/dev/null 2>"$RF_MOCK/stderr" || true
    # Then
    assert_contains "$1 $2: the time limit stopped it" "$(cat "$ZBUILD_EVENTS_JSONL")" "stage.time_limit.reached"
    assert_file_exists "$1 $2: the call had not returned when stopped" "$RF_MOCK/hung"
    "$3" "$1" "$2"
}
# Given — a stage whose call had a read result redacted and has not returned
_fresh; _post "$_leak"
_timed_out "[#2660/DSKILL-2]" "time limit, redacted" _said
# Cleanup
_reap
# Given — the same, the read held no secret
_fresh; _post plain
_timed_out "[#2660/DSKILL-2]" "time limit, clean" _unsaid
# Cleanup
_reap

# ── DSKLWH ──────────────────────────────────────────────────────────────────
# Given — a stage whose call had a read result withheld and has not returned
_fresh; _bad_jq; _post "$_leak"
_timed_out "[#2660/DSKLWH-2]" "time limit, withheld" _held
# Cleanup
_reap
unset _TPL_SOURCE_FILE

# ── DSSGNL DSSGWH DSMPSG DSMPWH ─────────────────────────────────────────────
# _signal <trap setup> <command>... — run the command in a shell with that trap
# and TERM the shell once the call is waiting.
_signal() {
    ( eval "$1"; shift; "$@" >/dev/null ) 2>"$RF_MOCK/stderr" &
    local sh=$!
    for _ in $(seq 1 600); do [[ -e "$RF_MOCK/hung" ]] && break; kill -0 "$sh" 2>/dev/null || break; sleep 0.1; done
    kill -TERM "$sh" 2>/dev/null || true
    for _ in $(seq 1 600); do kill -0 "$sh" 2>/dev/null || break; sleep 0.1; done
    kill -KILL "$sh" 2>/dev/null || true
    wait "$sh" 2>/dev/null || true
}
_runner="trap 'plugin_stop_running; exit 143' TERM"
_cycle='_CYCLE_TRAP_CYCLE_ID=c1; _CYCLE_TRAP_ITER=1; _cycle_install_traps'
_stage=(plugin_hook_call "$PLUGIN" run reader "$STATE_FILE")

# Given — a stage no map lists, whose call had a read result redacted and has
# not returned
for _case in "runner|$_runner" "cycle|$_cycle"; do
    _fresh; _post "$_leak"
    # When — a signal stops the run while it waits for the stage
    _signal "${_case#*|}" "${_stage[@]}"
    # Then
    assert_file_exists "[#2660/DSSGNL-2] ${_case%%|*} signal: the call had not returned when stopped" "$RF_MOCK/hung"
    _said "[#2660/DSSGNL-2]" "${_case%%|*} signal"
    # Cleanup
    _reap
done
# Given — the same, the read held no secret
_fresh; _post plain
# When
_signal "$_runner" "${_stage[@]}"
# Then
assert_file_exists "[#2660/DSSGNL-2] clean read: the call had not returned when stopped" "$RF_MOCK/hung"
_unsaid "[#2660/DSSGNL-2]" "clean read"
# Cleanup
_reap

# Given — a stage no map lists, whose call had a read result withheld and has
# not returned
for _case in "runner|$_runner" "cycle|$_cycle"; do
    _fresh; _bad_jq; _post "$_leak"
    # When — a signal stops the run while it waits for the stage
    _signal "${_case#*|}" "${_stage[@]}"
    # Then
    assert_file_exists "[#2660/DSSGWH-2] ${_case%%|*} signal: the call had not returned when stopped" "$RF_MOCK/hung"
    _held "[#2660/DSSGWH-2]" "${_case%%|*} signal"
    # Cleanup
    _reap
done

# A map of one member, run by the engine's own map_group_run. The member marks
# its end, so a case never runs into the one before it.
# It runs in a process of its own, so it loads the router as a plugin does.
export RF_MOCK RF_REPO_ROOT="$REPO_ROOT"
MEMBER="$(zb_rf_plugin lensa 'read-files')"
cat > "$MEMBER/plugin.sh" <<'PL'
source "$RF_REPO_ROOT/core/router/route.sh"
f_run() {
    ZBUILD_ROUTER_TIMEOUT=600 route_to_model T1 "ping" --skip-precondition >/dev/null || true
    : > "$RF_MOCK/ended"
}
PL
export _TPL_MAP_ELEMENTS_lenses=lensa _TPL_MAP_MAX_lenses=1
_map=(map_group_run lenses "$STATE_FILE" "$TEST_TEMP_DIR/plugins")
_end_member() {
    _reap
    for _ in $(seq 1 600); do [[ -e "$RF_MOCK/ended" ]] && break; sleep 0.1; done
    rm -f "$RF_MOCK/ended"
    # The pool is named by this shell's pid, the same in every case: the stopped
    # map's is removed, so the next one never reads its results.
    rm -rf "${TMPDIR:-/tmp}/zbuild-pool-map-lenses-$$"*
}
# The plan's report names the stage it reads the log of.
_named() {  # <label>
    assert_contains "$1: the event names the member's stage" "$(_events)" '"lensa"'
}

# Given — a map whose member's call had a read result redacted and has not returned
_fresh; _post "$_leak"
# When — a signal stops the run while it waits for the map
_signal "$_runner" "${_map[@]}"
# Then
assert_file_exists "[#2660/DSMPSG-2] the member's call had not returned when stopped" "$RF_MOCK/hung"
_said "[#2660/DSMPSG-2]" "map"
_named "map, redacted"
# Cleanup
_end_member
# Given — the same, the member's read held no secret
_fresh; _post plain
# When
_signal "$_runner" "${_map[@]}"
# Then
assert_file_exists "[#2660/DSMPSG-2] clean read: the member's call had not returned when stopped" "$RF_MOCK/hung"
_unsaid "[#2660/DSMPSG-2]" "map, clean read"
# Cleanup
_end_member

# Given — a map whose member's call had a read result withheld and has not returned
_fresh; _bad_jq; _post "$_leak"
# When — a signal stops the run while it waits for the map
_signal "$_runner" "${_map[@]}"
# Then
assert_file_exists "[#2660/DSMPWH-2] the member's call had not returned when stopped" "$RF_MOCK/hung"
_held "[#2660/DSMPWH-2]" "map"
_named "map, withheld"
# Cleanup
_end_member

cleanup_test_env
print_test_results
exit $((FAIL > 0))
