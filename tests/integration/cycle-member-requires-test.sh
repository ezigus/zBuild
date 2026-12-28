#!/usr/bin/env bash
# tests/integration/cycle-member-requires-test.sh — a loop member runs only when
# the earlier members it requires passed in this round (#2640, ADR-021 §2).
#
# Why: on #2534 run 45997137687 test-author wrote nothing in rounds 1 and 2; build
# ran anyway, added 180 lines with no new test, and the suite passed on the tests
# that were already there. `requires:` (#2611) was refused inside a loop.
#
# [#2640/SPEC-1] an unmet one ends the round: the member and the rest do not
#                run, the engine says why, and the next round starts at the top
# [#2640/SPEC-1] a loop out of rounds with the member never run ends saying so
# [#2640/SPEC-1] the status comment's row for it says why it did not run
# [#2640/SPEC-1] a loop inside the loop leaves the outer round's record as it was
# [#2640/SPEC-1] "this round": a pass in an earlier round does not count
# [#2640/SPEC-1] a member reused from the last round counts as passed this
#                round when it passed (the template's rules, and a member taken
#                from the saved state: cycle-member-requires-template-test.sh)
# [#2640/SPEC-2] a try the engine does not run again says so on its row, and a
#                try it runs again does not
# [MS1] the members after one held back are not weighed in that round (#2743)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a loop member requires earlier members to have passed this round (#2640)"
setup_test_env "cycle-member-requires"

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"; mkdir -p "$ZBUILD_STATE_DIR"
# shellcheck source=../../core/pipeline/cycle-orchestrator.sh
source "$REPO_ROOT/core/pipeline/cycle-orchestrator.sh"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck source=../../scripts/lib/run-status-comment.sh
source "$REPO_ROOT/scripts/lib/run-status-comment.sh"
# shellcheck source=../../scripts/lib/run-open-items.sh
source "$REPO_ROOT/scripts/lib/run-open-items.sh"

# ── running the loop, through the real runner ────────────────────────────────
# The runner dispatches real stage plugins — stubs for every role (the simple
# roster) — so the orchestrator, the runner's dispatch and the status rows are
# all the engine's own. test-author fails in the rounds TA_FAILS names.
_ZB_REPO="$(zb_test_repo cycle-member-requires)"
_ZB_GOAL="$(zb_test_goal cycle-member-requires)"
PLUGINS_ROOT="$TEST_TEMP_DIR/plugins"
RSTATE="$TEST_TEMP_DIR/run-state"
EVENTS_JSONL="$TEST_TEMP_DIR/run-events/events.jsonl"
mkdir -p "$RSTATE" "$TEST_TEMP_DIR/run-events"
_run_env() {
    ZBUILD_PLUGINS_ROOT="$PLUGINS_ROOT" ZBUILD_STATE_DIR="$RSTATE" \
    ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/run-events" ZBUILD_EVENTS_JSONL="$EVENTS_JSONL" \
    ZBUILD_CYCLES_ENABLED=1 \
    ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json" ZB_STUB_ROOT="$REPO_ROOT" "$@"
}
export ZBUILD_PLUGINS_ROOT="$PLUGINS_ROOT"
# shellcheck source=../lib/simple-run-stubs.sh
source "$REPO_ROOT/tests/lib/simple-run-stubs.sh"
simple_stubs_roster
mock_plugin_factory "test-author" agent 0 "" >/dev/null
# A work output besides its result: a try that changes it changed something.
cat >> "$PLUGINS_ROOT/agent/test-author/manifest.yaml" <<'MF'
  - id: test_author_work
    path: ${artifact_dir}/test-author-work.txt
    type: test-author-work.txt@1
    format: text
    required: false
  - id: test_author_records
    path: ${artifact_dir}/test-author-output.json
    type: stage-output.json@1
    format: json
    required: false
records:
  creates: [finding, test]
  answers: [design-part]
