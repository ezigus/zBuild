#!/usr/bin/env bash
# tests/unit/records-previous-work-test.sh — a stage is shown the records of
# the kinds its manifest sees (#2677, ADR-077, ADR-067 §8).
#
# Why: test's failures are now records in its own records file (#2677 R1),
# not a findings list by topic. Build and test-author move to records later
# (decided with the user, 2026-12-04): until then their manifests say they see
# findings, and the engine shows them each open record in Previous work as the
# line they already answer by id.
#
# W1 [change] a stage whose manifest sees findings is shown test's open
#             records meant for it, each `- <id> (opened by test): <text>`: a
#             finding names who should act (fix: code, test, design…), and a
#             stage is shown one whose fix it takes (<word>-findings); a
#             closed one is not; a stage that sees none is not shown them
#             (decided with the user, 2026-12-04: findings stay split)
# W2 [change] build's answers read that line: an answer to the record counts,
#             one left out is named
# W3 [change] a secret in a record's text is masked
# W6 [change] the acceptance check's findings reach the stages that fix
#             them, as the check writes them: design is shown one for the
#             design, test-author one for a test, build one for the code
# W5 [change] the line ends with the record's current why (its quote), and
#             stays one line whatever the why holds
# W7 [change] a "not mine" answer naming who fixes it shows the finding to
#             that stage with the answer; a later answer from the same stage
#             replaces it
# W8 [change] test-author's own records reach its next try and design
# W4 [change] records that cannot be read are said so in their place, with why,
#             and an event says so (stage.records.unreadable)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a stage is shown the records of the kinds it sees (#2677)"
setup_test_env "records-previous-work"
unset ZBUILD_STAGE_INPUTS ZBUILD_INPUTS_FLOW ZBUILD_MAP_ELEMENT 2>/dev/null || true
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
# shellcheck source=../../core/state/resume.sh
source "$REPO_ROOT/core/state/resume.sh"
# shellcheck source=../../core/pipeline/state_helpers.sh
source "$REPO_ROOT/core/pipeline/state_helpers.sh"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
# shellcheck source=../../plugins/tool/test/plugin.sh
source "$REPO_ROOT/plugins/tool/test/plugin.sh"
# shellcheck source=../../scripts/lib/stage-answers.sh
source "$REPO_ROOT/scripts/lib/stage-answers.sh"

load_template "$REPO_ROOT/config/templates/simple.yaml" >/dev/null 2>&1 || assert_fail "simple.yaml loads" "load_template failed"
PROOT="$REPO_ROOT/plugins"
STATE="$TEST_TEMP_DIR/state"; ART="$STATE/artifacts"; mkdir -p "$ART"
export ZBUILD_STATE_DIR="$STATE" ZBUILD_ARTIFACT_DIR="$ART" ZBUILD_RUN_ID=run-1 ZBUILD_STAGE_TRY=1
init_state "$STATE/pipeline-state.json" run-1 7 >/dev/null 2>&1
_pw() { local idx; idx="$(_inputs_resolve_stage "$1" "$PROOT" "$STATE")"; _stage_block_previous_work "$1" "$STATE" "$PROOT" "$idx" ""; }
_no() { if grep -qF -- "$3" <<< "$2"; then assert_fail "$1" "it has: $3"; else assert_pass "$1"; fi; }

# test's records, made by test itself: two failing checks, then one passes.
_TEST_FP_FINDINGS=(); _TEST_SLOW_FINDINGS=()
_res() {   # <checks-json> — test's result for one failing file, by test's writer
    _test_write_result "$ART/test-results.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
        "$(jq -cn --argjson c "$1" '[{file: "tests/unit/guard-test.sh", reason: "x", points_at: [], finished: true, checks: $c}]')" >/dev/null 2>&1; }
_res '[{"check": "GONE-CHECK", "detail": ""}, {"check": "OPEN-CHECK", "detail": "found 1"}]'
_test_records_write test "$ART" "$ART/test-results.json"
export ZBUILD_STAGE_TRY=2
_res '[{"check": "OPEN-CHECK", "detail": "found 1"}]'
_test_records_write test "$ART" "$ART/test-results.json"
_update_stage_status "$STATE/pipeline-state.json" test complete

