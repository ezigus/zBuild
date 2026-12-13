#!/usr/bin/env bash
# plugins/agent/build/tests/build-stage-fixture.sh — what the build stage's
# tests share: the repository, the prompt-capturing loop, design's records.
# Sourced by build-test.sh, build-numstat-test.sh, build-scratch-test.sh and
# build-stage-run-test.sh after their setup_test_env (split from one file to
# keep each under 500 lines, ADR-076). Not a test of its own.
# shellcheck disable=SC2034,SC2154  # the variables this file and build-stage-fixture.sh share: set in one, read in the other

# #1921 follow-up: reserved test identity (zb_test_issue). These were real
# issue numbers; a run keyed to one writes fabricated prior work onto that
# issue's state branch. Only identity positions and the strings DERIVED from
# them are swept — a bare number elsewhere is not an identity.
_ZB_ID="$(zb_test_issue)"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"

export ZBUILD_RUN_ID="build-test-$$" ZBUILD_STAGE_TRY=1
export ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
export ZBUILD_ISSUE="$_ZB_ID"

PLUGIN_DIR="$REPO_ROOT/plugins/agent/build"
export ZBUILD_CURRENT_STAGE=build   # the stage its code runs as (ADR-078)

# shellcheck source=../../../../plugins/agent/build/plugin.sh
source "$PLUGIN_DIR/plugin.sh"

# ─── Shared fixtures ─────────────────────────────────────────────────────────
SCOPE_MANIFEST="$TEST_TEMP_DIR/scope-manifest.md"
cat > "$SCOPE_MANIFEST" <<'EOF'
+ core/
+ fixtures/
+ plugins/
EOF

# ─── Test git repo setup ─────────────────────────────────────────────────────
# Each inner-run gets its own temp git repo so `git diff HEAD` is meaningful.
setup_build_repo() {
    local name="$1"
    local repo="$TEST_TEMP_DIR/$name"
    mkdir -p "$repo/fixtures"
    ( cd "$repo" \
      && git init -q \
      && git config user.email "test@zbuild" \
      && git config user.name  "zbuild-test" \
      && echo "seed" > fixtures/seed.txt \
      && git add fixtures/seed.txt \
      && git commit -q -m "seed" )
    printf '%s\n' "$repo"
}

# ─── Prompt-capture mock (file-based — survives subshell boundary) ───────────
_CAPTURED_PROMPT_FILE="$TEST_TEMP_DIR/captured-build-prompt.txt"
: > "$_CAPTURED_PROMPT_FILE"

# apply_scope_redaction passthrough
apply_scope_redaction() {
    local _input="$1"
    local _output="$2"
    cp "$_input" "$_output"
    emit_event "redaction.applied" \
        "input=$_input" "output=$_output" \
        "size_before=0" "size_after=0" "redactions=0" \
        "scope_hash=mock" "cycle=0"
    return 0
}

# Mock route_to_model_loop: writes the prompt file content to the capture file,
# performs the configured edit inside $cwd, sets loop globals, returns rc.
# Behavior controlled by globals MOCK_LOOP_EDIT_FILE / MOCK_LOOP_EDIT_CONTENT /
# MOCK_LOOP_RC / MOCK_LOOP_REASON / MOCK_LOOP_ITERATIONS.
MOCK_LOOP_EDIT_FILE=""
MOCK_LOOP_EDIT_CONTENT=""
MOCK_LOOP_RC=0
MOCK_LOOP_REASON="done_sentinel"
MOCK_LOOP_ITERATIONS=1
MOCK_LOOP_EXTRA_FILES=""
route_to_model_loop() {
    # Args: tier prompt_file cwd [flags...]
    local _prompt_file="$2"
    local _cwd="$3"
    [[ -f "$_prompt_file" ]] && cp "$_prompt_file" "$_CAPTURED_PROMPT_FILE"
    # Build writes its records to the reply file its prompt names.
    local _rf; _rf="$(grep -m1 -oE '/[^ ]*/build-reply\.txt' "$_prompt_file" 2>/dev/null || true)"
    [[ -n "$_rf" && -n "${MOCK_LOOP_REPLY:-}" ]] && printf '%s\n' "$MOCK_LOOP_REPLY" > "$_rf"
    if [[ -n "$MOCK_LOOP_EDIT_FILE" && -d "$_cwd" ]]; then
        mkdir -p "$_cwd/$(dirname "$MOCK_LOOP_EDIT_FILE")"
        printf '%s' "$MOCK_LOOP_EDIT_CONTENT" > "$_cwd/$MOCK_LOOP_EDIT_FILE"
    fi
    if [[ -n "$MOCK_LOOP_EXTRA_FILES" && -d "$_cwd" ]]; then
        local _ef
        for _ef in $MOCK_LOOP_EXTRA_FILES; do
            mkdir -p "$_cwd/$(dirname "$_ef")"
            printf 'scratch' > "$_cwd/$_ef"
        done
    fi
    _ROUTE_LOOP_ITERATIONS="$MOCK_LOOP_ITERATIONS"
    _ROUTE_LOOP_TERMINATED_REASON="$MOCK_LOOP_REASON"
    _ROUTE_LOOP_INPUT_TOKENS=100
    _ROUTE_LOOP_OUTPUT_TOKENS=50
    return "$MOCK_LOOP_RC"
}

