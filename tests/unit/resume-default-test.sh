#!/usr/bin/env bash
# tests/unit/resume-default-test.sh — resume by default; --no-resume recreates;
# each stage decides what to reuse (#2225 §4).
#
# Why: after a usage-limit abort, re-adding zbuild-run starts a NEW run that
# hydrate seeds with the old artifacts — but no stage is told it is a resume,
# so design runs again (~20 min, #1835 and #1837 on 2026-09-29) and the loop's
# rounds reset. The run's intent now reaches every stage the way the others do
# (ZBUILD_SELF_HOST ⇔ --self-host): one variable, ZBUILD_RESUME.
#
# R1 [change] the runner's resume intent: 1 by default, 0 with --no-resume, and
#             ZBUILD_RESUME=0 in the environment is the same as --no-resume
# R2 [change] the runner exports it before any stage runs
# R3 [change] the pipeline workflow has a no_resume input that passes --no-resume;
#             the daemon leaves it at the default
# R4 [change] hydrate under ZBUILD_RESUME=0 puts back nothing but each stage's record numbering — and still adopts
#             the saved history, so the next snapshot extends it instead of
#             force-pushing a new one over it (review #2229)
# R5 [change] design always makes its model call, even for a prior design that
#             passed design-gate and spec-coverage on the same issue text — it
#             emits no design.reused, and the prior design reaches the prompt as
#             its latest design, every claim re-checked (#2299, ADR-021 §7).
#             #2035 run 37289704344 kept an untested design in 1 second.
# R6–R11 [guard] design runs in each case the old reuse rule turned on:
#             ZBUILD_RESUME=0, changed issue text,
#             an ordinary failed gate (R8b), a rewind, an uncovered spec, and
#             a gate pass for a different design.md.
#             With the reuse rule gone no code path tells these apart: each
#             one guards against a skip coming back under that condition.
# DB1 [change] design is told a recorded decision binds; anything else the
#              issue proposes is a starting point (ADR-069 §3)
# R12 [change] design's result carries no design_sha (#2369: the checks that
#             were design-gate are design's own): its only reader was
#             the design-reuse skip #2299 removed, so a field nobody reads is
#             gone (#2324)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
export REPO_ROOT

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"

print_test_header "resume by default; --no-resume recreates (#2225 §4)"
setup_test_env "resume-default"
# shellcheck source=../../tests/lib/engine-parts.sh
source "$REPO_ROOT/tests/lib/engine-parts.sh"
# runner.sh with main's steps read back in at their calls (#2743): main's code
# is read as it runs.
_RUNNER_MAIN_SRC="$TEST_TEMP_DIR/runner-main.sh"
zb_test_runner_main_src "$REPO_ROOT" > "$_RUNNER_MAIN_SRC"
unset ZBUILD_RESUME 2>/dev/null || true

print_test_section "R1/R2: the runner"
_intent="$(
    # shellcheck source=../../core/pipeline/runner.sh
    source "$REPO_ROOT/core/pipeline/runner.sh" >/dev/null 2>&1
    if declare -F _runner_resume_intent >/dev/null 2>&1; then
        printf '%s %s %s' "$(_runner_resume_intent false)" "$(_runner_resume_intent true)" \
            "$(ZBUILD_RESUME=0 _runner_resume_intent false)"
    else
        printf 'missing'
    fi
)"
assert_eq "[R1] default → 1, --no-resume → 0, ZBUILD_RESUME=0 → 0" "1 0 0" "$_intent"
if grep -qE 'export ZBUILD_RESUME' "$_RUNNER_MAIN_SRC"; then
    assert_pass "[R2] the runner exports ZBUILD_RESUME for the stages"
else
    assert_fail "[R2] the runner exports ZBUILD_RESUME for the stages" "no export"
fi

print_test_section "R3: the workflows"
_wf="$(cat "$REPO_ROOT/.github/workflows/zbuild-pipeline.yml")"
assert_contains "[R3] the pipeline workflow declares a no_resume input" "$_wf" "no_resume:"
assert_contains "[R3] ...and passes --no-resume when it is set" "$_wf" "args+=(--no-resume)"
if grep -q 'no_resume' "$REPO_ROOT/.github/workflows/zbuild-daemon.yml"; then
    assert_fail "[R3] the daemon leaves resume at the default" "it sets no_resume"
else
    assert_pass "[R3] the daemon leaves resume at the default"
fi

