#!/usr/bin/env bash
# tests/unit/stage-record-answers-test.sh — the findings other stages raise that
# are a stage's to answer (zb_stage_routed_v; #2677, ADR-077, ADR-068 §6).
#
# (SA1–SA6 retired, #2678: a stage answers records through its take, a not mine
#  naming its kinds — test-author-reply-form-test.sh, build-reply-form-test.sh,
#  design-records-test.sh DR6; zb_stage_answer_ops_v, which read the old answer
#  lines, is gone.)
# (J1–J5 and J7 retired, #2679: the answers bridge they checked is gone —
#  issue-acceptance and the lenses keep their findings as records, routed like
#  every other stage's; record-call-take-test.sh C5.)
# J6 [change] one records file that cannot be read hides no other stage's
#             finding, and is named on stderr
# J8 [change] (ADR-065) records files that hold no finding are read with no jq
# J11 [change] (#2679) a finding goes by the kinds it names, as the view's
#             targets read them: one about a requirement that names change
#             reaches build; one about a design part that names change reaches
#             build, not design; one whose entry names design-part reaches
#             design
# J10 [change] (ADR-065, #2679) another stage's findings that name none of the
#             stage's kinds and are about none of its records cost no jq —
#             each lens reads every other lens's records file
# J12 [change] (audit D5/F22, F29) what a finding whose writer names no record
#             is about is worked out from the records files in the input index
#             only: each file's change records (the files it lists, or the
#             file its quote names, as build's step work keeps it), and the
#             issue's current texts
# J9 [change] (#2679) a records file that holds another stage's answer to one
#             of the stage's records is among its files, so the stage — and a
#             validator above all — is shown every answer to what it raised
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
print_test_header "a stage's answers to findings of stages that keep no records yet (#2678)"
setup_test_env "stage-record-answers"
# The test stages it writes as, declared as a manifest declares a stage (audit F6).
zb_test_record_stages review:RV:finding
# shellcheck source=../../scripts/lib/stage-record-answers.sh
source "$REPO_ROOT/scripts/lib/stage-record-answers.sh"
# shellcheck source=../../scripts/lib/record-render.sh
source "$REPO_ROOT/scripts/lib/record-render.sh"

export ZBUILD_RUN_ID=run-1 ZBUILD_STAGE_TRY=1

# ── J6 ──────────────────────────────────────────────────────────────────
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
K="$TEST_TEMP_DIR/k"; mkdir -p "$K"; _kf=""
zb_rec_new_v _kf "$K/review-records.json" review finding RVSRE "no event on failure" '{"kinds": [{"kind": "change", "about": ["BU0001-1"], "text": "fix it"}]}'
printf '{"schema":2,' > "$K/zbroken-records.json"
_ki="" _ko=""; _kfs=()
zb_stage_routed_v _ki _kfs "$K" build "change" BU _ko 2> "$TEST_TEMP_DIR/k.err"
assert_eq "[J6] one records file that cannot be read hides no other stage's finding" "$_kf|$_kf" "$_ki|$_ko"
assert_contains "[J6] ...and it is named" "$(cat "$TEST_TEMP_DIR/k.err")" "zbroken-records.json"

# ── J8 ───────────────────────────────────────────────────────────────────────
L8="$TEST_TEMP_DIR/l8"; mkdir -p "$L8"; _l8=""
zb_rec_new_v _l8 "$L8/design-records.json" design design-part DSPART "a part" '{"type":"decision"}'
: > "$TEST_TEMP_DIR/jqn"
_r8="$( jq() { printf x >> "$TEST_TEMP_DIR/jqn"; command jq "$@"; }
    _i8="" _o8=""; _f8=(); zb_stage_routed_v _i8 _f8 "$L8" build "change" BU _o8; printf '%s|%s' "$_i8" "$_o8" )"
assert_eq "[J8] records files that hold no finding: none routed, no jq" "||0" "$_r8|$(wc -c < "$TEST_TEMP_DIR/jqn" | tr -d ' ')"

