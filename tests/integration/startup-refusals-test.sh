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

print_test_section "[G3] default state layout: a refusal leaves nothing a later run reads"
# Real runs set neither ZBUILD_STATE_DIR nor ZBUILD_STATE_FILE: each run's state
# is under the root, found through <root>/latest. A refusal's stub at the root's
# pipeline-state.json would be read first and hide the run to resume.
ROOT="$TEST_TEMP_DIR/root"; mkdir -p "$ROOT"
cat > "$PLUGINS_ROOT/agent/build/plugin.sh" <<PLUG
build_run() { printf 'build\n' >> "$RAN"; : > "\${ZBUILD_STATE_DIR}/.abort.signal"; return 130; }
PLUG
_runroot() { set +e; _err="$(cd "$REPO" && env -u ZBUILD_STATE_DIR ZBUILD_STATE_ROOT="$ROOT" \
    bash "$RUNNER" --template resume-minimal --issue "$_G3_ISSUE" "$@" 2>&1 >/dev/null)"; _rc=$?; set -e; }
_G3_ISSUE="$(zb_test_issue)"
: > "$RAN"; _runroot
assert_eq "[G3] setup: the first run is interrupted at build" "intake build " "$(tr '\n' ' ' < "$RAN")"
mv "$PLUGINS_ROOT/tool/test" "$TEST_TEMP_DIR/test-plugin.keep"
: > "$RAN"; _runroot
assert_eq "[G3] a run whose plugin is gone is refused at start" "1|" "$_rc|$(tr '\n' ' ' < "$RAN")"
mv "$TEST_TEMP_DIR/test-plugin.keep" "$PLUGINS_ROOT/tool/test"
cat > "$PLUGINS_ROOT/agent/build/plugin.sh" <<PLUG
build_run() { printf 'build\n' >> "$RAN"; $(mock_result_line build); return 0; }
PLUG
: > "$RAN"; _runroot
assert_eq "[G3] once fixed, the next run resumes the interrupted one" "0|build test " "$_rc|$(tr '\n' ' ' < "$RAN")"

