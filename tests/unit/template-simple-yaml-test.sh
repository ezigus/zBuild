#!/usr/bin/env bash
# Tests: config/templates/simple.yaml skeleton (issue #968, EPIC #966 I2)
# ADR-027 (recursive flow shape), ADR-016 (shipped template, extends: null),
# ADR-037 (merge_policy: auto_unless_flagged skeleton presence)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "config/templates/simple.yaml — skeleton load and stage assertions (#968)"
setup_test_env "template-simple-yaml"

# #1270: this test pins the resolver's returned shipped path. Defensively scrub
# any ambient ZBUILD_TEMPLATES_DIR so a leaked value can never redirect the
# resolver read-root and break the path assertions. (The #1268 engine seam that
# honored this var was reverted in #1270; this unset guards against reintroduction.)
unset ZBUILD_TEMPLATES_DIR

_test_cleanup_hook() { cleanup_test_env; }

# ─── Source under test ───────────────────────────────────────────────────────

# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck source=../../core/pipeline/template-resolver.sh
source "$REPO_ROOT/core/pipeline/template-resolver.sh"

SIMPLE_TPL="$REPO_ROOT/config/templates/simple.yaml"

# ─── SPEC-1: template loads without error ────────────────────────────────────
# CHANGE: simple.yaml did not exist at merge-base → load_template returned
# non-zero. Now it must return 0.

set +e
load_template "$SIMPLE_TPL"
_load_rc=$?
set -e

assert_eq "[SPEC-1] simple.yaml loads without error (exit 0)" "0" "$_load_rc"

# ─── SPEC-2: _TPL_STAGES has exactly 15 entries in canonical order ────────────
# CHANGE (B6 #1138, ADR-040): build_test_cycle is recomposed from the retired
# monolithic objective-gate to the decomposed mechanical gates + gate-aggregator
# (the objective-gate plugin was then removed in B7 #1139).
# CHANGE (C3 #1142, ADR-040 §3 / ADR-039): the single `review` stage is replaced
# by the `review_lenses` advisory group followed by the `review-aggregator` leaf.
# CHANGE (#1129 Change C, ADR-012): the lint/coverage/mutation read-out gates are
# DROPPED as cycle members (redundant — mutation runs in the suite; lint+coverage
# are folded into `--tier all`/`npm test`, run by the `test` member). Their
# plugins stay canonical (ADR-013) but dormant.
# CHANGE (#1218, ADR-046): `design` is now wrapped in a `design_verify_cycle`
# (design → design-gate) that loops back to design PRE-build, and the reused
# `impact` agent is added as a lone advisory-by-placement stage after the cycle.
# design-gate + impact expand in flow order.
# CHANGE (#1295, ADR-047 §2): review_lenses converted from `type: parallel` to
# `type: map over: lenses`. The 5 lens-* member stages are replaced by DATA
# elements dispatched by _strategy_run_map; the group id itself is now the single
# flat stage entry (not its member stages). The flat sequence is now:
#   intake→plan→design→design-gate→impact→build→test→shape-floor→acceptance-gate→
#   secret-scan→gate-aggregator→review_lenses→review-aggregator→pr
# (review_lenses occupies ONE slot, not five — elements are work-unit env vars.)
# objective-gate AND review-report are UNREFERENCED here; test_assessment omitted.

# 14 -> 15: #1074 adds `hydrate` as the first flow stage. release/persist are
# always-run and deliberately NOT here (#1831).
# 17 -> 18: #2034 adds spec-correspondence, which judges whether each
# assertion tests what its SPEC says — before build, since its question needs
# the requirement and the assertion, not the implementation.
# 18 -> 19: #1683 adds spec-coverage inside design_verify_cycle — does the
# design cover what the ISSUE asked for, the one link above the SPEC.
# 15 -> 17: #2022 splits assertion authorship out of build — `test-author`
# leads build_test_cycle (assertions written from the SPEC before any code
# exists) and `assertion-integrity` guards them just before the aggregate.
# 19 -> 20: #1849 adds issue-acceptance before gate-aggregator — the finished
# change judged against the ISSUE, the one link below the SPEC.
# 19 -> 18: #2368 retires gate-aggregator — the engine combines the loop.
# 18 -> 17: #2368 retires review-aggregator — the engine sums up the lenses.
# 17 -> 15: #2369 — design checks its own design.md; spec-coverage and
# design-gate are retired.
# 15 -> 14: #2370 — test-author checks its own assertions; spec-correspondence
# is retired.
# 14 -> 13: #2371 — build scans its own change for secrets; secret-scan is retired.
# 13 -> 10: #2372 — test checks its own run; shape-floor, acceptance-gate and
# assertion-integrity are retired.
# 10 -> 9: #2445 — plan is removed; design writes the work steps.
# 9 -> 10: #2614 (ADR-074) — issue-check judges the issue against the system
# as it is, after intake and before the loop.
# 10 -> 9: audit E (decided with the user 2026-12-15) — issue-check is folded
# into intake, as its repository check.
assert_eq "[SPEC-2] [#2614] _TPL_STAGES count is 9" "9" "${#_TPL_STAGES[@]}"

