#!/usr/bin/env bash
# tests/unit/record-id-form-test.sh — a record's id is its kind's two-letter
# prefix, a code of 3 or 4 capital letters or digits that describes the item,
# a dash and a number (#2676, ADR-077 §4).
#
# Why: the ids intake and design write (scripts/lib/item-ids.sh, RQFSTG-1)
# never move when a list changes, and a reader can tell what an item is about
# from its code. #2675's store minted REQ-12 instead. Decided with the user for
# #2676: every kind's ids take the intake/design form; the model names the
# prefix and code, the store gives the number, one past that code's highest,
# never reused. The kind is the prefix, so a new item needs no keyword.
#
# I1 [change] a new record is made from a prefix and a code (`RQFSTG`); the
#             store gives the number, and the kind comes from the prefix
# I2 [change] each code counts on its own; a removed number is never given
#             again; a store whose counter is missing or behind numbers past
#             the code's highest
# I3 [change] a code not of the form (no code, too short or long, a digit
#             first, lower case, a number given) or of no kind's prefix is
#             refused, saying so
# I4 [change] a limit is a requirement with the LM prefix: its limit field is
#             true
# I5 [change] restore moves each code's counter past the ids the broken file
#             shows for that code, and no other
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-store.sh
source "$REPO_ROOT/scripts/lib/record-store.sh"

print_test_header "a record's id: prefix, code, number (#2676, ADR-077 §4)"
setup_test_env "record-id-form"

T="$(cd "$TEST_TEMP_DIR" && pwd)"
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
S="$T/records.json"; _id=""; _a=""; _b=""; _c=""

# ── I1 ───────────────────────────────────────────────────────────────────────
zb_rec_new_v _id "$S" RQFSTG intake "the run starts from --from-stage"; _rc=$?
assert_eq "[I1] a record made from a prefix and a code gets the code's first number" "0|RQFSTG-1" "$_rc|$_id"
assert_eq "[I1] its kind comes from the prefix" "requirement" "$(zb_rec_get "$S" RQFSTG-1 | jq -r .kind)"
zb_rec_new_v _id "$S" FNLOCK review_lenses "the lock is not released on error"
assert_eq "[I1] so does a finding's" "FNLOCK-1|finding" "$_id|$(zb_rec_get "$S" FNLOCK-1 | jq -r .kind)"
_out="$(zb_rec_apply "$S" '[{"op":"new","code":"DSFSTG","by":"design","text":"read the stage from the flag"}]')"
assert_eq "[I1] a batch makes one from a code too" "DSFSTG-1|design-part" "$_out|$(zb_rec_get "$S" DSFSTG-1 | jq -r .kind)"

# ── I2 ───────────────────────────────────────────────────────────────────────
zb_rec_new_v _a "$S" RQLOCK intake "the lock is released"
zb_rec_new_v _b "$S" RQFSTG intake "a second about --from-stage"
assert_eq "[I2] each code counts on its own" "RQLOCK-1|RQFSTG-2" "$_a|$_b"
zb_rec_move "$S" RQFSTG-2 removed intake
zb_rec_new_v _c "$S" RQFSTG intake "a third"
assert_eq "[I2] a removed number is never given again" "RQFSTG-3" "$_c"
jq -c 'del(.next.RQFSTG)' "$S" > "$T/nonext.json"
zb_rec_new_v _id "$T/nonext.json" RQFSTG intake "with no counter"
assert_eq "[I2] a store whose counter is missing numbers past the code's highest" "RQFSTG-4" "$_id"
jq -c '.next.RQFSTG = 1' "$S" > "$T/behind.json"
zb_rec_new_v _id "$T/behind.json" RQFSTG intake "with a counter behind"
assert_eq "[I2] …and one whose counter is behind" "RQFSTG-4" "$_id"

# ── I3 ───────────────────────────────────────────────────────────────────────
_before="$(cat "$S")"
for _bad in RQ RQAB RQABCDE RQ1ABC rqitem RQITEM-3 'RQ IT'; do
    zb_rec_new_v _id "$S" "$_bad" intake "x" 2> "$T/i3.err"; _rc=$?
    assert_eq "[I3] '$_bad' is not a code: refused" "1|" "$_rc|$_id"
    assert_contains "[I3] …saying what a code is" "$(cat "$T/i3.err")" "a code is the two-letter prefix of a kind and 3 or 4 capital letters or digits"
done
zb_rec_new_v _id "$S" ZZITEM intake "x" 2> "$T/i3b.err"; _rc=$?
assert_eq "[I3] a code of no kind's prefix is refused" "1" "$_rc"
assert_contains "[I3] saying so" "$(cat "$T/i3b.err")" "no kind has the prefix ZZ"
assert_eq "[I3] the refused writes left the store as it was" "$_before" "$(cat "$S")"

# ── I4 ───────────────────────────────────────────────────────────────────────
zb_rec_new_v _id "$S" LMTIME intake "do not run past 345 minutes"
assert_eq "[I4] a limit is a requirement with the LM prefix, its limit field true" "LMTIME-1|requirement|true" \
    "$_id|$(zb_rec_get "$S" LMTIME-1 | jq -r '"\(.kind)|\(.fields.limit)"')"
zb_rec_new_v _id "$S" RQTIME intake "the run stops at 345 minutes"
assert_eq "[I4] an RQ requirement is not a limit" "false" "$(zb_rec_get "$S" RQTIME-1 | jq -r '.fields.limit // false')"

# ── I5 ───────────────────────────────────────────────────────────────────────
_R="$T/restore.json"; zb_rec_new_v _id "$_R" FNLOCK test "one"; zb_rec_new_v _id "$_R" FNCODE test "two"
_s="$(cat "$_R")"; _s="${_s//\"FNLOCK-1\"/\"FNLOCK-7\"}"; printf '%s' "${_s:0:${#_s}-5}" > "$_R"
zb_rec_restore "$_R"
zb_rec_new_v _a "$_R" FNLOCK test "after"; zb_rec_new_v _b "$_R" FNCODE test "after"
assert_eq "[I5] restore moves a code's counter past the ids the broken file shows for it, and no other" "FNLOCK-8|FNCODE-2" "$_a|$_b"

print_test_results
