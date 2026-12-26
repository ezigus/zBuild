#!/usr/bin/env bash
# tests/unit/finding-routing-test.sh — a finding goes to the stages that can
# change what it is about (#2677 step 4, ADR-077; decided with the user
# 2026-12-05: "only the stage that can fix it sees it").
#
# Why: a finding used to name who fixes it in words (code, test, design) and a
# stage took a topic per word. The design names kinds and records instead: a
# finding's kinds say what must change, its about names the records it is
# about; for each kind it goes to the creators of the named records of that
# kind, or, naming none of that kind, to every stage of the run that creates
# the kind. A not-mine answer re-points it. The stages of the run that create
# each kind, and each stage's id prefix, come from their manifests.
#
# FR1 [change] the run's makers (zb_records_makers_v): each kind some stage
#              creates, with those stages, and each stage's id prefix, from
#              the manifests, in the template's order
# FR2 [change] a finding's targets, drawn with each record line: the creators
#              of its about ids of each kind it names; for a kind with no id
#              named, every creator of the kind; an id of a kind it does not
#              name routes nowhere (it is what the finding is about, nothing
#              more); a kind no stage of the run creates goes to the creator
#              of the record it is about, and with none, to no stage ("-": a
#              person; audit D1)
# FR3 [change] a not-mine answer re-points it by kind (its fix; audit D1)
#              while it is its stage's latest answer; a later answer takes it
#              back; one naming a record instead is refused
# FR4 [change] a record that is not a finding has no targets: every stage that
#              sees its kind is shown it
# FR5 [change] a stage whose manifest says stops_run is marked in the makers
#              ("!<id>")
# FR6 [change] audit C3 (ADR-077): the stage that raised such a finding keeps
#              its own outcome — no stage stops the run with its own result;
#              the engine stops it, after the marked stage's turn
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
# shellcheck source=../../scripts/lib/records-seen.sh
source "$REPO_ROOT/scripts/lib/records-seen.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
# shellcheck source=../../scripts/lib/record-render.sh
source "$REPO_ROOT/scripts/lib/record-render.sh"

print_test_header "a finding goes to the stages that can change what it is about (#2677)"
setup_test_env "finding-routing"
T="$(cd "$TEST_TEMP_DIR" && pwd)"
export ZBUILD_RUN_ID="run-r" ZBUILD_STAGE_TRY=1

# A fixture plugins folder: each stage's manifest, with its prefix and the kinds it creates.
PLG="$T/plugins"
_stage() {   # <id> <prefix> <creates>
    mkdir -p "$PLG/agent/$1"
    printf 'id: %s\nid_prefix: %s\nkind: agent\nrecords:\n  creates: [%s]\n' "$1" "$2" "$3" > "$PLG/agent/$1/manifest.yaml"
    zb_test_stage_of "$PLG/agent/$1/manifest.yaml"
}
_stage test-author TA "finding, test"
_stage build BU "finding, change"
_stage test TE "finding"
_stage intake RQ "requirement"
_stage design DS "finding, test"   # a second creator of tests (FR2)

# ── FR1 ──────────────────────────────────────────────────────────────────────
MK=""; zb_records_makers_v MK "$PLG" intake test-author build test
assert_eq "[FR1] each kind's creators and each stage's prefix, in the template's order" \
    "change:build finding:test-author,build,test requirement:intake test:test-author @RQ:intake @TA:test-author @BU:build @TE:test" "$MK"

