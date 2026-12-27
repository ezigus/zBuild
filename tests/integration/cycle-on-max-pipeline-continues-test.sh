#!/usr/bin/env bash
# Integration: ADR-021 v2 (#527/#528) + #766 — when a cycle exhausts
# max_iterations with on_max=continue, the runner MUST emit cycle.unconverged
# and proceed to the next dispatch unit. pipeline.abort (EXIT trap) must NOT
# fire — only pipeline.end status=failed is the correct terminal event.
#
# Dogfood evidence: run_id 20260608223447-42915 showed pipeline.abort firing
# directly after cycle.complete reason=max_iterations, with no cycle.unconverged
# event between them. The architect analysis confirmed runner.sh:1278-1298 IS
# the documented continue path; the bug is a `set -e` trip somewhere between
# the cycle return and that line. This test reproduces that bug end-to-end
# through the runner (not just the orchestrator).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "cycle on_max=continue → runner continues to next cycle (#766)"
setup_test_env "cycle-on-max-pipeline-continues"

# #1921 follow-up: the runner resolves repo_root from CWD, so a --goal run
# started from the working checkout snapshots zbuild/state/goal-<hash> into it.
# Measured in an isolated clone: a full suite went from 0 state refs to 2, both
# goal refs, and this file produced one of them. The issue-keyed sweep missed
# these because it looked for issue identity.
_ZB_REPO="$(zb_test_repo cycle-on-max)"
_ZB_GOAL="$(zb_test_goal on-max-continue)"

PLUGINS_ROOT="$TEST_TEMP_DIR/plugins"
STATE_DIR="$TEST_TEMP_DIR/state"
EVENTS_JSONL="$TEST_TEMP_DIR/events/events.jsonl"
export ZBUILD_PLUGINS_ROOT="$PLUGINS_ROOT"
export ZBUILD_STATE_DIR="$STATE_DIR"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$EVENTS_JSONL"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_CYCLES_ENABLED=1
mkdir -p "$STATE_DIR" "$TEST_TEMP_DIR/events"

# ─── Stub plugins (every required role) ──────────────────────────────────
# #979: standard.yaml retired → drive the shipped default simple.yaml. The
# on_max=continue continue-past-exhaustion mechanic is identical. #2369: the
# exhausting loop is build_test_cycle (on_max: continue in simple.yaml), forced by
# a test stub that never passes; delivery_loop then runs out of rounds too
# (on_max: continue in the overlay, #2241), and the runner walks past it to
# review_lenses → pr.
_make_plugin() {
    local id="$1" rc="${3:-0}"   # $2 is no longer read: a stage is its stage file
    # #1850/#2366: a contract-3 stage stub (JSON primary, an outcome of pass on
    # rc 0 and broken otherwise) — mock_plugin_factory's.
    mock_plugin_factory "$id" agent "$rc" "" >/dev/null
}

# _fill_writer <plugin.sh> — point the stub at the engine's result writer. The
# stub bodies are quoted heredocs, so the path is filled in afterwards.
_fill_writer() {
    sed -e "s|@STAGE_RESULT_LIB@|$REPO_ROOT/scripts/lib/stage-result.sh|" \
        -e "s|@RECORD_FIXTURES@|$REPO_ROOT/tests/lib/record-fixtures.sh|" "$1" > "$1.tmp" && mv "$1.tmp" "$1"
}

# _records_stub <id> <creates> <sees> [turn args…] — a stub stage that keeps
# records as the real one does (audit D: a member runs when something waits on
# it): its records file declared, and each run its turn (zb_test_turn) —
# answering what waits on it, with [turn args…] (make a record once, or hold
# a finding open).
_records_stub() {
    local id="$1" cr="$2" se="$3" dir="$PLUGINS_ROOT/agent/$1"; shift 3
    printf '  - id: %s_records\n    path: ${artifact_dir}/%s-output.json\n    type: stage-output.json@1\n    format: json\n    required: false\nrecords:\n  creates: [%s]\n  answers: [%s]\n' \
        "${id//-/_}" "$id" "$cr" "$se" >> "$dir/manifest.yaml"
    zb_test_stage_of "$dir/manifest.yaml"
    cat > "$dir/plugin.sh" <<PLUG
${id//-/_}_run() {
    local _art; _art="\${ZBUILD_ARTIFACT_DIR:-\$(dirname "\$2")/artifacts}"; mkdir -p "\$_art"
    source "@STAGE_RESULT_LIB@"; source "@RECORD_FIXTURES@"
    # #2754: its turn first (it looks at its file as it was), then its verdict, ahead of the records.
    zb_test_turn "\$_art" $id $*
    stage_result_write "\$_art/${id}-output.json" pass "stub $id"
}
PLUG
    _fill_writer "$dir/plugin.sh"
}

