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
#              more); a kind no stage of the run creates targets none ("-")
# FR3 [change] a not-mine answer re-points it (its about or kinds) while it is
#              its stage's latest answer; a later answer takes it back
# FR4 [change] a record that is not a finding has no targets: every stage that
#              sees its kind is shown it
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
}
_stage test-author TA "finding, test"
_stage build BU "finding, change"
_stage test TE "finding"
_stage intake RQ "requirement"

# ── FR1 ──────────────────────────────────────────────────────────────────────
MK=""; zb_records_makers_v MK "$PLG" intake test-author build test
assert_eq "[FR1] each kind's creators and each stage's prefix, in the template's order" \
    "change:build finding:test-author,build,test requirement:intake test:test-author @RQ:intake @TA:test-author @BU:build @TE:test" "$MK"

# ── FR2 ──────────────────────────────────────────────────────────────────────
TA="$T/test-author-records.json"; BU="$T/build-records.json"; TE="$T/test-records.json"
_t="" _c="" _f1="" _f2="" _f3="" _f4="" _f5="" _f6=""
zb_rec_new_v _t "$TA" test-author test TATSTA "the a test" '{"file": "tests/a-test.sh"}'
zb_rec_new_v _c "$BU" build change BUCHNG "the change to a.sh" '{"files": ["a.sh"]}'
zb_rec_new_v _f1 "$TE" test finding TEAAAA "a-test fails on a.sh" "$(jq -cn --arg t "$_t" --arg c "$_c" '{kinds: ["test", "change"], about: [$t, $c]}')"
zb_rec_new_v _f2 "$TE" test finding TEBBBB "no test proves it" '{"kinds": ["test"]}'
zb_rec_new_v _f3 "$TE" test finding TECCCC "the code a-test runs is wrong" "$(jq -cn --arg t "$_t" '{kinds: ["change"], about: [$t]}')"
zb_rec_new_v _f4 "$TE" test finding TEDDDD "the design part is missing" '{"kinds": ["design-part"]}'
zb_rec_new_v _f5 "$TE" test finding TEEEEE "fixed long ago" '{"kinds": ["change"]}'; zb_rec_move "$TE" test "$_f5" closed
zb_rec_new_v _f6 "$TE" test finding TEFFFF "a-test asserts the wrong value" "$(jq -cn --arg t "$_t" '{kinds: ["test"], about: [$t]}')"
_targets() {   # <id> — the targets drawn with the finding's line
    local _o=""; zb_rec_render_lines_v _o "finding test change" "$MK" "$TA" "$BU" "$TE" || { echo "rc $?"; return; }
    awk -F'\037' -v id="- $1 " 'index($3, id) == 1 { print $2 }' <<< "$_o"
}
assert_eq "[FR2] named records of each kind it names: their creators" "test-author build" "$(_targets "$_f1")"
assert_eq "[FR2] a kind with none named: every creator of the kind" "test-author" "$(_targets "$_f2")"
assert_eq "[FR2] an id of a kind it does not name routes nowhere; its kind's creators do" "build" "$(_targets "$_f3")"
assert_eq "[FR2] a kind no stage of the run creates: no target" "-" "$(_targets "$_f4")"
assert_eq "[FR2] a closed finding is not drawn" "" "$(_targets "$_f5")"

# ── FR3 ──────────────────────────────────────────────────────────────────────
_ans() { zb_rec_answer "$TA" test-author "$(zb_rec_message engine test-author "$_f6" "" "$TE")" "$_f6" "$1" "$2" "${3:-{\}}" > /dev/null; }
assert_eq "[FR3] before any answer: the test's creator" "test-author" "$(_targets "$_f6")"
_ans not-mine "the code returns the wrong value" '{"kinds": ["change"]}'
assert_eq "[FR3] a not-mine answer re-points it to a kind: its creators too" "test-author build" "$(_targets "$_f6")"
_ans fixed "the assertion was wrong after all; fixed"
assert_eq "[FR3] a later answer from the same stage takes it back" "test-author" "$(_targets "$_f6")"
_ans not-mine "BUCHNG-1 broke it" "$(jq -cn --arg c "$_c" '{about: [$c]}')"
assert_eq "[FR3] ...or re-points it to a named record: its creator" "test-author build" "$(_targets "$_f6")"

# ── FR4 ──────────────────────────────────────────────────────────────────────
assert_eq "[FR4] a test record has no targets" "" "$(_targets "$_t")"

print_test_results
