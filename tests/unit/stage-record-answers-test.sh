#!/usr/bin/env bash
# tests/unit/stage-record-answers-test.sh — what a stage reads of other
# stages' records (#2677, ADR-077, ADR-068 §4).
#
# (SA1–SA6 retired, #2678: a stage answers records through its take, a not mine
#  naming its kinds — test-author-reply-form-test.sh, build-reply-form-test.sh,
#  design-records-test.sh DR6; zb_stage_answer_ops_v, which read the old answer
#  lines, is gone.)
# (J1–J5 and J7 retired, #2679: the answers bridge they checked is gone —
#  issue-acceptance and the lenses keep their findings as records, routed like
#  every other stage's; record-call-take-test.sh C5.)
# (J6 retired, audit B: zb_stage_routed_v is gone; a file that cannot be read
#  stops the stage, named — review-lens-records-test.sh LR14,
#  issue-acceptance-records-test.sh IAR13. J8–J11 now read the one router,
#  zb_stage_msg_v — stage-router-test.sh SR1–SR5.)
# J9 [change] (#2679) a records file that holds another stage's answer to one
#             of the stage's records is among its files, so the stage — and a
#             validator above all — is shown every answer to what it raised
# J14 [change] (audit B) a records file the router cannot read — truncated,
#             where no jq would run, or empty — stops the stage, naming it
# J15 [change] (audit B) the ids a stage's own job has it judge besides
#             (issue-acceptance: each open requirement) are carried, owed nothing
# J16 [change] (#2725, audit B) the records files the dispatch hands on from
#             the index, each once, read with no process
# J11 [change] (#2679) a finding goes by the kinds it names, as the view's
#             targets read them: one about a requirement that names change
#             reaches build; one about a design part that names change reaches
#             build, not design; one that names design-part reaches design
# J8 [change] (ADR-065) with no records file holding a finding and none of its
#             own, a stage that sees no kind reads its message with no jq
# J10 [change] (ADR-065, #2679) each lens reads every other lens's records
#             file: one there costs the router one jq, which routes it to the
#             stage that creates its kind, not to the lens
# J12 [change] (audit D5/F22, F29) what a finding whose writer names no record
#             is about is worked out from the records files in the input index
#             only: each file's change records (the files it lists, or the
#             file its quote names, as build's step work keeps it), and the
#             issue's current texts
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

# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
MKS="$REPO_ROOT/config/stages"   # the stage files (ADR-054)
# The run's makers, as the engine works them out from its template (the
# writer's own code, records-seen.sh), never written by hand.
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
load_template "$REPO_ROOT/config/templates/simple.yaml" >/dev/null 2>&1 || assert_fail "simple.yaml loads" "load_template failed"
unset ZBUILD_RECORDS_MAKERS ZBUILD_RECORDS_SEEN ZBUILD_RECORDS_KINDS 2>/dev/null || true

# ── J8 ───────────────────────────────────────────────────────────────────────
L8="$TEST_TEMP_DIR/l8/artifacts"; mkdir -p "$L8"; _l8=""
zb_rec_new_v _l8 "$L8/intake-output.json" intake requirement RQPART "a requirement"   # a kind the lens neither answers nor reads
zb_test_index_dir "$L8"
: > "$TEST_TEMP_DIR/jqn"
_r8="$( jq() { printf x >> "$TEST_TEMP_DIR/jqn"; command jq "$@"; }
    _m8="" _f8=(); zb_stage_msg_v _m8 _f8 review-lens-b "$MKS/lens-security.yaml" "$L8/lens-b-output.json"; printf '%s' "$_m8" | command jq -c '[.carries, .owes]' )"
assert_eq "[J8] a records file that holds no finding: nothing carried, no jq" "[[],[]]|0" "$_r8|$(wc -c < "$TEST_TEMP_DIR/jqn" | tr -d ' ')"