MF
sed -i.bak 's/^id_prefix: .*/id_prefix: TA/' "$PLUGINS_ROOT/agent/test-author/manifest.yaml"
# design keeps its parts as records, as the real design does.
cat >> "$PLUGINS_ROOT/agent/design/manifest.yaml" <<'MF'
  - id: design_records
    path: ${artifact_dir}/design-output.json
    type: stage-output.json@1
    format: json
    required: false
records:
  creates: [design-part, finding]
MF
grep -q '^id_prefix:' "$PLUGINS_ROOT/agent/design/manifest.yaml" \
    && sed -i.bak 's/^id_prefix: .*/id_prefix: DS/' "$PLUGINS_ROOT/agent/design/manifest.yaml" \
    || printf 'id_prefix: DS\n' >> "$PLUGINS_ROOT/agent/design/manifest.yaml"
# A loop ends by its records (audit C1), and a member runs only when something
# waits on it (D, #2738): a round test-author does not pass leaves its finding
# (tests not written) open, which waits on it; one it passes writes the tests
# and states its status on what waits on it.
cat > "$PLUGINS_ROOT/agent/test-author/plugin.sh" <<'PLUG'
test_author_run() {
    local art; art="$(dirname "$2")/artifacts"; mkdir -p "$art"
    source "$STAGE_RESULT_LIB"; source "${STAGE_RESULT_LIB%/scripts/lib/stage-result.sh}/tests/lib/record-fixtures.sh"
    # TA_MOVES: the first try is cut off having changed something (its result
    # names its try), so the engine runs it again; the second passes.
    if [[ " ${TA_MOVES:-} " == *" ${ZBUILD_CYCLE_ITER:-0} "* && "${ZBUILD_STAGE_TRY:-1}" == 1 ]]; then
        printf 'try %s\n' "${ZBUILD_STAGE_TRY:-1}" > "$art/test-author-work.txt"
        stage_result_write "$art/test-author-output.json" timed_out "the author did not finish"
        return 1
    fi
    # TA_SAME: a try cut off that changed nothing, the same every time.
    if [[ " ${TA_SAME:-} " == *" ${ZBUILD_CYCLE_ITER:-0} "* ]]; then
        stage_result_write "$art/test-author-output.json" timed_out "the author did not finish"
        return 1
    fi
    # TA_OPENS: it passes having opened a record that waits on it; TA_IDLE: in
    # the other rounds it passes writing nothing.
    if [[ " ${TA_OPENS:-} " == *" ${ZBUILD_CYCLE_ITER:-0} "* ]]; then
        zb_test_turn "$art" test-author open test
        stage_result_write "$art/test-author-output.json" pass "tests written, one still open"; return 0
    fi
    if [[ -n "${TA_IDLE:-}" ]]; then stage_result_write "$art/test-author-output.json" pass "nothing to add"; return 0; fi
    if [[ " ${TA_FAILS:-} " == *" ${ZBUILD_CYCLE_ITER:-0} "* ]]; then
        zb_test_turn "$art" test-author open test
        stage_result_write "$art/test-author-output.json" fail "no tests written this round"
        return 1
    fi
    zb_test_turn "$art" test-author make test
    stage_result_write "$art/test-author-output.json" pass "tests written"
}
PLUG
mock_plugin_factory "build" agent 0 "" >/dev/null
# build reads the design and the tests and makes changes, as the real build does.
sed -i.bak 's/^id_prefix: .*/id_prefix: BU/' "$PLUGINS_ROOT/agent/build/manifest.yaml"
cat >> "$PLUGINS_ROOT/agent/build/manifest.yaml" <<'MF'
  - id: build_records
    path: ${artifact_dir}/build-output.json
    type: stage-output.json@1
    format: json
    required: false
records:
  creates: [finding, change]
  answers: [design-part, test]