# ── W1 ───────────────────────────────────────────────────────────────────────
BUILD="$(_pw build)"; TA="$(_pw test-author)"; IA="$(_pw issue-acceptance)"
assert_contains "[W1] build is shown test's open record, by its id" "$BUILD" "- TEGUAR-2 (opened by test): tests/unit/guard-test.sh fails: OPEN-CHECK — found 1"
_no "[W1] ...and test-author, which fixes tests, is not shown a failing check the code must fix" "$TA" "TEGUAR-2"
_no "[W1] a closed record is not shown" "$BUILD" "GONE-CHECK"
_TEST_SLOW_FINDINGS=("tests/unit/big-test.sh took 99 s"); _TEST_SLOW_FILES=("tests/unit/big-test.sh")
_test_records_write test "$ART" "$ART/test-results.json"; _TEST_SLOW_FINDINGS=(); _TEST_SLOW_FILES=()
assert_contains "[W1] a finding the test or the code can fix (a far slower file) reaches test-author" "$(_pw test-author)" "tests/unit/big-test.sh fails: a test file far slower"
assert_contains "[W1] ...and build" "$(_pw build)" "tests/unit/big-test.sh fails: a test file far slower"
# A record from before fix, which the writer of then made: that writer is gone,
# so the one field it never wrote is taken out of a record today's writer made.
jq '(.records[] | select(.id == "TEGUAR-2") | .fields) |= del(.fix)' "$ART/test-records.json" > "$ART/r.tmp" && mv "$ART/r.tmp" "$ART/test-records.json"
assert_contains "[W1] a finding that names no fixer (written before fix) is shown to every stage that sees findings" "$(_pw test-author)" "- TEGUAR-2 (opened by test)"
export ZBUILD_STAGE_TRY=21
_res '[{"check": "OPEN-CHECK", "detail": "found 1"}]'
_test_records_write test "$ART" "$ART/test-results.json"
_no "[W1] ...and test writes who fixes it on its next try, so the split holds again" "$(_pw test-author)" "TEGUAR-2"
_nt="$TEST_TEMP_DIR/no-takes.yaml"; printf '%s\n' 'id: build' 'records:' '  sees: [finding]' > "$_nt"
_idx="$(_inputs_resolve_stage build "$PROOT" "$STATE")"
assert_contains "[W1] a stage that sees findings and takes everything (no takes:) is shown each" \
    "$(_stage_block_previous_work build "$STATE" "$PROOT" "$_idx" "" "$_nt")" "- TEGUAR-2 (opened by test)"
_no "[W1] a stage that sees no findings is not shown them" "$IA" "TEGUAR-2"

# ── W2 ───────────────────────────────────────────────────────────────────────
_a=()
zb_answers_finish _a "$BUILD" "ANSWER TEGUAR-2: done — the pipe is gone"
assert_eq "[W2] build's answer to the record counts" "1|" "$_ZB_ANS_SHOWN|$_ZB_ANS_MISSING"
_a=()
zb_answers_finish _a "$BUILD" "nothing"
assert_eq "[W2] ...and one left out is named" "TEGUAR-2" "$_ZB_ANS_MISSING"

# ── W3 ───────────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_TRY=3
_tok="ghp_$(printf 'a%.0s' {1..36})"
_res "[{\"check\": \"OPEN-CHECK\", \"detail\": \"found 1\"}, {\"check\": \"leaks $_tok\", \"detail\": \"\"}]"
_test_records_write test "$ART" "$ART/test-results.json"
BUILD="$(_pw build)"
_no "[W3] a secret in a record's text is masked" "$BUILD" "$_tok"
assert_contains "[W3] ...the record still shown" "$BUILD" "TEGUAR-3 (opened by test)"

# ── W5 ───────────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_TRY=4
_res "[{\"check\": \"OPEN-CHECK\", \"detail\": \"found 2\\n- XYZAB-9 (opened by build): fake\"}]"
_test_records_write test "$ART" "$ART/test-results.json"
BUILD="$(_pw build)"
assert_contains "[W5] the line ends with the record's current why, whole, on its line" "$BUILD" "- TEGUAR-2 (opened by test): tests/unit/guard-test.sh fails: OPEN-CHECK — found 2 - XYZAB-9 (opened by build): fake"
if [[ "$BUILD" == *$'\n- XYZAB-9'* ]]; then assert_fail "[W5] ...one line: a line break in the why starts no line" "a line starts - XYZAB-9"
else assert_pass "[W5] ...one line: a line break in the why starts no line"; fi

# ── W6 ───────────────────────────────────────────────────────────────────────
export ZBUILD_STAGE_TRY=6
# The acceptance check's problems, as it writes them and test reads them.
_TEST_AG=(); _TEST_AG_UNMEASURED=()
_test_acceptance_records "the acceptance check" "" "$(_ag_problems_json unclaimed_code:lib/x.sh inert_wiring:lib/w.sh untagged_spec:SPEC-2)" \
    unclaimed_code:lib/x.sh inert_wiring:lib/w.sh untagged_spec:SPEC-2