_expected_stages=(hydrate intake design test-author build test issue-acceptance review_lenses pr)
_i=0
for _s in "${_expected_stages[@]}"; do
    assert_eq "[SPEC-2] _TPL_STAGES[$_i] == $_s" "$_s" "${_TPL_STAGES[$_i]}"
    _i=$((_i + 1))
done

# [SPEC-2] [#1668/SPEC-2] impact must not appear in _TPL_STAGES after removal from
# the delivery_loop flow in simple.yaml (#1668). A 19-element array with impact
# substituted for another stage would pass the count and index checks above but
# fail this one.
_impact_in_stages=0
for _s in "${_TPL_STAGES[@]}"; do [[ "$_s" == "impact" ]] && _impact_in_stages=1; done
assert_eq "[SPEC-2] [#1668/SPEC-2] impact is absent from _TPL_STAGES" "0" "$_impact_in_stages"

# [SPEC-2] merge_policy is a reserved template-level knob, NOT a stage section
# (#968 review): it must never appear in _TPL_STAGES nor as a phantom stage def.
_mp_is_stage=0
for _s in "${_TPL_STAGES[@]}"; do [[ "$_s" == "merge_policy" ]] && _mp_is_stage=1; done
assert_eq "[SPEC-2] merge_policy is not parsed as a stage" "0" "$_mp_is_stage"

# ─── SPEC-3: stage roles, io destinations, and router knobs match simple.yaml ─
# CHANGE: at merge-base the file was absent → all stage vars were unset.

# A stage is in the template when _TPL_STAGES lists it; the code it runs is
# its stage file's runs: (ADR-078).
_in_tpl() { local _x; for _x in "${_TPL_STAGES[@]}"; do [[ "$_x" == "$1" ]] && { echo "$1"; return; }; done; }
_runs() { awk '/^runs:/{print $2; exit}' "$REPO_ROOT/config/stages/$1.yaml"; }

# intake
assert_eq "[SPEC-3] intake runs"    "intake"       "$(_runs intake)"
assert_eq "[SPEC-3] intake io_dests" "file,stdout"  "$_TPL_STAGE_IO_DESTS_intake"


# decomposed mechanical gates (B6 #1138, ADR-040) — bound by role, not stage id.
# shape-floor / secret-scan are T0 tools (no router section);
# acceptance-gate is the mechanical T1 contract gate.
# (#1129 Change C: lint/coverage/mutation dropped as cycle members — their roles
# are no longer present in simple.yaml; the plugins stay canonical but dormant.)
assert_eq "[SPEC-3] shape-floor stage removed (#2372)"      "" "$(_in_tpl shape-floor)"
assert_eq "[SPEC-3] acceptance-gate stage removed (#2372)"  "" "$(_in_tpl acceptance-gate)"
assert_eq "[SPEC-3] lint stage removed"     "" "$(_in_tpl lint)"
assert_eq "[SPEC-3] coverage stage removed" "" "$(_in_tpl coverage)"
assert_eq "[SPEC-3] mutation stage removed" "" "$(_in_tpl mutation)"
assert_eq "[SPEC-3] secret-scan stage removed (#2371)" "" "$(_in_tpl secret-scan)"
assert_eq "[SPEC-3] gate-aggregator stage removed (#2368)" "" "$(_in_tpl gate-aggregator)"

# design
assert_eq "[SPEC-3] design runs"            "design"    "$(_runs design)"
assert_eq "[SPEC-3] design io_dests"         "file,stdout" "$_TPL_STAGE_IO_DESTS_design"
assert_eq "[SPEC-3] design router timeout"   "1200"        "$_TPL_STAGE_ROUTER_TIMEOUT_design"
assert_eq "[SPEC-3] design router max_turns" "0"           "$_TPL_STAGE_ROUTER_MAX_TURNS_design"

# #2369: design-gate and spec-coverage are retired — design checks its own design.md.
assert_eq "[SPEC-3] design-gate stage removed (#2369)" "" "$(_in_tpl design-gate)"
assert_eq "[SPEC-3] spec-coverage stage removed (#2369)" "" "$(_in_tpl spec-coverage)"