MF
cat > "$PLUGINS_ROOT/agent/build/plugin.sh" <<'PLUG'
build_run() {
    local art; art="$(dirname "$2")/artifacts"; mkdir -p "$art"
    source "$STAGE_RESULT_LIB"; source "${STAGE_RESULT_LIB%/scripts/lib/stage-result.sh}/tests/lib/record-fixtures.sh"
    if [[ " ${BUILD_FAILS:-} " == *" ${ZBUILD_CYCLE_ITER:-0} "* ]]; then
        # What failed is the tests: build's finding waits on their maker.
        zb_test_turn "$art" build open test
        stage_result_write "$art/build-output.json" fail "the build did not pass"
        return 1
    fi
    zb_test_turn "$art" build make change
    stage_result_write "$art/build-output.json" pass "built"
}
PLUG
zb_test_stages "$PLUGINS_ROOT"   # their stage files, from the manifests as they now are (ADR-054)
mkdir -p "$_ZB_REPO/.zbuild/templates"
cat > "$_ZB_REPO/.zbuild/templates/req-loop.yaml" <<'TPL'
id: req-loop
extends: simple
flow:
  - req_loop
always_run: []
req_loop:
  type: cycle
  description: Design, write the tests, then build
  flow:
    - design
    - test-author
    - build
  stop_run_on_fail: [design]
  max_iterations: 3
  on_max: halt
design:
test-author:
  retry: 1
build:
  requires: [test-author]
TPL
( cd "$_ZB_REPO" && git add .zbuild && git commit -qm "req-loop template" ) >/dev/null 2>&1
export _ZB_TEMPLATE=req-loop
# design's part, before the loop (the design stub keeps no records): test-author has work.
_go() {
    : > "$EVENTS_JSONL"; rm -rf "${RSTATE:?}"; mkdir -p "$RSTATE/artifacts"
    # Each run reads its own template's records lists, not the last one loaded here.
    unset ZBUILD_RECORDS_MAKERS ZBUILD_RECORDS_SEEN; _TPL_STAGES=(); _TPL_CYCLES=()
    local _dp=""; ZBUILD_RUN_ID=req ZBUILD_STAGE_TRY=1 zb_rec_new_v _dp "$RSTATE/artifacts/design-output.json" design design-part DSFLAG "the flag prints its value" > /dev/null
    _run_env _run_pipeline
}
# _ran <member> <round> — dispatches of <member> in <round>, from the engine's events.
_ran() { jq -r --arg m "$1" --arg i "$2" 'select(.type == "cycle.member.dispatch.start" and .data.member == $m and .data.iter == $i) | 1' "$EVENTS_JSONL" 2>/dev/null | grep -c . || true; }
_count() { jq -r --arg m "$1" 'select(.type == "cycle.member.dispatch.start" and .data.member == $m) | 1' "$EVENTS_JSONL" 2>/dev/null | grep -c . || true; }
# _first <round> — the member the engine weighed first in <round>: dispatched or skipped.
_first() { jq -rs --arg i "$1" '[.[] | select((.type == "cycle.member.dispatch.start" or .type == "cycle.member.skipped") and .data.iter == $i) | (.data.member // .data.stage)] | first // ""' "$EVENTS_JSONL" 2>/dev/null; }

print_test_section "a member whose requirement did not pass this round"
TA_FAILS="1" _go
assert_eq "[#2640/SPEC-1] build does not run in the round test-author failed" "0" "$(_ran build 1)"
# D (#2738): design is weighed first, and skipped — nothing waits on it; the
# finding test-author left waits on test-author.
assert_eq "[#2640/SPEC-1] the next round starts at the top: design is weighed first" "design" "$(_first 2)"
assert_eq "[#2640/SPEC-1] ...and test-author runs in it" "1" "$(_ran test-author 2)"
assert_eq "[#2640/SPEC-1] ...and build runs in it, once test-author passed" "1" "$(_ran build 2)"
assert_eq "[#2640/SPEC-1] the run goes on and passes" "0" "$_RUNNER_RC"
_nr="$(grep '"cycle.member.not_run"' "$EVENTS_JSONL" || true)"
assert_contains "[#2640/SPEC-1] the engine says which member did not run" "$_nr" '"stage":"build"'
assert_contains "[#2640/SPEC-1] ...and which requirement did not pass" "$_nr" '"requires":"test-author"'

