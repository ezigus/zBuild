#!/usr/bin/env bash
# tests/unit/stage-records-index-test.sh — a stage finds the records files
# only through its input index, by the type their stage declares, never by a
# file name or by reading the index's JSON with a pattern (audit B follow-up:
# F29; ADR-077; ADR-065).
#
# Why: the router read the index's JSON with a regex and kept the paths
# ending -records.json, while Previous work read the declared outputs of type
# stage-output.json@1: two ways to decide one thing, which could disagree.
#
# RI1 [change] the engine's index lists the records files: each output its
#              stage declares stage-output.json@1, whatever its name (a map group's
#              members each); another output named *-output.json is not one
# RI2 [change] the dispatch hands that list on (ZBUILD_STAGE_RECORDS), one
#              path a line
# RI3 [change] zb_stage_index_records_v gives exactly the handed list, with no
#              process: a path with a quote or a space whole, a records file
#              the index does not list never, even in the stage's folder
# RI4 [change] a stage's message carries a record from a records file whose
#              name does not end -records.json
# RI5 [change] a records file cut short is still listed, so the stage that
#              reads it stops naming it — never read as no records (the index
#              leaves a damaged input out; a records file is not left out)
# RI6 [change] a dispatched stage whose index could not be written reads no
#              folder: it stops, saying the index was not written; a stage
#              run by hand (no list handed on) reads no folder either: no
#              records, and it says so (D-3, decided with the user 2026-12-15)
# RI7 [change] the dispatch hands on the index's inputs too
#              (ZBUILD_STAGE_INPUT_PATHS, a path a line, in the index's order),
#              and a search of a stage's earlier outputs lists them from it with
#              no process (audit D2/D3: ADR-065, a search an input, not a jq)
# RI8 [change] the index lists the outputs by the flow, nearest stage first —
#              the latest stage's, then the one before, a stage's own in its
#              stage file's order — so the first match a reader takes is the
#              nearest stage's, never the order a hash happens to give (decided
#              with the user 2026-12-15; ADR-055, ADR-065: no exec more)
# RI9 [change] (#2754) a stage that creates records lists its one output file
#              only once it holds a records part: a file holding only its
#              verdict (a try that wrote none) is no records file, so no reader
#              refuses it; a file cut short is still listed (RI5)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh" >/dev/null 2>&1
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
# shellcheck source=../../scripts/lib/stage-record-answers.sh
source "$REPO_ROOT/scripts/lib/stage-record-answers.sh"
# shellcheck source=../../scripts/lib/earlier-output.sh
source "$REPO_ROOT/scripts/lib/earlier-output.sh"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
# shellcheck source=../../core/pipeline/loop-waits.sh
source "$REPO_ROOT/core/pipeline/loop-waits.sh"
print_test_header "records files only through the input index, by declared type (audit B)"
setup_test_env "stage-records-index"
unset ZBUILD_STAGE_INPUTS ZBUILD_STAGE_RECORDS ZBUILD_INPUTS_FLOW 2>/dev/null || true
export ZBUILD_RUN_ID=run-1 ZBUILD_STAGE_TRY=1

# A plugin tree: a maker whose records file has a name of its own, a map
# whose stages (lens-a, lens-b: one plugin, ADR-078) each write one, and a user
# with a result named like a records file.
PR="$TEST_TEMP_DIR/plugins"; mkdir -p "$PR/agent/maker" "$PR/agent/lens" "$PR/agent/user"
cat > "$PR/agent/maker/manifest.yaml" <<'EOF'
id: maker
name: maker
kind: agent
id_prefix: MK
version: 1.0.0
hooks:
  run: maker_run
records:
  creates: [design-part]
outputs:
  - id: maker_notes
    path: ${artifact_dir}/maker "notes".json
    format: json
    type: stage-output.json@1
    required: true
EOF
cat > "$PR/agent/lens/manifest.yaml" <<'EOF'
id: lens
name: lens
kind: agent
version: 1.0.0
hooks:
  run: lens_run
records:
  creates: [finding]
outputs:
  - id: lens_records
    path: ${artifact_dir}/lens-output.json
    format: json
    type: stage-output.json@1
    required: true
EOF
cat > "$PR/agent/user/manifest.yaml" <<'EOF'
id: user
name: user
kind: agent
version: 1.0.0
hooks:
  run: user_run
