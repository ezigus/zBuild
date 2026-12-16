#!/usr/bin/env bash
# tests/lib/simple-run-stubs.sh — stub plugins for a real runner run of the
# shipped simple template (core/pipeline/runner.sh --template simple). Each
# stub writes its result with the engine's writer (#2366). Split out of
# tests/integration/cycle-gate-unavailable-aborts-run-test.sh (#2582) so the
# stop-reason tests run the same roster.
#
# The caller sets REPO_ROOT, TEST_TEMP_DIR, PLUGINS_ROOT, EVENTS_JSONL, _ZB_REPO
# and _ZB_GOAL, then calls simple_stubs_roster, and _run_pipeline for each run.
# Sourced library: no set -euo pipefail.

# ─── Plugin stub helpers ──────────────────────────────────────────────────────
# #2366: the stubs write their result with the engine's writer.
export STAGE_RESULT_LIB="$REPO_ROOT/scripts/lib/stage-result.sh"
export ROUTER_RC_LIB="$REPO_ROOT/scripts/lib/router-rc-classify.sh"

_make_plugin() {
    local id="$1" rc="${3:-0}"   # $2 is no longer read: a stage is its stage file
    # #1850/#2366: a stage stub (result_contract 3, JSON primary, a result that
    # says pass on rc 0 and broken otherwise) — mock_plugin_factory's.
    mock_plugin_factory "$id" agent "$rc" "" >/dev/null
}

_make_design_plugin() {
    local dir="$PLUGINS_ROOT/agent/design"
    mkdir -p "$dir"
    cat > "$dir/manifest.yaml" <<'EOF'
id: design
name: Test design
kind: agent
version: 0.0.1
hooks:
  run: design_run
requires:
  core:
    - redaction
provides:
  role: designer
  result_contract: 3
outputs:
  - id: design_summary
    path: ${artifact_dir}/design-summary.md
    type: design-summary.md@1
    format: markdown
    required: false
    summary: true
  - id: design_out
    path: ${artifact_dir}/design.md
    type: design-out.md@1
    format: markdown
    required: true
  - id: design_result
    path: ${artifact_dir}/design-verdict.json
    type: design-result.json@1
    format: json
    required: true
    primary: true
EOF
    cat > "$dir/plugin.sh" <<'PLUG'
design_run() {
    local state_dir; state_dir="$(dirname "$2")"
    mkdir -p "$state_dir/artifacts"
    printf '# Design\n```scope\nf.txt\n```\n' > "$state_dir/artifacts/design.md"
    source "$STAGE_RESULT_LIB"
    stage_result_write "$state_dir/artifacts/design-verdict.json" pass "stub design"
    return 0
}
PLUG
}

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
  result_contract: 3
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
    cat > "$dir/plugin.sh" <<'PLUG'
plan_run() {
    local state_dir; state_dir="$(dirname "$2")"
    mkdir -p "$state_dir/artifacts"
    printf '{"schema_version":1,"title":"t","goal":"g","steps":[{"id":"step-1","description":"d","files":["f.txt"],"estimated_lines":1}],"estimated_total_lines":1,"notes":""}' \
        > "$state_dir/artifacts/plan.json"
    source "$STAGE_RESULT_LIB"
    stage_result_add "$state_dir/artifacts/plan.json" pass "stub plan"
    return 0
}
PLUG
}

# acceptance-gate stub: writes the gate_result with a configurable failure entry
# (via ZBUILD_TEST_GATE_FAILURE) and returns rc=1 (the real gate does this for
# EVERY fail class). An empty failure → verdict=pass, rc=0.
_make_acceptance_gate_plugin() {
    local dir="$PLUGINS_ROOT/agent/acceptance-gate"
    mkdir -p "$dir"
    cat > "$dir/manifest.yaml" <<'EOF'
id: acceptance-gate
name: Test acceptance-gate
kind: agent
version: 0.0.1
hooks:
  run: acceptance_gate_run
requires:
  core:
    - redaction
provides:
  role: acceptance_gate
  result_contract: 3
outputs:
  - id: acceptance_gate_summary
    path: ${artifact_dir}/acceptance-gate-summary.md
    type: acceptance-gate-summary.md@1
    format: markdown
    required: false
    summary: true
  - id: gate_result
    path: ${artifact_dir}/acceptance-gate-result.json
    type: gate-result.json@1
    format: json
    required: true
    primary: true
EOF
    cat > "$dir/plugin.sh" <<'PLUG'
acceptance_gate_run() {
    local state_dir; state_dir="$(dirname "$2")"
    mkdir -p "$state_dir/artifacts"
    local f="${ZBUILD_TEST_GATE_FAILURE:-}"
    source "$STAGE_RESULT_LIB"
    if [[ -z "$f" ]]; then
        printf '{"severity":"none","failures":[]}' > "$state_dir/artifacts/acceptance-gate-result.json"
        stage_result_add "$state_dir/artifacts/acceptance-gate-result.json" pass "no failures"
        return 0
    fi
    # Mirror the real gate's class→severity mapping (ADR-021 / ADR-036): the
    # engine reads ONLY this generic severity field (#2161), not the failure class.
    local disp
    case "$f" in
        untagged_spec:*)                        disp="recoverable" ;;
        negctl_error:* | reachability_error:*)  disp="advisory" ;;
        *)                                      disp="terminal" ;;
    esac
    printf '{"severity":"%s","failures":["%s"]}' "$disp" "$f" \
        > "$state_dir/artifacts/acceptance-gate-result.json"
    stage_result_add "$state_dir/artifacts/acceptance-gate-result.json" fail "$f"
    return 1
}
PLUG
}

