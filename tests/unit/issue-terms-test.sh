#!/usr/bin/env bash
# tests/unit/issue-terms-test.sh — an issue's ## Terms section reaches every
# stage word for word (#2555, ADR-069).
#
# Why: on #1764 run 43772987273 the issue said "that run's progress comment
# (ADR-064)". Intake's requirement kept "the run's progress comment" and lost
# "(ADR-064)", which said which comment; design, which never sees the issue,
# defined it as a new comment, and the coverage check, with only design's
# definition, said "covered". A term the issue defines must travel with the
# requirements, untouched by a model.
#
# TM4 [change] design's prompt shows the terms
# TM5 [change] design's coverage check is shown the terms, and told a SPEC that
#              uses a term differently from its definition contradicts it
# (TM1-TM3, TM7: the copy of the Terms in intake's result is gone. The Terms
#  are part of the issue's text, which each stage reads under its Records.)
# TM6 [change] test-author's and issue-acceptance's prompts show the terms
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
# shellcheck source=../../tests/lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
# shellcheck source=../../scripts/lib/acceptance-block.sh
source "$REPO_ROOT/scripts/lib/acceptance-block.sh"
print_test_header "an issue's terms reach every stage word for word (#2555)"
setup_test_env "issue-terms"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
set +e

TERMS='- **Run-status comment:** the comment ADR-064 already posts for every run. Not a new comment.
- **Holder:** who has the claim: the run id and machine, or the CI run URL.'
ISSUE_JSON="$(jq -nc --arg t "$TERMS" '{title: "Claim an issue",
    body: ("## Decision\n\nClaim the issue.\n\n## Terms\n\n" + $t + "\n\n## Required behavior\n\n- **R1.** The run-status comment (ADR-064) names the holder.")}')"
REPLY=$'RQCLA: open — The run-status comment (ADR-064) names the holder.\nsource: HYTEXT-1:2'

# _intake_list <dir> <issue json> [prev input_fp] — intake's records and the
# meta its result carries (<dir>/meta.json), as intake writes them, with only
# the model stubbed.
_intake_list() {
    ( export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR" _INTAKE_PREV_FP="${3:-}"
      export ZBUILD_CURRENT_STAGE=intake; unset ZBUILD_STAGE_FILE   # as intake runs (ADR-054)
      # shellcheck source=../../plugins/agent/intake/plugin.sh
      source "$REPO_ROOT/plugins/agent/intake/plugin.sh" >/dev/null 2>&1
      route_to_model() {
          [[ "$2" == *"THE REPOSITORY —"* ]] && { zb_test_repo_holds "$2"; return 0; }   # audit E: the repository check finds every requirement still needed
          if [[ "$2" == *"Your job: check the list of requirements"* ]]; then zb_test_intake_holds "$2"
          else printf '%s\n' "$REPLY"; fi
      }
      mkdir -p "$1"
      zb_test_intake_blocks "$1" "$2"; _intake_requirements_take "$2" "$1/intake-output.json" "$1/hydrate-output.json" && printf '%s\n' "$_INTAKE_REQ_META" > "$1/meta.json" ) >/dev/null 2>&1
}

# The issue's words and intake's records, as intake writes them: what the
# stages below are handed.
REQ="$TEST_TEMP_DIR/req"
_intake_list "$REQ" "$ISSUE_JSON"
IRF="$(zb_test_intake_result "$TEST_TEMP_DIR/ir/artifacts" "x" "$(cat "$REQ/meta.json")")"; REQR="$(zb_test_requirements "$TEST_TEMP_DIR/ir/artifacts" '{"requirements":[{"id":"RQCLA-1","text":"The run-status comment (ADR-064) names the holder."}]}')"

# _pwof <prompt> — its Records section: what the engine drew, not the stage's own text.
_pwof() { awk '/^## Records$/ { on = 1; next } on && /^## / { on = 0 } on' <<< "$1"; }