# ── J10 ──────────────────────────────────────────────────────────────────────
L10="$TEST_TEMP_DIR/l10/artifacts"; mkdir -p "$L10"; _l10=""
zb_rec_new_v _l10 "$L10/lens-scope-output.json" lens-scope finding LSWIPE "a wipe" '{"type":"finding","severity":"medium","introduced":true,"about": "DSSTEP-1", "fix": "change", "outcome": "no case of it happens"}'
zb_test_index_dir "$L10"
: > "$TEST_TEMP_DIR/jqn10"
_r10="$( jq() { printf x >> "$TEST_TEMP_DIR/jqn10"; command jq "$@"; }
    _m10="" _f10=(); zb_stage_msg_v _m10 _f10 review-lens-b "$MKS/lens-security.yaml" "$L10/lens-b-output.json"; printf '%s' "$_m10" | command jq -r '.carries | join(" ")' )"
assert_eq "[J10] another lens's finding for the code: none for the lens, no jq" "|0" "$_r10|$(wc -c < "$TEST_TEMP_DIR/jqn10" | tr -d ' ')"
_m10b="" _f10b=(); zb_stage_msg_v _m10b _f10b build "$MKS/build.yaml" "$L10/build-output.json"
assert_eq "[J10] ...and it is owed by the stage that creates its kind" "$_l10" "$(jq -r '.owes | join(" ")' <<< "$_m10b")"

# ── J9 ───────────────────────────────────────────────────────────────────────
L9="$TEST_TEMP_DIR/l9/artifacts"; mkdir -p "$L9"; _l9=""
zb_rec_new_v _l9 "$L9/lens-correctness-output.json" lens-correctness finding LCWIPE "an empty name wipes the folder" '{"type":"finding","severity":"medium","introduced":true,"about": "DSSTEP-1", "fix": "change", "outcome": "no case of it happens"}'
zb_rec_new_v _b9 "$L9/build-output.json" build change BUCHG "the name is checked" '{}' > /dev/null
# build's answer, made as its take makes it: the reply read against the message, then written.
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"
_m9b="$(zb_rec_message engine build "$_l9" "$_l9" "$L9/build-output.json" "$L9/lens-correctness-output.json")"
_ops9="" _pr9=""; zb_rec_reply_ops_v _ops9 _pr9 "$L9/build-output.json" "$_m9b" '{"by":"build","prefix":"BU","creates":["change"]}' "$_l9: fixed — the name is checked first"
zb_rec_apply "$L9/build-output.json" build "$_ops9" > /dev/null
assert_eq "[J9] (fixture) build's answer is in build's file" "fixed" "$(jq -r '.answers[0].state' "$L9/build-output.json")"
zb_test_index_dir "$L9"
_m9="" _f9=(); zb_stage_msg_v _m9 _f9 lens-correctness "$MKS/lens-correctness.yaml" "$L9/lens-correctness-output.json"
assert_contains "[J9] the file holding an answer to the stage's record is among its files" " ${_f9[*]} " " $L9/build-output.json "
assert_contains "[J9] ...so the answer is shown with the record" "$(zb_rec_render_prompt "$_m9" "${_f9[@]}")" "the name is checked first"

# ── J11 ──────────────────────────────────────────────────────────────────────
L11="$TEST_TEMP_DIR/l11/artifacts"; mkdir -p "$L11"; _a11="" _b11="" _c11=""
zb_rec_new_v _a11 "$L11/issue-acceptance-output.json" issue-acceptance finding IAUNMT "a requirement is not met" '{"type":"unmet","quote":"core/flag.sh | flag=1","about": "RQFLAG-1", "fix": "change"}'
zb_rec_new_v _b11 "$L11/issue-acceptance-output.json" issue-acceptance finding IADSPT "the code does not do the part" '{"type":"unmet","quote":"core/flag.sh | flag=1","about": "DSFLAG-1", "fix": "change"}'
zb_rec_new_v _c11 "$L11/issue-acceptance-output.json" issue-acceptance finding IADSNK "the part says too much" '{"type":"unmet","quote":"core/flag.sh | flag=1","about": "DSFLAG-1", "fix": "design-part"}'
zb_test_index_dir "$L11"
_r11() { local _m11="" _f=(); zb_stage_msg_v _m11 _f "$1" "$MKS/$1.yaml" "$L11/$1-output.json"; jq -r '.owes | join(" ")' <<< "$_m11"; }
assert_eq "[J11] build owes both findings that name change" "$_a11 $_b11" "$(_r11 build)"
assert_eq "[J11] design owes only the one that names design-part" "$_c11" "$(_r11 design)"