print_test_section "the status comment's row"
_rows="$(rsc_rows_json "$EVENTS_JSONL")"
_row="$(jq -c '[.order[] as $k | .rows[$k] | select(.kind == "not_run")] | first // empty' <<< "$_rows")"
_line="$(rsc_render_row "$RSTATE" "${_row:-{\}}")"
assert_contains "[#2640/SPEC-1] the row names the member" "$_line" " build**"
assert_contains "[#2640/SPEC-1] ...and why it did not run" "$_line" "not run — test-author failed"

print_test_section "this round, not an earlier one"
# test-author passes in round 1 and build fails there, so round 2 runs; then
# test-author fails in round 2. Its round-1 pass does not count for round 2.
BUILD_FAILS="1" TA_FAILS="2" _go
assert_eq "[#2640/SPEC-1] build runs in round 1, after test-author passed" "1" "$(_ran build 1)"
assert_eq "[#2640/SPEC-1] ...and not in round 2, where test-author did not pass" "0" "$(_ran build 2)"

print_test_section "a try the engine does not run again"
# test-author is cut off in round 1 and its try changed nothing: the engine does
# not run it again, and its row says so (#2640/SPEC-2), from the engine's own events.
TA_SAME="1" _go
_ta_rows="$(rsc_rows_json "$EVENTS_JSONL")"
_ta_row="$(jq -c '[.order[] as $k | .rows[$k] | select(.stage == "test-author" and (.kind // "") != "not_run")] | first // empty' <<< "$_ta_rows")"
assert_contains "[#2640/SPEC-2] the try's row says it was not run again, and why" \
    "$(rsc_render_row "$RSTATE" "${_ta_row:-{\}}")" "not run again: the try changed nothing"
TA_MOVES="1" _go
assert_eq "[#2640/SPEC-2] a cut-off try that changed something is run again" "1" \
    "$(jq -r 'select(.type == "stage.retry" and .data.stage == "test-author") | 1' "$EVENTS_JSONL" 2>/dev/null | grep -c . || true)"
assert_eq "[#2640/SPEC-2] ...and no refusal is said for it" "" \
    "$(jq -r 'select(.type == "stage.retry.refused") | .type' "$EVENTS_JSONL" 2>/dev/null)"
_tm_row="$(jq -c '[.order[] as $k | .rows[$k] | select(.stage == "test-author")] | first // empty' <<< "$(rsc_rows_json "$EVENTS_JSONL")")"
_tm_line="$(rsc_render_row "$RSTATE" "${_tm_row:-{\}}")"
assert_eq "[#2640/SPEC-2] ...nor on its row" "no" "$([[ "$_tm_line" == *"not run again"* ]] && echo yes || echo no)"

print_test_section "a requirement that never passes"
TA_FAILS="1 2 3" _go
assert_eq "[#2640/SPEC-1] the loop runs its 3 rounds: test-author in each" "3" "$(_count test-author)"
assert_eq "[#2640/SPEC-1] ...build never runs" "0" "$(_count build)"
assert_eq "[#2640/SPEC-1] ...and the run ends failed" "1" "$([[ $_RUNNER_RC -ne 0 ]] && echo 1 || echo 0)"
assert_contains "[#2640/SPEC-1] ...saying build never ran because test-author did not pass" \
    "$(jq -r 'select(.type == "cycle.complete") | .data.reason' "$EVENTS_JSONL" 2>/dev/null)" "not_run:build:test-author"
assert_eq "[#2640/SPEC-1] ...in words" "ran out of rounds: build never ran — test-author failed" \
    "$(run_end_words "not_run:build:test-author")"

print_test_section "a requirement that passes with its own record open, then changes nothing"
TA_OPENS="1" TA_IDLE=1 _go
assert_eq "[#2640/SPEC-1] build never runs" "0" "$(_count build)"
assert_contains "[#2640/SPEC-1] ...and the loop says build never ran, not that a round changed nothing" \
    "$(jq -r 'select(.type == "cycle.complete") | .data.reason' "$EVENTS_JSONL" 2>/dev/null)" "not_run:build:test-author"

