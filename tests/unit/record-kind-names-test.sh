#!/usr/bin/env bash
# Unit tests: the record library reads a finding's kind and states from the
# kind files, never from names in its code (audit F27, A2; ADR-077).
#
# The kind files here are a copy with the finding kind named flag and its
# states raised, standing, void and shut (shut the one a move takes back to
# raised): every reading below must follow them.
#
# K1 [change] the shared readings (ZB_REC_JQ): a live finding is one in a
#             state its kind does not close; the same claim skips a closed one
#             that never moves back (void), and one that does (shut): raised
#             again, either is a new finding (D-3: a closed one is never reopened)
# K2 [change] a check's findings this try (zb_stage_findings_set) are made of
#             the finding kind; one not found again is moved to the closed
#             state that moves back; found again, a new finding (D-3)
# K3 [change] a validator's take (zb_stage_validator_close) closes a live one
#             it did not raise again, in the closed state that moves back
# K4 [change] a stage owes an answer to a live finding whose fix is a kind it
#             creates (the one router, zb_stage_message_v; audit B)
# K5 [change] the questions a lens keeps (zb_unclear_from_records_v): a live
#             one is open, one closed this try is dropped
# K7 [change] the definitions' folder is kept whole (absolute), as the writer keeps it
# K8 [change] (audit A2, the CI review on #2727) a lens's outcome counts a live
#    finding of the renamed kind
# K9 [change] issue-acceptance closes a finding of the renamed kind no longer
#    raised, to the closed state the definitions name
# K10 [change] (lenses on the follow-up) design's question judged against other
#    words goes back to the first state the definitions name
# K11 [change] test-author's open before-run findings are read by the first state
# K6 [change] the readings take the kinds' definitions from jq's inputs, as
#             the engine's writer does (ZB_REC_RULES_ARGS): a jq not given
#             them stops, saying so, never reads a finding as live or not
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "a finding's kind and states come from the kind files (audit F27)"
setup_test_env "record-kind-names"
export ZBUILD_RUN_ID="names" ZBUILD_STAGE_TRY=1

RL="$TEST_TEMP_DIR/rules"; mkdir -p "$RL"
zb_test_record_rules "$TEST_TEMP_DIR/rules-tree"
for _f in "$TEST_TEMP_DIR/rules-tree"/*.json; do
    [[ "${_f##*/}" == finding.json ]] || cp "$_f" "$RL/"
done
jq '
  def nm: {"open": "raised", "confirmed": "standing", "overturned": "void", "closed": "shut"}[.] // .;
  .initial |= nm | .states |= map(nm) | .closed |= map(nm)
  | .moves |= map(.from |= map(nm) | .to |= nm)' "$REPO_ROOT/config/records/finding.json" > "$RL/flag.json"
export ZBUILD_RECORD_RULES="$RL"
# The stages, each creating the renamed kind (their manifests, as the writer reads them).
PG="$TEST_TEMP_DIR/plugins"
_mf() {   # <kind dir> <id> <prefix> <creates> <type> <fields>
    mkdir -p "$PG/$1/$2"
    printf 'id: %s\nid_prefix: %s\nrecords:\n  creates: [%s]\n  types:\n    flag:\n      %s:\n        description: "x"\n        raise_when: "x"\n        fields: [%s]\n' \
        "$2" "$3" "$4" "$5" "$6" > "$PG/$1/$2/manifest.yaml"
        zb_test_stage_of "$PG/$1/$2/manifest.yaml"
}
_mf agent build BU "flag, change" own-check "about, fix, check, quote?"
_mf tool test TE "flag" failing-check "about, fix"
_mf agent review-lens RL "flag" question "quote"
export ZBUILD_PLUGINS_ROOT="$PG"
# shellcheck source=../../scripts/lib/stage-record-answers.sh
source "$REPO_ROOT/scripts/lib/stage-record-answers.sh"
# shellcheck source=../../scripts/lib/unclear.sh
source "$REPO_ROOT/scripts/lib/unclear.sh"

BU="$TEST_TEMP_DIR/build-output.json"
_c="" _f=""
zb_rec_new_v _c "$BU" build change BUSTEP "adds the flag" '{"step":"DSSTEP-1"}'
zb_rec_new_v _f "$BU" build flag BUCHCK "the flag is never read" \
    '{"type":"own-check","check":"change-check","quote":"src/flag.sh | read_flag() {","about":"'"$_c"'","fix":"change"}'
assert_eq "[setup] a finding of the renamed kind is made, raised" "BUCHCK-1|flag|raised" \
    "$_f|$(jq -r '.records[1] | "\(.kind)|\(.state)"' "$BU")"

