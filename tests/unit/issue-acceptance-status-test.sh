#!/usr/bin/env bash
# tests/unit/issue-acceptance-status-test.sh — issue-acceptance reads each
# requirement by its status, and says when it is not sure (#2304, ADR-069 §7).
#
# Why: a requirement marked "needs work (no code)" or "already done" is never
# run against the old code, so nothing mechanical checks it. issue-acceptance is
# the one place that does. It used to receive the raw acceptance block — tags
# like [done] that mean nothing to a reader — and could only answer pass or fail,
# so a judge that could not tell guessed.
#
# I1 [code] the judge reads every requirement with its status in plain words: a
#           code one says its test failed on the old code and passes now; a
#           no-code one says nothing checked it mechanically; a done one says
#           design claims the code already does it and names its evidence, which
#           the judge opens itself: no excerpt of the file is pasted (#2464,
#           ADR-067 §7). No raw [code]/[no-code]/[done] tag reaches it.
# I2 [code] a requirement the judge cannot tell is unmet, saying what it cannot
#           tell and what would settle it (#2571, ADR-067 §6); since #2679 its
#           judgements are records, so a line in the form before (UNSURE: …) is
#           a form problem, asked again, then the answer is unusable.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
# shellcheck source=../lib/intake-records-fixture.sh
source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"

print_test_header "issue-acceptance: requirements by status (#2304)"
setup_test_env "issue-acceptance-status"
_test_cleanup_hook() { cleanup_test_env; }

export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"; mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
export ZBUILD_RUN_ID=ia-status ZBUILD_STAGE_TRY=1

PLUGIN_DIR="$REPO_ROOT/plugins/agent/issue-acceptance"
# shellcheck source=../../plugins/agent/issue-acceptance/plugin.sh
export ZBUILD_CURRENT_STAGE=issue-acceptance   # the stage its code runs as (ADR-054)
source "$PLUGIN_DIR/plugin.sh" 2>/dev/null
# shellcheck source=../../scripts/lib/stage-result.sh
source "$REPO_ROOT/scripts/lib/stage-result.sh"
set +e

_IA_PROMPT="$TEST_TEMP_DIR/prompt.txt"
_IA_ANSWER=""
# The model is faked at the router's own wrapper (#2679: its call is the record take's).
_route_call_claude() { printf '%s' "${_ROUTE_PROMPT:-$*}" > "$_IA_PROMPT"; _ROUTE_RESPONSE="$_IA_ANSWER"; return 0; }

# A repository whose committed file differs from the working copy: the excerpt
# must come from HEAD. Line 50 carries a colour code the cleaner must strip.
_R="$TEST_TEMP_DIR/repo"; mkdir -p "$_R/scripts"
for _i in $(seq 1 100); do
    if [[ $_i -eq 50 ]]; then printf 'COMMITTED_LINE_50 \033[31mred\033[0m\n'; else printf 'line %d\n' "$_i"; fi
done > "$_R/scripts/x.sh"
(cd "$_R" && /usr/bin/git init -q && /usr/bin/git add -A \
    && /usr/bin/git -c user.email=t@t -c user.name=t commit -qm init) >/dev/null 2>&1
printf 'WORKING_COPY_ONLY\n' > "$_R/scripts/x.sh"
export ZBUILD_REPO_ROOT="$_R"