print_test_section "R4: hydrate under --no-resume"
_H="$TEST_TEMP_DIR/hydrate"; mkdir -p "$_H/state/artifacts" "$_H/events"
_calls="$TEST_TEMP_DIR/hydrate-calls"; : > "$_calls"
# Hydrate reads the issue on every run (audit D2/D3): GitHub, faked.
# shellcheck source=../lib/gh-issue-fake.sh
source "$REPO_ROOT/tests/lib/gh-issue-fake.sh"; _set_gh_mock "an issue" "its body" 0
(
    export ZBUILD_STATE_DIR="$_H/state" ZBUILD_ARTIFACT_DIR="$_H/state/artifacts" ZBUILD_ISSUE="$(zb_test_issue)"
    export ZBUILD_EVENTS_DIR="$_H/events" ZBUILD_EVENTS_JSONL="$_H/events/events.jsonl" ZBUILD_RESUME=0
    source "$REPO_ROOT/plugins/tool/hydrate/plugin.sh" >/dev/null 2>&1
    emit_event() { :; }
    _artifact_persist_has_identity() { return 0; }
    _hydrate_fetch() { echo fetch >> "$_calls"; return 0; }
    _artifact_persist_restore() { echo restore >> "$_calls"; _ARTIFACT_PERSIST_LAST_STATUS=empty; return 0; }
    _artifact_persist_adopt_remote() { echo adopt >> "$_calls"; return 0; }
    hydrate_run hydrate "$_H/state/pipeline-state.json"
) >/dev/null 2>&1 || true
assert_eq "[R4] the saved history is still fetched, restored and adopted" "fetch restore adopt " "$(tr '\n' ' ' < "$_calls")"
# Nothing was saved: a first run (the --no-resume reason: hydrate-fresh-numbering-test.sh FN1).
assert_contains "[R4] ...and the result says why" \
    "$(jq -r '.reason // empty' "$_H/state/artifacts/hydrate-output.json" 2>/dev/null)" "first run"

print_test_section "R5–R11: design always runs"
# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh"
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=design
MODEL_CALLS="$TEST_TEMP_DIR/design-model-calls"; : > "$MODEL_CALLS"
DESIGN_EVENTS="$TEST_TEMP_DIR/design-events"; : > "$DESIGN_EVENTS"
# The model: design's call answers in design's records (#2678), so the stage
# reaches its success path; its validator call answers that all holds.
route_to_model() {
    if [[ "$2" == *"You are checking whether a PLAN"* ]]; then
        printf 'RQWORK-1: holds — covered by DSFRSH-1\n\nDSFRSH-1: holds — it holds\n'; return 0
    fi
    echo call >> "$MODEL_CALLS"
    printf '%s\n' "$2" > "$MOCK_PROMPT_COPY" 2>/dev/null || true
    printf 'DSFRSH: proposed — Design (fresh): an empty input returns rc 1\ntype: spec\ntag: no-code\nrequirements: RQWORK-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none\n'
    return 0
}
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
apply_scope_redaction() { cp "$1" "$2"; return 0; }
emit_event() { printf '%s\n' "$1" >> "$DESIGN_EVENTS"; return 0; }

FIX="$TEST_TEMP_DIR/fix"; mkdir -p "$FIX"
git -C "$FIX" init -q; git -C "$FIX" config user.email t@t; git -C "$FIX" config user.name t
printf 'x\n' > "$FIX/foo.sh"; git -C "$FIX" add -A; git -C "$FIX" commit -qm seed
export ZBUILD_REPO_ROOT="$FIX"

# _design_case <name> [prior-gate-fault] [resume] [goal-now] [existing-design] [coverage] [sha-mismatch] — prints model calls.
_design_case() {
    local d="$TEST_TEMP_DIR/$1" fault="${2:-}" resume="${3:-1}" goal="${4:-Migrate the thing.}" existing="${5:-}"
    local coverage="${6:-pass}" mismatch="${7:-}"
    # An earlier run's outputs are where hydrate puts them: the live places
    # (ADR-021, amended).
    local ad="$d/state/artifacts" rr="$d/state"
    mkdir -p "$ad"
    printf 'scope: all\n' > "$d/state/scope-manifest.md"
    printf '%s\n' "$goal" > "$d/state/intake.md"
    zb_test_stage_index "$d/state/stage-inputs.json" "intake_records=$(zb_test_requirements "$d/req" "$(jq -nc --arg g "$goal" '{requirements: [{id: "RQWORK-1", text: $g}]}')")"
    # The prior run's design: its records, where hydrate puts them (#2678).
    ZBUILD_RUN_ID=prior ZBUILD_STAGE_TRY=1 zb_test_design "$ad" $'DSPRIO: proposed — Design (prior): the empty input is refused\ntype: spec\ntag: no-code\nrequirements: RQWORK-1' > /dev/null
    local _sha; _sha="$(git hash-object "$ad/design-output.json")"
    [[ -n "$mismatch" ]] && _sha="0000000000000000000000000000000000000000"
    jq -n --arg sha "$_sha" '{output: 1,outcome:"pass",reason:"build-ready",data:{design_sha:$sha}}' > "$rr/artifacts/design-gate-output.json"
    stage_result_write "$rr/artifacts/spec-coverage-gate-output.json" "$coverage" "x"
    # $2 set → the prior run ended on an ordinary failed gate.
    if [[ -n "$fault" ]]; then
        printf '{"output":1,"outcome":"fail","reason":"x"}\n' > "$rr/artifacts/gate-aggregator-output.json"
    fi
    [[ -n "$existing" ]] && ZBUILD_RUN_ID=this ZBUILD_STAGE_TRY=1 zb_test_design "$ad" $'DSTHIS: proposed — Design (this run)\ntype: decision' > /dev/null
    : > "$MODEL_CALLS"; : > "$DESIGN_EVENTS"
    ZBUILD_STAGE_INPUTS="$d/state/stage-inputs.json" zb_test_dispatch_blocks design "$d/state" hydrate intake
    ( cd "$FIX" && ZBUILD_STATE_DIR="$d/state" ZBUILD_RESUME="$resume" ZBUILD_STAGE_INPUTS="$d/state/stage-inputs.json" \
        ZBUILD_RUN_ID="run-$1" ZBUILD_STAGE_TRY=1 MOCK_PROMPT_COPY="$d/prompt-seen.txt" \
        _design_stage_run_inner "$d/state/scope-manifest.md" "$ad" ) >/dev/null 2>&1
    echo "$?" > "$d/stage-rc"
    wc -l < "$MODEL_CALLS" | tr -d ' '
}

