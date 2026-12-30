#!/usr/bin/env bash
# tests/unit/not-mine-handoff-test.sh — a finding reaches the stage that can fix
# it (#2599, ADR-068 §4, ADR-067 §1).
#
# #2532 run 45231040380: four lens findings stayed open through both rounds.
# Three were about test files, marked fix: code, so they went to build, which
# answered "not mine — test-author must fix"; one was about an ADR, marked
# fix: test, so it went to test-author, which answered "not mine — the code
# stage must …". Both stages passed, so neither answer was handed on.
#
# N1 [change] a lens finding about a file in the test folders goes to
#             test-author, though the lens marked it fix: code
# N2 [guard]  ...one about any other file goes to build, as marked
# N7 [change] (#2677: build and test-author answer in the record form) each is
#             told to name, under its not-mine, the kind that must change —
#             build: test or design-part; test-author: change (the code) or
#             design-part
# N13 [change] a backslash or a [class] in the test folders list is read as
#             bash reads it, and a list that cannot be read routes nothing
# N16 [change] (audit A2) the test file's finding raised again on the next try
#             is the same claim as stored (fix: test), never a second record
# N14 [change] a fix: design finding about a test file goes to test-author too
# (#2679: a lens's findings are records; one about a test file names the kind
#  test, whatever kind the lens wrote, and so reaches test-author)
# (N3-N6, N8-N12, N15: build's and test-author's answers are re-pointed by the
#  fix: line they write, not by their words — record-reply-test.sh,
#  build-reply-form-test.sh BR2, test-author-reply-form-test.sh.)
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "a finding reaches the stage that can fix it (#2599)"
setup_test_env "not-mine-handoff"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"
R="$TEST_TEMP_DIR/repo"; mkdir -p "$R/core" "$R/tests/unit"
printf 'one line\n' > "$R/core/x.sh"; printf 'guard line\n' > "$R/tests/unit/guard-test.sh"
export ZBUILD_REPO_ROOT="$R"

print_test_section "N1-N2: a lens finding about a test file"
(
    # shellcheck source=../../core/plugin-registry/registry.sh
    source "$REPO_ROOT/core/plugin-registry/registry.sh"
    # shellcheck source=../../plugins/agent/review-lens/plugin.sh
    source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh"
    zb_test_lens_jobs n1 >/dev/null 2>&1
    route_to_model() { zb_test_lens_check_answer "$2" && return 0
        zb_test_lens_lines '{"score":4,"findings":[{"severity":"medium","category":"logic","fix":"code","introduced":true,"file":"tests/unit/guard-test.sh","quote":"guard line","message":"TEST-FILE-FINDING","trigger":"a caller runs it","accepted_if":"a"},{"severity":"medium","category":"logic","fix":"code","introduced":true,"file":"core/x.sh","quote":"one line","message":"CODE-FILE-FINDING","trigger":"a caller runs it","accepted_if":"a"}]}' "$2"; }
    A="$TEST_TEMP_DIR/art1/artifacts"; mkdir -p "$A"; printf 'diff --git a/core/x.sh b/core/x.sh\n+one line\n' > "$A/diff.patch"
    # What a finding about the quoted test file is about (audit D5/F22): its test record.
    zb_rec_new_v _nt "$A/test-author-output.json" test-author test TAGARD "the guard test" '{"type":"test-file","file":"tests/unit/guard-test.sh","requirements":[]}' > /dev/null
    zb_test_change_record "$A" > /dev/null
    ( cd "$R" && ZBUILD_CURRENT_STAGE=lens-n1 _TPL_STAGE_FAIL_ON_lens_n1="medium high critical" \
        _review_lens_run_inner n1 "" "$A/diff.patch" "$A/lens-n1-output.json" "$A" ) >/dev/null 2>&1
    _k() { jq -r --arg k "$1" '[.records[]? | select(.kind == "finding" and .fields.fix == $k) | .text] | join(" ")' "$A/lens-n1-output.json" 2>/dev/null; }
    echo "N1|$(_k test)"
    echo "N2|$(_k change)"
    # The same finding raised on the next try is the same claim, as stored (audit A2).
    ( cd "$R" && ZBUILD_CURRENT_STAGE=lens-n1 ZBUILD_STAGE_TRY=2 _TPL_STAGE_FAIL_ON_lens_n1="medium high critical" \
        _review_lens_run_inner n1 "" "$A/diff.patch" "$A/lens-n1-output.json" "$A" ) >/dev/null 2>&1
    echo "N16|$(jq '[.records[]? | select(.text | contains("TEST-FILE-FINDING"))] | length' "$A/lens-n1-output.json" 2>/dev/null)"
) > "$TEST_TEMP_DIR/n12.out" 2>/dev/null
_l() { grep "^$1|" "$TEST_TEMP_DIR/$2" | sed -n 1p | cut -d'|' -f2-; }
assert_contains "[N1] the test file's finding goes to test-author" "$(_l N1 n12.out)" "TEST-FILE-FINDING"
assert_eq "[N16] raised again on the next try, it is the same record, never a second" "1" "$(_l N16 n12.out)"
_n2="$(_l N2 n12.out)"
assert_contains "[N2] the code file's goes to build" "$_n2" "CODE-FILE-FINDING"
if [[ "$_n2" == *TEST-FILE-FINDING* ]]; then assert_fail "[N1] ...and not to build" "$_n2"; else assert_pass "[N1] ...and not to build"; fi

