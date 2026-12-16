#!/usr/bin/env bash
# tests/lib/run-status-comment-mock-roster.sh — the mock plugin roster
# for a `simple` run, sourced by run-status-comment-runner-test.sh. Not a test
# (no -test.sh suffix, so the tier discovery skips it). Lifted from
# cycle-rate-limit-aborts-run-test.sh with a passing build, a passing test and
# an intake that can be told to sleep (the linear stage the TERM case hits).
# Expects PLUGINS_ROOT to be set by the caller. Its hand-written stages take Q*
# id prefixes: mock_plugin_factory hands out Z*, Y*, X* (zb_test_id_prefix).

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
id_prefix: QA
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
    printf '{"result_contract":3,"outcome":"pass","reason":"stub design"}' \
        > "$state_dir/artifacts/design-verdict.json"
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
id_prefix: QB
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
    printf '{"result_contract":3,"outcome":"pass","reason":"stub plan","schema_version":1,"title":"t","goal":"g","steps":[{"id":"step-1","description":"d","files":["f.txt"],"estimated_lines":1}],"estimated_total_lines":1,"notes":""}' \
        > "$state_dir/artifacts/plan.json"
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
id_prefix: QC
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
    if [[ -z "$f" ]]; then
        printf '{"result_contract":3,"outcome":"pass","severity":"none","reason":"no failures","failures":[]}' \
            > "$state_dir/artifacts/acceptance-gate-result.json"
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
    printf '{"result_contract":3,"outcome":"fail","severity":"%s","reason":"%s","failures":["%s"]}' "$disp" "$f" "$f" \
        > "$state_dir/artifacts/acceptance-gate-result.json"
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
id_prefix: QD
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
    printf '{"result_contract":3,"reason":"stub","schema_version":1,"outcome":"pass","summary":"ok"}' \
        > "$state_dir/artifacts/design-gate.json"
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
id_prefix: QE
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
    mkdir -p "$state_dir/artifacts"
    printf '{"result_contract":3,"reason":"stub","schema_version":1,"outcome":"pass","summary":"ok","gates":[]}' \
        > "$state_dir/artifacts/gate-aggregator.json"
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

# build: the router hit the account's rate limit. The stage says so in its
# result the way build/lib/summary.sh does after #2111 — disposition
# unavailable, the reset text under data.rate_limit — and returns 1.
_make_build_plugin() {
    local dir="$PLUGINS_ROOT/agent/build"
    mkdir -p "$dir"
    cat > "$dir/manifest.yaml" <<'MANIFEST'
id: build
name: Test build (passing)
kind: agent
id_prefix: QF
version: 0.0.1
hooks:
  run: build_run
requires:
  core:
    - redaction
provides:
  role: builder
  result_contract: 3
outputs:
  - id: build_summary
    path: ${artifact_dir}/build-summary.md
    type: build-summary.md@1
    format: markdown
    required: false
    summary: true
  - id: build_result
    path: ${artifact_dir}/build-summary.json
    type: build-summary.json@1
    format: json
    required: true
    primary: true
MANIFEST
    cat > "$dir/plugin.sh" <<'PLUG'
build_run() {
    local state_dir; state_dir="$(dirname "$2")"
    mkdir -p "$state_dir/artifacts"
    printf '%s\n' '{"result_contract":3,"outcome":"pass","reason":"stub build","data":{}}' \
        > "$state_dir/artifacts/build-summary.json"
    return 0
}
PLUG
}
# #1850/#2366: test and the slow hydrate are stages built by mock_plugin_factory;
# hydrate's own body still writes the factory's result after its optional sleep
# (audit D2/D3: intake runs in delivery_loop, so the slow top-level stage is hydrate).
_make_test_plugin() {
    mock_plugin_factory "test" agent 0 "" >/dev/null
}

_make_slow_hydrate_plugin() {
    local dir; dir="$(mock_plugin_factory "hydrate" agent 0 "")"
    cat > "$dir/plugin.sh" <<PLUG
hydrate_run() {
    if [[ -n "\${ZBUILD_TEST_SLOW_MARK:-}" ]]; then
        printf 'running\n' > "\$ZBUILD_TEST_SLOW_MARK"
        sleep 20
    fi
    $(mock_result_line hydrate)
    return 0
}
PLUG
}
_make_slow_hydrate_plugin
_make_plugin "intake"          "intake"
_make_plan_plugin
_make_design_plugin
_make_design_gate_plugin
_make_build_plugin
_make_test_plugin
_make_plugin "test-author"     "test_author"        # simple.yaml stages: the engine
_make_plugin "issue-acceptance" "issue_acceptance"  # refuses a stage no plugin runs (audit F25)
_make_plugin "shape-floor"     "shape_floor"
_make_acceptance_gate_plugin
_make_plugin "secret-scan"     "secret_scan"
_make_gate_aggregator_plugin
_make_plugin "review-lens"      "review_lens"
_make_plugin "review-aggregator" "review_aggregator"
_make_plugin "pr"              "pr"

