#!/usr/bin/env bash
# Unit tests: one same-claim key for every stage (audit A2: F20/D10, F19).
#
# C1 [change] a finding raised again is the record that makes the same claim:
#             its type, the record it is about, the kind that must change and
#             its quoted line; its words are never compared, nor the spaces
#             in the quote
# C2 [change] another type, another kind, another record it is about or
#             another quoted line is another claim
# C3 [change] a finding the check overturned is never the same claim: raised
#             again, it is a new record (F19); a closed one is the same
# C4 [change] a check's findings this try (zb_stage_findings_set): one raised
#             after it was overturned is a new record and the overturned one
#             stays as it is; one raised after it was closed is reopened under
#             its id. What a mechanical check found is its quoted line: its
#             words are what it saw. One thing found about two records is two
#             findings, one each (audit A2, 2026-12-11): found about a third
#             as well, a third is raised and the two stay as they were
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/stage-record-answers.sh
source "$REPO_ROOT/scripts/lib/stage-record-answers.sh"

print_test_header "one same-claim key for every stage (audit A2)"
setup_test_env "record-same-claim"
export ZBUILD_RUN_ID="claim" ZBUILD_STAGE_TRY=1

BU="$TEST_TEMP_DIR/build-records.json"
_c="" _o="" _x=""
zb_rec_new_v _c "$BU" build change BUSTEP "adds the flag" '{"step":"DSSTEP-1"}'
zb_rec_new_v _x "$BU" build change BUSTEP "reads the flag" '{"step":"DSSTEP-2"}'
zb_rec_new_v _o "$BU" build finding BUCHCK "the flag is never read" \
    '{"type":"own-check","check":"build-check","quote":"src/flag.sh | read_flag() {","about":"'"$_c"'","fix":"change"}'
assert_eq "[setup] build's finding is made, with its quote" "BUCHCK-1" "$_o"

# _same <new op JSON> — the id of the record of build's file the op makes the same claim as
_same() { jq -r --argjson o "$1" "$ZB_REC_JQ"'. as $d | $o | f_same($d.records) | .id // "none"' "$BU"; }
_op() {   # <type> <fix> <about> <quote> [text]
    printf '{"op":"new","kind":"finding","text":"%s","fields":{"type":"%s","check":"build-check","quote":"%s","fix":"%s","about":"%s"}}' \
        "${5:-other words}" "$1" "$4" "$2" "$3"
}

# ── C1 ───────────────────────────────────────────────────────────────────────
print_test_section "C1: the same claim"
assert_eq "[C1] the same type, about, fix and quote in other words: that record" "$_o" \
    "$(_same "$(_op own-check change "$_c" 'src/flag.sh | read_flag() {' 'it reads nothing')")"
assert_eq "[C1] ...the quote spaced otherwise: that record" "$_o" \
    "$(_same "$(_op own-check change "$_c" '  src/flag.sh |  read_flag()   { ')")"

# ── C2 ───────────────────────────────────────────────────────────────────────
print_test_section "C2: another claim"
assert_eq "[C2] another quoted line: no record" "none" "$(_same "$(_op own-check change "$_c" 'src/flag.sh | flag=1')")"
assert_eq "[C2] another type: no record" "none" "$(_same "$(_op unasked change "$_c" 'src/flag.sh | read_flag() {')")"
assert_eq "[C2] another kind: no record" "none" "$(_same "$(_op own-check test "$_c" 'src/flag.sh | read_flag() {')")"
assert_eq "[C2] about another record: no record" "none" "$(_same "$(_op own-check change "$_x" 'src/flag.sh | read_flag() {')")"

# ── C3 ───────────────────────────────────────────────────────────────────────
print_test_section "C3: an overturned one is never the same"
_mv() { zb_rec_apply "$BU" build '[{"op":"move","id":"'"$1"'","at":"'"$2"'","to":"'"$3"'"}]' > /dev/null; }
_same_o() { _same "$(_op own-check change "$_c" 'src/flag.sh | read_flag() {')"; }
_mv "$_o" open closed
assert_eq "[C3] a closed one is the same claim" "$_o" "$(_same_o)"
_mv "$_o" closed open; _mv "$_o" open overturned
assert_eq "[C3] an overturned one is not: raised again, it is a new record" "none" "$(_same_o)"

# ── C4 ───────────────────────────────────────────────────────────────────────
print_test_section "C4: a check's findings this try"
B4="$TEST_TEMP_DIR/b4.json"
_set() { zb_stage_findings_set "$B4" build BUCHCK build-check change "$1"; }
_f4() { jq -r "$1" "$B4"; }
_set "$_c"$'\x1f'"the flag is never read"
_id4="$(_f4 '.records[] | select(.kind == "finding") | .id')"
_set "$_c"$'\x1f'"the flag is never read"
assert_eq "[C4] raised again the same: one record, nothing changed" "1|1" \
    "$(_f4 '[.records[] | select(.kind == "finding")] | length')|$(_f4 '.records[] | select(.id == "'"$_id4"'") | .history | length')"
zb_rec_apply "$B4" build '[{"op":"move","id":"'"$_id4"'","at":"open","to":"closed"}]' > /dev/null
_set "$_c"$'\x1f'"the flag is never read"
assert_eq "[C4] raised after it was closed: reopened under its id" "1|open" \
    "$(_f4 '[.records[] | select(.kind == "finding")] | length')|$(_f4 '.records[] | select(.id == "'"$_id4"'") | .state')"
zb_rec_apply "$B4" build '[{"op":"move","id":"'"$_id4"'","at":"open","to":"overturned"}]' > /dev/null
_set "$_c"$'\x1f'"the flag is never read"; _rc4=$?
assert_eq "[C4] raised after it was overturned: written, a new record; the overturned one as it was" "0|2|overturned|open" \
    "$_rc4|$(_f4 '[.records[] | select(.kind == "finding")] | length')|$(_f4 '.records[] | select(.id == "'"$_id4"'") | .state')|$(_f4 '[.records[] | select(.kind == "finding" and .id != "'"$_id4"'")][0].state')"

B5="$TEST_TEMP_DIR/b5.json"
_set5() { zb_stage_findings_set "$B5" build BUCHCK build-check change "$1"; }
_ab5() { jq -r '[.records[] | select(.kind == "finding" and .state == "open") | "\(.id)=\(.fields.about)"] | sort | join(" ")' "$B5"; }
_set5 "$_c $_x"$'\x1f'"the flag is never read"
_two="$(_ab5)"
assert_eq "[C4] one thing found about two records: two findings, one about each" "2|$_c $_x" \
    "$(jq '[.records[] | select(.kind == "finding")] | length' "$B5")|$(jq -r '[.records[] | select(.kind == "finding") | .fields.about] | sort | join(" ")' "$B5")"
_c3=""; zb_rec_new_v _c3 "$BU" build change BUSTEP "writes the flag" '{"step":"DSSTEP-3"}'
_set5 "$_c $_x $_c3"$'\x1f'"the flag is never read"
assert_eq "[C4] ...found about a third as well: a third is raised, the two as they were" "3|yes" \
    "$(jq '[.records[] | select(.kind == "finding" and .state == "open")] | length' "$B5")|$([[ " $(_ab5) " == *" ${_two%% *} "* && " $(_ab5) " == *" ${_two##* } "* ]] && echo yes || echo "no: $(_ab5)")"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
