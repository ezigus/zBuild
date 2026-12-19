#!/usr/bin/env bash
# Tests: core/pipeline/template.sh — `cycles:` overlay parser (ADR-021, #512)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "core/pipeline/template — cycles overlay parser (ADR-021)"
setup_test_env "pipeline-template-cycles"

# shellcheck disable=SC1090
source "$REPO_ROOT/core/pipeline/template.sh"

FIXT="$REPO_ROOT/tests/fixtures/templates"

# T1: multi-cycle fixture (#979 — replaces the retired standard.yaml as the
# nested-multi-cycle parser probe). Declares 3 cycles (verify_cycle, outer_cycle,
# inner_cycle); outer_cycle's flow lists inner_cycle → the parser FOLDS the inner
# cycle into the outer's single dispatch unit. Dispatch units:
#   stage:intake, stage:plan, cycle:verify_cycle, cycle:outer_cycle, stage:pr (5).
load_template "$FIXT/multi-cycle.yaml"
assert_eq "multi-cycle: 3 cycles declared (verify + outer + inner-folded)" \
    "3" "${#_TPL_CYCLES[@]}"
assert_eq "multi-cycle: 5 dispatch units" "5" "${#_TPL_DISPATCH_UNITS[@]}"
has_cycle_unit=0
has_verify_cycle=0
has_plan_stage=0
has_pr_stage=0
for u in "${_TPL_DISPATCH_UNITS[@]}"; do
    [[ "$u" == "cycle:outer_cycle" ]] && has_cycle_unit=1
    [[ "$u" == "cycle:verify_cycle" ]] && has_verify_cycle=1
    [[ "$u" == "stage:plan" ]] && has_plan_stage=1
    [[ "$u" == "stage:pr" ]] && has_pr_stage=1
done
assert_eq "multi-cycle: declares cycle:outer_cycle dispatch unit (outermost)" \
    "1" "$has_cycle_unit"
assert_eq "multi-cycle: declares cycle:verify_cycle dispatch unit" \
    "1" "$has_verify_cycle"
assert_eq "multi-cycle: declares stage:plan dispatch unit (leaf)" \
    "1" "$has_plan_stage"
assert_eq "multi-cycle: declares stage:pr dispatch unit (leaf)" \
    "1" "$has_pr_stage"

# T2: cycle-converges-iter2 — one cycle declared, dispatch unit emitted once
load_template "$FIXT/cycle-converges-iter2.yaml"
assert_eq "cycle-converges-iter2: 1 cycle declared" "1" "${#_TPL_CYCLES[@]}"
assert_eq "cycle-converges-iter2: cycle id" "build-test" "${_TPL_CYCLES[0]}"
# 2 stages, both in cycle → 1 dispatch unit
assert_eq "cycle-converges-iter2: 1 dispatch unit (cycle:build-test)" "1" "${#_TPL_DISPATCH_UNITS[@]}"
assert_eq "cycle-converges-iter2: dispatch unit is cycle:build-test" "cycle:build-test" "${_TPL_DISPATCH_UNITS[0]}"
assert_eq "cycle-converges-iter2: max_iterations=5" "5" "${_TPL_CYCLE_MAX_build_test:-}"

# T3: a cycle `feedback:` wire is retired (ADR-067 §1, amended 2026-10-12) —
# every stage gets every stage's latest output, so load_template refuses one.
set +e
fb_err="$(load_template "$FIXT/cycle-feedback.yaml" 2>&1)"; fb_rc=$?
set -e
assert_eq "cycle-feedback: a template wiring feedback: is refused" "1" "$fb_rc"
assert_contains "cycle-feedback: the refusal says feedback: is retired" "$fb_err" "'feedback:' is retired"

# T3b: a stage's `gate:` is read by nothing (ADR-027 §1), so a template that
# sets one is refused rather than seeming to configure something.
GATE_TPL="$TEST_TEMP_DIR/gate.yaml"
printf 'id: gate\nflow:\n  - build\nbuild:\n  gate: auto\n  timeout_s: 60\n' > "$GATE_TPL"
set +e
gate_err="$(load_template "$GATE_TPL" 2>&1)"; gate_rc=$?
set -e
assert_eq "[T3b] a template setting gate: is refused" "1" "$gate_rc"
assert_contains "[T3b] the refusal says gate: is read by nothing" "$gate_err" "'gate:' is read by nothing"

# T4: max_iterations out of range (11) → rc=1  (#585: v2 inline cycle syntax)
BAD_MAX_TPL="$TEST_TEMP_DIR/bad-max.yaml"
cat > "$BAD_MAX_TPL" <<'EOF'
id: bad-max
defaults: {strategy: fanout}
stages:
  - id: build-test
    type: cycle
    stages: [build, test]
    max_iterations: 11