# ── J14 ──────────────────────────────────────────────────────────────────────
# A records file the router cannot read stops the stage, named, on every path:
# a truncated one where no jq would run, and an empty one.
L14="$TEST_TEMP_DIR/l14/artifacts"; mkdir -p "$L14"
printf '%s' '{"output":1,"by":"build","next":{},"records":[{"id":"BUCHG-1","kind":"change"' > "$L14/build-output.json"
zb_test_index_dir "$L14"
_m14="" _f14=(); _rc14=0; zb_stage_msg_v _m14 _f14 review-lens-b "$MKS/lens-security.yaml" "$L14/lens-b-output.json" || _rc14=$?
assert_eq "[J14] a truncated records file stops a stage with nothing to carry, naming the file" "1|yes" \
    "$_rc14|$([[ "$_ZB_ABOUT_WHY" == *"$L14/build-output.json"* ]] && echo yes || echo no)"
: > "$L14/build-output.json"
_rc14=0; zb_stage_msg_v _m14 _f14 design "$MKS/design.yaml" "$L14/design-output.json" || _rc14=$?
assert_eq "[J14] ...and an empty one" "1|yes" "$_rc14|$([[ "$_ZB_ABOUT_WHY" == *"$L14/build-output.json"* ]] && echo yes || echo no)"
printf '%s\n' '{"schema":1,"by":"build","records":[],"answers":[]}' > "$L14/build-output.json"
_rc14=0; zb_stage_msg_v _m14 _f14 design "$MKS/design.yaml" "$L14/design-output.json" || _rc14=$?
assert_eq "[J14] ...and one that is JSON but no records file, named, not the stage's own not yet written" "1|yes|no" \
    "$_rc14|$([[ "$_ZB_ABOUT_WHY" == *"$L14/build-output.json"* ]] && echo yes || echo no)|$([[ "$_ZB_ABOUT_WHY" == *"design-output.json"* ]] && echo yes || echo no)"

# ── J15 ──────────────────────────────────────────────────────────────────────
L15="$TEST_TEMP_DIR/l15/artifacts"; mkdir -p "$L15"; _q15=""
zb_rec_new_v _q15 "$L15/intake-output.json" intake requirement RQFLAG "add a flag" > /dev/null
# Every stage that answers requirements states holds on it, so it is done:
# owed by none of them. issue-acceptance judges it each run all the same.
_m15="" _f15=()
for _s15 in issue-check design test-author issue-acceptance lens-scope; do
    zb_test_index_dir "$L15"; zb_stage_msg_v _m15 _f15 "$_s15" "$MKS/$_s15.yaml" "$L15/$_s15-output.json"
    zb_rec_answer "$L15/$_s15-output.json" "$_s15" "$_m15" "$_q15" holds "it holds" > /dev/null 2>&1
done
zb_test_index_dir "$L15"
_m15=""; zb_stage_msg_v _m15 _f15 issue-acceptance "$MKS/issue-acceptance.yaml" "$L15/issue-acceptance-output.json"
assert_eq "[J15] (setup) held by every stage that answers it: done, owed nothing (drawn as one line, ADR-067 §2)" "no" \
    "$(jq -r --arg q "$_q15" 'if ((.owes + (.due // [])) | index($q)) then "yes" else "no" end' <<< "$_m15")"
_m15=""; zb_stage_msg_v _m15 _f15 issue-acceptance "$MKS/issue-acceptance.yaml" "$L15/issue-acceptance-output.json" "$_q15"
assert_eq "[J15] a requirement issue-acceptance judges besides: carried, owed nothing" "yes|" \
    "$(jq -r --arg q "$_q15" '"\(if (.carries | index($q)) then "yes" else "no" end)|\(.owes | join(" "))"' <<< "$_m15")"