# impact removed from simple.yaml delivery_loop (#1668): all four impact stage vars
# must be unset once the impact section is absent from the template.
assert_eq "[SPEC-3] impact roles unset (impact removed from template)"            "" "$(_in_tpl impact)"
assert_eq "[SPEC-3] impact io_dests unset (impact removed from template)"         "" "${_TPL_STAGE_IO_DESTS_impact:-}"
assert_eq "[SPEC-3] impact router timeout unset (impact removed from template)"   "" "${_TPL_STAGE_ROUTER_TIMEOUT_impact:-}"
assert_eq "[SPEC-3] impact router max_turns unset (impact removed from template)" "" "${_TPL_STAGE_ROUTER_MAX_TURNS_impact:-}"

# build
assert_eq "[SPEC-3] build runs"            "build"     "$(_runs build)"
assert_eq "[SPEC-3] build io_dests"         "file,stdout" "$_TPL_STAGE_IO_DESTS_build"
assert_eq "[SPEC-3] build router timeout"   "900"         "$_TPL_STAGE_ROUTER_TIMEOUT_build"
assert_eq "[SPEC-3] build router max_turns" "0"           "$_TPL_STAGE_ROUTER_MAX_TURNS_build"

# test
assert_eq "[SPEC-3] test runs"    "test"       "$(_runs test)"
assert_eq "[SPEC-3] test io_dests" "file,stdout"  "$_TPL_STAGE_IO_DESTS_test"

# review_lenses map group (#1295, ADR-047 §2): converted from type:parallel to
# type:map. The legacy single `review` stage (role review_report) is removed.
# lens-* individual stage vars are GONE (no stage_def_row for them any more).
assert_eq "[SPEC-3] review stage removed"        "" "$(_in_tpl review)"
assert_eq "[SPEC-3] lens-security stage removed" "" "$(_in_tpl lens-security)"
assert_eq "[SPEC-3] lens-scope stage removed"    "" "$(_in_tpl lens-scope)"
# review_lenses map group: roles/io/router come from the GROUP stage itself.
assert_eq "[SPEC-3] review_lenses is a map group" "map" "${_TPL_STAGE_TYPE_review_lenses:-}"
assert_eq "[SPEC-3] review_lenses lists its stages" \
    "lens-security,lens-performance,lens-red-team,lens-correctness,lens-tests,lens-scope,lens-sre,lens-rules" \
    "${_TPL_MAP_ELEMENTS_review_lenses:-}"
assert_eq "[SPEC-3] review_lenses io_dests"     "file" "${_TPL_STAGE_IO_DESTS_review_lenses:-}"
# 900 s a call, no turn cap, as build (#1801/#1944 lenses were cut off at 300 s).
assert_eq "[SPEC-3] review_lenses router timeout"   "900" "${_TPL_STAGE_ROUTER_TIMEOUT_review_lenses:-}"
assert_eq "[SPEC-3] review_lenses router max_turns" "0"   "${_TPL_STAGE_ROUTER_MAX_TURNS_review_lenses:-}"

# #2368: review-aggregator is retired — the engine sums up the lenses.
assert_eq "[SPEC-3] review-aggregator stage removed" "" "$(_in_tpl review-aggregator)"

# pr (T0 tool stage — no router section)
assert_eq "[SPEC-3] pr runs"    "pr-delivery" "$(_runs pr)"
assert_eq "[SPEC-3] pr io_dests" "file,stdout"  "$_TPL_STAGE_IO_DESTS_pr"

# ─── SPEC-4: resolve_template_file 'simple' returns the shipped path ─────────
# GUARD: template-resolver already handles id→path resolution; we verify the
# shipped file is reachable via the public API so --template simple dispatches
# correctly. Reverting simple.yaml would cause this assertion to also break
# (file not found → resolver returns nonexistent path), confirming load-bearing
# wiring. GUARD: not contorted to fail at baseline (resolver API unchanged).

set +e
_resolved="$(resolve_template_file "simple" "$REPO_ROOT")"
_resolve_rc=$?
set -e

assert_eq "[SPEC-4] resolve_template_file exit 0" "0" "$_resolve_rc"
assert_eq "[SPEC-4] resolve_template_file 'simple' returns shipped path" \
    "$REPO_ROOT/config/templates/simple.yaml" "$_resolved"