# A test stage that ALWAYS reports fail (outcome fail, rc 0) and keeps a finding
# for build open in its records file, so build_test_cycle never converges (audit
# C1: a loop ends by its records) and runs out of rounds with on_max=continue —
# the exhaustion under test. (A stub that returned non-zero would be `broken`,
# which halts.)
_make_failing_test_plugin() {
    local dir="$PLUGINS_ROOT/agent/test"
    mkdir -p "$dir"
    cat > "$dir/manifest.yaml" <<'EOF'
id: test
name: Test test (always fails)
kind: agent
version: 0.0.1
id_prefix: TE
records:
  creates: [finding]
  answers: [change]
hooks:
  run: test_stage_run
requires:
  core:
    - redaction
provides:
  role: tester
  output: 1
outputs:
  - id: test_summary
    path: ${artifact_dir}/test-summary.md
    type: test-summary.md@1
    format: markdown
    required: false
    summary: true
  - id: test_out
    path: ${artifact_dir}/test-output.json
    type: test-out.json@1
    format: json
    required: true
    primary: true
  - id: test_records
    path: ${artifact_dir}/test-output.json
    type: stage-output.json@1
    format: json
    required: false
EOF
    zb_test_stage_of "$dir/manifest.yaml"
    cat > "$dir/plugin.sh" <<'PLUG'
test_stage_run() {
    local state_dir; state_dir="$(dirname "$2")"
    mkdir -p "$state_dir/artifacts"
    source "@STAGE_RESULT_LIB@"
    stage_result_write "$state_dir/artifacts/test-output.json" fail stub \
        '{"summary":"forced fail to test max_iterations"}'
    source "@RECORD_FIXTURES@"
    zb_test_turn "$state_dir/artifacts" test open change
    return 0
}
PLUG
    _fill_writer "$dir/plugin.sh"
}

# Override gate-aggregator to ALWAYS emit verdict=pass via its primary artifact
# (so build_test_cycle exit_when on gate-aggregator.verdict==pass converges).
_make_gate_aggregator_plugin() {
    local dir="$PLUGINS_ROOT/agent/gate-aggregator"
    mkdir -p "$dir"
    cat > "$dir/manifest.yaml" <<'EOF'
id: gate-aggregator
name: Test gate-aggregator
kind: agent
version: 0.0.1
hooks:
  run: gate_aggregator_run
requires:
  core:
    - redaction
provides:
  role: gate_aggregator
  output: 1
outputs:
  - id: gate_aggregator_summary
    path: ${artifact_dir}/gate-aggregator-summary.md
    type: gate-aggregator-summary.md@1
    format: markdown
    required: false
    summary: true
  - id: gate_aggregator_out
    path: ${artifact_dir}/gate-aggregator.json
    type: gate-aggregator-out.json@1
    format: json
    required: true
    primary: true
EOF
    zb_test_stage_of "$dir/manifest.yaml"
    cat > "$dir/plugin.sh" <<'PLUG'
gate_aggregator_run() {
    local state_dir; state_dir="$(dirname "$2")"
    mkdir -p "$state_dir/artifacts"
    source "@STAGE_RESULT_LIB@"
    stage_result_write "$state_dir/artifacts/gate-aggregator.json" pass stub \
        '{"summary":"ok","gates":[]}'
    return 0
}
PLUG
    _fill_writer "$dir/plugin.sh"
}

# Override plan so it always produces a valid plan.json (plan is now a leaf — no cycle feedback).
_make_plan_plugin() {
    local dir="$PLUGINS_ROOT/agent/plan"
    mkdir -p "$dir"
    cat > "$dir/manifest.yaml" <<'EOF'
id: plan
name: Test plan
kind: agent
version: 0.0.1
hooks:
  run: plan_run
requires:
  core:
    - redaction
provides:
  role: planner
  output: 1
outputs:
  - id: plan_summary
    path: ${artifact_dir}/plan-summary.md
    type: plan-summary.md@1
    format: markdown
    required: false
    summary: true
  - id: plan_out
    path: ${artifact_dir}/plan.json
    type: plan-out.json@1
    format: json
    required: true
    primary: true
EOF
    zb_test_stage_of "$dir/manifest.yaml"
    cat > "$dir/plugin.sh" <<'PLUG'
plan_run() {
    local state_dir; state_dir="$(dirname "$2")"
    mkdir -p "$state_dir/artifacts"
    printf '{"schema_version":1,"title":"t","goal":"g","steps":[{"id":"step-1","description":"d","files":["f.txt"],"estimated_lines":1}],"estimated_total_lines":1,"notes":""}' \
        > "$state_dir/artifacts/plan.json"
    source "@STAGE_RESULT_LIB@"
    stage_result_add "$state_dir/artifacts/plan.json" pass "stub plan"
    return 0
}
PLUG
    _fill_writer "$dir/plugin.sh"
}