# ── TM4 ──────────────────────────────────────────────────────────────────────
print_test_section "TM4: design's prompt"
# The terms are the issue's own words: each stage reads them in the issue's
# text, under its Records (ADR-067 §2), and is told what a term means.
FIX="$TEST_TEMP_DIR/fix"; FA="$FIX/state/artifacts"; mkdir -p "$FA"
git -C "$FIX" init -q >/dev/null 2>&1
cp "$REQR" "$FA/intake-output.json"; cp "$REQ/hydrate-output.json" "$FA/hydrate-output.json"
zb_test_stage_index "$FIX/state/stage-inputs.json" "$FA"
printf 'scope: all\n' > "$FIX/state/scope-manifest.md"
( export ZBUILD_CURRENT_STAGE=design; source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1
  route_to_model() { printf '%s' "$2" > "$TEST_TEMP_DIR/design-prompt"; return 1; }
  export ZBUILD_REPO_ROOT="$FIX" ZBUILD_STAGE_INPUTS="$FIX/state/stage-inputs.json" ZBUILD_RUN_ID=tm4 ZBUILD_STAGE_TRY=1 ZBUILD_ARTIFACT_DIR="$FA"
  zb_test_dispatch_blocks design "$FIX/state" hydrate intake
  _design_stage_run_inner "$FIX/state/scope-manifest.md" "$FA" ) >/dev/null 2>&1
_dp="$(cat "$TEST_TEMP_DIR/design-prompt" 2>/dev/null)"
assert_contains "[TM4] design's prompt has the terms section" "$_dp" "### Terms from the issue — each means this, and only this"
assert_contains "[TM4] ...with each term as the issue wrote it, in its Records" "$(_pwof "$_dp")" "the comment ADR-064 already posts for every run. Not a new comment."

# ── TM5 ──────────────────────────────────────────────────────────────────────
print_test_section "TM5: design's coverage check"
( export ZBUILD_CURRENT_STAGE=design; source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1
  export ZBUILD_RUN_ID=tm5 ZBUILD_STAGE_TRY=1 ZBUILD_REPO_ROOT="$TEST_TEMP_DIR"
  route_to_model() { printf '%s' "$2" > "$TEST_TEMP_DIR/cov-prompt"; printf 'RQCLA-1: holds — covered by DSCLA-1\n\nDSCLA-1: holds — it holds\n'; }
  D5="$TEST_TEMP_DIR/t5/state/artifacts"; mkdir -p "$D5"; cp "$REQR" "$D5/intake-output.json"; cp "$REQ/hydrate-output.json" "$D5/hydrate-output.json"
  _r5="$(zb_test_design "$D5" $'DSCLA: proposed — the run-status comment names the holder\ntype: spec\ntag: code\nrequirements: RQCLA-1\nparts: When: a run claims the issue\nparts: Then: the comment names the holder\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none')"; zb_test_design_blocks "$_r5" "$D5/intake-output.json"
  _design_validate "$_r5" "$D5/intake-output.json" "the issue" "" "" T2 ) >/dev/null 2>&1
_cp="$(cat "$TEST_TEMP_DIR/cov-prompt" 2>/dev/null)"
assert_contains "[TM5] the check is shown the terms, in its Records" "$(_pwof "$_cp")" "the comment ADR-064 already posts for every run. Not a new comment."
assert_contains "[TM5] ...and told a part using a term differently contradicts it (#2567: any part)" "$_cp" \
    "Any part of the plan that uses a term differently contradicts it"

# ── TM6 ──────────────────────────────────────────────────────────────────────
print_test_section "TM6: test-author and issue-acceptance"
R="$TEST_TEMP_DIR/ta/repo"; TA="$TEST_TEMP_DIR/ta/state/artifacts"; mkdir -p "$R/tests" "$TA"
( cd "$R" && git init -q -b main . && git config user.email t@e.st && git config user.name t \
    && : > README && git add -A && git commit -q -m seed && git checkout -q -b work ) >/dev/null 2>&1
