#!/usr/bin/env bash
# =============================================================================
# previous-work-by-kind-test.sh — Records is shown by kind, naming no
# stage (#2863, ADR-067 §2-§4)
# =============================================================================
#
# PW1 [change] build's Records names no stage, by name, stand-in or word
# PW2 [change] one section per kind: every stage's findings in one section
# PW3 [change] no record or answer says who made or gave it
# PW4 [change] no earlier output's path is shown
# PW5 [change] a failed output's result is shown in the section of its kind
# PW6 [change] a stage with nothing before it is told so, naming no stage
# PW7 [change] one rule for a stage's own findings: any may be answered fixed
#             or wrong, or closed; a check that still finds it raises a new one
# PW9 [change] a check is named by what it checks, never by a stage
# PW10 [change] the records writer's messages name no stage
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../tests/lib/stage-named.sh
source "$REPO_ROOT/tests/lib/stage-named.sh"
print_test_header "Records is shown by kind, naming no stage (#2863)"
setup_test_env "previous-work-by-kind"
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
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"
# shellcheck source=../../scripts/lib/stage-record-answers.sh
source "$REPO_ROOT/scripts/lib/stage-record-answers.sh"
# shellcheck source=../../plugins/tool/test/plugin.sh
source "$REPO_ROOT/plugins/tool/test/plugin.sh"

load_template "$REPO_ROOT/config/templates/simple.yaml" >/dev/null 2>&1 || assert_fail "simple.yaml loads" "load_template failed"
PROOT="$REPO_ROOT/plugins"
STATE="$TEST_TEMP_DIR/state"; ART="$STATE/artifacts"; mkdir -p "$ART"
export ZBUILD_STATE_DIR="$STATE" ZBUILD_ARTIFACT_DIR="$ART" ZBUILD_RUN_ID=run-1 ZBUILD_STAGE_TRY=1
init_state "$STATE/pipeline-state.json" run-1 7 >/dev/null 2>&1
_pw() { local idx; idx="$(_inputs_resolve_stage "$1" "$PROOT" "$STATE")"; _stage_block_previous_work "$1" "$STATE" "$PROOT" "$idx" ""; }
_no() { if grep -qF -- "$3" <<< "$2"; then assert_fail "$1" "it has: $3"; else assert_pass "$1"; fi; }

# The test and the change a failing check is about (audit D5/F22: never none).
_tr=""; zb_rec_new_v _tr "$ART/test-author-output.json" test-author test TAGUAR "the guard test" '{"type":"test-file","file":"tests/unit/guard-test.sh","requirements":[]}' > /dev/null
zb_test_change_record "$ART" core/guard.sh > /dev/null
# test's records, made by test itself: two failing checks, then one passes.
_TEST_FP_FINDINGS=(); _TEST_SLOW_FINDINGS=()
_res() {   # <checks-json> — test's result for one failing file, by test's writer
    _test_write_result "$ART/test-output.json" fail exited 1 0 1 "out" true "cmd" "" full "" "" "" "" "" "" \
        "$(jq -cn --argjson c "$1" '[{file: "tests/unit/guard-test.sh", reason: "x", points_at: [], finished: true, checks: $c}]')" >/dev/null 2>&1; }
_res '[{"check": "GONE-CHECK", "detail": ""}, {"check": "OPEN-CHECK", "detail": "found 1"}]'
_test_records_write test "$ART" "$ART/test-output.json"
export ZBUILD_STAGE_TRY=2
_res '[{"check": "OPEN-CHECK", "detail": "found 1"}]'
_test_records_write test "$ART" "$ART/test-output.json"
_update_stage_status "$STATE/pipeline-state.json" test complete
# A lens's finding, and build's own two: one its reply raised, one its check.
_lf=""; zb_rec_new_v _lf "$ART/lens-security-output.json" lens-security finding LYPATH "a path from the issue reaches rm unchecked" \
    '{"type":"finding","severity":"high","introduced":true,"category":"path","trigger":"any run","quote":"core/guard.sh | rm -rf \"$dir\"","about":"BUSTEP-4","fix":"change", "outcome": "no case of it happens"}' > /dev/null