# ── FR2 ──────────────────────────────────────────────────────────────────────
TA="$T/test-author-output.json"; BU="$T/build-output.json"; TE="$T/test-output.json"
_t="" _c="" _f1="" _f2="" _f3="" _f4="" _f5="" _f6=""
zb_rec_new_v _t "$TA" test-author test TATSTA "the a test" '{"file": "tests/a-test.sh"}'
zb_rec_new_v _c "$BU" build change BUCHNG "the change to a.sh" '{"files": ["a.sh"]}'
# A finding is about one record (audit A2): a failure two records may fix is two findings.
zb_rec_new_v _f1 "$TE" test finding TEAAAA "a-test fails on a.sh" "$(jq -cn --arg t "$_t" '{about: $t, fix: "test"}')"
_f1b=""; zb_rec_new_v _f1b "$TE" test finding TEAAAA "a-test fails on a.sh" "$(jq -cn --arg c "$_c" '{about: $c, fix: "change"}')"
zb_rec_new_v _f2 "$TE" test finding TEBBBB "no test proves it" '{"about": "DSSTEP-1", "fix": "test"}'
zb_rec_new_v _f3 "$TE" test finding TECCCC "the code a-test runs is wrong" "$(jq -cn --arg t "$_t" '{about: $t, fix: "change"}')"
zb_rec_new_v _f4 "$TE" test finding TEDDDD "the design part is missing" '{"about": "DSSTEP-1", "fix": "design-part"}'
zb_rec_new_v _f5 "$TE" test finding TEEEEE "fixed long ago" '{"about": "DSSTEP-1", "fix": "change"}'; zb_rec_move "$TE" test "$_f5" closed
zb_rec_new_v _f6 "$TE" test finding TEFFFF "a-test asserts the wrong value" "$(jq -cn --arg t "$_t" '{about: $t, fix: "test"}')"
_targets() {   # <id> — the targets drawn with the finding's line
    local _o=""; zb_rec_render_lines_v _o "finding test change" "$MK" "$TA" "$BU" "$TE" || { echo "rc $?"; return; }
    awk -F'\037' -v id="- $1:" 'index($3, id) == 1 { print $2 }' <<< "$_o"
}
assert_eq "[FR2] the record it is about, of the kind it names: its creator" "test-author|build" "$(_targets "$_f1")|$(_targets "$_f1b")"
assert_eq "[FR2] a kind with none named: every creator of the kind" "test-author" "$(_targets "$_f2")"
_f7=""; zb_rec_new_v _f7 "$TE" test finding TEGGGG "a-test fails" "$(jq -cn --arg t "$_t" '{about: $t, fix: "test change"}')"
assert_eq "[FR2] a failing test naming both kinds (decided with the user 2026-12-11): the test's creator and the change's" "test-author build" "$(_targets "$_f7")"
assert_eq "[FR2] an id of a kind it does not name routes nowhere; its kind's creators do" "build" "$(_targets "$_f3")"
assert_eq "[FR2] a kind no stage of the run creates, about a record no stage of the run creates: no target (a person)" "-" "$(_targets "$_f4")"
_f8=""; zb_rec_new_v _f8 "$TE" test finding TEHHHH "the test needs a design part" "$(jq -cn --arg t "$_t" '{about: $t, fix: "design-part"}')"
assert_eq "[FR2] (audit D1) a kind no stage of the run creates: the creator of the record it is about" "test-author" "$(_targets "$_f8")"
assert_eq "[FR2] a closed finding is not drawn" "" "$(_targets "$_f5")"

# Two stages create tests: a finding naming one of its records goes to that
# record's creator only; one naming none goes to both.
MK2=""; zb_records_makers_v MK2 "$PLG" intake test-author build test design
_tg2() { local _o=""; zb_rec_render_lines_v _o "finding test change" "$MK2" "$TA" "$BU" "$TE" || { echo "rc $?"; return; }
    awk -F'\037' -v id="- $1:" 'index($3, id) == 1 { print $2 }' <<< "$_o"; }
assert_eq "[FR2] a named record of a kind two stages create: its creator only, by its prefix" "test-author" "$(_tg2 "$_f6")"
assert_eq "[FR2] none named: every creator of the kind" "test-author design" "$(_tg2 "$_f2")"

# ── FR3 ──────────────────────────────────────────────────────────────────────
_ans() { zb_rec_answer "$TA" test-author "$(zb_rec_message engine test-author "$_f6" "" "$TE")" "$_f6" "$1" "$2" "${3:-{\}}" > /dev/null; }
assert_eq "[FR3] before any answer: the test's creator" "test-author" "$(_targets "$_f6")"
_ans not-mine "the code returns the wrong value" '{"fix": "change"}'
assert_eq "[FR3] a not-mine answer re-points it to a kind: its creators too" "test-author build" "$(_targets "$_f6")"
_ans fixed "the assertion was wrong after all; fixed"
assert_eq "[FR3] a later answer from the same stage takes it back" "test-author" "$(_targets "$_f6")"
_ans not-mine "BUCHNG-1 broke it" "$(jq -cn --arg c "$_c" '{about: $c}')" 2>/dev/null; _rc=$?
assert_eq "[FR3] (audit D1) a not-mine re-points by kind only: one naming a record instead is refused" "1|test-author" "$_rc|$(_targets "$_f6")"