# ── J9 ───────────────────────────────────────────────────────────────────────
L9="$TEST_TEMP_DIR/l9"; mkdir -p "$L9"; _l9=""
zb_rec_new_v _l9 "$L9/lens-correctness-records.json" review-lens-correctness finding LCWIPE "an empty name wipes the folder" '{"type":"finding","severity":"medium","introduced":true,"kinds": [{"kind": "change", "about": ["DSSTEP-1"], "text": "fix it"}]}'
zb_rec_new_v _b9 "$L9/build-records.json" build change BUCHG "the name is checked" '{}' > /dev/null
# build's answer, made as its take makes it: the reply read against the message, then written.
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"
_m9b="$(zb_rec_message engine build "$_l9" "$_l9" "$L9/build-records.json" "$L9/lens-correctness-records.json")"
_ops9="" _pr9=""; zb_rec_reply_ops_v _ops9 _pr9 "$L9/build-records.json" "$_m9b" '{"by":"build","prefix":"BU","creates":["change"]}' "$_l9: fixed — the name is checked first"
zb_rec_apply "$L9/build-records.json" build "$_ops9" > /dev/null
_i9="" _o9=""; _f9=("$L9/lens-correctness-records.json")
zb_stage_routed_v _i9 _f9 "$L9" review-lens-correctness "finding" LC _o9
assert_eq "[J9] (fixture) build's answer is in build's file" "fixed" "$(jq -r '.answers[0].state' "$L9/build-records.json")"
assert_eq "[J9] the file holding an answer to the stage's record is among its files; nothing is routed" \
    "$L9/lens-correctness-records.json $L9/build-records.json|" "${_f9[*]}|$_i9"
_m9="$(zb_rec_message engine review-lens-correctness "$_l9" "" "${_f9[@]}")"
assert_contains "[J9] ...so the answer is shown with the record" "$(zb_rec_render_prompt "$_m9" "${_f9[@]}")" "the name is checked first"

# ── J10 ──────────────────────────────────────────────────────────────────────
L10="$TEST_TEMP_DIR/l10"; mkdir -p "$L10"; _l10=""
zb_rec_new_v _l10 "$L10/lens-scope-records.json" review-lens-scope finding LSWIPE "a wipe" '{"type":"finding","severity":"medium","introduced":true,"kinds": [{"kind": "change", "about": ["DSSTEP-1"], "text": "fix it"}]}'
: > "$TEST_TEMP_DIR/jqn10"
_r10="$( jq() { printf x >> "$TEST_TEMP_DIR/jqn10"; command jq "$@"; }
    _i10="" _o10=""; _f10=(); zb_stage_routed_v _i10 _f10 "$L10" review-lens-b "finding" LB _o10 "$L10/lens-b-records.json"; printf '%s' "$_i10" )"
assert_eq "[J10] another lens's finding for the code: none routed, no jq" "|0" "$_r10|$(wc -c < "$TEST_TEMP_DIR/jqn10" | tr -d ' ')"
_r10b="$( _i10="" _o10=""; _f10=(); zb_stage_routed_v _i10 _f10 "$L10" build "change" BU _o10; printf '%s' "$_i10" )"
assert_eq "[J10] ...and it is still routed to the stage that creates its kind" "$_l10" "$_r10b"

# ── J11 ──────────────────────────────────────────────────────────────────────
L11="$TEST_TEMP_DIR/l11"; mkdir -p "$L11"; _a11="" _b11="" _c11=""
zb_rec_new_v _a11 "$L11/issue-acceptance-records.json" issue-acceptance finding IAUNMT "a requirement is not met" '{"type":"unmet","quote":"core/flag.sh | flag=1","kinds": [{"kind": "change", "about": ["RQFLAG-1"], "text": "fix it"}]}'
zb_rec_new_v _b11 "$L11/issue-acceptance-records.json" issue-acceptance finding IADSPT "the code does not do the part" '{"type":"unmet","quote":"core/flag.sh | flag=1","kinds": [{"kind": "change", "about": ["DSFLAG-1"], "text": "fix it"}]}'
zb_rec_new_v _c11 "$L11/issue-acceptance-records.json" issue-acceptance finding IADSNK "the part says too much" '{"type":"unmet","quote":"core/flag.sh | flag=1","kinds": [{"kind": "design-part", "about": ["DSFLAG-1"], "text": "say less"}]}'
_r11() { local _i="" _o=""; local -a _f=(); zb_stage_routed_v _i _f "$L11" "$1" "$2" "$3" _o; printf '%s' "$_i"; }
assert_eq "[J11] build is given both findings that name change" "$_a11 $_b11" "$(_r11 build "change finding" BU)"
assert_eq "[J11] design is given only the one whose entry names design-part" "$_c11" "$(_r11 design "design-part finding" DS)"

