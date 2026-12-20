#!/usr/bin/env bash
# tests/unit/stage-output-file-test.sh — one output file per stage: the verdict
# first, then its records (#2754; ADR-054 §5, ADR-077, ADR-054 amended).
#
# SO1 [change] the engine's own writers make the one file — the verdict
#             (stage_result_write) and the records (the record library) at the
#             same path, in either order — with the verdict's keys first; the
#             engine's format check passes it as stage-output.json@1
# SO2 [change] a file whose records come before its verdict is refused, named
# SO3 [change] a file with records and no verdict is refused, named
# SO4 [change] a stage that splits its verdict and records into two files is
#             refused: one that creates records declares its records in its one
#             output (stage-output.json@1, its primary); a records.json@2 or
#             result.json@2 output is refused
# SO6 [guard] a file holding its verdict alone is judged whole: its data an
#             object, its records part (when it has one) after its verdict
# SO7 [change] (ADR-067 §1) a records write in a try after an earlier try's
#             verdict leaves no verdict in the file: a try that dies before
#             its verdict is never read as the earlier try's
# SO9 [change] a file of two values, data not an object however spaced, and
#             records keys spelled another way are never taken for the
#             writer's form (the text checks fall to the parse)
# SO10 [change] the records part is found linearly, after a verdict of any
#             size, and a by key in the verdict's data is not it
# SO8 [change] the verdict writer refuses a link at its path: it reads and
#             writes no file through one
# SO5 [change] the standard types: stage-output.json@1 in, records.json@2 and
#             result.json@2 out
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh" >/dev/null 2>&1
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
# shellcheck source=../../scripts/lib/stage-dispatch-mark.sh
source "$REPO_ROOT/scripts/lib/stage-dispatch-mark.sh"
# shellcheck source=../../scripts/lib/manifest-records.sh
source "$REPO_ROOT/scripts/lib/manifest-records.sh"
# shellcheck source=../../core/pipeline/verdict.sh
source "$REPO_ROOT/core/pipeline/verdict.sh" >/dev/null 2>&1 || true
print_test_header "one output file per stage: the verdict, then its records (#2754)"
setup_test_env "stage-output-file"
zb_test_record_stages out:OU:finding

ART="$TEST_TEMP_DIR/state/artifacts"; mkdir -p "$ART"
M="$TEST_TEMP_DIR/out.yaml"
cat > "$M" <<'EOF'
id: out
outputs:
  - id: out_output
    path: "${artifact_dir}/out-output.json"
    type: stage-output.json@1
    primary: true
EOF
F="$ART/out-output.json"
# Both of the engine's checks, as it runs them: after every try (records) and
# after the stage (other).
_problems() { local _sop="" _sor=""; output_format_problems_v _sop "$M" "$TEST_TEMP_DIR/state" "$ART" other
    output_format_problems_v _sor "$M" "$TEST_TEMP_DIR/state" "$ART" records; printf '%s%s' "$_sop" "$_sor"; }
_keys() { jq -r 'keys_unsorted | join(" ")' "$F" 2>/dev/null; }

print_test_section "SO1: the engine's writers make the one file"
stage_result_write "$F" pass "it held" '{"n":1}' >/dev/null 2>&1
_id=""; zb_rec_new_v _id "$F" out finding OUCHK "a finding" >/dev/null 2>&1
assert_eq "[SO1] verdict, then records: the record is kept" "OUCHK-1" "$_id"
assert_eq "[SO1] … the verdict's keys come first" "output outcome reason data" "$(_keys | cut -d' ' -f1-4)"
assert_eq "[SO1] … the records part follows" "by next records answers" "$(_keys | cut -d' ' -f5-)"
assert_eq "[SO1] … the engine's check passes it" "" "$(_problems)"
rm -f "$F"
_id=""; zb_rec_new_v _id "$F" out finding OUCHK "a finding" >/dev/null 2>&1
stage_result_write "$F" fail "it did not hold" >/dev/null 2>&1
assert_eq "[SO1] records, then verdict: the record is kept" "1" "$(jq '.records | length' "$F" 2>/dev/null)"
assert_eq "[SO1] … the verdict's keys still come first" "output outcome reason" "$(_keys | cut -d' ' -f1-3)"
assert_eq "[SO1] … the engine's check passes it" "" "$(_problems)"

print_test_section "SO2: records before the verdict are refused"
jq -c '{by, next, records, answers, output, outcome, reason}' "$F" > "$F.x" && mv "$F.x" "$F"
assert_contains "[SO2] named, as stage-output.json@1" "$(_problems)" "$F"$'\t'"stage-output.json@1"

print_test_section "SO3: records with no verdict are refused"
jq -c 'del(.outcome, .reason, .data)' "$F" > "$F.x" && mv "$F.x" "$F"
assert_contains "[SO3] named, as stage-output.json@1" "$(_problems)" "$F"$'\t'"stage-output.json@1"
_sor=""; output_format_problems_v _sor "$M" "$TEST_TEMP_DIR/state" "$ART" records
assert_eq "[SO3] (guard) ...but the check after a try that died looks at its records part alone: it passes" "" "$_sor"