_setup() {
    _S="$TEST_TEMP_DIR/$1"; _A="$_S/artifacts"; local _in="$_S/inputs/artifacts"
    mkdir -p "$_A" "$_in"
    printf '{}' > "$_S/pipeline-state.json"
    # #2364: each input as its writer makes it, found by what it is.
    zb_test_issue_output "$_in" "Add the flag. Document it. Keep the parser." >/dev/null
    zb_test_requirements "$_in" '{"requirements":[{"id":"RQFLAG-1","text":"the flag is accepted"},{"id":"RQDOCS-1","text":"the docs name the flag"},{"id":"RQPARS-1","text":"the parser already reads flags"}]}' >/dev/null
    # Design's records (#2678), by design's own reply path.
    ZBUILD_RUN_ID=ia-status ZBUILD_STAGE_TRY=1 zb_test_design "$_in" $'DSFLAG: proposed — the flag is accepted\ntype: spec\ntag: code\nrequirements: RQFLAG-1\nparts: When: the CLI runs with the flag\nparts: Then: it is accepted\n\nDSFDOC: proposed — the flag is documented\ntype: spec\ntag: no-code\nrequirements: RQFLAG-1\nparts: When: the docs are read\nparts: Then: they document the flag\n\nDSPARS: proposed — the parser already reads flags\ntype: spec\ntag: done\nrequirements: RQFLAG-1\nevidence: scripts/x.sh | parse_flags\nparts: When: the parser runs\nparts: Then: it reads flags\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none' > /dev/null
    printf 'diff --git a/p.sh b/p.sh\n+flag=1\n' > "$_in/diff.patch"
    zb_test_test_run_output "$_in" pass 1 0 >/dev/null
    zb_test_stage_index "$_S/stage-inputs.json" "intake_records=$_in/intake-output.json" "hydrate_records=$_in/hydrate-output.json" "design_records=$_in/design-output.json" "diff_patch=$_in/diff.patch" "test_results=$_in/test-output.json"
    export ZBUILD_STAGE_INPUTS="$_S/stage-inputs.json" ZBUILD_ARTIFACT_DIR="$_A"
    zb_test_dispatch_blocks issue-acceptance "$_S" hydrate intake design test   # its blocks, Records among them
}
_res() { jq -r "$1" "$_A/issue-acceptance-output.json" 2>/dev/null || echo MISSING; }
_run() { : > "$_IA_PROMPT"; issue_acceptance_run "issue-acceptance" "$_S/pipeline-state.json" >/dev/null 2>&1; }

print_test_section "I1: each requirement in plain words, with its status"
_setup i1
HOLDS=$'RQFLAG-1: holds — the flag is accepted\n\nRQDOCS-1: holds — the docs name it\n\nRQPARS-1: holds — the parser reads it'
_IA_ANSWER="$HOLDS"
_run
_p="$(cat "$_IA_PROMPT")"
_p1="$(tr -s '[:space:]' ' ' <<< "$_p")"
assert_contains "[I1] a code requirement: its test failed on the old code and passes now" "$_p1" \
    "- tag code: its test failed on the old code and passes now"
assert_contains "[I1] a no-code requirement: nothing checked it, judge it yourself" "$_p1" \
    "- tag no-code: nothing checked it mechanically; judge it yourself, and say whether its tests would catch it broken"
assert_contains "[I1] a done requirement: the plan claims it, check the claim" "$_p1" \
    "- tag done: the plan says the code already does this; check the claim"
assert_contains "[I1] the requirement's own words reach the judge" "$_p1" "the parser already reads flags"
assert_contains "[I1] the done requirement's evidence is named" "$_p1" "scripts/x.sh | parse_flags"
assert_contains "[I1] ...with the file to open" "$_p1" "open the file and read the code around that text"
assert_eq "[I1] no line of the file is pasted (#2464)" "0" "$(grep -cE 'COMMITTED_LINE_50|WORKING_COPY_ONLY|line 45' <<< "$_p" || true)"
for _tag in '[code]' '[no-code]' '[done]'; do
    assert_eq "[I1] no raw $_tag tag reaches the judge" "0" "$(grep -cF "$_tag" <<< "$_p" || true)"
done

print_test_section "I2: what it cannot tell is unmet; the form before is refused"
_setup i2
_IA_ANSWER="$HOLDS"; _run
_p2="$(tr -s '[:space:]' ' ' <<< "$(cat "$_IA_PROMPT")")"
assert_eq "[I2] the prompt offers no UNSURE (#2571)" "0" "$(grep -cF "UNSURE" <<< "$_p2" || true)"
assert_contains "[I2] ...a requirement it cannot tell is unmet, saying what it cannot tell" "$_p2" \
    "If you cannot tell whether such a requirement is met, it is unmet: say in the finding what you cannot tell, and in its ACCEPTED IF what would settle it."
_setup i2b
_IA_ANSWER=$'RQFLAG-1: holds — accepted\nUNSURE: the docs | WHY: cannot tell\n\nRQPARS-1: holds — reads it'; _run
assert_eq "[I2] an UNSURE line, the form before, is refused: unusable" "unusable" "$(_res .outcome)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
