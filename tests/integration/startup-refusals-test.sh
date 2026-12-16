#!/usr/bin/env bash
# tests/integration/startup-refusals-test.sh — #2748 (decided with the user
# 2026-12-16): every start-up refusal says why the same way, and the start-up
# checks run on a resumed run too (ADR-006, ADR-051, ADR-055 §7).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
RUNNER="$REPO_ROOT/core/pipeline/runner.sh"

source "$REPO_ROOT/scripts/lib/helpers.sh"
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "start-up refusals: one path that says why; checks run on resume (#2748)"
setup_test_env "startup-refusals"

export ZBUILD_VISION_GATE=off ZBUILD_CYCLES_ENABLED=0
PLUGINS_ROOT="$TEST_TEMP_DIR/plugins"
STATE_DIR="$TEST_TEMP_DIR/state"
EV="$TEST_TEMP_DIR/events/events.jsonl"
export ZBUILD_PLUGINS_ROOT="$PLUGINS_ROOT" ZBUILD_STATE_DIR="$STATE_DIR"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events" ZBUILD_EVENTS_JSONL="$EV"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
mkdir -p "$STATE_DIR" "$TEST_TEMP_DIR/events"
fixture_link_personas "$PLUGINS_ROOT"
REPO="$(setup_git_temp_repo startup-refusals-repo)"
install_template_overlay "$REPO" resume-minimal
export ZBUILD_SCOPE_OVERRIDE=1
mkdir -p "$HOME/.zbuild"; printf '%s' bootstrap > "$HOME/.zbuild/scope-override-token"

mock_plugin_factory intake agent 0 >/dev/null
mock_plugin_factory build agent 0 >/dev/null
mock_plugin_factory test tool 0 >/dev/null
RAN="$TEST_TEMP_DIR/ran"
for _s in intake test; do
    _k=agent; [[ "$_s" == test ]] && _k=tool
    cat > "$PLUGINS_ROOT/$_k/$_s/plugin.sh" <<PLUG
${_s}_run() { printf '%s\n' $_s >> "$RAN"; $(mock_result_line "$_s"); return 0; }
PLUG
done
cat > "$PLUGINS_ROOT/agent/build/plugin.sh" <<PLUG
build_run() { printf 'build\n' >> "$RAN"; : > "\${ZBUILD_STATE_DIR}/.abort.signal"; return 130; }
PLUG

_run() { # <args...> — the runner's rc, its stderr in $_err
    set +e
    _err="$(cd "$REPO" && bash "$RUNNER" --template resume-minimal --goal "startup refusals" "$@" 2>&1 >/dev/null)"; _rc=$?
    set -e
}
_ends() { jq -r 'select(.type=="pipeline.end") | .data.status' "$EV" 2>/dev/null | tr '\n' ' '; }
_fails() { jq -r 'select(.type=="pipeline.preflight.fail") | .data.reason' "$EV" 2>/dev/null | tr '\n' ' '; }

print_test_section "[G1] a refusal at start says why: event, status and stop line"
# A shared id prefix (the id-prefix check).
cp "$ZBUILD_STAGES_ROOT/build.yaml" "$TEST_TEMP_DIR/build.yaml.keep"
_px="$(awk '/^id_prefix:/{print $2}' "$ZBUILD_STAGES_ROOT/intake.yaml")"
sed -i.bak "s/^id_prefix:.*/id_prefix: $_px/" "$ZBUILD_STAGES_ROOT/build.yaml"
: > "$EV"; : > "$RAN"; _run
assert_eq "[G1] a shared id prefix refuses the run" "1" "$_rc"
assert_eq "[G1] ...emits pipeline.preflight.fail with its reason" "id_prefix " "$(_fails)"
assert_eq "[G1] ...and pipeline.end preflight_failed" "preflight_failed " "$(_ends)"
assert_eq "[G1] ...and writes the preflight_failed status" "preflight_failed|id_prefix" \
    "$(jq -r '"\(.status)|\(.reason)"' "$STATE_DIR/pipeline-state.json" 2>/dev/null)"
assert_eq "[G1] ...before any stage runs" "" "$(cat "$RAN")"
cp "$TEST_TEMP_DIR/build.yaml.keep" "$ZBUILD_STAGES_ROOT/build.yaml"
unlink "$STATE_DIR/pipeline-state.json" 2>/dev/null || true

# A stage no plugin runs (the leaf check).
mv "$PLUGINS_ROOT/tool/test" "$TEST_TEMP_DIR/test-plugin.keep"
: > "$EV"; : > "$RAN"; _run
assert_eq "[G1] a stage no plugin runs refuses the run" "1" "$_rc"
assert_contains "[G1] ...naming the stage" "$_err" "stage test runs test, which is not a plugin"
assert_eq "[G1] ...emits pipeline.preflight.fail with its reason" "unresolved_stage " "$(_fails)"
assert_eq "[G1] ...and pipeline.end preflight_failed" "preflight_failed " "$(_ends)"
assert_eq "[G1] ...and writes the preflight_failed status" "preflight_failed|unresolved_stage" \
    "$(jq -r '"\(.status)|\(.reason)"' "$STATE_DIR/pipeline-state.json" 2>/dev/null)"
assert_eq "[G1] ...before any stage runs" "" "$(cat "$RAN")"
mv "$TEST_TEMP_DIR/test-plugin.keep" "$PLUGINS_ROOT/tool/test"
unlink "$STATE_DIR/pipeline-state.json" 2>/dev/null || true

print_test_section "[G2] a resumed run is checked at start, and keeps its state when refused"
: > "$EV"; : > "$RAN"; _run
assert_eq "[G2] setup: the first run is interrupted at build" "interrupted|intake build " \
    "$(jq -r .status "$STATE_DIR/pipeline-state.json")|$(tr '\n' ' ' < "$RAN")"
cp "$STATE_DIR/pipeline-state.json" "$TEST_TEMP_DIR/state.before"
mv "$PLUGINS_ROOT/tool/test" "$TEST_TEMP_DIR/test-plugin.keep"
: > "$EV"; : > "$RAN"; _run --resume
assert_eq "[G2] a resume whose plugin is gone is refused at start" "1" "$_rc"
assert_contains "[G2] ...naming the stage" "$_err" "stage test runs test, which is not a plugin"
assert_eq "[G2] ...before any stage runs" "" "$(cat "$RAN")"
assert_eq "[G2] ...says why: pipeline.end preflight_failed" "preflight_failed " "$(_ends)"
assert_eq "[G2] ...and leaves the run's state as it was" "same" \
    "$(cmp -s "$TEST_TEMP_DIR/state.before" "$STATE_DIR/pipeline-state.json" && echo same || echo changed)"
mv "$TEST_TEMP_DIR/test-plugin.keep" "$PLUGINS_ROOT/tool/test"
cat > "$PLUGINS_ROOT/agent/build/plugin.sh" <<PLUG
build_run() { printf 'build\n' >> "\$RAN"; $(mock_result_line build); return 0; }
PLUG
sed -i.bak "s|\$RAN|$RAN|" "$PLUGINS_ROOT/agent/build/plugin.sh"
: > "$EV"; : > "$RAN"; _run --resume
assert_eq "[G2] once fixed, the run resumes from build" "0|build test " "$_rc|$(tr '\n' ' ' < "$RAN")"

cleanup_test_env
print_test_results
