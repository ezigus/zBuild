#!/usr/bin/env bash
# tests/unit/hydrate-issue-texts-test.sh — hydrate reads the issue and keeps
# its texts (audit D2/D3, decided with the user 2026-12-14; ADR-077 §2).
#
# Why: intake fetched the issue and kept its texts in its own records, so it
# had to run on every run to see whether the issue changed. Now hydrate, with
# no model call, reads the issue's title and body (never its comments) at the
# start of every run and keeps each new version as an issue-text record of its
# own; intake sees issue-text, so a changed text is what wakes it. Hydrate also
# refuses a closed issue and an issue it cannot read, as intake did.
#
# H1 [change] an issue run: one current issue-text record, its parts the title
#    then the body's parts; the issue's words are read from those records
#    (earlier_issue_text) and hydrate's result carries no copy of them (#2680);
#    the issue is read for its title and body only, never its comments
# H2 [change] the same text on the next run: no new record
# H3 [change] an edited body: a new current record, the old one superseded;
#    the issue's words read are the new ones
# H4 [change] a closed issue is refused: the run's words name the override,
#    no record is written, hydrate ends misconfigured (rc 1)
# H5 [change] an issue that cannot be read ends hydrate unavailable (rc 1)
# H6 [change] a run with no issue (--goal): its goal is the run's text, kept
#             ([guard] one of blank space is no goal: it keeps none)
#    the same way (form goal; on the first run all of it is new, so intake runs
#    on it), with no call to GitHub; the same goal again is kept
# H7 [change] an issue that cannot be read, on an offline smoke run
#    (ZBUILD_ISSUE_ALLOW_PLACEHOLDER=1): hydrate goes on; a placeholder is not
#    the issue's words, so it is never kept as a text — the texts kept stay as
#    they are — and the result says the issue read is a placeholder, naming
#    the stand-in it made (data.placeholder, #2680)
# H8 [change] (#2592) an issue past one argument's limit is kept whole, and
#    read back from the records
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "hydrate reads the issue and keeps its texts (audit D2/D3)"
setup_test_env "hydrate-issue-texts"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events" ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_CURRENT_STAGE=hydrate ZBUILD_RESUME=0 ZBUILD_RUN_ID=run-h ZBUILD_STAGE_TRY=1
export ZBUILD_PLUGINS_ROOT="$REPO_ROOT/plugins"
# shellcheck source=../lib/gh-issue-fake.sh
source "$REPO_ROOT/tests/lib/gh-issue-fake.sh"
# shellcheck source=../../plugins/tool/hydrate/plugin.sh
source "$REPO_ROOT/plugins/tool/hydrate/plugin.sh"
# A repository with no remote: hydrate's fetch of saved work has nothing to do.
REPO="$(setup_git_temp_repo hydrate-issue-repo)"
SD="$TEST_TEMP_DIR/state"; A="$SD/artifacts"; mkdir -p "$A"
export ZBUILD_ARTIFACT_DIR="$A" MOCK_GH_LOG="$TEST_TEMP_DIR/gh.log"
REC="$A/hydrate-records.json"
_hy() { : > "$MOCK_GH_LOG"; ( cd "$REPO" && hydrate_run hydrate "$SD/pipeline-state.json" ) > "$TEST_TEMP_DIR/hy.out" 2>&1; HY_RC=$?; }
_texts() { jq -r '[.records[]? | select(.kind == "issue-text") | "\(.id) \(.state)"] | join(", ")' "$REC" 2>/dev/null; }
# shellcheck source=../../scripts/lib/earlier-output.sh
source "$REPO_ROOT/scripts/lib/earlier-output.sh"
_words() { ( unset ZBUILD_STAGE_INPUTS ZBUILD_STATE_DIR ZBUILD_ARTIFACT_DIR; earlier_issue_text "$A" ) 2>/dev/null; }
_cur_parts() { jq -c '[.records[]? | select(.kind == "issue-text" and .state == "current") | .fields.parts][0]' "$REC" 2>/dev/null; }

print_test_section "H1: an issue run keeps the issue's text"
ZBUILD_ISSUE="$(zb_test_issue)"; export ZBUILD_ISSUE
_set_gh_mock "Read the flag once" $'The tool reads --flag.\n\n- it keeps the value\n- it prints it with -h' 0
_hy
assert_eq "[H1] hydrate ran" "0" "$HY_RC"
assert_eq "[H1] one current issue-text record, hydrate's" "HYTEXT-1 current" "$(_texts)"
assert_eq "[H1] its parts: the title, then the body's parts" \
    '["Read the flag once","The tool reads --flag.","- it keeps the value","- it prints it with -h"]' "$(_cur_parts)"
assert_eq "[H1] the issue's words, read from the records: its title, then its body's parts" \
    $'Read the flag once\n\nThe tool reads --flag.\n\n- it keeps the value\n\n- it prints it with -h' "$(_words)"
assert_eq "[H1] ...and hydrate's result carries no copy of them (#2680)" "none" "$(jq -r '.data.issue // "none" | if type == "string" then . else "a copy" end' "$A/hydrate-result.json" 2>/dev/null)"
assert_eq "[H1] the issue is read for its title and body only, never its comments" "1|0" \
    "$(grep -c -- '--json title,body$' "$MOCK_GH_LOG" || true)|$(grep -c comments "$MOCK_GH_LOG" || true)"

