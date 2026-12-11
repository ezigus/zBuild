#!/usr/bin/env bash
# tests/unit/record-hooks-one-jq-test.sh — a stage's hook holds a reply to its
# rules in one jq (ADR-065; the take's hook contract, _ZB_REC_HOLD_JQ: its ops,
# hard and soft problems and its own fields in one output). Review on the
# consistency PR (#2678): design's, build's and intake's hooks ran one, and
# test-author's (4), its check's (7) and issue-check's (5, and a cat) did not.
#
# H1 [change] test-author's writing hook: one jq for a reply whose quotes hold
# H2 [change] test-author's check hook: one jq for a reply whose quotes hold
# H3 [change] issue-check's hook: one jq, and no cat, for a reply whose quotes hold
# H4 [change] design's validator hook: one jq for findings about several parts
#             and a requirement, whose quotes hold — no jq, and no wc, a quote
# H5 [change] issue-check's finish reads its records with at most one jq beyond what
#             writing its result costs
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a stage's hook holds a reply in one jq (#2678, ADR-065)"
setup_test_env "record-hooks-one-jq"
export ZBUILD_RUN_ID="hooks-one-jq" ZBUILD_STAGE_TRY=1
# shellcheck source=../../plugins/agent/test-author/plugin.sh
source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
# shellcheck source=../../plugins/agent/issue-check/plugin.sh
source "$REPO_ROOT/plugins/agent/issue-check/plugin.sh" >/dev/null 2>&1
# shellcheck source=../../scripts/lib/record-reply.sh
source "$REPO_ROOT/scripts/lib/record-reply.sh"

# A repository whose lines the quotes name: the same file before and after.
R="$TEST_TEMP_DIR/repo"; mkdir -p "$R/scripts" "$R/tests/unit"
printf 'read_flag() { flag="$1"; return 0; }\n' > "$R/scripts/zbuild"
printf 'assert_eq "[DSFLAG-1] the flag is kept" 7 "$flag"\n' > "$R/tests/unit/flag-test.sh"
( cd "$R" && git init -q -b main && git config user.email t@t && git config user.name t && git add -A && git commit -qm base ) >/dev/null 2>&1
export ZBUILD_REPO_ROOT="$R"

# _ops <records> <stage-json> <carried ids> <reply> — the ops the one parser makes.
_ops() { local o="" p="" m; m="$(zb_rec_message engine x "$3" "" "$1")"; zb_rec_reply_ops_v o p "$1" "$m" "$2" "$4"; : "$p"; printf '%s' "$o"; }
# _n <hook> <ops> — the jq and cat calls the hook makes.
_n() {
    : > "$TEST_TEMP_DIR/n"
    ( jq() { printf 'j' >> "$TEST_TEMP_DIR/n"; command jq "$@"; }; cat() { printf 'c' >> "$TEST_TEMP_DIR/n"; command cat "$@"; }
      "$1" "$2" >/dev/null 2>&1 )
    local c; c="$(command cat "$TEST_TEMP_DIR/n")"; printf '%s' "${c//[^j]/}|${c//[^c]/}"
}

print_test_section "H1: test-author's writing hook"
A="$TEST_TEMP_DIR/ta"; mkdir -p "$A"
_O1="$(_ops "$A/test-author-records.json" '{"by":"test-author","prefix":"TA","creates":["finding","test"]}' "" \
    $'TADONE: open — DSFLAG-1 is already met by the code from before this change — ACCEPTED IF: design marks it done\nkinds: change DSFLAG-1 — fix it\nquote: scripts/zbuild | read_flag() { flag="$1"; return 0; }')"
assert_eq "[H1] (fixture) the parser made one new finding" "new" "$(command jq -r '.[0].op' <<< "$_O1")"
assert_eq "[H1] test-author's writing hook: one jq, no cat" "j|" \
    "$(_TA_SPEC_IDS=" DSFLAG-1 " _TA_CODE_IDS=" DSFLAG-1 " _TA_BASE="$R" _n _ta_hold "$_O1")"

print_test_section "H2: test-author's check hook"
_t1=""; zb_rec_new_v _t1 "$A/test-author-records.json" test-author test TATEST "tests/unit/flag-test.sh" '{"files":["tests/unit/flag-test.sh"]}' >/dev/null
_O2="$(_ops "$A/test-author-records.json" '{"by":"test-author","prefix":"TA","creates":["finding","test"],"closes":true}' "$_t1" \
    "$_t1: holds — it holds")"
assert_eq "[H2] test-author's check hook: one jq, no cat" "j|" \
    "$(_TCK_IDS=" $_t1 " _TCK_SPECS=" DSFLAG-1 " _TCK_REPO="$R" _n _tck_hold "$_O2")"

print_test_section "H3: issue-check's hook"
I="$TEST_TEMP_DIR/ic"; mkdir -p "$I"
_O3="$(_ops "$I/issue-check-records.json" '{"by":"issue-check","prefix":"IC","creates":["finding"]}' "" \
    $'ICTRUE: open — the flag is already read\ntype: already-true\nkinds: change RQFLAG-1 — fix it\nquote: scripts/zbuild | read_flag() { flag="$1"; return 0; }\n\nICSUGG: open — read the flag from the config too\ntype: suggest')"