print_test_section "N7: the fix: form each is told"
(
    # shellcheck source=../../plugins/agent/build/plugin.sh
    source "$REPO_ROOT/plugins/agent/build/plugin.sh" >/dev/null 2>&1
    _b=""; _build_records_instructions_v _b "$TEST_TEMP_DIR/r.txt"; printf 'N7b|%s\n' "${_b//$'\n'/ }"
    # shellcheck source=../../plugins/agent/test-author/plugin.sh
    source "$REPO_ROOT/plugins/agent/test-author/plugin.sh" >/dev/null 2>&1
    _t=""; _ta_records_instructions_v _t "$TEST_TEMP_DIR/r.txt"; printf 'N7|%s\n' "${_t//$'\n'/ }"
) > "$TEST_TEMP_DIR/n7.out" 2>/dev/null
assert_contains "[N7] build names the kind that must change: the test or design's part" "$(_l N7b n7.out)" "fix: <the kind that must change: change, design-part, issue-text, requirement or test; if you cannot tell which, each it could be (such as change or test), and say so in your words, not on this line; a list has spaces, commas, \"or\" or \"and\" between>"
assert_contains "[N7] test-author names the kind: the code or design's part" "$(_l N7 n7.out)" "fix: <the kind that must change: change, design-part, issue-text, requirement or test; if you cannot tell which, each it could be (such as change or test), and say so in your words, not on this line; a list has spaces, commas, \"or\" or \"and\" between>"

print_test_section "N13-N14: the test folders list, and fix: design"
(
    source "$REPO_ROOT/scripts/lib/test-paths.sh"
    X="$TEST_TEMP_DIR/r13"; mkdir -p "$X/.zbuild"; printf 't[ab]/*\nspec\\x/*\n' > "$X/.zbuild/test-paths.txt"
    zb_test_path_regexes_json_v rx "$X"
    echo "N13|$(jq -c '[.[] as $r | "ta/x.sh", "tc/x.sh", "specx/y" | test($r)] ' <<< "$rx" 2>&1)"
) > "$TEST_TEMP_DIR/n13.out" 2>/dev/null
assert_eq "[N13] read as bash reads them: ta yes, tc no, spec\\x matches specx" "[true,false,false,false,false,true]" "$(_l N13 n13.out)"
(
    source "$REPO_ROOT/core/plugin-registry/registry.sh"; source "$REPO_ROOT/plugins/agent/review-lens/plugin.sh"
    zb_test_lens_jobs n14 >/dev/null 2>&1
    route_to_model() { zb_test_lens_check_answer "$2" && return 0
        zb_test_lens_lines '{"score":4,"findings":[{"severity":"medium","category":"logic","fix":"design","introduced":true,"file":"tests/unit/guard-test.sh","quote":"guard line","message":"DESIGN-WORD-TEST-FILE","trigger":"a caller runs it","accepted_if":"a"}]}' "$2"; }
    A="$TEST_TEMP_DIR/art14/artifacts"; mkdir -p "$A"; printf 'diff --git a/core/x.sh b/core/x.sh\n+one line\n' > "$A/diff.patch"
    # What a finding about the quoted test file is about (audit D5/F22): its test record.
    zb_rec_new_v _nt "$A/test-author-output.json" test-author test TAGARD "the guard test" '{"type":"test-file","file":"tests/unit/guard-test.sh","requirements":[]}' > /dev/null
    zb_test_change_record "$A" > /dev/null
    ( cd "$R" && ZBUILD_CURRENT_STAGE=lens-n14 _TPL_STAGE_FAIL_ON_lens_n14="medium high critical" \
        _review_lens_run_inner n14 "" "$A/diff.patch" "$A/lens-n14-output.json" "$A" ) >/dev/null 2>&1
    echo "N14|$(jq -r '[.records[]? | select(.kind == "finding" and .fields.fix == "test") | .text] | join(" ")' "$A/lens-n14-output.json" 2>/dev/null)"
) > "$TEST_TEMP_DIR/n14.out" 2>/dev/null
assert_contains "[N14] a fix: design finding about a test file goes to test-author" "$(_l N14 n14.out)" "DESIGN-WORD-TEST-FILE"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
