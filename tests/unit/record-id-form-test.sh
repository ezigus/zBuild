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
#             shows for that code, and no other, a code with digits too
# I6 [change] a requirement's limit field follows its prefix (LM a limit, RQ
#             not): a value that disagrees is refused, and so is setting it
#             later; zb_rec_check passes an LM record and names a mismatch
# I7 [change] zb_rec_check fails an id whose code is not of the form
# I8 [change] no stage declares a record kind's prefix as its own, unless it
#             is the one stage that creates that kind (intake RQ and LM,
#             design DS): npm run lint (lint-records-rules.sh) refuses it,
#             however the rules file is laid out (ADR-001 amended)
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
for _bad in RQ RQAB RQABCDE RQ1ABC rqitem RQITEM-3 'RQ IT' $'RQITEM\n'; do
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
assert_eq "[I4] an RQ requirement is not a limit: its limit field is false" "false" "$(zb_rec_get "$S" RQTIME-1 | jq -r '.fields.limit')"

# ── I5 ───────────────────────────────────────────────────────────────────────
_R="$T/restore.json"; zb_rec_new_v _id "$_R" FNLOCK test "one"; zb_rec_new_v _id "$_R" FNCODE test "two"
_s="$(cat "$_R")"; _s="${_s//\"FNLOCK-1\"/\"FNLOCK-7\"}"; printf '%s' "${_s:0:${#_s}-5}" > "$_R"
zb_rec_restore "$_R"
zb_rec_new_v _a "$_R" FNLOCK test "after"; zb_rec_new_v _b "$_R" FNCODE test "after"
assert_eq "[I5] restore moves a code's counter past the ids the broken file shows for it, and no other" "FNLOCK-8|FNCODE-2" "$_a|$_b"
_R2="$T/restore2.json"; zb_rec_new_v _id "$_R2" FNA12 test "one"
_s="$(cat "$_R2")"; _s="${_s//\"FNA12-1\"/\"FNA12-7\"}"; printf '%s' "${_s:0:${#_s}-5}" > "$_R2"
zb_rec_restore "$_R2"; zb_rec_new_v _a "$_R2" FNA12 test "after"
assert_eq "[I5] …a code with digits too" "FNA12-8" "$_a"

# ── I6 ───────────────────────────────────────────────────────────────────────
_L="$T/limits.json"; zb_rec_new_v _id "$_L" LMTIME intake "do not run past 345 minutes"
zb_rec_new_v _id "$_L" LMSIZE intake "x" '{"limit":false}' 2> "$T/i6a.err"; _rc=$?
assert_eq "[I6] an LM requirement said not to be a limit is refused" "1" "$_rc"
assert_contains "[I6] saying the field follows the prefix" "$(cat "$T/i6a.err")" "limit follows the prefix"
zb_rec_new_v _id "$_L" RQSIZE intake "x" '{"limit":true}' 2> /dev/null; _rc=$?
assert_eq "[I6] an RQ requirement said to be a limit is refused" "1" "$_rc"
zb_rec_new_v _id "$_L" LMSTOP intake "a limit said to be one" '{"limit":true}'; _rc=$?
assert_eq "[I6] a value that agrees with the prefix is taken" "0|LMSTOP-1" "$_rc|$_id"
zb_rec_field "$_L" LMTIME-1 limit false intake 2> "$T/i6b.err"; _rc=$?
assert_eq "[I6] setting the limit field later is refused" "1|true" "$_rc|$(zb_rec_get "$_L" LMTIME-1 | jq -r .fields.limit)"
assert_contains "[I6] saying so" "$(cat "$T/i6b.err")" "limit follows the prefix"
zb_rec_new_v _id "$_L" RQSIZE intake "x"
for _lr in "LMTIME-1 false" "RQSIZE-1 true"; do
    zb_rec_field "$_L" ${_lr% *} limit "${_lr#* }" engine 2> /dev/null; _rc=$?
    assert_eq "[I6] not even the engine sets the limit field later (${_lr% *})" "1" "$_rc"
done
zb_rec_check "$_L" > /dev/null 2>&1; _rc=$?
assert_eq "[I6] zb_rec_check passes a store holding an LM record" "0" "$_rc"
jq -c '.records[0].fields.limit = false' "$_L" > "$T/limits-bad.json"
zb_rec_check "$T/limits-bad.json" > "$T/i6c.out" 2>&1
assert_contains "[I6] zb_rec_check names a limit field that disagrees with the prefix" "$(cat "$T/i6c.out")" "LMTIME-1: limit follows the prefix"

# ── I7 ───────────────────────────────────────────────────────────────────────
for _bid in RQ-1 RQITEMLONGER-1 RQ1TEM-1 RQABCDE-1 RQITEM-1x RQITEM-1-2; do
    jq -c --arg i "$_bid" '.records[0].id = $i | .next = {"RQ": 5, "RQITEMLONGER": 5, "RQ1TEM": 5, "RQABCDE": 5, "RQITEM": 5}' "$_L" > "$T/i7.json"
    zb_rec_check "$T/i7.json" > "$T/i7.out" 2>&1; _rc=$?
    assert_eq "[I7] zb_rec_check fails an id whose code is not of the form ($_bid)" "1" "$_rc"
    assert_contains "[I7] …naming it" "$(cat "$T/i7.out")" "$_bid: not a requirement id"