print_test_section "a requirement that passes"
TA_FAILS="" _go
assert_eq "[#2640/SPEC-1] build runs in round 1" "1" "$(_ran build 1)"
assert_eq "[#2640/SPEC-1] ...and no member is said not to have run" "0" \
    "$(grep -c '"cycle.member.not_run"' "$EVENTS_JSONL" || true)"

print_test_section "a loop inside the loop"
# The outer round's members that passed are kept while a loop inside it runs:
# build requires design, which ran before the inner loop (bash review on #2640).
cat > "$_ZB_REPO/.zbuild/templates/req-nested.yaml" <<'TPL'
id: req-nested
extends: simple
flow:
  - outer_loop
always_run: []
outer_loop:
  type: cycle
  description: Design, an inner loop, then build
  flow:
    - design
    - inner_loop
    - build
  stop_run_on_fail: [design]
  max_iterations: 1
  on_max: halt
inner_loop:
  type: cycle
  description: Write the tests
  flow:
    - test-author
  max_iterations: 1
  on_max: halt
design:
test-author:
build:
  requires: [design]
TPL
( cd "$_ZB_REPO" && git add .zbuild && git commit -qm "req-nested template" ) >/dev/null 2>&1
_ZB_TEMPLATE=req-nested TA_FAILS="" _go
assert_eq "[#2640/SPEC-1] a member after an inner loop that requires one before it runs" "1" "$(_ran build 1)"
assert_eq "[#2640/SPEC-1] ...and no member is said not to have run" "0" \
    "$(grep -c '"cycle.member.not_run"' "$EVENTS_JSONL" || true)"

print_test_section "a member not run again this round"
# Round 2, build having changed nothing: lint, which stated its status on
# build's change in round 1, is not run again — nothing waits on it (D,
# 2026-12-14: skipped, where it was reused, #2117 — gone) — and its turn
# still meets check's requires: check runs, its finding waiting on it once
# build answers it.
mock_plugin_factory "lint" agent 0 "" >/dev/null
cat >> "$PLUGINS_ROOT/agent/lint/manifest.yaml" <<'MF'
  - id: lint_records
    path: ${artifact_dir}/lint-output.json
    type: stage-output.json@1
    format: json
    required: false
records:
  creates: [finding]
  answers: [change]
MF
sed -i.bak 's/^id_prefix: .*/id_prefix: LI/' "$PLUGINS_ROOT/agent/lint/manifest.yaml"
cat > "$PLUGINS_ROOT/agent/lint/plugin.sh" <<'PLUG'
lint_run() {
    local art; art="$(dirname "$2")/artifacts"; mkdir -p "$art"
    source "$STAGE_RESULT_LIB"; source "${STAGE_RESULT_LIB%/scripts/lib/stage-result.sh}/tests/lib/record-fixtures.sh"
    zb_test_turn "$art" lint
    stage_result_write "$art/lint-output.json" pass "linted"
}
PLUG
mock_plugin_factory "check" agent 0 "" >/dev/null
cat >> "$PLUGINS_ROOT/agent/check/manifest.yaml" <<'MF'
  - id: check_records
    path: ${artifact_dir}/check-output.json
    type: stage-output.json@1
    format: json
    required: false
records:
  creates: [finding]
  answers: [change]