BU="$ART/build-output.json"; _ops="" _probs="" _cf=""
zb_rec_reply_ops_v _ops _probs "$BU" "$(zb_rec_message engine build "" "" "$BU")" '{"by": "build", "prefix": "BU", "creates": ["change", "finding"]}' "BUFIND: open — the step needs a flag no design part names
kind: finding
type: handed
about: DSSTEP-1
fix: design-part"
_mf="$(zb_rec_apply "$BU" build "$_ops")"
_chk() { zb_stage_findings_set "$BU" build "${_mf:0:2}STEP" change-check change "BUWORK-1"$'\x1f'"the change traces to no step"; }
_chk
_cf="$(jq -r '[.records[] | select(.fields.check == "change-check")] | last | .id // ""' "$BU")"
# The tests' summary, by the summary writer every stage uses.
source "$REPO_ROOT/scripts/lib/stage-summary.sh"
stage_summary_write "$ART/test-author-summary.md" test-author pass "TA-SUMMARY-LINE" "" > /dev/null 2>&1
_update_stage_status "$STATE/pipeline-state.json" test-author complete
_update_stage_status "$STATE/pipeline-state.json" lens-security complete
BUILD="$(_pw build)"
_sec() { awk -v h="### $2: " 'index($0, h) == 1 { on = 1; print; next } /^### / { on = 0 } on' <<< "$1"; }

assert_eq "[#2863/PW7] (fixture) build has a finding its reply raised and one its check raised" "yes|yes" \
    "$([[ "$_mf" == BU*-[0-9]* ]] && echo yes || echo "no:$_mf $_probs")|$([[ "$_cf" == BU*-[0-9]* ]] && echo yes || echo no)"

# A check's finding has its words as its quote too: they are drawn once (#2834).
_tw="$(grep -o 'the change traces to no step' <<< "$BUILD" || true)"
assert_eq "[#2834/PW8] a finding whose quote is its text shows its words once" "1" "$(grep -c . <<< "$_tw")"

# ── PW1 ──────────────────────────────────────────────────────────────────────
assert_contains "[#2863/PW1] (fixture) build's Records holds the records" "$BUILD" "$_lf"
assert_contains "[#2863/PW1] (fixture) ...and the tests' summary" "$BUILD" "TA-SUMMARY-LINE"
assert_eq "[#2863/PW1] build's Records names no stage, by name, stand-in or word" "" \
    "$(zb_test_other_stage_words "$REPO_ROOT" "$BUILD")"

# ── PW2 ──────────────────────────────────────────────────────────────────────
_FS="$(_sec "$BUILD" finding)"
assert_eq "[#2863/PW2] one section for the finding, however many outputs hold one" "1" "$(grep -c '^### finding: ' <<< "$BUILD")"
assert_eq "[#2863/PW2] ...holding the test stage's finding and the lens's" "yes|yes" \
    "$([[ "$_FS" == *"TEGUAR-2"* ]] && echo yes || echo no)|$([[ "$_FS" == *"$_lf"* ]] && echo yes || echo no)"
assert_eq "[#2863/PW2] no section is headed by a stage" "0" "$(grep -cE '^### [a-z-]+ — ' <<< "$BUILD")"
assert_eq "[#2863/PW2] the test and the change each have their section" "yes|yes" \
    "$([[ "$(_sec "$BUILD" test)" == *TAGUAR-1* ]] && echo yes || echo no)|$([[ "$(_sec "$BUILD" change)" == *BUWORK-1* ]] && echo yes || echo no)"

# ── PW3 ──────────────────────────────────────────────────────────────────────
assert_eq "[#2863/PW3] no record says who opened it, no answer who gave it" "0|0|0|0" \
    "$(grep -c 'opened by' <<< "$BUILD")|$(grep -c 'answer from' <<< "$BUILD")|$(grep -c 'raised by you' <<< "$BUILD")|$(grep -cE '; [a-z-]+ answered ' <<< "$BUILD")"
assert_contains "[#2863/PW3] an answer shows its word and its text" "$BUILD" "; answered holds: the suite ran to its end"
assert_eq "[#2863/PW3] a record shows its id and its words (its marks between)" "yes" \
    "$(grep -qE -- "^- $_lf( \([^)]*\))?: a path from the issue reaches rm unchecked" <<< "$BUILD" && echo yes || echo no)"

# ── PW4 ──────────────────────────────────────────────────────────────────────
assert_eq "[#2863/PW4] no earlier output's path is shown" "0|0" \
    "$(grep -cF -- "$ART" <<< "$BUILD")|$(grep -c -- '-output\.json' <<< "$BUILD")"

# ── PW5 ──────────────────────────────────────────────────────────────────────
assert_contains "[#2863/PW5] a failed output's result is in the section of the kind it holds" "$_FS" "(verdict: fail)"