assert_eq "[H3] (fixture) the parser made two new findings" "2" "$(command jq 'length' <<< "$_O3")"
assert_eq "[H3] issue-check's hook: one jq, no cat" "j|" \
    "$(_IC_REQS="RQFLAG-1" _IC_REC="$I/issue-check-records.json" _IC_REPO="$R" _n _ic_hold "$_O3")"

print_test_section "H4: design's validator hook"
# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
D4="$TEST_TEMP_DIR/d4"; mkdir -p "$D4"
_DR4="$(zb_test_design "$D4" $'DSONEE: proposed — the first part reads the flag value\ntype: spec\ntag: doc\nrequirements: RQFLAG-1\n\nDSTWOO: proposed — the second part prints the flag value\ntype: spec\ntag: doc\nrequirements: RQFLAG-1\n\nDSTHRE: proposed — the third part keeps the flag value\ntype: spec\ntag: doc\nrequirements: RQFLAG-1')"
_RF4="$(zb_test_requirements "$TEST_TEMP_DIR/r4" '{"requirements":[{"id":"RQFLAG-1","text":"The CLI reads the flag option"}]}')"
_O4="$(_ops "$_DR4" '{"by":"design","prefix":"DS","creates":["finding","design-part"],"edits":true,"closes":true}' "" \
    $'DSFND: open — not asked for — ACCEPTED IF: the issue asks for it\nkind: finding\ncheck: not-asked\nkinds: change DSONEE-1 — fix it\nquote: first part reads the flag\n\nDSFND: open — not asked for — ACCEPTED IF: the issue asks for it\nkind: finding\ncheck: not-asked\nkinds: change DSTWOO-1 — fix it\nquote: second part prints the flag\n\nDSFND: open — not asked for — ACCEPTED IF: the issue asks for it\nkind: finding\ncheck: not-asked\nkinds: change DSTHRE-1 — fix it\nquote: third part keeps the flag\n\nDSFND: open — no SPEC covers it — ACCEPTED IF: a SPEC covers it\nkind: finding\ncheck: uncovered\nkinds: change RQFLAG-1 — fix it\nquote: reads the flag option')"
assert_eq "[H4] (fixture) the parser made four findings" "4" "$(command jq '[.[] | select(.op == "new")] | length' <<< "$_O4")"
_n4() { : > "$TEST_TEMP_DIR/n"
    ( jq() { printf 'j' >> "$TEST_TEMP_DIR/n"; command jq "$@"; }; wc() { printf 'w' >> "$TEST_TEMP_DIR/n"; command wc "$@"; }
      _DESIGN_RECF="$_DR4" _DVAL_REQS="RQFLAG-1" _DVAL_PARTS="DSONEE-1 DSTWOO-1 DSTHRE-1" _DVAL_RF="$_RF4" _DVAL_REPO="$R" _DVAL_BASE="$R" _DVAL_ISSUE="" \
          _dval_hold "$_O4" >/dev/null 2>&1; printf '%s' "${_ZB_REC_HOLD_SOFT:-}" > "$TEST_TEMP_DIR/soft4" )
    command cat "$TEST_TEMP_DIR/n"; }
assert_eq "[H4] design's validator hook: one jq, no wc, for four quoted findings that hold" "j" "$(_n4)"
assert_eq "[H4] ...and every quote held" "" "$(command cat "$TEST_TEMP_DIR/soft4")"

print_test_section "H5: issue-check's finish"
I5="$TEST_TEMP_DIR/ic5"; mkdir -p "$I5"
_RF5="$(zb_test_requirements "$TEST_TEMP_DIR/r5" '{"requirements":[{"id":"RQFLAG-1","text":"The CLI reads the flag option"}]}')"
_f5=""; zb_rec_new_v _f5 "$I5/issue-check-records.json" issue-check finding ICTRUE "RQFLAG-1 is already true today: the flag is read" '{"type":"already-true","kinds": [{"kind": "requirement", "about": ["RQFLAG-1"], "text": "fix it"}],"quote":"scripts/zbuild | read_flag"}' >/dev/null
zb_rec_new_v _f5 "$I5/issue-check-records.json" issue-check finding ICSUGG "read the flag from the config too" '{"type":"suggest","kinds": [{"kind": "requirement", "about": ["DSSTEP-1"], "text": "fix it"}]}' >/dev/null
_c5() { : > "$TEST_TEMP_DIR/n"; ( jq() { printf 'j' >> "$TEST_TEMP_DIR/n"; command jq "$@"; }; "$@" >/dev/null 2>&1 ); local c; c="$(command cat "$TEST_TEMP_DIR/n")"; printf '%s' "${#c}"; }
_wr5() { _ic_emit "issue_check.judged" "verdict=misconfigured" "problems=1"; _ic_write "$I5" misconfigured "x" '{"findings":[],"suggested":["s"],"problems":1}' "y"; }
_wr="$(_c5 _wr5)"
_fin="$(_c5 _ic_finish "$I5" "$_RF5")"
assert_eq "[H5] issue-check's finish: at most one jq beyond writing its result" "1" "$(( _fin - _wr <= 1 ))"
assert_contains "[H5] ...its result names the requirement that does not hold" "$(command jq -r '.reason // ""' "$I5/issue-check-result.json" 2>/dev/null)" "RQFLAG-1 is already true today"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