# ─── T_PROMPT fixtures ───────────────────────────────────────────────────────
ARTIFACT_DIR_PROMPT="$TEST_TEMP_DIR/artifacts_prompt"
mkdir -p "$ARTIFACT_DIR_PROMPT"

# #2678: design's step, as its record.
PLAN_JSON_PROMPT="$(zb_test_design "$TEST_TEMP_DIR/design_prompt" $'DSFIXT: proposed — the fixture exists\ntype: spec\ntag: code\nrequirements: RQFIXT-1\nparts: When: the build runs\nparts: Then: the fixture is there\n\nDSDUMM: proposed — create the fixture\ntype: step\nareas: fixtures/build-test-dummy.txt\nserves: DSFIXT-1')"
# Build answers it in its reply file; its check notes each answer holds.
MOCK_LOOP_REPLY=""
route_to_model() { local i; for i in $(grep -oE '^BU[A-Z0-9]+-[0-9]+: done' <<< "$2" | cut -d: -f1 | sort -u); do printf '%s: holds — it holds\n\n' "$i"; done; }

OUT_DIFF_PROMPT="$ARTIFACT_DIR_PROMPT/diff.patch"
OUT_SUMMARY_PROMPT="$ARTIFACT_DIR_PROMPT/build-summary.json"

# Configure mock to edit fixtures/build-test-dummy.txt inside the repo.
REPO_PROMPT="$(setup_build_repo "repo_prompt")"
export ZBUILD_REPO_ROOT="$REPO_PROMPT"
# #661 / ADR-020 amendment: build's diff.patch is now the cumulative
# baseline→HEAD delta. Set ZBUILD_STATE_DIR + write intake-baseline-ref.txt
# pinned to the seed SHA so post-commit `git diff $baseline..HEAD` returns
# the dummy file the mock loop adds (rather than empty `git diff HEAD`).
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state_prompt"
mkdir -p "$ZBUILD_STATE_DIR"
ZBUILD_RUN_START_COMMIT="$(git -C "$REPO_PROMPT" rev-parse HEAD)"; export ZBUILD_RUN_START_COMMIT
MOCK_LOOP_EDIT_FILE="fixtures/build-test-dummy.txt"
MOCK_LOOP_EDIT_CONTENT="dummy"
MOCK_LOOP_ITERATIONS=2
MOCK_LOOP_REASON="done_sentinel"
MOCK_LOOP_REPLY=$'BUDUMM: done — the fixture\nstep: DSDUMM-1\nquote: fixtures/build-test-dummy.txt | dummy'

set +e
_build_stage_run_inner \
    "$SCOPE_MANIFEST" \
    "$PLAN_JSON_PROMPT" \
    "$OUT_DIFF_PROMPT" \
    "$OUT_SUMMARY_PROMPT" \
    "$ARTIFACT_DIR_PROMPT" >/dev/null 2>&1
rc_prompt=$?
set -e

_captured_prompt="$(cat "$_CAPTURED_PROMPT_FILE")"

# T3's artifact folder and an old plan file, which the stage-run tests copy too.
ARTIFACT_DIR_T3="$TEST_TEMP_DIR/artifacts_t3"
mkdir -p "$ARTIFACT_DIR_T3"

PLAN_JSON_T3="$ARTIFACT_DIR_T3/plan.json"
cat > "$PLAN_JSON_T3" <<'EOF'
{
  "schema_version": 1,
  "goal": "Add dummy fixture file for build-stage test",
  "files": ["fixtures/build-test-dummy.txt"],
  "steps": [
    {"id": 1, "action": "create", "path": "fixtures/build-test-dummy.txt", "content": "dummy"}
  ]
}
EOF
