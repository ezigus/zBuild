#!/usr/bin/env bash
# tests/unit/record-store-recovery-test.sh — the shared record when its store
# is broken, restored or locked (#2675, ADR-077 §4–§5). Split from
# record-store-test.sh to keep each file under 500 lines (ADR-076).
#
# Why: the store carries every statement of an issue across runs. A store cut
# short, rewritten by hand or written by two writers must never be started
# again, mint an id twice or lose a write; and a change a single call would
# refuse must not get through a batch.
#
# R14 [change] a change's names (kind, by, text, id, to, field) are text, or
#              it is refused, never read as a broken store; a store file that
#              is null or holds two values is broken; restore refuses a sound
#              store and moves each counter past every id the broken file
#              still shows (review round 2 on #2675)
# R15 [change] restore and writes wait for the lock another writer holds
#              (ZBUILD_RECORD_LOCK_WAIT seconds, 30 by default)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-store.sh
source "$REPO_ROOT/scripts/lib/record-store.sh"

print_test_header "the shared record: broken stores, restore, the lock (#2675, ADR-077)"
setup_test_env "record-store-recovery"

T="$(cd "$TEST_TEMP_DIR" && pwd)"
S="$T/records.json"
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
_get() { zb_rec_get "$S" "$1" | jq -r "$2"; }   # <id> <jq filter>

_id=""
# ── R14 ──────────────────────────────────────────────────────────────────────
_Q="$T/r14.json"; zb_rec_new_v _id "$_Q" finding lens-a "raised by lens-a"
zb_rec_new_v _id "$_Q" requirement intake "a requirement" '{"source":{"issue_text":"ISS-1","part":"Goal"}}'
_before="$(cat "$_Q")"
for _op in '{"op":"move","id":"FND-1","to":"closed","by":["raiser"]}' \
           '{"op":"field","id":"REQ-1","field":"source","value":{"part":"Z"},"by":["raiser"]}' \
           '{"op":"new","kind":"finding","by":"test","text":["not","text"]}' \
           '{"op":"new","kind":["finding"],"by":"test","text":"x"}' \
           '{"op":"field","id":"REQ-1","field":["source"],"value":1,"by":"intake"}' \
           '{"op":"move","id":["FND-1"],"to":"closed","by":"lens-a"}'; do
    zb_rec_apply "$_Q" "[$_op]" > /dev/null 2> "$T/r14.err"; _rc=$?
    assert_eq "[R14] a change whose names are not text is refused: $_op" "1" "$_rc"
    assert_contains "[R14] …said as a refused change, not a broken store" "$(cat "$T/r14.err")" "change 1:"
done
assert_eq "[R14] and none of them landed" "$_before" "$(cat "$_Q")"
_N="$T/r14n.json"; zb_rec_new_v _id "$_N" finding test "one"; zb_rec_new_v _id "$_N" finding test "two"
printf 'null\n' > "$_N"
zb_rec_new_v _id "$_N" finding test "onto null" 2> "$T/r14n.err"; _rc=$?
assert_eq "[R14] a store file holding null is broken, never started again" "1|" "$_rc|$_id"
assert_contains "[R14] said so" "$(cat "$T/r14n.err")" "is not a record store"
_D="$T/r14d.json"; zb_rec_new_v _id "$_D" finding test "one"
_one="$(cat "$_D")"; printf '%s\n%s\n' "$_one" "$_one" > "$_D"
zb_rec_check "$_D" > /dev/null 2>&1; _rc=$?
assert_eq "[R14] a store holding two values fails the check" "1" "$_rc"
zb_rec_new_v _id "$_D" finding test "onto two values" 2> /dev/null; _rc=$?
assert_eq "[R14] and is not written to" "1" "$_rc"
zb_rec_list "$_D" > /dev/null 2>&1; _rc=$?
assert_eq "[R14] and lists as broken" "2" "$_rc"
_H="$T/r14h.json"; zb_rec_new_v _id "$_H" finding test "one"; zb_rec_new_v _id "$_H" finding test "two"
_sound="$(cat "$_H")"
zb_rec_restore "$_H" 2> "$T/r14h.err"; _rc=$?
assert_eq "[R14] restore refuses a sound store" "1|$_sound" "$_rc|$(cat "$_H")"
assert_contains "[R14] saying there is nothing to restore" "$(cat "$T/r14h.err")" "is sound: nothing to put back"
printf '%s' "${_sound:0:${#_sound}-20}" > "$_H"
zb_rec_restore "$_H"; _rc=$?
zb_rec_new_v _id "$_H" finding test "after the restore"
assert_eq "[R14] after a restore no id the broken file shows is minted again" "0|FND-3" "$_rc|$_id"
printf '1 {"schema":1,"next":{},"records":[]}' > "$_H.bak"; printf 'broken' > "$_H"
zb_rec_restore "$_H" 2> /dev/null; _rc=$?
assert_eq "[R14] a kept store holding two values is not put back" "1|broken" "$_rc|$(cat "$_H")"

# ── R15 ──────────────────────────────────────────────────────────────────────
_L="$T/r15.json"; zb_rec_new_v _id "$_L" finding test "one"
mkfifo "$T/held" "$T/release"
( exec 9>> "$_L.lock"; flock 9; printf 'held\n' > "$T/held"; read -r _ < "$T/release" ) &
_holder=$!
read -r -t 10 _ < "$T/held"
_sound="$(cat "$_L")"; printf 'broken' > "$_L"
ZBUILD_RECORD_LOCK_WAIT=0 zb_rec_restore "$_L" 2> "$T/r15a.err"; _rc=$?
assert_eq "[R15] restore waits for the lock another writer holds" "1|broken" "$_rc|$(cat "$_L")"
assert_contains "[R15] saying so" "$(cat "$T/r15a.err")" "could not lock"
ZBUILD_RECORD_LOCK_WAIT=0 zb_rec_new_v _id "$T/r15.json" finding test "two" 2> /dev/null; _rc=$?
assert_eq "[R15] and so does a write" "1|broken" "$_rc|$(cat "$_L")"
printf 'go\n' > "$T/release"; wait "$_holder"
zb_rec_restore "$_L"; _rc=$?
assert_eq "[R15] once it is free, restore runs" "0|$_sound" "$_rc|$(cat "$_L")"

print_test_results