stage_definitions:
  build:
  test:
EOF
set +e; err="$(load_template "$BAD_MAX_TPL" 2>&1)"; rc=$?; set -e
assert_eq "bad-max: load_template rc != 0" "1" "$rc"
assert_contains "bad-max: error mentions 1..10" "$err" "1..10"

# T5: missing max_iterations → rc=1
NO_MAX_TPL="$TEST_TEMP_DIR/no-max.yaml"
cat > "$NO_MAX_TPL" <<'EOF'
id: no-max
defaults: {strategy: fanout}
stages:
  - id: just-build
    type: cycle
    stages: [build]
stage_definitions:
  build:
EOF
set +e; err="$(load_template "$NO_MAX_TPL" 2>&1)"; rc=$?; set -e
assert_eq "no-max: load_template rc != 0" "1" "$rc"
assert_contains "no-max: error mentions max_iterations" "$err" "max_iterations"

# T8: overlapping cycles → rc=1 (#585: inline form makes structural overlap
# very tricky to express; emulate by repeating a member id across two cycles.)
OVERLAP_TPL="$TEST_TEMP_DIR/overlap.yaml"
cat > "$OVERLAP_TPL" <<'EOF'
id: overlap
defaults: {strategy: fanout}
stages:
  - id: c1
    type: cycle
    stages: [build, test]
    max_iterations: 2
  - id: c2
    type: cycle
    stages: [test, review]
    max_iterations: 2
stage_definitions:
  build:
  test:
  review:
EOF
set +e; err="$(load_template "$OVERLAP_TPL" 2>&1)"; rc=$?; set -e
assert_eq "overlap: load_template rc != 0" "1" "$rc"

# T9: regression — load_template still succeeds and _TPL_STAGES intact for the
# nested multi-cycle fixture (flat expansion = 8 canonical leaf stages).
load_template "$FIXT/multi-cycle.yaml"
assert_eq "regression: multi-cycle has 8 flat stages" "8" "${#_TPL_STAGES[@]}"
assert_eq "regression: multi-cycle has 3 cycles (verify + outer + inner)" \
    "3" "${#_TPL_CYCLES[@]}"

# ───────────────────────── #585: v2 inline cycle syntax ──────────────────────

# T10: legacy `cycles:` block now hard-fails with helpful migration message.
LEGACY_TPL="$TEST_TEMP_DIR/legacy-cycles.yaml"
cat > "$LEGACY_TPL" <<'EOF'
id: legacy
defaults: {strategy: fanout}
stages:
  - id: build
  - id: test
cycles:
  - id: build-test
    stages: [build, test]
    max_iterations: 3
EOF
set +e; err="$(load_template "$LEGACY_TPL" 2>&1)"; rc=$?; set -e
assert_eq "v2/legacy: load_template rc != 0" "1" "$rc"
assert_contains "v2/legacy: error mentions legacy cycles block" "$err" "legacy 'cycles:' block"
assert_contains "v2/legacy: error points to migrate-template-v2.sh" "$err" "migrate-template-v2.sh"

# T11: canonical-stages contract accepts cycle ids (separate namespace).
# inner_cycle is NOT a canonical stage but appears in _TPL_CYCLES[]; the
# flat _TPL_STAGES[] still contains only leaf members.
load_template "$FIXT/multi-cycle.yaml"
has_cycle_id=0
for cid in "${_TPL_CYCLES[@]}"; do
    [[ "$cid" == "inner_cycle" ]] && has_cycle_id=1
done
assert_eq "v2/namespace: inner_cycle present in _TPL_CYCLES" "1" "$has_cycle_id"
flat_has_cycle_name=0
for s in "${_TPL_STAGES[@]}"; do
    [[ "$s" == "inner_cycle" ]] && flat_has_cycle_name=1
done
assert_eq "v2/namespace: inner_cycle absent from flat _TPL_STAGES" "0" "$flat_has_cycle_name"

# T12: _TPL_STAGES[] flat list includes nested cycle members in declaration order.
load_template "$FIXT/multi-cycle.yaml"
expected_flat="intake plan design impact build test acceptance-gate pr"
actual_flat="${_TPL_STAGES[*]}"
assert_eq "v2/flat: _TPL_STAGES expansion preserves declaration order" "$expected_flat" "$actual_flat"

# T13: nested folding — outer_cycle is the OUTERMOST cycle and absorbs inner_cycle
# (+ acceptance-gate) under one dispatch unit.
expected_units="stage:intake stage:plan cycle:verify_cycle cycle:outer_cycle stage:pr"
actual_units="${_TPL_DISPATCH_UNITS[*]}"
assert_eq "v2/dispatch: units match expected (nested outer-cycle folding)" \
    "$expected_units" "$actual_units"

