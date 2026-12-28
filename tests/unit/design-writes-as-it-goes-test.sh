#!/usr/bin/env bash
# tests/unit/design-writes-as-it-goes-test.sh — design writes its own output as
# it goes and does not do build's job (#2376, ADR-067 §2, ADR-069 §3, ADR-021).
#
# Why: in the #1801 and #1944 reruns (2026-10-13) design ran 61 then 31
# minutes in both runs and wrote no design.md. On #1801 its notes were a
# root-cause analysis of build's failing tests; on #1944 it read about 20 files
# end to end hunting an "exhaustive" scope. Its prompt never said to write early,
# and told it the ONLY file it may write is design.md — so not even its notes.
#
#   D1 [change] What you own opens with design's job: the decisions and the
#               acceptance contract, saved as it goes (its records, written to
#               its reply file: #2678); a finding a design change would fix is
#               design's, the others it leaves and does not investigate
#   D2 [change] design is not sent on an exhaustive read; since #2508 it lists
#               no files at all, so there is no scope to hunt for
#   D3 [change] design may write its notes file as well as its reply file
#   D4 [guard]  what the call wrote before it timed out is kept: its records
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "design writes its own output as it goes (#2376)"
setup_test_env "design-writes-as-it-goes"

# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh"
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=design
# The model writes its records to the file its prompt names, then returns
# MOCK_RC (124: its time ran out).
MOCK_RC=0 MOCK_TEXT="the first decision"
route_to_model() {
    printf '%s' "$2" > "$TEST_TEMP_DIR/design-prompt.txt"
    local _t; _t="$(grep -m1 -oE '/[^ ]*design-reply\.txt' <<< "$2")"
    printf '%s\n' "DSDECI: proposed — $MOCK_TEXT" 'type: decision' > "$_t"
    return "$MOCK_RC"
}
apply_scope_redaction() { cp "$1" "$2"; return 0; }

FIX="$TEST_TEMP_DIR/fix"; mkdir -p "$FIX"
git -C "$FIX" init -q && git -C "$FIX" config user.email t@t && git -C "$FIX" config user.name t
ARTIFACT_DIR="$FIX/state/artifacts"; mkdir -p "$ARTIFACT_DIR"
SCOPE_MANIFEST="$FIX/state/scope-manifest.md"; printf '+ ./\n' > "$SCOPE_MANIFEST"
export ZBUILD_REPO_ROOT="$FIX"

_design_stage_run_inner "$SCOPE_MANIFEST" "$ARTIFACT_DIR" >/dev/null 2>&1 || true
P="$(cat "$TEST_TEMP_DIR/design-prompt.txt" 2>/dev/null)"
FLAT="$(tr '\n' ' ' <<< "$P" | tr -s ' ')"

print_test_section "D1: the job, first"
_own="$(awk '/^## What you own/{f=1;next} f&&/^## /{exit} f' <<< "$P" | sed '/^[[:space:]]*$/d' | sed -n 1p)"
assert_contains "[D1] What you own opens with the job" "$_own" "Your job: write the plan"
assert_contains "[D1] ...saved as it goes" "$FLAT" "write it to this EXACT absolute path as you go"
assert_contains "[D1] ...what the file holds counts" "$FLAT" "What the file holds when your time runs out still counts"
assert_contains "[D1] a finding a design change would fix is design's" "$FLAT" "A finding is yours only if changing the plan would fix it."
assert_contains "[D1] design does not debug code" "$FLAT" "a bug in the code, a test that does not run, a lint failure — and do not investigate them"
# #2660's sweep: a finding of design's own (its check's none, fix: requirement)
# answered not-mine with a fix: line is refused: An answer to a finding of yours has no fix: line.
assert_contains "[D1] ...not-mine names the kind by a fix: line, but under a finding of design's own" "$FLAT" \
    "name it on a fix: line, except under a finding of yours, which has no fix: line: there, name it in your answer's words"

print_test_section "D2: no exhaustive read, and no file list to hunt for"
if grep -qiE "EXHAUSTIVE" <<< "$P"; then
    assert_fail "[D2] no exhaustive-enumeration instruction" "found"
else
    assert_pass "[D2] no exhaustive-enumeration instruction"
fi
if grep -qF '```scope' <<< "$FLAT"; then
    assert_fail "[D2] design is asked for no scope block (#2508)" "it still is"
else
    assert_pass "[D2] design is asked for no scope block (#2508)"
fi

print_test_section "D3: design may write its notes"
if grep -qF "The ONLY file you write is the design.md" <<< "$FLAT"; then
    assert_fail "[D3] no ban on the notes file" "found"
else
    assert_pass "[D3] no ban on the notes file"
fi
assert_contains "[D3] the only files are its reply file and the notes file" "$FLAT" "Do not write any file other than the file above and your notes file"

print_test_section "D4: what was written before a timeout is kept"
MOCK_RC=124 MOCK_TEXT="the decision written before the time ran out"; export ZBUILD_STAGE_TRY=2
_design_stage_run_inner "$SCOPE_MANIFEST" "$ARTIFACT_DIR" >/dev/null 2>&1 || true
assert_contains "[D4] the records written before the timeout are kept" \
    "$(jq -r '[.records[] | .text] | join("|")' "$ARTIFACT_DIR/design-output.json" 2>/dev/null)" "the decision written before the time ran out"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
