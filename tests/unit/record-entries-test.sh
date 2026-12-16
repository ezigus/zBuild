#!/usr/bin/env bash
# tests/unit/record-entries-test.sh — what a finding is about (audit D5/F22,
# A2; ADR-077 amendment 2026-12-11); split from record-file-test.sh to keep each
# file under 500 lines (ADR-076).
#
# F10 [change] (audit A2, 2026-12-11) a finding is about one record: about
#             holds its id, fix the one kind that must change (a kind of the
#             rules), each text; a finding naming two ids is two findings —
#             a list of ids, a list of kinds, or the entries list (kinds) is
#             refused; a file holding a bad one fails zb_rec_check, named
# F11 [change] (decided with the user 2026-12-11) fix may name more than one
#             kind, as words (a failing test: test change): each word a kind
#             of the rules, else refused, named; f_kinds gives each; the
#             claim does not hang on their order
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
zb_rec_new_v _id "$F10" test finding TEENTR "TS-2 checks the exit code only" '{"about": "TSLOCK-2", "fix": "test"}'
zb_rec_new_v _id "$F10" test finding TEENTR "CH-3 never prints the message" '{"about": "CHLOCK-3", "fix": "change"}'
assert_eq "[F10] each finding is about one record, with the kind that must change" \
    'TSLOCK-2|test;CHLOCK-3|change' \
    "$(jq -r '[.records[] | "\(.fields.about)|\(.fields.fix)"] | join(";")' "$F10")"
_f10() {   # <label> <fields json> <expected error part>
    local _o; _o="$(zb_rec_new_v _id "$F10" test finding TEENTR "bad" "$2" 2>&1)"
    assert_eq "[F10] $1: refused, named" "1|yes" "$?|$([[ "$_o" == *"$3"* ]] && echo yes || echo "no: $_o")"
}
_f10 "about two records (a list)" '{"about": ["TSLOCK-2", "CHLOCK-3"], "fix": "test"}' "about is the id of one record"
_f10 "about something that is no id" '{"about": "the lock", "fix": "test"}' "about is the id of one record"
_f10 "an empty about" '{"about": "", "fix": "test"}' "about is the id of one record"
_f10 "a fix naming no kind of the rules" '{"about": "CHLOCK-3", "fix": "code"}' "fix names kinds of the rules"
_f10 "a fix given as a JSON list" '{"about": "CHLOCK-3", "fix": ["test", "change"]}' "fix names kinds of the rules"
_f10 "the entries list (kinds)" '{"kinds": [{"kind": "test", "about": ["TSLOCK-2"], "text": "x"}]}' "a finding has no field kinds"
jq '.records[0].fields.about = "two ids"' "$F10" > "$T/f10/bad.json"
_o="$(zb_rec_check "$T/f10/bad.json")"
assert_eq "[F10] a file holding a finding about no one record fails the check, named" "1|yes" "$?|$([[ "$_o" == *"TEENTR-1: a finding's about is the id of one record"* ]] && echo yes || echo "no: $_o")"

# ── F11 ──────────────────────────────────────────────────────────────────────
F11="$T/f11/test-records.json"; mkdir -p "$T/f11"
zb_rec_new_v _id "$F11" test finding TEFAIL "a-test fails" '{"about": "TSLOCK-2", "fix": "test change"}'
assert_eq "[F11] a fix naming two kinds is kept, each a kind: f_kinds gives both" '["test","change"]' \
    "$(jq "${ZB_REC_RULES_ARGS[@]}" -c "$ZB_REC_JQ"'.records[0] | f_kinds' "$F11")"
_o="$(zb_rec_new_v _id "$F11" test finding TEFAIL "bad" '{"about": "TSLOCK-2", "fix": "test code"}' 2>&1)"
assert_eq "[F11] one word that is no kind: refused, named" "1|yes" "$?|$([[ "$_o" == *"fix names kinds of the rules"* ]] && echo yes || echo "no: $_o")"
assert_eq "[F11] the claim does not hang on the order of its kinds" "true" \
    "$(jq "${ZB_REC_RULES_ARGS[@]}" -n "$ZB_REC_JQ"'({fields: {about: "TSLOCK-2", fix: "test change"}} | f_claim) == ({fields: {about: "TSLOCK-2", fix: "change  test"}} | f_claim)')"

print_test_results