print_test_section "SO6: a verdict alone is judged whole, whoever wrote it"
rm -f "$F"; stage_result_write "$F" pass "nothing to keep" '{"n":1}' > /dev/null
assert_eq "[SO6] (guard) the writer's verdict alone passes" "" "$(_problems)"
printf '{"output":1,"outcome":"pass","reason":"r","data":"x"}\n' > "$F"
assert_contains "[SO6] (guard) its data not an object: named" "$(_problems)" "$F"$'\t'"stage-output.json@1"
printf '{"output":1,"outcome":"pass","reason":"r","x":{"data":{}},"data":[1]}\n' > "$F"
assert_contains "[SO6] (guard) ...when an inner object holds a data object too" "$(_problems)" "$F"$'\t'"stage-output.json@1"
printf '{"outcome":"pass","output":1,"reason":"r","data":{}}\n' > "$F"
assert_eq "[SO6] (guard) keys in another order, sound: passes" "" "$(_problems)"
printf '{"output":1,"outcome":"pass","reason":"r","answers":[],"by":"s","next":{},"records":[]}\n' > "$F"
assert_eq "[SO6] (guard) its records part after the verdict, in any order: passes" "" "$(_problems)"
printf '{"answers":[],"output":1,"outcome":"pass","reason":"r","by":"s","next":{},"records":[]}\n' > "$F"
assert_contains "[SO6] (guard) one records key before the verdict: named" "$(_problems)" "$F"$'\t'"stage-output.json@1"

print_test_section "SO7: an earlier try's verdict is never this try's (ADR-067 §1)"
# Try 1 says pass; try 2 is dispatched and writes a record, then dies before
# its verdict: the file holds no verdict, so the engine reads none.
rm -f "$F"; stage_result_write "$F" pass "try 1 passed" > /dev/null
stage_dispatch_mark "$TEST_TEMP_DIR/state/pipeline-state.json" out
_id=""; zb_rec_new_v _id "$F" out finding OUSTAL "try 2's finding" > /dev/null 2>&1
assert_eq "[SO7] try 2's record is kept, try 1's verdict is not" "OUSTAL-1|none" \
    "$(jq -r '[.records[].id] | join(" ")' "$F" 2>/dev/null)|$(jq -r '.outcome // "none"' "$F" 2>/dev/null)"
stage_result_write "$F" fail "try 2 did not hold" > /dev/null
_id=""; zb_rec_new_v _id "$F" out finding OUMORE "another of try 2" > /dev/null 2>&1
assert_eq "[SO7] (guard) a verdict this try wrote stays when it writes records after it" "fail|2" \
    "$(jq -r '.outcome // "none"' "$F" 2>/dev/null)|$(jq '.records | length' "$F" 2>/dev/null)"
assert_eq "[SO7] (guard) ...and the engine reads it as this try's" "0" "$(stage_result_is_current "$TEST_TEMP_DIR/state" out "$F"; echo $?)"
# SO7b: a stage with no mark yet; only the dispatch below can make its result stale.
_F7="$TEST_TEMP_DIR/out7-output.json"; stage_result_write "$_F7" pass "try 1" > /dev/null
assert_eq "[SO7b] (guard) before its dispatch the result is read" "0" "$(stage_result_is_current "$TEST_TEMP_DIR/state" out7 "$_F7"; echo $?)"
touch -t 202001010000 "$_F7"; stage_dispatch_mark "$TEST_TEMP_DIR/state/pipeline-state.json" out7
assert_eq "[SO7b] a result older than the stage's latest dispatch is read as absent (ADR-054 §4)" "1" \
    "$(stage_result_is_current "$TEST_TEMP_DIR/state" out7 "$_F7"; echo $?)"

print_test_section "SO9: a file that is not the writer's one object is refused"
printf '%s\n' '{"output":1,"outcome":"pass","reason":"try 1 held"}' '{"output":1,"outcome":"fail","reason":"try 2: tests fail"}' > "$F"
assert_eq "[SO9] (setup) the engine's reader is loaded" "yes" "$(declare -F _verdict_read_result >/dev/null && echo yes)"
_verdict_read_result "$TEST_TEMP_DIR/state" "$M" out 0 _v9 >/dev/null 2>&1 || true
assert_eq "[SO9] two verdicts in one file: the engine reads neither" "contract_violation:malformed_json" "${_v9_viol:-}"
printf '%s' '{"output":1,"outcome":"pass","reason":"r","data" : 5}' > "$F"
assert_contains "[SO9] data that is not an object, its key spaced, is named" "$(_problems)" "out-output.json"
_id=""; rm -f "$F"; zb_rec_new_v _id "$F" out finding OUCHK "a finding" >/dev/null 2>&1
stage_result_write "$F" fail "it did not hold" >/dev/null 2>&1
_t="$(<"$F")"; _t2="${_t//\"by\":/\"by\" :}"; _t2="${_t2//\"records\":/\"records\" :}"; printf '%s' "$_t2" > "$F"
assert_eq "[SO9] (setup) the file still holds its finding" "1" "$(jq '.records | length' "$F" 2>/dev/null)"
assert_eq "[SO9] records with a key spelled another way are not a verdict alone" "no" "$(_inputs_verdict_only "$F" && echo yes || echo no)"
_t2="${_t//\"by\":/\"\\u0062y\":}"; _t2="${_t2//\"records\":/\"r\\u0065cords\":}"; printf '%s' "$_t2" > "$F"
assert_eq "[SO9] ...nor a key written with an escape" "no" "$(_inputs_verdict_only "$F" && echo yes || echo no)"
rm -f "$F"