# ── K1 ───────────────────────────────────────────────────────────────────────
_j() { jq "${ZB_REC_RULES_ARGS[@]}" -c "$ZB_REC_JQ"'.records as $have | .records[1] as $r | '"$1" "$BU"; }
assert_eq "[K1] a raised finding is live" "true" "$(_j '$r | rec_live')"
zb_rec_move "$BU" build "$_f" standing
assert_eq "[K1] ...and a standing one" "true" "$(_j '$r | rec_live')"
zb_rec_move "$BU" build "$_f" shut
assert_eq "[K1] a shut one is not" "false" "$(_j '$r | rec_live')"
assert_eq "[K1] raised again, a shut one is a new finding" "\"new\"" \
    "$(_j '{op: "new", kind: "flag", fields: $r.fields} | rec_raise($have) | .op')"
zb_rec_move "$BU" build "$_f" raised; zb_rec_move "$BU" build "$_f" void
assert_eq "[K1] a void one is never the same claim" "null" "$(_j '$r | f_same($have)')"

# ── K2 ───────────────────────────────────────────────────────────────────────
B2="$TEST_TEMP_DIR/b2-output.json"; _c2=""
zb_rec_new_v _c2 "$B2" build change BUSTEP "adds the flag" '{"step":"DSSTEP-1"}'
_items="$_c2"$'\037'"src/x.sh | x=1"
zb_stage_findings_set "$B2" build BUSCRP change-check change "$_items"
assert_eq "[K2] a check's finding is made of the finding kind, raised" "flag|raised" \
    "$(jq -r '[.records[] | select(.fields.check == "change-check")][0] | "\(.kind)|\(.state)"' "$B2")"
zb_stage_findings_set "$B2" build BUSCRP change-check change ""
assert_eq "[K2] not found again: shut" "shut" "$(jq -r '[.records[] | select(.fields.check == "change-check")][0].state' "$B2")"
zb_stage_findings_set "$B2" build BUSCRP change-check change "$_items"
assert_eq "[K2] found again: a new finding, raised; the shut one as it was" "2|shut|raised" \
    "$(jq -r '[.records[] | select(.fields.check == "change-check")] | "\(length)|\(.[0].state)|\(.[1].state)"' "$B2")"

# ── K3 ───────────────────────────────────────────────────────────────────────
zb_rec_move "$B2" build BUSCRP-2 standing
zb_stage_validator_close "$B2" build "change-" '[]'
assert_eq "[K3] a standing finding the take did not raise again is shut" "shut" \
    "$(jq -r '[.records[] | select(.fields.check == "change-check")][1].state' "$B2")"

# ── K4 ───────────────────────────────────────────────────────────────────────
A4="$TEST_TEMP_DIR/a4"; mkdir -p "$A4"; _g=""
zb_rec_new_v _g "$A4/test-output.json" test flag TEFAIL "a-test fails" '{"type":"failing-check","about":"BUSTEP-1","fix":"change"}'
_m4=""
zb_stage_message_v _m4 build build "" "change:build flag:test @BU:build @TE:test" "" "" "$A4/build-output.json" "$A4/test-output.json"
assert_eq "[K4] build owes the raised finding whose fix is change" "$_g" "$(jq -r '.owes | join(" ")' <<< "$_m4")"

# ── K5 ───────────────────────────────────────────────────────────────────────
L5="$TEST_TEMP_DIR/lens-output.json"; _q1="" _q2=""
zb_rec_new_v _q1 "$L5" review-lens flag RLONEQ "first reading; ASSUMED: a" '{"type":"question","quote":"Guard the line"}'
zb_rec_new_v _q2 "$L5" review-lens flag RLTWOQ "second reading; ASSUMED: b" '{"type":"question","quote":"The host"}'
zb_rec_move "$L5" review-lens "$_q1" standing
zb_rec_move "$L5" review-lens "$_q2" shut '{"text": "answered: the issue says"}'
_u="" _d=""; zb_unclear_from_records_v _u _d "$L5"
assert_eq "[K5] a standing question is open; a shut one is dropped this try" "$_q1|$_q2" \
    "$(jq -r '.[0] | split(" ")[1]' <<< "$_u")|$(jq -r '.[0].id' <<< "$_d")"

# ── K7 ───────────────────────────────────────────────────────────────────────
_k7="$(cd "$REPO_ROOT" && bash -c 'unset ZBUILD_RECORD_RULES; source scripts/lib/record-jq.sh; cd /; jq "${ZB_REC_RULES_ARGS[@]}" -n "$ZB_REC_JQ"'"'"'{kind: "finding", state: "open"} | rec_live'"'"'' 2>&1)"
assert_eq "[K7] loaded by a relative path, the definitions are still found from another folder" "true" "$_k7"