# ── J12 ──────────────────────────────────────────────────────────────────────
unset ZBUILD_STAGE_INPUTS ZBUILD_STAGE_RECORDS ZBUILD_STAGE_INPUT_PATHS   # J15's index is not J12's
L12="$TEST_TEMP_DIR/l12"; IN12="$L12/run/artifacts" ART12="$L12/other/artifacts"; mkdir -p "$IN12" "$ART12"; _c12="" _x12=""
_c12="$(zb_test_change_record "$IN12" core/x.sh)"
zb_test_requirements "$IN12" '{"requirements":[{"id":"RQFLAG-1","text":"Add a flag."}]}' > /dev/null
_x12="$(jq -r '[.records[] | select(.kind == "issue-text" and .state == "current") | .id] | join(" ")' "$IN12/hydrate-output.json")"   # hydrate keeps the texts (D-2)
# A records file in the artifact folder that the index does not name is never read.
( zb_test_change_record "$ART12" core/y.sh ) > /dev/null   # in a subshell: its own index is not handed on here
# Build's work on a design step keeps its file in its quote, not in files.
_w12=""; ZBUILD_RUN_ID=j12 ZBUILD_STAGE_TRY=1 zb_rec_new_v _w12 "$IN12/build-output.json" build change BUSTEP "adds the flag" \
    '{"type": "step-work", "step": "DSSTEP-1", "quote": "core/z.sh | flag=1"}' > /dev/null
_m12="$(zb_test_index_dir "$IN12"; ZBUILD_ARTIFACT_DIR="$ART12"; source "$REPO_ROOT/scripts/lib/earlier-output.sh"
    _c=(); _r=(); _eo_candidates_v _c; zb_stage_records_only_v _r "${_c[@]}" "${_c[@]}"; zb_stage_about_load
    jq -cn "$ZB_ABOUT_MAP_JQ"'[inputs] | about_map' "${_r[@]}")"
assert_eq "[J12] a file's change records" "$_c12" "$(jq -r '.files["core/x.sh"] | join(" ")' <<< "$_m12" 2>/dev/null)"
assert_eq "[J12] ...and the file its quote names" "$_w12" "$(jq -r '.files["core/z.sh"] // [] | join(" ")' <<< "$_m12" 2>/dev/null)"
assert_eq "[J12] the issue's current texts" "$_x12" "$(jq -r '.itx | join(" ")' <<< "$_m12" 2>/dev/null)"
assert_eq "[J12] a records file the index does not name is not read" "null" "$(jq -r '.files["core/y.sh"]' <<< "$_m12" 2>/dev/null)"

# J13 (review on #2725): after a hook's jq failed, only a file that cannot be
# read is blamed; with none, nothing is blamed and the caller says its own why.
printf '{"records": [' > "$L12/bad-output.json"
_ZB_ABOUT_WHY=""; zb_stage_records_bad "$IN12/intake-output.json" "$L12/bad-output.json"; _rc13=$?
assert_eq "[J13] the file that cannot be read is named" "0|the records file $L12/bad-output.json cannot be read" "$_rc13|$_ZB_ABOUT_WHY"
_ZB_ABOUT_WHY=""; zb_stage_records_bad "$IN12/intake-output.json"; _rc13=$?
assert_eq "[J13] ...with every file read, none is blamed" "1|" "$_rc13|$_ZB_ABOUT_WHY"

# J16 (review on #2725, ADR-065): the records files the dispatch hands on
# from the index (stage-records-index-test RI1–RI3 make them with the engine's
# writer), each once, read in the shell: with no program on PATH.
zb_test_stage_index "$L12/index14.json"
_r14=(); ZBUILD_STAGE_INPUTS="$L12/index14.json" ZBUILD_STAGE_RECORDS="$IN12/build-output.json"$'\n'"$IN12/intake-output.json"$'\n'"$IN12/build-output.json" \
    PATH="" zb_stage_index_records_v _r14 "$ART12"
assert_eq "[J16] the index's records files, each once, with no process" "$IN12/build-output.json $IN12/intake-output.json" "${_r14[*]-}"

print_test_results
exit $((FAIL > 0))