# Stubs for every role simple.yaml needs.
# #1074: hydrate is the FIRST stage in simple.yaml. This test enumerates the
# roster, and the runner's resolvability preflight refuses to start when any
# leaf has no plugin — so without this stub the pipeline aborts before intake
# and every assertion below fails for a reason unrelated to what it tests.
_make_plugin "hydrate"         "hydrate"
_make_plugin "intake"          "intake"
# The run's records, as the real stages keep them: hydrate's text of the run
# (its goal, audit D2/D3) waits on intake, intake's requirement on design,
# design's part on build, build's change on test.
_records_stub hydrate issue-text "" '$([[ -s "$_art/hydrate-output.json" ]] || echo make issue-text)'
_records_stub intake requirement issue-text '$([[ -s "$_art/intake-output.json" ]] || echo make requirement)'
_make_plan_plugin
_make_plugin "design"          "designer"
_records_stub design design-part requirement '$([[ -s "$_art/design-output.json" ]] || echo make design-part)'
# #2187: build_test_cycle's newer members. Unresolved, each was a silent
# `broken` the cycle absorbed; `broken`/`misconfigured` now halt the run.
_make_plugin "test-author"         "test_author"
_make_plugin "assertion-integrity" "assertion_integrity"
_make_plugin "issue-acceptance"    "issue_acceptance"   # #1849
_make_plugin "build"           "builder"
# build makes the kind test's finding names (audit C1: the finding waits on it).
_records_stub build "finding, change" design-part '$([[ -s "$_art/build-output.json" ]] || echo make change)'
_make_failing_test_plugin   # forces build_test_cycle to exhaust
# Decomposed mechanical gates (ADR-069) — all pass so build_test_cycle converges.
_make_plugin "shape-floor"     "shape_floor"
_make_plugin "acceptance-gate" "acceptance_gate"
_make_plugin "secret-scan"     "secret_scan"
_make_gate_aggregator_plugin   # emits primary verdict=pass → cycle converges
# review_lenses is now a map group (#1295): one plugin for role review_lens
# handles all elements (security, performance, red-team, correctness, scope).
_make_plugin "review-lens"      "review_lens"
_make_plugin "review-aggregator" "review_aggregator"
_make_plugin "pr"              "pr"

# ─── Drive runner.sh end-to-end with --template simple ────────────────────
: > "$EVENTS_JSONL"

# Operator override token so intake's scope-precondition passes.
export HOME="$TEST_TEMP_DIR/home"
mkdir -p "$HOME/.zbuild"
printf '%s' "bootstrap" > "$HOME/.zbuild/scope-override-token"
export ZBUILD_SCOPE_OVERRIDE=1

# We bypass intake by skipping the issue fetch — drive with --goal so it
# doesn't try to gh-CLI an issue.
RUNNER_STDERR="$TEST_TEMP_DIR/runner.stderr"
# Assert the throwaway repo before the subshell: without this a failed cd would
# be captured in runner_rc and read as a runner exit code rather than a setup
# failure.
[[ -d "$_ZB_REPO" ]] || { echo "zb_test_repo did not produce a repo" >&2; exit 1; }
set +e
# #2241: simple.yaml's outer loop is on_max: halt, and the runner honours it —
# this file's subject is the CONTINUE path, so it drives simple.yaml with that
# loop set to continue (the halt path: runner-cycle-on-max-halt-test).
install_simple_loop_continue "$_ZB_REPO" || { echo "overlay install failed" >&2; exit 1; }
( cd "$_ZB_REPO" && bash "$REPO_ROOT/core/pipeline/runner.sh" \
    --goal "$_ZB_GOAL" \
    --template simple-loop-continue \
    --no-resume \
    >"$TEST_TEMP_DIR/runner.stdout" \
    2>"$RUNNER_STDERR" )