# ── K6 ───────────────────────────────────────────────────────────────────────
_k6="$(jq -c "$ZB_REC_JQ"'.records[1] | rec_live' "$BU" 2>&1)"; _rc=$?
assert_eq "[K6] a jq not given the kinds' definitions stops, saying so" "5|yes" \
    "$_rc|$([[ "$_k6" == *"the kinds' definitions were not given"* ]] && echo yes || echo "no: $_k6")"

# ── K8 ───────────────────────────────────────────────────────────────────────
_mf agent lensk8 LK "flag" finding "severity?, introduced?"
K8F="$TEST_TEMP_DIR/k8/lens-output.json"; mkdir -p "${K8F%/*}"
zb_rec_new_v _f "$K8F" lensk8 flag LKBUG "the flag is never read" '{"type":"finding","severity":"high","introduced":true}'
# shellcheck source=../../plugins/agent/review-lens/lib/records.sh
source "$REPO_ROOT/plugins/agent/review-lens/lib/records.sh" 2>/dev/null
_k8="$(jq "${ZB_REC_RULES_ARGS[@]}" -r --arg now "names.1" "$ZB_REC_JQ$_RL_OUTCOME_JQ"'rl_outcome(" high "; $now)' "$K8F" 2>&1)"
assert_eq "[K8 setup] the finding is written, raised" "flag|raised" "$(jq -r '.records[0] | "\(.kind)|\(.state)"' "$K8F" 2>&1)"
assert_eq "[K8] a live finding of the renamed kind fails the lens" "fail" "${_k8%%$'\x1f'*}"

# ── K9 ───────────────────────────────────────────────────────────────────────
_mf agent issue-acceptance IA "flag" unasked "quote"
IA="$TEST_TEMP_DIR/k9/issue-acceptance-output.json"; mkdir -p "${IA%/*}"
zb_rec_new_v _f "$IA" issue-acceptance flag IAXTRA "an unasked flag" '{"type":"unasked","quote":"src/flag.sh | x"}'
# shellcheck source=../../plugins/agent/issue-acceptance/lib/records.sh
source "$REPO_ROOT/plugins/agent/issue-acceptance/lib/records.sh" 2>/dev/null
assert_eq "[K9 setup] the finding is written, raised" "flag|raised" "$(jq -r '.records[0] | "\(.kind)|\(.state)"' "$IA" 2>&1)"
# shellcheck source=../../plugins/agent/intake/lib/reader.sh
source "$REPO_ROOT/plugins/agent/intake/lib/reader.sh"   # intake's reader, as the stage loads it
_ia_records_close "$IA" "" >/dev/null 2>&1
assert_eq "[K9] a finding of the renamed kind not raised again is closed, to its closed state" "shut" "$(jq -r '.records[0].state' "$IA")"

# ── K10 ──────────────────────────────────────────────────────────────────────
_mf agent design DS "flag" question "quote, issue?"
DQ="$TEST_TEMP_DIR/k10/design-output.json"; mkdir -p "${DQ%/*}"
zb_rec_new_v _f "$DQ" design flag DSASKQ "a or b; ASSUMED: a" '{"type":"question","quote":"x","issue":"HYTEXT-1"}'
zb_rec_move "$DQ" design "$_f" standing
# shellcheck source=../../plugins/agent/design/lib/validate.sh
source "$REPO_ROOT/plugins/agent/design/lib/validate.sh" 2>/dev/null
_dval_questions_rejudge "$DQ" "HYTEXT-2" >/dev/null 2>&1
assert_eq "[K10] a standing question judged against other words goes back to raised, its texts the new ones" "raised|HYTEXT-2" \
    "$(jq -r '.records[0] | "\(.state)|\(.fields.issue)"' "$DQ" 2>&1)"

# ── K11 ──────────────────────────────────────────────────────────────────────
_mf agent test-author TA "flag" own-check "check, files?, about?, fix?"
TF="$TEST_TEMP_DIR/k11/test-author-output.json"; mkdir -p "${TF%/*}"
zb_rec_new_v _f "$TF" test-author flag TABFOR "the test did not run" '{"type":"own-check","check":"before-run","files":["tests/a-test.sh"]}'
# shellcheck source=../../plugins/agent/test-author/lib/records.sh
source "$REPO_ROOT/plugins/agent/test-author/lib/records.sh" 2>/dev/null
_k11=""; _ta_records_open_files_v _k11 "${TF%/*}"
assert_eq "[K11] a raised before-run finding's file is read" "tests/a-test.sh" "${_k11%$'\n'}"

cleanup_test_env
print_test_results
