#!/usr/bin/env bash
# tests/unit/test-author-already-done-test.sh — test-author reports a [code]
# requirement the code from before the change already meets, instead of looking
# for a test that cannot fail there; the report, its quote checked in that
# code, ends the round with a finding for the requirement (ADR-069, amended
# 2026-11-14, #2543; ADR-021 §2).
#
# Why: on #1700 run 43617030653 DSPRB-2 was marked [code], but the old code
# already met it (its stat fallback returns a valid mode). test-author spent two
# whole calls — 79k characters of thinking — looking for a test that fails on
# the old code, wrote nothing, and two rounds were lost.
#
# D1 [change] the prompt says how to report such a requirement, in the
#             form the stage reads, and that the quote is checked there; it names
#             no other stage
# D2 [change] a report whose quote is in the code from before the change: the
#             stage fails, ends the round, and its finding says the old code
#             already does it, naming the evidence; the tests written for the
#             other requirements are committed; its own check is not run
# D3 [change] a report whose quote is not in that code is asked again once,
#             then kept, marked unchecked, with a note (ADR-077 §9), for its
#             check to judge: overturned, the rest of the reply is kept, no
#             finding goes to design, and the round goes on
# D4 [guard]  a report for a requirement not marked [code] changes nothing
# D5 [change] a reported requirement counts as handled for ending the call
# D6 [change] (#2677) the finding names the kind that must change: a design
#             part for a report that holds, or one kept unchecked that its
#             check confirms (ADR-068 §6)
# U1 [change] (#2474) a SPEC its check finds no test can prove ends the round:
#             the stage fails, its finding for design
# D7 [change] (review on #2569; #2677 step 4) it is test-author's record naming
#             the design part; design, which creates no design parts until
#             #2678, is not shown it yet
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/repo-tests-fixture.sh
source "$REPO_ROOT/tests/lib/repo-tests-fixture.sh"
print_test_header "test-author reports a requirement the old code already meets (#2543)"
setup_test_env "test-author-already-done"

# shellcheck source=../../plugins/agent/test-author/plugin.sh
source "$REPO_ROOT/plugins/agent/test-author/plugin.sh"
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=test-author
T2="$(acceptance_spec_tag DSSTAT-1)"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="already-done" ZBUILD_STAGE_TRY=1

# The author's model: writes DSSTAT-1's test (it fails on the old code, as a
# [code] test must) and writes ${REPLY_LINES} to its reply file (#2678: its
# records, in the record form).
route_to_model_loop() {
    local n; n=$(( $(cat "$TEST_TEMP_DIR/author-calls" 2>/dev/null || echo 0) + 1 ))
    printf '%s' "$n" > "$TEST_TEMP_DIR/author-calls"
    cp "$2" "$TEST_TEMP_DIR/author-prompt-$n"
    {
        printf '#!/usr/bin/env bash\n'
        printf 'assert_eq() { if [[ "$2" == "$3" ]]; then printf "  ✓ %%s\\n" "$1"; else printf "  ✗ %%s\\n" "$1"; return 1; fi; }\n'
        printf 'calls=2\n'
        printf 'assert_eq "%s exactly one stat runs" "1" "$calls" || exit 1\n' "$T2"
    } > "$R/tests/b-test.sh"
    [[ -n "${REPLY_LINES:-}" ]] && printf '%s\n' "$REPLY_LINES" > "$A/test-author-reply.txt"
    zb_test_author_holds "$(cat "$2")"
    _ROUTE_LOOP_TERMINATED_REASON="done_sentinel"
    _ROUTE_LOOP_LAST_RESPONSE="LOOP_COMPLETE"
    return 0
}
# test-author's own check: counts its calls, and agrees.
route_to_model() {
    printf 'x' >> "$TEST_TEMP_DIR/judge-calls"
    if [[ -n "${UNTESTABLE:-}" && "$2" == *"Your job: judge each test record"* ]]; then
        # U1: the check finds a SPEC no test can prove, and holds each test record it names.
        printf 'TACHCK: open — %s cannot be proven: nothing a test sees shows it — ACCEPTED IF: it names what a test can see\ncheck: untestable\nabout: %s\n\n' "$UNTESTABLE" "$UNTESTABLE"
        zb_test_check_ok "$2"; return 0
    fi
    zb_test_check_ok "$2"
    [[ -n "${CHECK_UNC:-}" ]] && printf '\n\n%s\n' "$CHECK_UNC"   # its answer to a finding kept unchecked
    return 0
}

