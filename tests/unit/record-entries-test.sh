#!/usr/bin/env bash
# tests/unit/record-entries-test.sh — a finding's entries (audit D5/F22,
# ADR-077 amendment 2026-12-11); split from record-file-test.sh to keep each
# file under 500 lines (ADR-076).
#
# F10 [change] (audit D5/F22, 2026-12-10) a finding holds one entry per kind
#             that must change: its kind (one of the rules'), the records it
#             is about (their ids, never none) and its own text, nothing more;
#             a finding has no about of its own; a file holding a bad entry
#             fails zb_rec_check, named
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"

print_test_header "a finding's entries (audit D5/F22, ADR-077)"
setup_test_env "record-entries"

T="$(cd "$TEST_TEMP_DIR" && pwd)"
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
_get() { zb_rec_get "$1" "$2" | jq -r "$3"; }   # <file> <id> <jq filter>
_id=""

# ── F10 ──────────────────────────────────────────────────────────────────────
F10="$T/f10/test-records.json"; mkdir -p "$T/f10"
_e1='{"kind": "test", "about": ["TSLOCK-2"], "text": "TS-2 checks the exit code only"}'
_e2='{"kind": "change", "about": ["CHLOCK-3"], "text": "CH-3 never prints the message"}'
zb_rec_new_v _id "$F10" test finding TEENTR "the message is not checked" "{\"kinds\": [$_e1, $_e2]}"
assert_eq "[F10] a finding with an entry per kind is kept, each its kind, about and text" \
    'test|TSLOCK-2|TS-2 checks the exit code only;change|CHLOCK-3|CH-3 never prints the message' \
    "$(_get "$F10" TEENTR-1 '[.fields.kinds[] | "\(.kind)|\(.about | join(","))|\(.text)"] | join(";")')"
_f10() {   # <label> <entry json> <expected error part>
    local _o; _o="$(zb_rec_new_v _id "$F10" test finding TEENTR "bad" "{\"kinds\": [$2]}" 2>&1)"
    assert_eq "[F10] $1: refused, named" "1|yes" "$?|$([[ "$_o" == *"$3"* ]] && echo yes || echo "no: $_o")"
}
_f10 "an entry about no record" '{"kind": "test", "about": [], "text": "x"}' "names the ids of the records it is about, one at least"
_f10 "an entry with no about" '{"kind": "test", "text": "x"}' "holds about, kind, text, no more and no less"
_f10 "an entry about something that is no id" '{"kind": "test", "about": ["the lock"], "text": "x"}' "names the ids of the records it is about"
_f10 "an entry naming no kind of the rules" '{"kind": "code", "about": ["CHLOCK-3"], "text": "x"}' "names a kind of the rules"
_f10 "an entry with no text" '{"kind": "test", "about": ["TSLOCK-2"], "text": " "}' "is its text"
_f10 "an entry with more" '{"kind": "test", "about": ["TSLOCK-2"], "text": "x", "who": "build"}' "no more and no less"
_f10 "an entry that is no object" '"test"' "is an object of about, kind, text"
_o="$(zb_rec_new_v _id "$F10" test finding TEENTR "bad" '{"about": ["TSLOCK-2"]}' 2>&1)"
assert_eq "[F10] a finding's own about is refused: its entries say what it is about" "1|yes" "$?|$([[ "$_o" == *"a finding has no field about"* ]] && echo yes || echo "no: $_o")"
jq '.records[0].fields.kinds[0].about = []' "$F10" > "$T/f10/bad.json"
_o="$(zb_rec_check "$T/f10/bad.json")"
assert_eq "[F10] a file holding an entry about no record fails the check, named" "1|yes" "$?|$([[ "$_o" == *"TEENTR-1: a finding kinds item's about names the ids of the records it is about, one at least"* ]] && echo yes || echo "no: $_o")"

print_test_results