records:
  sees: [design-part]
outputs:
  - id: user_result
    path: ${artifact_dir}/user-output.json
    format: json
    type: stage-output.json@1
    required: true
EOF

STATE="$TEST_TEMP_DIR/state"; A="$STATE/artifacts"; mkdir -p "$A"
zb_test_stages "$PR"
for _el in a b; do
    sed -e "s/^id: lens$/id: lens-$_el/" -e "s/lens_records/lens_${_el}_records/" -e "s/lens-output/lens-$_el-output/" \
        "$ZBUILD_STAGES_ROOT/lens.yaml" > "$ZBUILD_STAGES_ROOT/lens-$_el.yaml"
done
_TPL_STAGES=(maker lens user)
_TPL_STAGE_TYPE_lens=map _TPL_MAP_ELEMENTS_lens="lens-a,lens-b"
# Made by the writer: the maker's design part, the lens members' files.
# Written as the repository's stages write them: the file's name is the
# index's business, the writer checks the stage.
_p=""; zb_rec_new_v _p "$A/maker \"notes\".json" design design-part DSSTEP "add the flag" > /dev/null
_la=""; zb_rec_new_v _la "$A/lens-a-output.json" lens-tests finding LTTEST "a finding" "$(jq -cn --arg p "$_p" '{type: "finding", severity: "medium", introduced: true, about: $p, fix: "design-part"}')" > /dev/null
stage_result_write "$A/user-output.json" pass "user read it" > /dev/null
_rp="$A"

print_test_section "RI1: the index lists the records files by declared type"
_idx=""; _inputs_resolve_stage_v _idx user "$PR" "$STATE"
assert_eq "[RI1] each stage-output.json@1 output, whatever its name; a member that is there" \
    "$_rp/lens-a-output.json|$_rp/maker \"notes\".json" \
    "$(jq -r '[.records[]?] | sort | join("|")' "$_idx" 2>/dev/null)"

print_test_section "RI9: a file holding only its verdict is no records file (#2754)"
stage_result_write "$A/lens-b-output.json" pass "lens-b found nothing" > /dev/null
_idx=""; _inputs_resolve_stage_v _idx user "$PR" "$STATE"
assert_eq "[RI9] lens-b's file, its verdict alone, is not listed" \
    "$_rp/lens-a-output.json|$_rp/maker \"notes\".json" \
    "$(jq -r '[.records[]?] | sort | join("|")' "$_idx" 2>/dev/null)"
_RI9F=(); zb_run_records_files_v _RI9F "$PR" "$STATE"
assert_eq "[RI9] ...nor among the run's records files" "0" "$(printf '%s\n' "${_RI9F[@]}" | grep -c 'lens-b' || true)"
_lb=""; zb_rec_new_v _lb "$A/lens-b-output.json" lens-security finding LYTEST "b finding" "$(jq -cn --arg p "$_p" '{type: "finding", severity: "low", introduced: true, about: $p, fix: "design-part"}')" > "$TEST_TEMP_DIR/lb.err" 2>&1 || cat "$TEST_TEMP_DIR/lb.err"
_idx=""; _inputs_resolve_stage_v _idx user "$PR" "$STATE"
assert_eq "[RI9] ...once its records are written after the verdict, it is" \
    "$_rp/lens-a-output.json|$_rp/lens-b-output.json|$_rp/maker \"notes\".json" \
    "$(jq -r '[.records[]?] | sort | join("|")' "$_idx" 2>/dev/null)"
rm -f "$A/lens-b-output.json"
print_test_section "RI2: the dispatch hands the list on"
printf 'user_run() { printf "%%s" "${ZBUILD_STAGE_RECORDS-<unset>}" > "%s"; }\n' "$TEST_TEMP_DIR/seen.txt" > "$PR/agent/user/plugin.sh"
ZBUILD_STATE_DIR="$STATE" ZBUILD_CURRENT_STAGE=user ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/ev.jsonl" \
    plugin_hook_call "$PR/agent/user" run user "$STATE/pipeline-state.json" >/dev/null 2>&1
assert_eq "[RI2] ZBUILD_STAGE_RECORDS: the records files, a line each" \
    "$_rp/lens-a-output.json"$'\n'"$_rp/maker \"notes\".json" "$(sort "$TEST_TEMP_DIR/seen.txt" 2>/dev/null)"