# ─── SPEC-11: dispatch units (cycles + map groups each fold to one) ───────────
# #2271 (ADR-068): design, impact and build_test_cycle fold into
# ONE outer loop, delivery_loop. #2433: the review lenses run inside it, so
# the count is 4 (#2445: plan is removed): hydrate, intake, cycle:delivery_loop, pr.
# #2614: 5 — issue-check after intake, before the loop. Audit D2/D3 (decided
# with the user 2026-12-14): 3 — intake runs inside the loop, only when
# something waits on it (audit E: issue-check folded into it); hydrate reads the issue on every run.
assert_eq "[SPEC-11] [D2] dispatch units count is 3" "3" "${#_TPL_DISPATCH_UNITS[@]}"
assert_eq "[SPEC-11] dispatch[0] stage:hydrate"        "stage:hydrate"        "${_TPL_DISPATCH_UNITS[0]}"
assert_eq "[SPEC-11] [D2] dispatch[1] cycle:delivery_loop"  "cycle:delivery_loop"  "${_TPL_DISPATCH_UNITS[1]}"
assert_eq "[SPEC-11] [D2] dispatch[2] stage:pr"             "stage:pr"             "${_TPL_DISPATCH_UNITS[2]}"

# ─── SPEC-18 (#2271, ADR-068): the outer loop and its rules ──────────────────
assert_eq "[SPEC-18] [#2433/R4] [D2] delivery_loop holds intake, the design-build-test loop, then the lenses (ADR-068 §1)" \
    "intake,build_test_cycle,review_lenses" "${_TPL_CYCLE_STAGES_delivery_loop:-}"
assert_eq "[#2433/R2] the lenses fail on a problem the change introduced, low included (decided 2026-12-14)" \
    "low medium high critical" "${_TPL_STAGE_FAIL_ON_review_lenses:-}"
assert_eq "[SPEC-18] [D2] intake or a design-build-test loop that does not pass ends the run: only the lenses send it round (ADR-068 §3)" \
    "intake build_test_cycle" "${_TPL_CYCLE_STOP_RUN_delivery_loop:-}"
assert_eq "[SPEC-18] a design that still fails ends the run (#2369, ADR-068 §3)" \
    "design" "${_TPL_CYCLE_STOP_RUN_build_test_cycle:-}"
assert_eq "[SPEC-18] delivery_loop runs at most 4 rounds (2026-11-29, raised from 2 by the user)" "4" "${_TPL_CYCLE_MAX_delivery_loop:-}"
assert_eq "[SPEC-18] delivery_loop halts when its rounds are spent" "halt" "${_TPL_CYCLE_ON_MAX_delivery_loop:-}"
# ADR-068 §8 (amended 2026-10-11): the template declares no `unowned:` — a
# loader that met one would have refused the template before this point.
assert_eq "[SPEC-18] simple.yaml declares no unowned: key" "0" \
    "$(grep -cE '^[[:space:]]+unowned:' "$REPO_ROOT/config/templates/simple.yaml" || true)"

# ─── SPEC-16 (#2369): design_verify_cycle is retired ─────────────────────────
_dvc_in_cycles=0
for _cyc in "${_TPL_CYCLES[@]}"; do [[ "$_cyc" == "design_verify_cycle" ]] && _dvc_in_cycles=1; done
assert_eq "[SPEC-16] _TPL_CYCLES has no design_verify_cycle (#2369)" "0" "$_dvc_in_cycles"

# ─── SPEC-14 / SPEC-5: build_test_cycle registered with correct stages and max ─
# CHANGE (B6 #1138, ADR-040): _TPL_CYCLES must contain build_test_cycle with its
# decomposed members (build/test + the mechanical gates + gate-aggregator).
# CHANGE (#1129 Change C, ADR-012): lint/coverage/mutation dropped → 6 members.
# max_iterations stays 5 (I10-B #1089) — the exit_when predicate (now on
# gate-aggregator) drives looping.

_btc_in_cycles=0
for _cyc in "${_TPL_CYCLES[@]}"; do [[ "$_cyc" == "build_test_cycle" ]] && _btc_in_cycles=1; done
assert_eq "[SPEC-14] _TPL_CYCLES contains build_test_cycle" "1" "$_btc_in_cycles"
assert_eq "[SPEC-14] _TPL_CYCLE_STAGES_build_test_cycle: design runs every round (ADR-068 §1)" \
    "design,test-author,build,test,issue-acceptance" \
    "$_TPL_CYCLE_STAGES_build_test_cycle"
assert_eq "[SPEC-5] [SPEC-14] _TPL_CYCLE_MAX_build_test_cycle is 3 (#2271)" \
    "3" "$_TPL_CYCLE_MAX_build_test_cycle"