assert_eq "[R5] a prior design that passed both checks on the same issue text — design still makes its model call" "1" "$(_design_case r5)"
if grep -qx 'design.reused' "$DESIGN_EVENTS"; then
    assert_fail "[R5] ...and emits no design.reused" "design.reused was emitted"
else
    assert_pass "[R5] ...and emits no design.reused"
fi
assert_eq "[R5] ...and the design stage finishes successfully" "0" "$(cat "$TEST_TEMP_DIR/r5/stage-rc" 2>/dev/null)"
assert_contains "[R5] ...this run's design is the one the model wrote" \
    "$(jq -r '[.records[].text] | join(" ")' "$TEST_TEMP_DIR/r5/state/artifacts/design-output.json" 2>/dev/null)" "Design (fresh)"
_r5_prompt="$(tr '\n' ' ' < "$TEST_TEMP_DIR/r5/prompt-seen.txt" 2>/dev/null | tr -s ' ')"
assert_contains "[R5] ...the prior design reaches the prompt" "$_r5_prompt" "Design (prior)"
assert_contains "[R5] ...as design's latest design, every claim re-checked against the tree" "$_r5_prompt" "### YOUR PLAN, AND FINDINGS FOR YOU"
# ADR-069 §3: a solution the issue proposes is a starting point for design too.
assert_contains "[DB1] design is told a recorded decision binds" "$_r5_prompt" \
    "A section that records a decision (for example \"Decision:\") is binding"
assert_contains "[DB1] design is told any other proposal is a starting point" "$_r5_prompt" \
    "is a starting point, not the answer"
assert_eq "[R6] under ZBUILD_RESUME=0 design runs" "1" "$(_design_case r6 "" 0)"
assert_eq "[R7] when the issue text changed design runs" "1" "$(_design_case r7 "" 1 "Migrate the OTHER thing.")"
assert_eq "[R8b] after an ordinary failed gate, design runs" "1" "$(_design_case r8b failed)"
assert_eq "[R9] when this run already has a design (a rewind), design runs" "1" "$(_design_case r9 "" 1 "Migrate the thing." yes)"
assert_eq "[R10] when the prior spec-coverage said uncovered (fail), design runs" "1" "$(_design_case r10 "" 1 "Migrate the thing." "" fail)"
assert_eq "[R11] when the gate's pass was for a different design.md, design runs" "1" "$(_design_case r11 "" 1 "Migrate the thing." "" covered yes)"

print_test_section "R12: design's result carries no design_sha"
# #2369: design-gate's checks are design's own; its result is design-output.json.
_design_case r12 >/dev/null
# Vacuity guard: design must have written its result, or "no design_sha" is trivially true.
assert_eq "[R12] design wrote its result with an outcome" "yes" \
    "$(jq -r 'if (.outcome // "") != "" then "yes" else "no" end' "$TEST_TEMP_DIR/r12/state/artifacts/design-output.json" 2>/dev/null)"
assert_eq "[R12] ...and the result has no design_sha" "absent" \
    "$(jq -r 'if (.data | has("design_sha")) or has("design_sha") then "present" else "absent" end' "$TEST_TEMP_DIR/r12/state/artifacts/design-output.json" 2>/dev/null)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