# ── PW6 ──────────────────────────────────────────────────────────────────────
S2="$TEST_TEMP_DIR/empty"; mkdir -p "$S2/artifacts"; init_state "$S2/pipeline-state.json" run-2 7 >/dev/null 2>&1
_H="$(ZBUILD_STATE_DIR="$S2" ZBUILD_ARTIFACT_DIR="$S2/artifacts" _stage_block_previous_work hydrate "$S2" "$PROOT" "" "")"
assert_contains "[#2863/PW6] a stage with nothing before it is told so" "$_H" "Nothing has been done before you."
assert_eq "[#2863/PW6] ...naming no stage" "" "$(zb_test_other_stage_words "$REPO_ROOT" "$_H")"

# ── PW7 ──────────────────────────────────────────────────────────────────────
W='{"by": "build", "prefix": "'"${_mf:0:2}"'", "creates": ["change", "finding"]}'
_m7="$(zb_rec_message engine build "$_mf $_cf" "" "$BU")"
_ops=""; _probs=""; zb_rec_reply_ops_v _ops _probs "$BU" "$_m7" "$W" "$_mf: fixed — the flag is named now"; _rc=$?
assert_eq "[#2863/PW7] a finding its reply raised may be answered fixed" "0|" "$_rc|$_probs"
_ZB_REC_ERR=""; zb_rec_apply "$BU" build "$_ops" > /dev/null 2>&1; _rc=$?
assert_eq "[#2863/PW7] ...and, with no check to read the answer, it closes, the answer its reason" "0||closed|fixed — the flag is named now" \
    "$_rc|$_ZB_REC_ERR|$(jq -r --arg i "$_mf" '.records[] | select(.id == $i) | "\(.state)|\(.history[-1].text // .history[-1].why // "")"' "$BU")"
_ops=""; _probs=""; zb_rec_reply_ops_v _ops _probs "$BU" "$_m7" "$W" "$_cf: closed — the change traces to its step now"; _rc=$?
assert_eq "[#2863/PW7] a finding its check raised may be closed" "0||move" "$_rc|$_probs|$(jq -r '.[0].op // ""' <<< "$_ops")"
zb_rec_apply "$BU" build "$_ops" > /dev/null 2>&1
assert_eq "[#2863/PW7] ...and the records file closes it" "closed" "$(jq -r --arg i "$_cf" '.records[] | select(.id == $i) | .state' "$BU")"
_before="$(jq -r '[.records[] | select(.kind == "finding") | .id] | length' "$BU")"
_chk
assert_eq "[#2863/PW7] a check that still finds it raises a new one, open" "$((_before + 1))|open|new" \
    "$(jq -r '[.records[] | select(.kind == "finding") | .id] | length' "$BU")|$(jq -r '[.records[] | select(.kind == "finding" and .text == "the change traces to no step")] | last | .state' "$BU")|$(jq -r --arg i "$_cf" '[.records[] | select(.kind == "finding" and .text == "the change traces to no step")] | last | if .id == $i then "same" else "new" end' "$BU")"
_af=""; zb_record_answer_form_v _af "change finding"
assert_eq "[#2863/PW7] the answer form gives one rule for a finding of yours" "yes" \
    "$([[ "$_af" == *"A finding of yours: answer it fixed or wrong by its id, saying why, or close it once you no longer find it:"$'\n'"<its id>: closed — <why you no longer find it>"* ]] && echo yes || echo no)"
assert_eq "[#2863/PW7] ...and tells none apart by who raised it" "0|0" \
    "$(grep -c 'raised by you' <<< "$_af")|$(grep -c 'raised yourself' <<< "$_af")"

# ── PW9 ──────────────────────────────────────────────────────────────────────
_FA="$TEST_TEMP_DIR/bu9"; mkdir -p "$_FA/artifacts" "$_FA/runtime"
zb_test_change_record "$_FA/artifacts" core/guard.sh > /dev/null
( source "$REPO_ROOT/plugins/agent/build/lib/records.sh"; _build_findings_set "$_FA/artifacts" all "BUWORK-1"$'\x1f'"x" ) > /dev/null 2>&1
assert_eq "[#2863/PW9] build's check names what it checks, never a stage" "" \
    "$(zb_test_other_stage_words "$REPO_ROOT" "$(jq -r '[.records[] | .fields.check // empty] | join(" ")' "$_FA/artifacts/build-output.json" 2>/dev/null)")"
assert_eq "[#2863/PW9] (fixture) build's check raised its finding" "1" "$(jq '[.records[] | select(.fields.check != null)] | length' "$_FA/artifacts/build-output.json" 2>/dev/null)"
# A check renamed owns what it raised under its old name: a rerun's records,
# written before, are closed by it once it no longer finds them.
_FO="$TEST_TEMP_DIR/bu9old"; mkdir -p "$_FO/artifacts" "$_FO/runtime"
zb_test_change_record "$_FO/artifacts" core/guard.sh > /dev/null
zb_stage_findings_set "$_FO/artifacts/build-output.json" build BUCHCK build-check change "BUWORK-1"$'\x1f'"an old finding" > /dev/null 2>&1
( source "$REPO_ROOT/plugins/agent/build/lib/records.sh"; _build_findings_set "$_FO/artifacts" all "" ) > /dev/null 2>&1
assert_eq "[#2863/PW9] a finding filed under build's old check name is closed by its renamed check" "closed" \
    "$(jq -r '[.records[] | select(.fields.check == "build-check")][0].state // "none"' "$_FO/artifacts/build-output.json" 2>/dev/null)"
_DO="$TEST_TEMP_DIR/ds9old.json"; _test_records_write "$_DO" design 'DSPART: open — the plan' 'kind: design-part' > /dev/null 2>&1
zb_stage_findings_set "$_DO" design DSCHCK design-check design-part "DSPART-1"$'\x1f'"an old finding" > /dev/null 2>&1
( source "$REPO_ROOT/plugins/agent/design/lib/records.sh"; _design_findings_set "$_DO" design-part-check "" ) > /dev/null 2>&1
assert_eq "[#2863/PW9] a finding filed under design's old check name is closed by its renamed check" "closed" \
    "$(jq -r '[.records[] | select(.fields.check == "design-check")][0].state // "none"' "$_DO" 2>/dev/null)"
# The test tool's finding when the project's own build command fails: its
# check and its words reach a model, and name no stage.
_bf9="$( source "$REPO_ROOT/plugins/tool/test/lib/results.sh" 2>/dev/null; declare -A ZB_RT=([build]="make all"); _test_build_findings "error: x.c:1" 2 )"
assert_eq "[#2863/PW9] a failed project build's finding names no stage" "|" \
    "$(zb_test_other_stage_words "$REPO_ROOT" "$(jq -r '.[0].checks[0].check' <<< "$_bf9")")|$(zb_test_other_stage_words "$REPO_ROOT" "$(jq -r '.[0].reason' <<< "$_bf9")")"
assert_contains "[#2863/PW9] (fixture) ...it says the command and its exit" "$(jq -r '.[0].reason' <<< "$_bf9")" "(make all) failed with exit 2"

# ── PW10 ─────────────────────────────────────────────────────────────────────
_ZB_REC_ERR=""; zb_rec_new_v _x "$TEST_TEMP_DIR/empty-output.json" build finding ZZWRNG "a finding under another prefix" '{"type": "own-check", "check": "x", "about": "BUWORK-1", "fix": "change"}' > /dev/null 2>&1
assert_eq "[#2863/PW10] the writer's refusal of an id under another prefix names no stage" "yes|" \
    "$([[ -n "$_ZB_REC_ERR" ]] && echo yes || echo no)|$(zb_test_other_stage_words "$REPO_ROOT" "$_ZB_REC_ERR")"
# Every message the reader and the writer can give a model, as written: none
# names a stage, by a word or by the stage's id put in at run time.
_msgs=""
for _f in record-reply.sh record-file.sh; do
    _msgs+="$(grep -oE '(bad|error)\("[^"]*"|probs \+= \["[^"]*"|\{error: "[^"]*"|_zb_rec_fail "[^"]*"' "$REPO_ROOT/scripts/lib/$_f")"$'\n'
done
assert_eq "[#2863/PW10] (fixture) the reader's and writer's messages are read" "yes" "$([[ $(grep -c . <<< "$_msgs") -gt 50 ]] && echo yes || echo no)"
_m10="${_msgs//"'\"'\"'"/"'"}"; _m10="$(sed -E 's/\\\(\$(S\.)?by\)/STAGEID/g; s/\\\([^)]*\)/X/g' <<< "$_m10")"
assert_eq "[#2863/PW10] no message the reader or writer gives a model names a stage" "|" \
    "$(grep -F STAGEID <<< "$_m10" | tr '\n' ' ')|$(zb_test_other_stage_words "$REPO_ROOT" "$_m10")"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