# ─── SPEC-12: shape-floor is at index 7 in _TPL_STAGES (after build/test) ─────
# CHANGE (#1218, ADR-046): design-gate + impact inserted at indices 3,4 shift the
# whole build_test_cycle roster by +2 — shape-floor moves from index 5 to 7,
# gate-aggregator from 8 to 10 (design=2,design-gate=3,impact=4,build=5,test=6,
# shape-floor=7,acceptance-gate=8,secret-scan=9,gate-aggregator=10).

# #2614: issue-check before the loop moves each loop member up one.
assert_eq "[SPEC-12] [#1668/SPEC-2] _TPL_STAGES[5] == test (#2372; #2445: plan removed; #2614; audit E)" "test" "${_TPL_STAGES[5]}"
assert_eq "[SPEC-12] _TPL_STAGES[6] == issue-acceptance (the loop's last member, #2368)" \
    "issue-acceptance" "${_TPL_STAGES[6]}"

# ─── SPEC-13: design is at index 3; test-author follows at 4 (#2369) ─────────
assert_eq "[SPEC-13] _TPL_STAGES[2] == design (#2614; audit E)" "design" "${_TPL_STAGES[2]}"
assert_eq "[SPEC-13] _TPL_STAGES[3] == test-author (#2369)" "test-author" "${_TPL_STAGES[3]}"

# ─── SPEC-6 (guard, A3-pr #756): simple.yaml pr role unchanged by standard migration ──
# GUARD: simple.yaml's pr stage declares roles: [pr]. Since #1704 that role is
# provided by plugins/agent/pr-delivery (it previously read pr_delivery, so the
# role missed and id-match handed the stage to the pr-open tool instead). The
# template side must stay `pr` for that binding to hold.
assert_eq "[SPEC-6] simple.yaml: the pr stage runs pr-delivery (guard)" \
    "pr-delivery" "$(_runs pr)"

# ─── SPEC-7 (I9-B): template_merge_policy() returns "auto_unless_flagged" for simple.yaml ─
# CHANGE I9-B (#1050): simple.yaml restored to auto_unless_flagged; I9-A had set it to
# manual as a placeholder. This assertion now reflects the intended default.
assert_eq "[SPEC-7] template_merge_policy() == auto_unless_flagged" \
    "auto_unless_flagged" "$(template_merge_policy)"

# Retirement guards (I10-C #1090 + B6 #1138): test_assessment is excluded from
# build_test_cycle; convergence is owned by the gate-aggregator. That invariant
# is already enforced above — SPEC-14 pins _TPL_CYCLE_STAGES to the decomposed
# gate roster (test_assessment absent) and SPEC-15 pins the exit_when source to
# gate-aggregator. No separate assertion is added here to avoid duplicating those checks.

# SPEC-6 (deployed.yaml's plan max_turns) went with the plan stage (#2445).
DEPLOYED_TPL="$REPO_ROOT/config/templates/deployed.yaml"
set +e
load_template "$DEPLOYED_TPL"
_dep_load_rc=$?
set -e
assert_eq "[SPEC-6] deployed.yaml loads without error" "0" "$_dep_load_rc"
# #2614 (ADR-074): the issue is checked in simple only — deployed runs the last steps.
assert_eq "[#2614] deployed.yaml runs no issue-check" "" "$(printf '%s\n' "${_TPL_STAGES[@]}" | grep -x 'issue-check' || true)"

# ─── deployed.yaml has simple.yaml's loop shape (ADR-068 §1) ─────────────────
assert_eq "[ADR-068 §1] [D2] deployed.yaml: delivery_loop holds intake, the design-build-test loop, then the lenses" \
    "intake,build_test_cycle,review_lenses" "${_TPL_CYCLE_STAGES_delivery_loop:-}"
assert_eq "[ADR-068 §1] deployed.yaml: design runs every round of the build loop" \
    "design" "$(cut -d, -f1 <<< "${_TPL_CYCLE_STAGES_build_test_cycle:-}")"
assert_eq "[ADR-068 §3] deployed.yaml: a design that still fails ends the run" \
    "design" "${_TPL_CYCLE_STOP_RUN_build_test_cycle:-}"
assert_eq "[ADR-068 §3] [D2] deployed.yaml: intake or a build loop that does not pass ends the run" \
    "intake build_test_cycle" "${_TPL_CYCLE_STOP_RUN_delivery_loop:-}"
assert_eq "[ADR-068 §2] deployed.yaml: the build loop runs at most 3 rounds" \
    "3" "${_TPL_CYCLE_MAX_build_test_cycle:-}"
assert_eq "[ADR-068 §2] deployed.yaml: delivery_loop runs at most 4 rounds, as simple.yaml" \
    "4" "${_TPL_CYCLE_MAX_delivery_loop:-}"

# ─── Results ─────────────────────────────────────────────────────────────────

print_test_results