print_test_section "RI3: zb_stage_index_records_v reads the handed list"
_HL="$(cat "$TEST_TEMP_DIR/seen.txt" 2>/dev/null)"
# A records file in the stage's folder the index does not list.
_z=""; zb_rec_new_v _z "$A/stray-output.json" build finding BUFIND "not listed" "$(jq -cn --arg p "$_p" '{about: $p, fix: "design-part"}')" > /dev/null
_r3=(); ZBUILD_STAGE_INPUTS="$_idx" ZBUILD_STAGE_RECORDS="$_HL" PATH="" zb_stage_index_records_v _r3 "$A"
assert_eq "[RI3] exactly the handed list, a quote and a space kept, no process" \
    "$_rp/lens-a-output.json|$_rp/maker \"notes\".json" \
    "$(printf '%s\n' "${_r3[@]}" | sort | paste -sd '|' -)"
_r3b=(); ZBUILD_STAGE_INPUTS="$_idx" ZBUILD_STAGE_RECORDS="" PATH="" zb_stage_index_records_v _r3b "$A"
assert_eq "[RI3] an index listing none: none, the folder's file never" "0" "${#_r3b[@]}"

print_test_section "RI4: the message carries a record from a file of its own name"
_m4=""; _f4=()
ZBUILD_STAGE_INPUTS="$_idx" ZBUILD_STAGE_RECORDS="$_HL" zb_stage_msg_v _m4 _f4 user "$PR/agent/user/manifest.yaml" "$A/user-own-output.json" > /dev/null 2>&1
assert_contains "[RI4] the message carries the design part the user sees" "$(jq -c '.carries // .' <<< "$_m4" 2>/dev/null)" "$_p"

print_test_section "RI5: a records file cut short is listed, and stops the stage"
printf '{"output":1,"by":"lens-tests","records":[' > "$A/lens-b-output.json"
_r5i="" _r5r=""
_inputs_stage_env user "$PR" "$STATE" > /dev/null 2>&1; _r5i="$ZBUILD_STAGE_INPUTS"; _r5r="$ZBUILD_STAGE_RECORDS"
assert_contains "[RI5] the dispatch's list holds the file cut short" "$_r5r" "$_rp/lens-b-output.json"
_m5=""; _f5=(); _ZB_ABOUT_WHY=""
ZBUILD_STAGE_INPUTS="$_r5i" ZBUILD_STAGE_RECORDS="$_r5r" zb_stage_msg_v _m5 _f5 user "$PR/agent/user/manifest.yaml" "$A/user-own-output.json" > /dev/null 2>"$TEST_TEMP_DIR/e5"; _rc5=$?
assert_eq "[RI5] the stage's message is refused" "1" "$(( _rc5 != 0 ))"
assert_contains "[RI5] ...naming the file" "${_ZB_ABOUT_WHY}$(cat "$TEST_TEMP_DIR/e5")" "lens-b-output.json"
# An empty one: a records file is never empty, so it too is listed and named.
: > "$A/lens-b-output.json"
_inputs_stage_env user "$PR" "$STATE" > /dev/null 2>&1
assert_contains "[RI5] an empty records file is listed too" "$ZBUILD_STAGE_RECORDS" "$_rp/lens-b-output.json"
unset ZBUILD_STAGE_INPUTS ZBUILD_STAGE_READERS ZBUILD_STAGE_RECORDS

print_test_section "RI6: no index written at dispatch: the stage stops, said so"
# The index cannot be written: its folder's place is taken by a file.
S6="$TEST_TEMP_DIR/state6"; mkdir -p "$S6/artifacts"; : > "$S6/stage-inputs"
cp "$A/lens-a-output.json" "$S6/artifacts/"
printf 'user_run() { printf "%%s|%%s" "${ZBUILD_STAGE_RECORDS-<unset>}" "${ZBUILD_STAGE_INPUTS-<unset>}" > "%s"; }\n' "$TEST_TEMP_DIR/seen6.txt" > "$PR/agent/user/plugin.sh"
ZBUILD_STATE_DIR="$S6" ZBUILD_CURRENT_STAGE=user ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/ev6.jsonl" \
    plugin_hook_call "$PR/agent/user" run user "$S6/pipeline-state.json" >/dev/null 2>&1