done

# ── I8 ───────────────────────────────────────────────────────────────────────
_i8() {   # <case> <rules file> <kind>/<stage>=<prefix lines>… — the rules lint over a tree of its own
    local _c="$1" _rf="$2" _root="$T/tree-$1"; shift 2
    mkdir -p "$_root/config" "$_root/plugins"; cp "$_rf" "$_root/config/records.json"
    for _sp in "$@"; do
        _s="${_sp%%=*}"; mkdir -p "$_root/plugins/$_s"
        printf 'id: %s\nkind: %s\n%s\n' "${_s#*/}" "${_s%%/*}" "${_sp#*=}" > "$_root/plugins/$_s/manifest.yaml"
    done
    bash "$REPO_ROOT/scripts/lib/lint-records-rules.sh" "$_root" 2>&1; echo "rc=$?"
}
_RULES="$REPO_ROOT/config/records.json"
_o="$(_i8 a "$_RULES" agent/intake=$'id_prefix: RQ\nlimit_id_prefix: LM' agent/design='id_prefix: DS' agent/build='id_prefix: BU')"
assert_contains "[I8] intake may declare RQ and LM, design DS: their kinds are theirs alone" "$_o" "rc=0"
_o="$(_i8 b "$_RULES" agent/intake=$'id_prefix: RQ\nlimit_id_prefix: LM' tool/alpha='id_prefix: FN')"
assert_contains "[I8] a stage declaring a record kind's prefix is refused" "$_o" "rc=1"
assert_contains "[I8] …naming it" "$_o" "FN is the prefix of the record kind finding"
assert_contains "[I8] a kind the engine or any stage creates is declared by no stage" "$_o" "no stage may declare it"
_o="$(_i8 c "$_RULES" agent/beta='id_prefix: RQ')"
assert_contains "[I8] so is one declaring the prefix of a kind another stage creates" "$_o" "rc=1"
assert_contains "[I8] …naming the stage that may, and what to do" "$_o" "only intake may declare it; choose two capital letters no record kind uses"
_o="$(_i8 d "$_RULES" agent/beta=$'id_prefix: BE\nlimit_id_prefix: FN')"
assert_contains "[I8] a kind prefix on a limit_id_prefix line is refused too" "$_o" "FN is the prefix of the record kind finding"
_o="$(_i8 d2 "$_RULES" agent/beta='id_prefix: LM')"
assert_contains "[I8] a kind's second prefix (LM) is the kind's too" "$_o" "LM is the prefix of the record kind requirement; only intake may declare it"
_o="$(_i8 d6 "$_RULES" agent/beta='id_prefix: IS')"
assert_contains "[I8] the engine's kind is declared by no stage" "$_o" "IS is the prefix of the record kind issue-text; no stage may declare it"
_o="$(_i8 d7 "$_RULES" agent/test-author='id_prefix: TS')"
assert_contains "[I8] a kind's one creator may declare its prefix (test-author TS)" "$_o" "rc=0"
_o="$(_i8 d8 "$_RULES" agent/beta=$'id_prefix: "QQ"\nid_prefix: QR')"
assert_contains "[I8] a manifest declaring id_prefix twice is refused" "$_o" "declares id_prefix more than once"
assert_contains "[I8] …and fails the lint, though neither value is a kind's" "$_o" "rc=1"
_t11="$T/tree-d11"; mkdir -p "$_t11/config" "$_t11/plugins/agent/test-author" "$_t11/plugins/agent/foo"
cp "$_RULES" "$_t11/config/records.json"
printf 'id: test-author\nkind: agent\nid_prefix: TA\n' > "$_t11/plugins/agent/test-author/manifest.yaml"
printf 'id: test-author\nkind: agent\nid_prefix: TS\n' > "$_t11/plugins/agent/foo/manifest.yaml"
_o="$(bash "$REPO_ROOT/scripts/lib/lint-records-rules.sh" "$_t11" 2>&1; echo "rc=$?")"
assert_contains "[I8] two manifests with one id are refused: no stage borrows a creator's id" "$_o" "declare the id test-author"
assert_contains "[I8] …and fail the lint" "$_o" "rc=1"
_t12="$T/tree-d12"; mkdir -p "$_t12/config" "$_t12/plugins/persona/a" "$_t12/plugins/persona/b"
cp "$_RULES" "$_t12/config/records.json"
printf 'id: alpha\nkind: persona\n' > "$_t12/plugins/persona/a/manifest.yaml"; printf 'id: alpha\nkind: persona\n' > "$_t12/plugins/persona/b/manifest.yaml"
_o="$(bash "$REPO_ROOT/scripts/lib/lint-records-rules.sh" "$_t12" 2>&1; echo "rc=$?")"
assert_contains "[I8] two manifests sharing an id that creates no kind are another rule's to judge, not this lint's" "$_o" "rc=0"
_o="$(_i8 d10 "$_RULES" agent/beta='id_prefix: FN,')"
assert_contains "[I8] a prefix that is not two capital letters is refused, as the engine refuses it" "$_o" "is not two capital letters"
_o="$(_i8 d9 "$_RULES" agent/beta=$'id_prefix: QR\nlimit_id_prefix: CH extra')"
assert_contains "[I8] a prefix is its first word, as the engine reads it" "$_o" "CH is the prefix of the record kind change"
_o="$(_i8 d3 "$_RULES" agent/beta='id_prefix: "FN"')"
assert_contains "[I8] a quoted prefix is read as the engine reads it" "$_o" "FN is the prefix of the record kind finding"
_o="$(_i8 d4 "$_RULES" agent/intake=$'id: "intake"\nid_prefix: RQ\nlimit_id_prefix: LM')"
assert_contains "[I8] a quoted id is read as the engine reads it" "$_o" "rc=0"
_o="$(_i8 d5 "$_RULES" gamma='id_prefix: TS')"
assert_contains "[I8] a manifest one level down, where the engine also looks, is read" "$_o" "TS is the prefix of the record kind test"
for _form in pretty minified reordered; do
    case "$_form" in
        pretty) jq . "$_RULES" > "$T/rules-$_form.json" ;;
        minified) jq -c . "$_RULES" > "$T/rules-$_form.json" ;;
        reordered) jq '.kinds |= with_entries(.value |= ({create} + del(.create)))' "$_RULES" > "$T/rules-$_form.json" ;;
    esac
    _o="$(_i8 "f-$_form" "$T/rules-$_form.json" tool/alpha='id_prefix: FN')"
    assert_contains "[I8] the lint reads the rules however the file is laid out ($_form)" "$_o" "FN is the prefix of the record kind finding"