# T14: stage_definitions attr propagation — build's router.timeout_s=900
# comes from the fixture's build.router.timeout_s.
assert_eq "v2/attrs: build.router.timeout_s reaches _TPL_STAGE_ROUTER_TIMEOUT_build" "900" "${_TPL_STAGE_ROUTER_TIMEOUT_build:-}"
# design roles = [designer]

# T15: missing stage_definitions entry for a cycle member → rc=1
MISSING_DEF_TPL="$TEST_TEMP_DIR/missing-def.yaml"
cat > "$MISSING_DEF_TPL" <<'EOF'
id: missing-def
defaults: {strategy: fanout}
stages:
  - id: build-test
    type: cycle
    stages: [build, test]
    max_iterations: 2
stage_definitions:
  build:
EOF
set +e; err="$(load_template "$MISSING_DEF_TPL" 2>&1)"; rc=$?; set -e
assert_eq "v2/missing-def: load_template rc != 0" "1" "$rc"
assert_contains "v2/missing-def: error names the missing stage" "$err" "stage_definitions.test"

# T10 (#2782, ADR-027 §1): a loop that includes itself through a loop inside
# it is refused at load, naming the loop.
SELF_TPL="$TEST_TEMP_DIR/self-ref.yaml"
cat > "$SELF_TPL" <<'EOF'
id: self-ref
defaults: {strategy: fanout}
flow:
  - outer
outer:
  type: cycle
  flow:
    - build
    - inner
  max_iterations: 2
inner:
  type: cycle
  flow:
    - test
    - outer
  max_iterations: 2
build:
test:
EOF
set +e; err="$(load_template "$SELF_TPL" 2>&1)"; rc=$?; set -e
assert_eq "[T10] a loop that includes itself through a loop inside it is refused" "1" "$rc"
assert_eq "[T10] ...naming the loop that includes itself" "yes" \
    "$(grep -qE "cycle '(outer|inner)' transitively includes itself" <<< "$err" && echo yes || echo no)"

# T11 (#2782 review): the check reads this template's loops only. A template
# loaded earlier in the same shell, whose loop shares a name with a stage here,
# must not make a valid template look like it includes itself.
STALE_TPL="$TEST_TEMP_DIR/stale-first.yaml"
cat > "$STALE_TPL" <<'EOF'
id: stale-first
defaults: {strategy: fanout}
flow:
  - xloop
xloop:
  type: cycle
  flow:
    - build
    - wloop
  max_iterations: 2
build:
wloop:
EOF
VALID_TPL="$TEST_TEMP_DIR/valid-second.yaml"
cat > "$VALID_TPL" <<'EOF'
id: valid-second
defaults: {strategy: fanout}
flow:
  - wloop
wloop:
  type: cycle
  flow:
    - xloop
  max_iterations: 2
xloop:
  type: cycle
  flow:
    - build
  max_iterations: 2
build:
EOF
set +e; err="$( load_template "$STALE_TPL" >/dev/null 2>&1; load_template "$VALID_TPL" 2>&1)"; rc=$?; set -e
assert_eq "[T11] a valid template loads after another in the same shell" "0" "$rc"

# T12 (#2782 review): a loop whose name the engine cannot hold, or two whose
# names it would hold as one, are refused with that reason, never a crash.
DOT_TPL="$TEST_TEMP_DIR/dot-name.yaml"
cat > "$DOT_TPL" <<'EOF'
id: dot-name
defaults: {strategy: fanout}
flow:
  - my.loop
my.loop:
  type: cycle
  flow:
    - build
  max_iterations: 2
build:
EOF
set +e; err="$(load_template "$DOT_TPL" 2>&1; echo "rc=$?")"; set -e
assert_contains "[T12] a loop name with a dot is refused, not a crash" "$err" "rc=1"
assert_contains "[T12] ...saying the name is not allowed" "$err" "loop name 'my.loop'"
CLASH_TPL="$TEST_TEMP_DIR/clash-name.yaml"
cat > "$CLASH_TPL" <<'EOF'
id: clash-name
defaults: {strategy: fanout}
flow:
  - c-1
c-1:
  type: cycle
  flow:
    - c_1
  max_iterations: 2
c_1:
  type: cycle
  flow:
    - build
  max_iterations: 2
build:
EOF
set +e; err="$(load_template "$CLASH_TPL" 2>&1; echo "rc=$?")"; set -e
assert_contains "[T12] two loops named alike but for - and _ are refused" "$err" "rc=1"
assert_contains "[T12] ...saying the names clash, not that a loop includes itself" "$err" "differ only by"

print_test_results