MF
sed -i.bak 's/^id_prefix: .*/id_prefix: CK/' "$PLUGINS_ROOT/agent/check/manifest.yaml"
cat > "$PLUGINS_ROOT/agent/check/plugin.sh" <<'PLUG'
check_run() {
    local art; art="$(dirname "$2")/artifacts"; mkdir -p "$art"
    source "$STAGE_RESULT_LIB"; source "${STAGE_RESULT_LIB%/scripts/lib/stage-result.sh}/tests/lib/record-fixtures.sh"
    if [[ "${ZBUILD_CYCLE_ITER:-0}" == 1 ]]; then
        # It finishes (rc 0), its finding open: it runs in round 2 only
        # because that finding waits on it once build answers (never because it broke).
        zb_test_turn "$art" check open change
        stage_result_write "$art/check-output.json" fail "not yet"; return 0
    fi
    zb_test_turn "$art" check
    stage_result_write "$art/check-output.json" pass "checked"
}
PLUG
# build makes a change in round 1, which check judges; check's finding waits
# on build, which answers it in round 2, changing nothing.
cat > "$PLUGINS_ROOT/agent/build/plugin.sh" <<'PLUG'
build_run() {
    local art; art="$(dirname "$2")/artifacts"; mkdir -p "$art"
    source "$STAGE_RESULT_LIB"; source "${STAGE_RESULT_LIB%/scripts/lib/stage-result.sh}/tests/lib/record-fixtures.sh"
    if [[ "${ZBUILD_CYCLE_ITER:-0}" -ge 2 ]]; then
        zb_test_turn "$art" build
        stage_result_write "$art/build-output.json" pass "nothing to change" '{"build_kind":"empty_diff"}'
        return 0
    fi
    zb_test_turn "$art" build make change
    stage_result_write "$art/build-output.json" pass "built"
}
PLUG
zb_test_stages "$PLUGINS_ROOT"
cat > "$_ZB_REPO/.zbuild/templates/req-reuse.yaml" <<'TPL'
id: req-reuse
extends: simple
flow:
  - reuse_loop
always_run: []
reuse_loop:
  type: cycle
  description: Design, build, lint, then a check that needs lint
  flow:
    - design
    - build
    - lint
    - check
  stop_run_on_fail: [design]
  max_iterations: 2
  on_max: halt
design:
build:
lint:
check:
  requires: [lint]
TPL
( cd "$_ZB_REPO" && git add .zbuild && git commit -qm "req-reuse template" ) >/dev/null 2>&1
_ZB_TEMPLATE=req-reuse _go
assert_eq "[#2640/SPEC-1] round 2 does not run lint again: nothing waits on it" "0|1" \
    "$(_ran lint 2)|$(jq -r 'select(.type == "cycle.member.skipped" and .data.stage == "lint" and .data.iter == "2") | 1' "$EVENTS_JSONL" 2>/dev/null | grep -c . || true)"
assert_eq "[#2640/SPEC-1] ...and check, which requires lint, runs in round 2" "1" "$(_ran check 2)"
assert_eq "[#2640/SPEC-1] ...with no member said not to have run" "0" \
    "$(grep -c '"cycle.member.not_run"' "$EVENTS_JSONL" || true)"


print_test_section "[MS1] the members after one held back are not weighed (#2743)"
# The same loop with a member after build: an unmet requirement ends the round
# there, so test is not dispatched, skipped or held back in round 1.
{ sed 's/^    - build$/    - build\n    - test/; s/^id: req-loop$/id: req-after/' \
    "$_ZB_REPO/.zbuild/templates/req-loop.yaml"; printf 'test:\n'; } > "$_ZB_REPO/.zbuild/templates/req-after.yaml"
( cd "$_ZB_REPO" && git add .zbuild && git commit -qm "req-after template" ) >/dev/null 2>&1
_ZB_TEMPLATE=req-after TA_FAILS="1" _go
assert_eq "[MS1] build is held back in round 1" "1" \
    "$(jq -r 'select(.type == "cycle.member.not_run" and .data.stage == "build" and .data.iter == "1") | 1' "$EVENTS_JSONL" 2>/dev/null | grep -c . || true)"
assert_eq "[MS1] the member after build is not weighed in round 1" "0" \
    "$(jq -r 'select((.type == "cycle.member.dispatch.start" or .type == "cycle.member.skipped" or .type == "cycle.member.not_run") and .data.iter == "1" and ((.data.member // .data.stage) == "test")) | 1' "$EVENTS_JSONL" 2>/dev/null | grep -c . || true)"
assert_eq "[MS1] ...though it is weighed in a later round" "1" \
    "$(( $(jq -r 'select((.type == "cycle.member.dispatch.start" or .type == "cycle.member.skipped") and .data.iter != "1" and ((.data.member // .data.stage) == "test")) | 1' "$EVENTS_JSONL" 2>/dev/null | grep -c . || true) > 0 ))"
cleanup_test_env
print_test_results
exit $((FAIL > 0))