assert_eq "[RI6] the dispatch hands on an empty list and no index" "|" "$(cat "$TEST_TEMP_DIR/seen6.txt" 2>/dev/null)"
_r6=(); _ZB_ABOUT_WHY=""
ZBUILD_STAGE_INPUTS="" ZBUILD_STAGE_RECORDS="" zb_stage_index_records_v _r6 "$S6/artifacts"; _rc6=$?
assert_eq "[RI6] a dispatched stage with no index reads no folder: refused" "1|0" "$_rc6|${#_r6[@]}"
assert_contains "[RI6] ...saying the index was not written" "$_ZB_ABOUT_WHY" "the engine wrote no input index"
_r6=(); ( unset ZBUILD_STAGE_INPUTS ZBUILD_STAGE_RECORDS; zb_stage_index_records_v _r6 "$S6/artifacts" 2> "$TEST_TEMP_DIR/r6b.err"; printf '%s|%s' "$?" "${#_r6[@]}" > "$TEST_TEMP_DIR/r6b" )
assert_eq "[RI6] run by hand (no list handed on): no records, the folder's file never" "0|0" "$(cat "$TEST_TEMP_DIR/r6b")"
assert_contains "[RI6] ...saying no input index was handed on, so no records are read" "$(cat "$TEST_TEMP_DIR/r6b.err")" "no input index was handed on (a stage run by hand): no records are read"

print_test_section "RI7: the index's inputs handed on, listed with no process"
_inputs_stage_env user "$PR" "$STATE" > /dev/null 2>&1
assert_eq "[RI7] ZBUILD_STAGE_INPUT_PATHS: the index's inputs, a line each, in its order" \
    "$(jq -r '.inputs // {} | .[] | if type == "array" then .[] else . end | select(type == "string")' "$ZBUILD_STAGE_INPUTS")" \
    "${ZBUILD_STAGE_INPUT_PATHS-<unset>}"
_r7=(); PATH="" _eo_candidates_v _r7
assert_eq "[RI7] a search lists them from it, a quote and a space kept, no process" \
    "$ZBUILD_STAGE_INPUT_PATHS" "$(printf '%s\n' ${_r7[@]+"${_r7[@]}"})"
unset ZBUILD_STAGE_INPUTS ZBUILD_STAGE_READERS ZBUILD_STAGE_RECORDS ZBUILD_STAGE_INPUT_PATHS

print_test_section "RI8: the index by the flow, nearest stage first"
_R8="$TEST_TEMP_DIR/r8"; mkdir -p "$_R8/artifacts"
for _f in test-timing.log test-output.log lint-gate-output.json persist-summary.md hydrate-summary.md; do   # #2680: deploy, validate removed
    printf '{"x":1}\n' > "$_R8/artifacts/$_f"
done
_ri8() {   # <flow> → the index's keys, a space between, as the dispatch writes it
    ( unset _TPL_STAGES ZBUILD_STAGES_ROOT   # the repository's stage files, the flow given
      ZBUILD_INPUTS_FLOW="$1" _inputs_stage_env zb-test "$REPO_ROOT/plugins" "$_R8" >/dev/null 2>&1
      jq -r '.inputs | keys_unsorted | join(" ")' "$ZBUILD_STAGE_INPUTS" )
}
assert_eq "[RI8] the nearest stage's outputs first, a stage's in its file's order" \
    "hydrate_summary persist_summary lint_gate_output test_output_log test_timing" \
    "$(_ri8 "test lint-gate persist hydrate")"
assert_eq "[RI8] ...and the other way round when the flow is" \
    "test_output_log test_timing lint_gate_output persist_summary hydrate_summary" \
    "$(_ri8 "hydrate persist lint-gate test")"
_ri8p="$( unset _TPL_STAGES ZBUILD_STAGES_ROOT
          ZBUILD_INPUTS_FLOW="hydrate persist lint-gate test" _inputs_stage_env zb-test "$REPO_ROOT/plugins" "$_R8" >/dev/null 2>&1
          printf '%s' "${ZBUILD_STAGE_INPUT_PATHS//$_R8\/artifacts\//}" | tr '\n' ' ' )"
assert_eq "[RI8] the paths handed on are in the same order" \
    "test-output.log test-timing.log lint-gate-output.json persist-summary.md hydrate-summary.md" "$_ri8p"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