done
_o="$(_i8 g /dev/null tool/alpha='id_prefix: AL')"
assert_contains "[I8] rules it cannot read fail the lint, never pass it" "$_o" "rc=1"
{ cat "$_RULES"; printf '{"x":1}\n'; } > "$T/rules-two.json"
_o="$(_i8 h "$T/rules-two.json" tool/alpha='id_prefix: AL')"
assert_contains "[I8] rules holding two values fail the lint" "$_o" "the rules file is not one JSON object with its kinds"
printf '{"kinds":{}}\n' > "$T/rules-none.json"
_o="$(_i8 i "$T/rules-none.json" tool/alpha='id_prefix: AL')"
assert_contains "[I8] rules with no kinds fail the lint" "$_o" "the rules file is not one JSON object with its kinds"
_o="$(_i8 j "$_RULES")"
assert_contains "[I8] a tree with no stage manifest fails the lint: nothing was checked" "$_o" "no stage manifest found under"
assert_contains "[I8] …rc 1" "$_o" "rc=1"
mkdir -p "$T/tree-k/config"; cp "$_RULES" "$T/tree-k/config/records.json"
_o="$(bash "$REPO_ROOT/scripts/lib/lint-records-rules.sh" "$T/tree-k" 2>&1; echo "rc=$?")"
assert_contains "[I8] a tree with no plugins folder fails the lint" "$_o" "no plugins folder"
_o="$(_i8 l "$_RULES" agent/intake=$'id_prefix: RQ\nlimit_id_prefix: LM' agent/hidden='id_prefix: FN')"
chmod 000 "$T/tree-l/plugins/agent/hidden"
_o="$(bash "$REPO_ROOT/scripts/lib/lint-records-rules.sh" "$T/tree-l" 2>&1; echo "rc=$?")"
chmod 755 "$T/tree-l/plugins/agent/hidden"
assert_contains "[I8] a folder of manifests it cannot read fails the lint, never passes it" "$_o" "rc=1"
_o="$(_i8 m "$_RULES" agent/aaalocked='id_prefix: QQ' agent/intake=$'id_prefix: RQ\nlimit_id_prefix: LM')"
chmod 000 "$T/tree-m/plugins/agent/aaalocked/manifest.yaml"
_o="$(bash "$REPO_ROOT/scripts/lib/lint-records-rules.sh" "$T/tree-m" 2>&1; echo "rc=$?")"
chmod 644 "$T/tree-m/plugins/agent/aaalocked/manifest.yaml"
assert_contains "[I8] a manifest it cannot read is named" "$_o" "cannot read plugins/agent/aaalocked/manifest.yaml"
assert_contains "[I8] …and fails the lint, though nothing else is wrong" "$_o" "rc=1"
_o="$(_i8 n "$_RULES" agent/aaalocked='id_prefix: QQ' agent/zzzbeta='id_prefix: FN')"
chmod 000 "$T/tree-n/plugins/agent/aaalocked/manifest.yaml"
_o="$(bash "$REPO_ROOT/scripts/lib/lint-records-rules.sh" "$T/tree-n" 2>&1; echo "rc=$?")"
chmod 644 "$T/tree-n/plugins/agent/aaalocked/manifest.yaml"
assert_contains "[I8] …and the manifests after it (in order) are still checked" "$_o" "FN is the prefix of the record kind finding"

print_test_results