printf '{"schema_version":1}' > "$TEST_TEMP_DIR/ta/state/pipeline-state.json"
export ZBUILD_RUN_ID=tm6 ZBUILD_STAGE_TRY=1; zb_test_design "$TA" $'DSCLA: proposed — the run-status comment names the holder\ntype: spec\ntag: code\nrequirements: RQCLA-1\nparts: When: a run claims the issue\nparts: Then: the comment names the holder\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none' >/dev/null
cp "$IRF" "$TA/intake-output.json"; cp "$REQ/hydrate-output.json" "$TA/hydrate-output.json"
( export ZBUILD_REPO_ROOT="$R" ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/ta/events.jsonl"
  export ZBUILD_CURRENT_STAGE=test-author; unset ZBUILD_STAGE_FILE   # as test-author runs (ADR-054)
  # shellcheck source=../../plugins/agent/test-author/plugin.sh
  source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
  route_to_model_loop() { cp "$2" "$TEST_TEMP_DIR/ta-prompt"; zb_test_author_holds "$(cat "$2")"; _ROUTE_LOOP_TERMINATED_REASON=done_sentinel; _ROUTE_LOOP_LAST_RESPONSE=LOOP_COMPLETE; return 0; }
  route_to_model() { zb_test_check_ok "$2"; }
  zb_test_dispatch test-author "$TEST_TEMP_DIR/ta/state" hydrate intake design
  test_author_run test-author "$TEST_TEMP_DIR/ta/state/pipeline-state.json" ) >/dev/null 2>&1
assert_contains "[TM6] test-author's prompt shows the terms, in its Records" "$(_pwof "$(cat "$TEST_TEMP_DIR/ta-prompt" 2>/dev/null)")" \
    "the comment ADR-064 already posts for every run. Not a new comment."

G="$TEST_TEMP_DIR/repo"; mkdir -p "$G/core"
( cd "$G" && git init -q -b main && git config user.email t@t && git config user.name t
  printf 'keep\n' > core/a.sh && git add -A && git commit -q -m base
  git checkout -q -b feature && printf 'keep\nmore\n' > core/a.sh && git commit -qam change ) >/dev/null 2>&1
S="$TEST_TEMP_DIR/ia"; A="$S/artifacts"; IN="$S/inputs/artifacts"; mkdir -p "$A" "$IN"
printf '{}' > "$S/pipeline-state.json"
zb_test_intake_result "$IN" "Claim an issue." "$(cat "$REQ/meta.json")" >/dev/null
zb_test_design "$IN" $'DSCLA: proposed — the run-status comment names the holder\ntype: spec\ntag: code\nrequirements: RQCLA-1\nparts: When: a run claims the issue\nparts: Then: the comment names the holder\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none' >/dev/null
zb_test_test_run_output "$IN" pass 1 0 >/dev/null
cp "$REQR" "$IN/intake-output.json"   # the run keeps every stage's outputs in one folder
cp "$REQ/hydrate-output.json" "$IN/hydrate-output.json"   # the issue's words, with its Terms, hydrate's (#2680)
zb_test_stage_index "$S/stage-inputs.json" "hydrate_records=$IN/hydrate-output.json" "intake_result=$IN/intake-output.json" "intake_records=$IN/intake-output.json" "design_records=$IN/design-output.json" "test_results=$IN/test-output.json"
( export ZBUILD_STAGE_INPUTS="$S/stage-inputs.json" ZBUILD_ARTIFACT_DIR="$A" ZBUILD_REPO_ROOT="$G"
  export ZBUILD_CURRENT_STAGE=issue-acceptance; unset ZBUILD_STAGE_FILE   # as issue-acceptance runs (ADR-054)
  # shellcheck source=../../plugins/agent/issue-acceptance/plugin.sh
  source "$REPO_ROOT/plugins/agent/issue-acceptance/plugin.sh" >/dev/null 2>&1
  route_to_model() { printf '%s' "$2" > "$TEST_TEMP_DIR/ia-prompt"; printf 'MET: RQCLA-1\nUNASKED: none\n'; }
  zb_test_dispatch_blocks issue-acceptance "$S" hydrate intake design test
  cd "$G" && issue_acceptance_run issue-acceptance "$S/pipeline-state.json" ) >/dev/null 2>&1
assert_contains "[TM6] issue-acceptance's prompt shows the terms, in its Records" "$(_pwof "$(cat "$TEST_TEMP_DIR/ia-prompt" 2>/dev/null)")" \
    "the comment ADR-064 already posts for every run. Not a new comment."

cleanup_test_env
print_test_results
exit $((FAIL > 0))