# shellcheck disable=SC2034  # captured so `set -e` below cannot swallow a
# non-zero runner exit before the assertions run; the test asserts on the event
# stream rather than the rc. Pre-existing, kept deliberately.
runner_rc=$?
set -e

print_test_section "T1: events.jsonl chain around build_test_cycle exhaustion"

# T1.1: cycle.complete fired with a non-convergence terminal reason for
# build_test_cycle. Accept any of {max_iterations, plateau, divergence} —
# the test's intent (per #766) is to verify the runner continues past
# cycle exit, NOT to pin a specific reason.
mi_count="$(jq -c 'select(.type=="cycle.complete" and (.data.reason=="max_iterations" or .data.reason=="plateau" or .data.reason=="divergence") and .data.cycle_id=="build_test_cycle")' "$EVENTS_JSONL" 2>/dev/null | wc -l | tr -d ' ')"
[[ "$mi_count" -ge 1 ]] \
    && assert_pass "T1.1: cycle.complete fired with non-convergence reason for build_test_cycle (count=$mi_count)" \
    || assert_fail "T1.1: cycle.complete MUST fire with non-convergence reason" "count=$mi_count"

# T1.2: cycle.unconverged event MUST be emitted (proves runner.sh:1292 reached).
# #2271: the runner continues past the TOP-LEVEL unit, which is delivery_loop
# (the build loop is nested in it).
unconv_count="$(jq -c 'select(.type=="cycle.unconverged" and .data.cycle_id=="delivery_loop")' "$EVENTS_JSONL" 2>/dev/null | wc -l | tr -d ' ')"
assert_eq "T1.2: cycle.unconverged event emitted (proves runner continues past cycle exit)" "1" "$unconv_count"

# T1.3: pipeline.abort (EXIT trap) MUST NOT fire on the on_max=continue path
abort_count="$(jq -c 'select(.type=="pipeline.abort")' "$EVENTS_JSONL" 2>/dev/null | wc -l | tr -d ' ')"
assert_eq "T1.3: pipeline.abort MUST NOT fire on on_max=continue cycle exhaustion" "0" "$abort_count"

# T1.4: pipeline.end emitted exactly once
end_count="$(jq -c 'select(.type=="pipeline.end")' "$EVENTS_JSONL" 2>/dev/null | wc -l | tr -d ' ')"
assert_eq "T1.4: pipeline.end emitted exactly once" "1" "$end_count"

# T1.5: the run fails — the test's finding is still open at the run's end
# (audit C1: the run succeeds only when every record is done). The #766
# mechanic under test (unconverged on_max=continue → NO pipeline.abort, the
# runner CONTINUES past the cycle) is proven by T1.1–T2.1; T2.2 is pr's
# requires: (#2611).
end_status="$(jq -r 'select(.type=="pipeline.end") | .data.status' "$EVENTS_JSONL" 2>/dev/null | sed -n 1p)"
assert_eq "T1.5: pipeline.end status=failed (a finding is still open)" "failed" "$end_status"

print_test_section "T2: build ran; the runner reached pr, which requires every stage before it (#2611)"

# T2.1: build_test_cycle entered (build runs at least once).
build_run_count="$(jq -c 'select(.type=="plugin.run.start" and .data.plugin=="build")' "$EVENTS_JSONL" 2>/dev/null | wc -l | tr -d ' ')"
[[ "$build_run_count" -ge 1 ]] \
    && assert_pass "T2.1: build plugin ran (build_test_cycle was dispatched)" \
    || assert_fail "T2.1: build plugin did NOT run (runner stopped before build_test_cycle)" "build_run_count=$build_run_count"

# T2.2 (#2611, ADR-021 §2): the runner walks past the exhausted loop to pr, and
# pr — `requires: all` in simple.yaml — does not run on a loop that failed;
# the run ends there, naming it.
pr_run_count="$(jq -c 'select(.type=="plugin.run.start" and .data.plugin=="pr")' "$EVENTS_JSONL" 2>/dev/null | wc -l | tr -d ' ')"
assert_eq "T2.2: pr is not run on a loop that did not pass" "0" "$pr_run_count"
end_reason="$(jq -r 'select(.type=="pipeline.end") | .data.reason // empty' "$EVENTS_JSONL" 2>/dev/null | sed -n 1p)"
assert_contains "T2.2: the run ends at pr, naming the loop it requires" "$end_reason" "stage_stopped:pr:what it requires failed"
assert_contains "T2.2: ...delivery_loop among them" "$end_reason" "delivery_loop"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