print_test_section "[G4] every start-up refusal, fresh and resumed, is recorded the same way"
# The five start-up refusals (#2748): each, on a fresh run and on a resume,
# exits 1 before any stage runs, emits pipeline.preflight.fail with its reason
# and pipeline.end preflight_failed, and shows the end banner. A fresh run's
# stub names the reason; a resumed run's state is left as it was.
_fault() { # <cause> — break the fixture the way <cause> refuses
    case "$1" in
        id_prefix) sed -i.bak "s/^id_prefix:.*/id_prefix: $_px/" "$ZBUILD_STAGES_ROOT/build.yaml" ;;
        unresolved_stage) mv "$PLUGINS_ROOT/tool/test" "$TEST_TEMP_DIR/test-plugin.keep" ;;
        contract_violation) printf 'inputs:\n  - id: old_input\n    required: true\n' >> "$ZBUILD_STAGES_ROOT/build.yaml" ;;
        startup_preflight) printf 'personas:\n  main: no-such-persona\n' >> "$ZBUILD_STAGES_ROOT/build.yaml" ;;
        vision_missing) export ZBUILD_VISION_GATE=enforce ;;
        vision_invalid) export ZBUILD_VISION_GATE=enforce; mkdir -p "$REPO/.zbuild"; { printf 'word %.0s' {1..400}; printf '\n'; } > "$REPO/.zbuild/vision.md" ;; # over the 300-word cap
    esac
}
_mend() {
    cp "$TEST_TEMP_DIR/build.yaml.keep" "$ZBUILD_STAGES_ROOT/build.yaml"
    [[ -d "$TEST_TEMP_DIR/test-plugin.keep" ]] && mv "$TEST_TEMP_DIR/test-plugin.keep" "$PLUGINS_ROOT/tool/test"
    export ZBUILD_VISION_GATE=off
    [[ -f "$REPO/.zbuild/vision.md" ]] && unlink "$REPO/.zbuild/vision.md"
    return 0
}
_run4() { # <state dir> <args...> — rc in $_rc, stdout and stderr in $_out
    local _sd="$1"; shift
    set +e; _out="$(cd "$REPO" && ZBUILD_STATE_DIR="$_sd" bash "$RUNNER" --template resume-minimal --goal "g4" "$@" 2>&1)"; _rc=$?; set -e
}
cat > "$PLUGINS_ROOT/agent/build/plugin.sh" <<PLUG
build_run() { printf 'build\n' >> "$RAN"; : > "\${ZBUILD_STATE_DIR}/.abort.signal"; return 130; }
PLUG
S4="$TEST_TEMP_DIR/state4"; mkdir -p "$S4"
: > "$RAN"; _run4 "$S4"
assert_eq "[G4] setup: a run interrupted at build" "interrupted" "$(jq -r .status "$S4/pipeline-state.json")"
cp "$S4/pipeline-state.json" "$TEST_TEMP_DIR/state4.before"
for _c in id_prefix unresolved_stage contract_violation startup_preflight vision_missing vision_invalid; do
    _fault "$_c"
    _sf="$TEST_TEMP_DIR/fresh-$_c"; mkdir -p "$_sf"
    : > "$EV"; : > "$RAN"; _run4 "$_sf"
    assert_eq "[G4] $_c, fresh: refused before any stage, recorded with its reason" \
        "1||$_c |preflight_failed |preflight_failed|$_c" \
        "$_rc|$(cat "$RAN")|$(_fails)|$(_ends)|$(jq -r '"\(.status)|\(.reason)"' "$_sf/pipeline-state.json" 2>/dev/null)"
    assert_contains "[G4] $_c, fresh: the end banner says so" "$_out" "Pipeline preflight_failed"
    : > "$EV"; : > "$RAN"; _run4 "$S4" --resume
    assert_eq "[G4] $_c, resumed: refused before any stage, recorded with its reason" \
        "1||$_c |preflight_failed " "$_rc|$(cat "$RAN")|$(_fails)|$(_ends)"
    assert_contains "[G4] $_c, resumed: the end banner says so" "$_out" "Pipeline preflight_failed"
    assert_eq "[G4] $_c, resumed: the run's state is left as it was" "same" \
        "$(cmp -s "$TEST_TEMP_DIR/state4.before" "$S4/pipeline-state.json" && echo same || echo changed)"
    _mend
done

print_test_section "[G5] a resume started by zbuild pipeline resume, refused, is not left marked running"
_rid="$(jq -r .run_id "$S4/pipeline-state.json")"
mv "$PLUGINS_ROOT/tool/test" "$TEST_TEMP_DIR/test-plugin.keep"
: > "$EV"; : > "$RAN"
set +e; _out="$(cd "$REPO" && ZBUILD_STATE_DIR="$S4" bash "$REPO_ROOT/scripts/zbuild" pipeline resume \
    --run-id "$_rid" --template resume-minimal 2>&1)"; _rc=$?; set -e
assert_eq "[G5] the resume is refused before any stage" "1|" "$_rc|$(cat "$RAN")"
assert_eq "[G5] ...the run's state is left as it was, not marked in_progress" "same" \
    "$(cmp -s "$TEST_TEMP_DIR/state4.before" "$S4/pipeline-state.json" && echo same || jq -r .status "$S4/pipeline-state.json")"
assert_eq "[G5] ...and its pipeline.end carries the run's id" "$_rid" \
    "$(jq -r 'select(.type=="pipeline.end") | .data.run_id' "$EV" 2>/dev/null)"
_mend

# A fresh run refused where an earlier run's state lies names itself, not that run.
mv "$PLUGINS_ROOT/tool/test" "$TEST_TEMP_DIR/test-plugin.keep"
: > "$EV"; _out="$(cd "$REPO" && ZBUILD_STATE_DIR="$S4" ZBUILD_RUN_ID=g5-fresh-run bash "$RUNNER" \
    --template resume-minimal --goal g5 --no-resume 2>&1)" || true
assert_eq "[G5] a refused fresh run's pipeline.end carries its own id, not the earlier run's" "g5-fresh-run" \
    "$(jq -r 'select(.type=="pipeline.end") | .data.run_id' "$EV" 2>/dev/null)"
_mend

cleanup_test_env
print_test_results