print_test_section "H2: the same text again"
_hy
assert_eq "[H2] no new record" "0|HYTEXT-1 current" "$HY_RC|$(_texts)"

print_test_section "H3: an edited body"
_set_gh_mock "Read the flag once" $'The tool reads --flag once.\n\n- it keeps the value' 0
_hy
assert_eq "[H3] a new current record; the old one superseded" "0|HYTEXT-1 superseded, HYTEXT-2 current" "$HY_RC|$(_texts)"
assert_eq "[H3] ...the issue's words read are the new ones" $'Read the flag once\n\nThe tool reads --flag once.\n\n- it keeps the value' "$(_words)"

print_test_section "H4: a closed issue is refused"
mv "$REC" "$TEST_TEMP_DIR/h3-records.json"
_set_gh_mock "x" "y" 0 CLOSED COMPLETED
_hy
assert_eq "[H4] hydrate ends misconfigured, rc 1" "1|misconfigured" "$HY_RC|$(jq -r '.outcome' "$A/hydrate-result.json" 2>/dev/null)"
assert_contains "[H4] the run says the issue is closed, and how to override" "$(cat "$TEST_TEMP_DIR/hy.out")" "ZBUILD_ALLOW_CLOSED_ISSUE"
assert_eq "[H4] no issue text kept" "" "$(_texts)"
assert_eq "[H4] the event says hydrate refused it" "1" "$(grep -c '"hydrate.refused.issue_closed"' "$ZBUILD_EVENTS_JSONL" || true)"

print_test_section "H5: an issue that cannot be read"
_set_gh_mock "x" "y" 1
_hy
assert_eq "[H5] hydrate ends unavailable, rc 1" "1|unavailable" "$HY_RC|$(jq -r '.outcome' "$A/hydrate-result.json" 2>/dev/null)"
assert_contains "[H5] ...saying it could not read the issue" "$(jq -r '.reason' "$A/hydrate-result.json" 2>/dev/null)" "could not read issue #$ZBUILD_ISSUE"

print_test_section "H7: a placeholder on an offline smoke run"
mv "$TEST_TEMP_DIR/h3-records.json" "$REC"
_set_gh_mock "x" "y" 1
ZBUILD_ISSUE_ALLOW_PLACEHOLDER=1 _hy
assert_eq "[H7] hydrate goes on; the issue's words it keeps stay as they are" "0|HYTEXT-1 superseded, HYTEXT-2 current" "$HY_RC|$(_texts)"
mv "$REC" "$TEST_TEMP_DIR/h7-records.json"
ZBUILD_ISSUE_ALLOW_PLACEHOLDER=1 _hy
assert_eq "[H7] with none kept, none is made; the result names the stand-in, and holds no copy of an issue" "0||GitHub issue #$ZBUILD_ISSUE|none" \
    "$HY_RC|$(_texts)|$(jq -r '"\(.data.placeholder)|\(.data.issue // "none" | if type == "string" then . else "a copy" end)"' "$A/hydrate-result.json" 2>/dev/null)"

print_test_section "H8: an issue past one argument's limit (#2592)"
mv "$REC" "$TEST_TEMP_DIR/h8-before-records.json"
{ printf 'Line one\n\n'; dd if=/dev/zero bs=1045000 count=1 2>/dev/null | LC_ALL=C tr '\0' x; printf '\n'; } > "$TEST_TEMP_DIR/big-body.txt"
_set_gh_mock "A long issue" "" 0; export MOCK_GH_ISSUE_BODY_FILE="$TEST_TEMP_DIR/big-body.txt"
_hy
_w8="$(_words)"
assert_eq "[H8] the issue is kept and read back whole, whatever its size" "0|A long issue|Line one|yes" \
    "$HY_RC|${_w8%%$'\n'*}|$(sed -n 3p <<< "$_w8")|$( (( ${#_w8} > 1045000 )) && echo yes || echo "no: ${#_w8}")"
unset MOCK_GH_ISSUE_BODY_FILE

print_test_section "H6: a run with no issue"
mv "$REC" "$TEST_TEMP_DIR/h7b-records.json"
# The fake gh stays installed, so a call to GitHub would be logged.
unset MOCK_GH_ISSUE_TITLE MOCK_GH_ISSUE_BODY; : > "$MOCK_GH_LOG"; export ZBUILD_ISSUE=0
export ZBUILD_GOAL=$'Do the thing\n\nKeep the exit code.'
_hy
assert_eq "[H6] the goal kept as one current text, no call to GitHub" "0|HYTEXT-1 current|" "$HY_RC|$(_texts)|$(cat "$MOCK_GH_LOG" 2>/dev/null)"
assert_eq "[H6] ...its form goal, its parts the goal's" 'goal|["Do the thing","Keep the exit code."]' \
    "$(jq -r '[.records[] | select(.kind == "issue-text" and .state == "current")][0] | "\(.fields.form)|\(.fields.parts | tojson)"' "$REC" 2>/dev/null)"
_hy
assert_eq "[H6] the same goal again: kept" "0|HYTEXT-1 current" "$HY_RC|$(_texts)"
# [guard] A goal of only blank space is no goal: no text is kept for it (review).
mv "$REC" "$TEST_TEMP_DIR/h6-records.json"
export ZBUILD_GOAL=$'   \n  '
_hy
assert_eq "[H6] a goal of blank space keeps no text" "0|" "$HY_RC|$(_texts)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