print_test_section "SO10: the records part is found in a file of any size"
_big="$(printf '%*s' 60000 '' | tr ' ' x)"
stage_result_write "$F" fail "r" "{\"log\":\"$_big\",\"by\":\"x\"}" >/dev/null 2>&1
_p=""; zb_output_records_part_v _p "$(<"$F")"
assert_eq "[SO10] a verdict alone, its data holding a by key: no records part" "" "$_p"
zb_rec_new_v _id "$F" out finding OUCHK "a finding" >/dev/null 2>&1
_p=""; zb_output_records_part_v _p "$(<"$F")"
assert_eq "[SO10] ...with records: the part is the records, from the stage's name on" "$(jq -c '{by,next,records,answers}' "$F" | cut -c2-)" "$_p"
rm -f "$F"

print_test_section "SO8: the verdict writer reads no file through a link"
# A link at the output path (to a file a stage may not read): refused, nothing
# written, nothing of the link's target copied.
rm -f "$F"; printf '{"token":"kept-private"}\n' > "$TEST_TEMP_DIR/private.json"
ln -s "$TEST_TEMP_DIR/private.json" "$F"
_e8="$(stage_result_write "$F" pass "ok" 2>&1 >/dev/null)"; _rc8=$?
assert_eq "[SO8] a link at the path is refused, rc 1" "1|yes" "$_rc8|$([[ -L "$F" ]] && echo yes || echo no)"
assert_contains "[SO8] ...saying so" "$_e8" "is a link"
assert_eq "[SO8] ...and its target is untouched" '{"token":"kept-private"}' "$(cat "$TEST_TEMP_DIR/private.json")"
rm -f "$F"

print_test_section "SO4: a stage that splits them into two files is refused"
R="$TEST_TEMP_DIR/root"; mkdir -p "$R/config/stages" "$R/config"
cp -R "$REPO_ROOT/config/records" "$R/config/"
_stage() {   # <records output type> <result output type> — the second is the primary
    cat > "$R/config/stages/out.yaml" <<EOF
id: out
runs: out
id_prefix: OU
records:
  creates: [finding]
  kinds:
    finding:
      description: "what it found"
      words:
        open: "it found it"
        confirmed: "it found it again"
        overturned: "it found it was not so"
        closed: "it no longer finds it"
        fixed: "the change that settles it was made"
        wrong: "it is not so"
        not-mine: "another kind must change"
outputs:
  - id: out_records
    path: "\${artifact_dir}/out-records.json"
    type: $1
  - id: out_result
    path: "\${artifact_dir}/out-output.json"
    type: $2
    primary: true
EOF
}
# The control: the one file, its primary, and another output of no standard type.
_stage notes.txt@1 stage-output.json@1
_o="$(zb_manifest_records_check "$R" 2>&1)"; _rc=$?
assert_eq "[SO4] the one file as its primary passes (${_o:-no problems})" "0" "$_rc"
_stage records.json@2 result.json@2
_o="$(zb_manifest_records_check "$R" 2>&1)"; _rc=$?
assert_eq "[SO4] a records file beside a result is refused" "1" "$_rc"
assert_contains "[SO4] … naming the stage and what is wrong" "$_o" "out.yaml: creates records but its primary output is not of type stage-output.json@1"
for _old in records.json@2 result.json@2; do
    _stage "$_old" stage-output.json@1
    _o="$(zb_manifest_records_check "$R" 2>&1)"; _rc=$?
    assert_eq "[SO4] a $_old output beside the one file is refused" "1|yes" \
        "$_rc|$(grep -qF "is of type $_old: a stage's verdict and records are its one output file" <<< "$_o" && echo yes || echo no)"
done

print_test_section "SO5: the standard types"
_types="$(jq -r '.types | keys[]' "$REPO_ROOT/config/output-types.json")"
assert_contains "[SO5] stage-output.json@1 is a standard type" "$_types" "stage-output.json@1"
assert_eq "[SO5] records.json@2 and result.json@2 are not" "0" "$(grep -cE '^(records|result)\.json@2$' <<< "$_types" || true)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