# ── J12 ──────────────────────────────────────────────────────────────────────
L12="$TEST_TEMP_DIR/l12"; mkdir -p "$L12/in" "$L12/art"; _c12="" _x12=""
_c12="$(zb_test_change_record "$L12/in" core/x.sh)"
zb_test_requirements "$L12/in" '{"requirements":[{"id":"RQFLAG-1","text":"Add a flag."}]}' > /dev/null
_x12="$(jq -r '[.records[] | select(.kind == "issue-text" and .state == "current") | .id] | join(" ")' "$L12/in/intake-records.json")"
# A records file in the artifact folder that the index does not name is never read.
zb_test_change_record "$L12/art" core/y.sh > /dev/null
# Build's work on a design step keeps its file in its quote, not in files.
_w12=""; ZBUILD_RUN_ID=j12 ZBUILD_STAGE_TRY=1 zb_rec_new_v _w12 "$L12/in/build-records.json" build change BUSTEP "adds the flag" \
    '{"type": "step-work", "step": "DSSTEP-1", "quote": "core/z.sh | flag=1"}' > /dev/null
jq -n --arg b "$L12/in/build-records.json" --arg r "$L12/in/intake-records.json" \
    '{inputs: {b: $b, r: $r}}' > "$L12/index.json"
_m12="$(ZBUILD_STAGE_INPUTS="$L12/index.json" ZBUILD_ARTIFACT_DIR="$L12/art"; source "$REPO_ROOT/scripts/lib/earlier-output.sh"
    _c=(); _r=(); _eo_candidates_v _c; zb_stage_records_only_v _r "${_c[@]}" "${_c[@]}"; zb_stage_about_load
    jq -cn "$ZB_ABOUT_MAP_JQ"'[inputs] | about_map' "${_r[@]}")"
assert_eq "[J12] a file's change records" "$_c12" "$(jq -r '.files["core/x.sh"] | join(" ")' <<< "$_m12" 2>/dev/null)"
assert_eq "[J12] ...and the file its quote names" "$_w12" "$(jq -r '.files["core/z.sh"] // [] | join(" ")' <<< "$_m12" 2>/dev/null)"
assert_eq "[J12] the issue's current texts" "$_x12" "$(jq -r '.itx | join(" ")' <<< "$_m12" 2>/dev/null)"
assert_eq "[J12] a records file the index does not name is not read" "null" "$(jq -r '.files["core/y.sh"]' <<< "$_m12" 2>/dev/null)"

# J13 (review on #2725): after a hook's jq failed, only a file that cannot be
# read is blamed; with none, nothing is blamed and the caller says its own why.
printf '{"records": [' > "$L12/bad-records.json"
_ZB_ABOUT_WHY=""; zb_stage_records_bad "$L12/in/intake-records.json" "$L12/bad-records.json"; _rc13=$?
assert_eq "[J13] the file that cannot be read is named" "0|the records file $L12/bad-records.json cannot be read" "$_rc13|$_ZB_ABOUT_WHY"
_ZB_ABOUT_WHY=""; zb_stage_records_bad "$L12/in/intake-records.json"; _rc13=$?
assert_eq "[J13] ...with every file read, none is blamed" "1|" "$_rc13|$_ZB_ABOUT_WHY"

# J14 (review on #2725, ADR-065): the records files the index names, each once,
# read in the shell: with no program on PATH it still finds them.
jq -n --arg b "$L12/in/build-records.json" --arg r "$L12/in/intake-records.json" --arg d "$L12/in/diff.patch" \
    '{inputs: {b: $b, r: [$r, $b], d: $d}}' > "$L12/index14.json"
_r14=(); ZBUILD_STAGE_INPUTS="$L12/index14.json" PATH="" zb_stage_index_records_v _r14 "$L12/art"
assert_eq "[J14] the index's records files, each once, with no process" "$L12/in/build-records.json $L12/in/intake-records.json" "${_r14[*]-}"

print_test_results
exit $((FAIL > 0))