# design-gate stub: always passes so design_verify_cycle converges on iter 1
# (this test's subject is the build_test_cycle acceptance-gate, not design).
_make_design_gate_plugin() {
    local dir="$PLUGINS_ROOT/agent/design-gate"
    mkdir -p "$dir"
    cat > "$dir/manifest.yaml" <<'EOF'
id: design-gate
name: Test design-gate
kind: agent
version: 0.0.1
hooks:
  run: design_gate_run
requires:
  core:
    - redaction
provides:
  role: design_gate
  result_contract: 3
outputs:
  - id: design_gate_summary
    path: ${artifact_dir}/design-gate-summary.md
    type: design-gate-summary.md@1
    format: markdown
    required: false
    summary: true
  - id: design_gate_out
    path: ${artifact_dir}/design-gate.json
    type: design-gate-out.json@1
    format: json
    required: true
    primary: true
EOF
    cat > "$dir/plugin.sh" <<'PLUG'
design_gate_run() {
    local state_dir; state_dir="$(dirname "$2")"
    mkdir -p "$state_dir/artifacts"
    printf '{"schema_version":1,"summary":"ok"}' > "$state_dir/artifacts/design-gate.json"
    source "$STAGE_RESULT_LIB"
    stage_result_add "$state_dir/artifacts/design-gate.json" pass "stub"
    return 0
}
PLUG
}

# gate-aggregator stub: rolls the acceptance-gate result into the cycle's
# convergence verdict. A TERMINAL acceptance disposition is hard-halted by the
# orchestrator BEFORE the aggregator (rc=8), so this only governs the
# non-terminal cases: for pass / recoverable / advisory it emits verdict=pass so
# build_test_cycle converges (and status=success WITHOUT the retired review
# rescue). This mirrors the real gate-aggregator, which never blocks on an
# advisory/recoverable member.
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
  result_contract: 3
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
    cat > "$dir/plugin.sh" <<'PLUG'
gate_aggregator_run() {
    local state_dir; state_dir="$(dirname "$2")"
    printf 'gate-aggregator ran\n' >> "${ZBUILD_TEST_DISPATCH_LOG:?}"
    mkdir -p "$state_dir/artifacts"
    printf '{"schema_version":1,"summary":"ok","gates":[]}' > "$state_dir/artifacts/gate-aggregator.json"
    source "$STAGE_RESULT_LIB"
    stage_result_add "$state_dir/artifacts/gate-aggregator.json" pass "stub"
    return 0
}
PLUG
}


# ─── Build common plugin stubs (rc=0 unless overridden below) ─────────────────
# #979: standard.yaml retired → drive the shipped default simple.yaml. The
# acceptance-gate is a member of simple.yaml's build_test_cycle; its
# disposition→terminal/recoverable/advisory mechanic (the subject) is unchanged.
# For a non-terminal disposition the gate-aggregator passes → the cycle converges
# normally → status=success WITHOUT relying on the retired review-stage rescue
# path (see the T2/T3 #979 notes below). A terminal disposition hard-halts (rc=8).
# #1074: hydrate is the FIRST stage in simple.yaml. This test enumerates the
# roster, and the runner's resolvability preflight refuses to start when any
# leaf has no plugin — so without this stub the pipeline aborts before intake
# and every assertion below fails for a reason unrelated to what it tests.

# issue-acceptance: the model call failed (disposition unavailable), yet the
simple_stubs_roster() {
    _make_plugin "hydrate"         "hydrate"
    _make_plugin "intake"          "intake"
    _make_plan_plugin
    _make_design_plugin
    _make_design_gate_plugin       # passes so design_verify_cycle converges quickly
    # #2187: build_test_cycle's newer members. Unresolved, each was a silent
    # `broken` the cycle absorbed; `broken`/`misconfigured` now halt the run.
    _make_plugin "spec-coverage"       "spec_coverage"
    _make_plugin "test-author"         "test_author"
    _make_plugin "assertion-integrity" "assertion_integrity"
    _make_plugin "build"           "builder"
    _make_plugin "test"            "tester"
    _make_plugin "shape-floor"     "shape_floor"
    _make_acceptance_gate_plugin
    _make_plugin "secret-scan"     "secret_scan"
    _make_gate_aggregator_plugin   # verdict mirrors acceptance disposition
    # review_lenses is now a map group (#1295): one plugin for role review_lens
    # handles all elements (security, performance, red-team, correctness, scope).
    _make_plugin "review-lens"      "review_lens"
    _make_plugin "review-aggregator" "review_aggregator"
    _make_plugin "pr"              "pr"
    _make_plugin "issue-acceptance" "issue_acceptance"
    # Operator override token
    export HOME="$TEST_TEMP_DIR/home"
    mkdir -p "$HOME/.zbuild"
    printf '%s' "bootstrap" > "$HOME/.zbuild/scope-override-token"
    export ZBUILD_SCOPE_OVERRIDE=1
}

# ─── Helper: run the pipeline, capture events ─────────────────────────────────
# The template is simple unless the test names a smaller one (_ZB_TEMPLATE,
# #2615): a check that needs one stage runs one.
_run_pipeline() {
    : > "$EVENTS_JSONL"
    zb_test_stages "$PLUGINS_ROOT"
    set +e
    ( cd "$_ZB_REPO" && bash "$REPO_ROOT/core/pipeline/runner.sh" \
        --goal "$_ZB_GOAL" \
        --template "${_ZB_TEMPLATE:-simple}" \
        --no-resume \
        >"$TEST_TEMP_DIR/runner.stdout" \
        2>"$TEST_TEMP_DIR/runner.stderr" )
    _RUNNER_RC=$?
    set -e
}