_run() {
    rm -rf "$TEST_TEMP_DIR/run" "$TEST_TEMP_DIR"/author-* "$TEST_TEMP_DIR"/judge-*
    local d="$TEST_TEMP_DIR/run"; R="$d/repo"; A="$d/state/artifacts"
    mkdir -p "$A" "$R/tests" "$R/scripts"
    # The code from before the change: the fallback that already meets SPEC-1.
    printf '#!/usr/bin/env bash\nmode_of() { stat -f %%Lp "$1" 2>/dev/null || stat -c %%a "$1"; }\n' > "$R/scripts/x.sh"
    ( cd "$R" && git init -q -b main . && git config user.email t@e.st && git config user.name t \
        && : > tests/b-test.sh && git add -A && git commit -q -m seed ) >/dev/null 2>&1
    zb_fixture_repo_tests "$R"   # its test commands (ADR-078 §5), on main
    ( cd "$R" && git checkout -q -b work \
        && printf 'added_by_this_branch=1\n' >> scripts/x.sh && git commit -qam change ) >/dev/null 2>&1
    printf '{"schema_version":1}' > "$d/state/pipeline-state.json"
    zb_test_design "$A" $'DSMODE: proposed — the mode check returns a valid mode when the platform setting is wrong\ntype: spec\ntag: code\nrequirements: RQMODE-1\nparts: When: the mode check runs with the platform setting wrong for the host\nparts: Then: it returns a valid octal mode\n\nDSSTAT: proposed — the mode check runs stat once\ntype: spec\ntag: code\nrequirements: RQMODE-1\nparts: When: the mode check runs on an existing file\nparts: Then: exactly one stat runs\n\nDSDOCS: proposed — the docs list the probe\ntype: spec\ntag: no-code\nrequirements: RQMODE-1\nparts: When: the docs are read\nparts: Then: they list the probe\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none' > /dev/null
    export ZBUILD_REPO_ROOT="$R" ZBUILD_STATE_DIR="$d/state" ZBUILD_EVENTS_JSONL="$d/events.jsonl"
    zb_test_dispatch test-author "$d/state" design   # its inputs and blocks, as the engine hands them on
    test_author_run test-author "$d/state/pipeline-state.json" >/dev/null 2>&1
    RC=$?
    RES="$A/test-author-output.json"
    OUTCOME="$(jq -r '.outcome // "MISSING"' "$RES" 2>/dev/null || echo MISSING)"
    ENDS="$(jq -r '.data.ends_round // false' "$RES" 2>/dev/null || echo false)"
    # #2677: its findings are its own records, each naming who fixes it.
    FINDINGS="$(jq -r '.records[]? | select(.state == "open" or .state == "confirmed") | .text' "$A/test-author-output.json" 2>/dev/null || true)"
    FIXES="$(jq -r '[.records[]? | select(.state == "open" or .state == "confirmed") | .fields.fix // ""] | unique | join(" ")' "$A/test-author-output.json" 2>/dev/null || true)"
    JUDGED="$(cat "$TEST_TEMP_DIR/judge-calls" 2>/dev/null || true)"
    COMMITTED="$(git -C "$R" log --format=%s -1 -- tests/b-test.sh 2>/dev/null || true)"
    judge_base_release "$d/state" "$R" test >/dev/null 2>&1 || true
}

# _already_met_finding <SPEC> <quote> — test-author's finding for design: the SPEC is already met.
_already_met_finding() { printf 'TADONE: open — %s is already met by the code from before this change: when the first stat form fails it runs the other\nkind: finding\ntype: already-done\nabout: %s\nquote: scripts/x.sh | %s' "$1" "$1" "$2"; }
REPORT_OK="$(_already_met_finding DSMODE-1 'mode_of() { stat -f %Lp "$1" 2>/dev/null || stat -c %a "$1"; }')"
REPORT_NEW="$(_already_met_finding DSMODE-1 'added_by_this_branch=1')"

print_test_section "D1/D5: the prompt says how to report it"
REPLY_LINES="" _run
_AP="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/author-prompt-1" 2>/dev/null)"
assert_contains "[D1] the prompt gives the report's form" "$_AP" "DONE: open — <the SPEC's id> is already met by the code from before this change: <how>"
assert_contains "[D1] ...and its type, which its reader takes as written" "$_AP" "kind: finding type: already-done"
assert_contains "[D1] ...says not to write a test for it" "$_AP" "do not write a test for it"
assert_contains "[D1] ...and that the quote is checked in the code from before this change" "$_AP" "The quote is checked in that code"
assert_contains "[D5] a reported requirement counts as handled for ending the call" "$_AP" "has its assertion written to disk or a finding of yours says the code already meets it"

print_test_section "D2: a report whose quote is in the old code ends the round"
REPLY_LINES="$REPORT_OK" _run
assert_eq "[D2] the stage fails" "fail" "$OUTCOME"
# Audit C3 (ADR-054 §4, ADR-077): a judgement is no breakage — it exits 0; its
# finding waits on design (a non-zero exit would say it did not finish).
assert_eq "[D2] ...exit 0: it finished" "0" "$RC"
assert_eq "[D2] ...and ends the round" "true" "$ENDS"
assert_contains "[D2] the finding names the requirement" "$FINDINGS" "DSMODE-1"
assert_contains "[D2] ...says the old code already does it" "$FINDINGS" "already met by the code from before this change"
assert_contains "[D2] ...and names the evidence" "$(jq -r '.records[]? | select(.state == "open") | ((.history // [])[0].quote // .fields.quote) // empty' "$A/test-author-output.json" 2>/dev/null)" "scripts/x.sh | mode_of()"
assert_contains "[D2] the other requirement's test is committed" "$COMMITTED" "tests: acceptance assertions"
assert_eq "[D2] its own check is not run" "" "${JUDGED:-}"