# ── FR7 (#2858) ──────────────────────────────────────────────────────────────
# Two stages turn it away to each other's kinds: it waits on no stage, and is a
# person's (the done rule's list of findings no stage can take) — it never goes
# round between them. A guard: the router does this already.
_f9=""; zb_rec_new_v _f9 "$TE" test finding TEIIII "a-test fails, cause unclear" "$(jq -cn --arg t "$_t" '{about: $t, fix: "test"}')"
zb_rec_answer "$TA" test-author "$(zb_rec_message engine test-author "$_f9" "" "$TE")" "$_f9" not-mine "the code is wrong" '{"fix": "change"}' > /dev/null
zb_rec_answer "$BU" build "$(zb_rec_message engine build "$_f9" "" "$TE")" "$_f9" not-mine "the test is wrong" '{"fix": "test"}' > /dev/null
_d9="" _w9="" _n9=""; zb_rec_done_v _d9 _w9 _n9 "" "$MK" "$TA" "$BU" "$TE"
assert_eq "[#2858/NK3] a finding every stage it reaches turns away waits on no stage" "0" "$(grep -c "^$_f9 " <<< "$_w9")"
assert_eq "[#2858/NK3] ...and is a person's" "1" "$(grep -c "^$_f9 " <<< "$_n9")"
assert_eq "[#2858/NK3] ...naming every kind it was pointed at: its own, then those the stages named" "$_f9 test,change" "$(grep "^$_f9 " <<< "$_n9")"

# ── FR4 ──────────────────────────────────────────────────────────────────────
assert_eq "[FR4] a test record has no targets" "" "$(_targets "$_t")"

# ── FR5 ──────────────────────────────────────────────────────────────────────
printf 'id: intake\nid_prefix: RQ\nkind: agent\nrecords:\n  creates: [requirement]\n  stops_run: true\n' > "$PLG/agent/intake/manifest.yaml"
zb_test_stage_of "$PLG/agent/intake/manifest.yaml"
MK5=""; zb_records_makers_v MK5 "$PLG" intake test-author build test
assert_eq "[FR5] a stage that stops the run on findings about its records is marked" \
    "change:build finding:test-author,build,test requirement:intake test:test-author @RQ:intake @TA:test-author @BU:build @TE:test !intake" "$MK5"

# ── FR6 ──────────────────────────────────────────────────────────────────────
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
A6="$T/a6"; mkdir -p "$A6"; _h6=""
_q=""; zb_rec_new_v _q "$A6/intake-output.json" intake requirement RQFLAG "add a flag"
zb_rec_new_v _h6 "$A6/test-output.json" test finding TEREQQ "$_q contradicts the code's exit codes" "$(jq -cn --arg q "$_q" '{about: $q, fix: "requirement"}')"
( export ZBUILD_RECORDS_MAKERS="$MK5" ZBUILD_PLUGIN=test ZBUILD_ARTIFACT_DIR="$A6"
  stage_result_write "$A6/test-output.json" fail "1 check failed" )
assert_eq "[FR6] (audit C3) a try with an open finding a person must fix keeps its own outcome" "fail|1 check failed" \
    "$(jq -r '"\(.outcome)|\(.reason)"' "$A6/test-output.json")"
( export ZBUILD_RECORDS_MAKERS="$MK5" ZBUILD_PLUGIN=test ZBUILD_ARTIFACT_DIR="$A6"
  stage_result_write "$A6/test-output.json" pass "all checks pass" )
assert_eq "[FR6] ...a try that passed too" "pass" "$(jq -r '.outcome' "$A6/test-output.json")"

print_test_results