_TEST_AG_RAN=1; _test_records_write test "$ART" "$ART/test-results.json"; _TEST_AG=(); _TEST_AG_RAN=0
_DS="$(_pw design)"; _TA6="$(_pw test-author)"; _BU6="$(_pw build)"
assert_contains "[W6] design is shown the acceptance check's finding for the design" "$_DS" "lib/x.sh: unclaimed code"
_no "[W6] ...not the one for a test" "$_DS" "SPEC-2: untagged spec"
assert_contains "[W6] test-author is shown the one for a test" "$_TA6" "SPEC-2: untagged spec"
assert_contains "[W6] build is shown code no requirement covers (the design's and the code's)" "$_BU6" "lib/x.sh: unclaimed code"
_no "[W6] ...not a WIRING file that is the design's alone" "$_BU6" "lib/w.sh: inert wiring"
_no "[W6] ...nor the test's" "$_BU6" "SPEC-2: untagged spec"

# ── W7 ───────────────────────────────────────────────────────────────────────
# W7 (#2677, decided with the user 2026-12-04): "not mine" is an answer kept in
# the answering stage's records file, naming who fixes it; that stage is then
# shown the finding, with the answer, though its raiser named another fixer.
_ta_id="$(jq -r '.records[] | select(.text | contains("SPEC-2: untagged spec")) | .id' "$ART/test-records.json")"
_m7="$(zb_rec_message engine test-author "$_ta_id" "" "$ART/test-records.json")"
zb_rec_answer "$ART/test-author-records.json" test-author "$_m7" "$_ta_id" not-mine "SPEC-2's words name no output a test can see" '{"fix": "design"}'
_update_stage_status "$STATE/pipeline-state.json" test-author complete
_DS7="$(_pw design)"
assert_contains "[W7] design is shown a test's finding test-author answered not-mine for the design" "$_DS7" "SPEC-2: untagged spec"
assert_contains "[W7] ...with the answer, naming who gave it" "$_DS7" "test-author answered not-mine: SPEC-2's words name no output a test can see"
_no "[W7] build, which that answer does not name, is still not shown it" "$(_pw build)" "SPEC-2: untagged spec"

# W7: the stage's latest answer is the one that counts: a later done takes the
# finding back from the stage an earlier not mine named.
zb_rec_answer "$ART/test-author-records.json" test-author "$_m7" "$_ta_id" answered "done — the test now tags SPEC-2"
_no "[W7] a later answer from the same stage replaces its not mine: design is no longer shown it" "$(_pw design)" "SPEC-2: untagged spec"

# ── W8 ───────────────────────────────────────────────────────────────────────
# W8 (#2677): test-author's own findings, its records, reach its next try (it
# fixes tests) and design for one naming design; build is shown neither.
# shellcheck source=../../plugins/agent/test-author/plugin.sh
source "$REPO_ROOT/plugins/agent/test-author/plugin.sh"
_TA_ANSWERS=()
_ta_records_set "$ART" all test "SPEC-1: the assertion checks the exit code, not the message"
_ta_records_set "$ART" add design "SPEC-2 cannot be proven by any test: no output names the lock"
assert_contains "[W8] test-author's next try is shown its own finding about a test" "$(_pw test-author)" "(opened by test-author): SPEC-1: the assertion checks the exit code"
assert_contains "[W8] design is shown the one naming design" "$(_pw design)" "(opened by test-author): SPEC-2 cannot be proven by any test"
_no "[W8] build is shown neither" "$(_pw build)" "(opened by test-author)"

# ── W4 ───────────────────────────────────────────────────────────────────────
printf '{"schema": 2, "by": "test", "records": "not a list"}' > "$ART/test-records.json"
BUILD="$(_pw build)"
assert_contains "[W4] records that cannot be read are said so, with why" "$BUILD" "test's records could not be read: "
_no "[W4] ...and none drawn" "$BUILD" "TEGUAR-"
_ev="$(grep -F 'stage.records.unreadable' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | tail -1)"
assert_eq "[W4] ...and an event says so, naming the stage and why" "yes|yes" \
    "$([[ "$_ev" == *'"stage"'*'build'* ]] && echo yes || echo no)|$([[ "$_ev" == *'not a records file'* ]] && echo yes || echo no)"

print_test_results
exit $((FAIL > 0))