print_test_section "D3: a quote not in the old code is a finding back to test-author"
# Decision: kept unchecked — the report is kept, marked unchecked; its check judges it.
_OLDQ='code-before: scripts/x.sh | mode_of() { stat -f %Lp "$1" 2>/dev/null || stat -c %a "$1"; }'
CHECK_UNC="TADONE-1: overturned — the fallback is not what DSMODE-1 asks"$'\nquote: '"$_OLDQ" REPLY_LINES="$REPORT_NEW" _run
assert_contains "[D3] the report is kept unchecked, with a note saying why" "$(jq -r '.reason // ""' "$RES" 2>/dev/null)" \
    "TADONE's quote is not a whole line of scripts/x.sh as it was before this change: added_by_this_branch=1 — copy one line of it, whole — kept, marked unchecked"
assert_eq "[D3] ...its check overturns it: no report record stays open" "0" "$(grep -c 'already met by the code from before' <<< "$FINDINGS" || true)"
assert_contains "[D3] ...and the overturned requirement's test is asked for" "$FINDINGS" "DSMODE-1: no test file this branch added or changed in the test folders writes its label"
assert_eq "[D3] ...and does not end the round" "false" "$ENDS"
assert_eq "[D3] ...and keeps no finding for the design" "0" "$(grep -c 'design' <<< "$FIXES" || true)"
assert_contains "[D3] ...and the rest of the reply is kept: the other requirement's test is committed" "$COMMITTED" "tests: acceptance assertions"

print_test_section "D4: a report for a requirement not marked [code]"
REPLY_LINES="$(_already_met_finding DSDOCS-1 'mode_of() { stat -f %Lp "$1" 2>/dev/null || stat -c %a "$1"; }')" _run
assert_eq "[D4] it does not end the round" "false" "$ENDS"

print_test_section "D6: who fixes the finding"
REPLY_LINES="$REPORT_OK" _run
assert_eq "[D6] a report that holds is a design part's to fix" "design-part" "$FIXES"
CHECK_UNC="TADONE-1: confirmed — the fallback already gives a valid mode"$'\nquote: '"$_OLDQ" REPLY_LINES="$REPORT_NEW" _run
assert_eq "[D6] ...one kept unchecked that its check confirms is a design part's too, and ends the round" "design-part|true" "$FIXES|$ENDS"

print_test_section "U1: a SPEC no test can prove ends the round"
# (#2474, ADR-021 §2, ADR-069 §4; was gwt-judges-test.sh T8.)
UNTESTABLE=DSSTAT-1 REPLY_LINES="" _run
assert_eq "[U1] the check finding a SPEC no test can prove: the stage fails" "fail" "$OUTCOME"
assert_eq "[U1] ...and ends the round, for design" "true|design-part" "$ENDS|$FIXES"
assert_eq "[U1] ...exit 0: it finished (audit C3)" "0" "$RC"

print_test_section "D7: the finding reaches design"
REPLY_LINES="$REPORT_OK" _run
assert_contains "[D7] it is test-author's record" "$FINDINGS" "DSMODE-1 is already met by the code from before this change"
assert_eq "[D7] ...naming the design part" "design-part" "$FIXES"
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh"
# shellcheck source=../../core/pipeline/template.sh
source "$REPO_ROOT/core/pipeline/template.sh"
# shellcheck source=../../core/state/resume.sh
source "$REPO_ROOT/core/state/resume.sh"
# shellcheck source=../../core/pipeline/state_helpers.sh
source "$REPO_ROOT/core/pipeline/state_helpers.sh"
# shellcheck source=../../core/pipeline/input-resolve.sh
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
S7="$TEST_TEMP_DIR/run/state"
init_state "$S7/pipeline-state.json" run-1 7 >/dev/null 2>&1
export ZBUILD_ARTIFACT_DIR="$A"
_TPL_STAGES=(design test-author build)
_update_stage_status "$S7/pipeline-state.json" design complete
_update_stage_status "$S7/pipeline-state.json" test-author complete
_idx7="$(_inputs_resolve_stage design "$REPO_ROOT/plugins" "$S7")"
# #2677 step 4: a finding goes to the creators of the kind it names; design
# creates the design parts (#2678), so it is shown test-author's finding.
assert_contains "[D7] design, which creates the design parts, is shown it" \
    "$(_stage_block_previous_work design "$S7" "$REPO_ROOT/plugins" "$_idx7" "" "$REPO_ROOT/config/stages/design.yaml")" \
    "DSMODE-1 is already met by the code from before this change"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
