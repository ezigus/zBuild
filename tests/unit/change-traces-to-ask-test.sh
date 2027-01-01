#!/usr/bin/env bash
# tests/unit/change-traces-to-ask-test.sh — everything a stage adds traces to
# something that asks for it (#2575, ADR-067 §1, ADR-069; #2678: test-author's
# check judges its test records, the untagged lines of each beside it).
#
# Why: #1764 run 44782866204 — a config/shape-change-paths.txt line came from a
# design step that had since been removed, and nothing undid it. The check said
# to add a test, and test-author added one that pins a change nothing asks for.
#
# A1 [code] build's prompt: every change traces to a design step (a failing
#           test is fixed in a step's files, or handed to design: amended
#           2026-12-14, ADR-069 §3); what a step that was removed built is undone
# A2 [code] test-author's prompt: every test and assertion traces to a SPEC or
#           a step's change, in the rule its check holds (ADR-067 §7); a
#           test for a change no SPEC asks for is not test-author's — it answers
#           not mine
# A3 [code] test-author's check is shown an untagged assertion its branch added,
#           and its finding that no SPEC or step asks for it (check: unasked,
#           quoting the line) keeps the try from passing
# A4 [guard] an untagged assertion the check says holds is no finding
# A5 [guard] an assertion tagged with a SPEC is not shown as untagged
# A6 [code]  every untagged line is shown — 35 across two files, one of them a
#            test file holding no SPEC's tag: each test file the branch changes
#            is a test record its check judges
# A7 [code]  a second try with the same lines makes no call: the verdict is kept
# A8 [code]  a test record the check leaves unanswered, asked again, ends the
#            check unusable
# A9 [code]  the check is shown the design's steps
# A10 [code] the check is told that a helper's line a tagged assertion calls
#            traces to that assertion's SPEC
# A11 [code] an assertion the default branch already has, that only lost its
#            stale tag, is not shown
# A12 [code] an `expect=` variable, or `$assert_ok`, is not a check line
# A13 [code] a test file whose name holds `=` is read like any other
# AG1 [code] the check is told a setup guard — a line that fails only when a
#            tagged test's setup did not happen — is part of that test
# A14 [code] an unasked line's finding stands on the next try: the unchanged
#            test record is not judged again until it changes
# (A15, A16, AG2: the check's answers are records — a step is named by its id,
#  and no answer file is kept beside the result.)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/repo-tests-fixture.sh
source "$REPO_ROOT/tests/lib/repo-tests-fixture.sh"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
print_test_header "everything a stage adds traces to an ask (#2575)"
setup_test_env "change-traces-to-ask"
export ZBUILD_RUN_ID="traces-to-ask" ZBUILD_STAGE_TRY=1

print_test_section "A1: build's prompt"
# shellcheck source=../../plugins/agent/build/lib/prompt.sh
source "$REPO_ROOT/plugins/agent/build/lib/prompt.sh"
_bp="$(_build_compose_instructions | tr -s '[:space:]' ' ')"
assert_contains "[A1] every change traces to a design step" "$_bp" \
    "Everything here must trace to a step of the plan."
assert_contains "[A1] ...a finding's fix that needs another file goes to design" "$_bp" \
    "when its fix needs another file, raise a finding (fix: design-part)"
assert_contains "[A1] ...what a removed step built is undone" "$_bp" \
    "When a step is gone from the plan, undo what you changed for it"
assert_contains "[A1] ...unless the current design's steps now name it" "$_bp" \
    "undo what you changed for it, unless the plan's current steps now name it"

# shellcheck source=../../plugins/agent/test-author/plugin.sh
source "$REPO_ROOT/plugins/agent/test-author/plugin.sh"
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=test-author
T1="$(acceptance_spec_tag DSEMPT-1)"

# The author's model writes tests/a-test.sh: the SPEC's tagged assertion, then
# the line in $EXTRA (none when empty).
EXTRA=""
route_to_model_loop() {
    local n; n=$(( $(cat "$TEST_TEMP_DIR/author-calls" 2>/dev/null || echo 0) + 1 ))
    printf '%s' "$n" > "$TEST_TEMP_DIR/author-calls"
    cp "$2" "$TEST_TEMP_DIR/author-prompt-$n"
    {
        printf '#!/usr/bin/env bash\n'
        printf 'printf "  ✗ %%s it holds\\n" "%s"\n' "$T1"
        [[ -n "$EXTRA" ]] && printf '%s\n' "$EXTRA"
        printf 'exit 1\n'
    } > "$R/tests/a-test.sh"
    [[ -n "${AUTHOR_HOOK:-}" ]] && "$AUTHOR_HOOK"
    zb_test_author_holds "$(cat "$2")"
    _ROUTE_LOOP_TERMINATED_REASON="done_sentinel"; _ROUTE_LOOP_LAST_RESPONSE="LOOP_COMPLETE"
    return 0
}
# test-author's check: each untagged line it is shown is kept; it answers each
# test record marked under Records by VERDICT — holds, unasked (a finding for
# each of its file's lines), or nothing.
VERDICT="unasked"
route_to_model() {
    [[ "$2" == *"Your job: judge each test record"* ]] || return 1
    printf '%s' "$2" > "$TEST_TEMP_DIR/unasked-prompt"; printf 'x' >> "$TEST_TEMP_DIR/unasked-calls"
    local l f sec=0 re='^- (TA[A-Z0-9]+-[0-9]+) \([^)]*answer this[^)]*\):.*; file: ([^;]+)'; local -A rid=()
    while IFS= read -r l; do [[ "$l" =~ $re ]] && rid[${BASH_REMATCH[2]}]="${BASH_REMATCH[1]}"; done <<< "$2"
    if [[ "$VERDICT" == holds ]]; then for f in "${!rid[@]}"; do printf '%s: holds — it holds\n\n' "${rid[$f]}"; done; fi
    while IFS= read -r l; do
        [[ "$l" == "THEIR CHECKS WITH NO TAG, by file:" ]] && { sec=1; continue; }
        (( sec )) || continue
        [[ -z "$l" || "$l" == "## "* ]] && break
        if [[ "$l" =~ ^\ \ ((tests/[^ ]+)\ line\ [0-9]+):\ (.*)$ ]]; then
            printf '%s\n' "${BASH_REMATCH[1]}" >> "$TEST_TEMP_DIR/unasked-keys"
            [[ "$VERDICT" == unasked ]] && printf 'TACHCK: open — %s: no SPEC or step asks for it — ACCEPTED IF: the line is taken out\ncheck: unasked\nabout: %s\nquote: %s | %s\n\n' \
                "${BASH_REMATCH[1]}" "${rid[${BASH_REMATCH[2]}]:-}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}"
        fi
    done <<< "$2"
    return 0
}

STEPS=""
SEED_HOOK=""
_run() {
    rm -rf "${TEST_TEMP_DIR:?}/run" "${TEST_TEMP_DIR:?}"/author-* "${TEST_TEMP_DIR:?}"/unasked-*
    local d="$TEST_TEMP_DIR/run"; R="$d/repo"; A="$d/state/artifacts"
    mkdir -p "$A" "$R/tests" "$R/config"
    ( cd "$R" && git init -q -b main . && git config user.email t@e.st && git config user.name t \
        && printf 'scripts/lib/a.sh\n' > config/shape-change-paths.txt \
        && { [[ -z "$SEED_HOOK" ]] || "$SEED_HOOK"; } \
        && git add -A && git commit -q -m seed ) >/dev/null 2>&1
    zb_fixture_repo_tests "$R"   # its test commands (ADR-078 §5), on main
    git -C "$R" checkout -q -b work
    printf '{"schema_version":1}' > "$d/state/pipeline-state.json"
    zb_test_design "$A" $'DSEMPT: proposed — an empty input returns rc 1\ntype: spec\ntag: code\nrequirements: RQEMPT-1\nparts: When: it is given an empty input\nparts: Then: it returns rc 1'"$STEPS"$'\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none' > /dev/null
    zb_test_dispatch test-author "$d/state" design   # its blocks, Records among them
    _again
}
# _again — test-author's next try, over the same run.
_again() {
    local d="$TEST_TEMP_DIR/run"
    rm -f "$TEST_TEMP_DIR"/unasked-*
    export ZBUILD_REPO_ROOT="$R" ZBUILD_EVENTS_JSONL="$d/events.jsonl"
    test_author_run test-author "$d/state/pipeline-state.json" >/dev/null 2>&1
    OUTCOME="$(jq -r '.outcome // "MISSING"' "$A/test-author-output.json" 2>/dev/null || echo MISSING)"
    # Its check's open findings: "<check>|<quote>".
    FINDINGS="$(jq -r '.records[]? | select(.kind == "finding" and .state == "open") | "\(.fields.check)|\(((.history // [])[0].quote // .fields.quote) // "")"' "$A/test-author-output.json" 2>/dev/null || true)"
}
_keys() { cat "$TEST_TEMP_DIR/unasked-keys" 2>/dev/null; }
_calls() { local c; c="$(cat "$TEST_TEMP_DIR/unasked-calls" 2>/dev/null)"; printf '%s' "${#c}"; }

print_test_section "A2: test-author's prompt"
EXTRA=""; VERDICT=holds; _run
_ap="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/author-prompt-1" 2>/dev/null)"
_a2tr=""; zb_trace_rule_v _a2tr "a SPEC or a step's change" "a design part"
assert_contains "[A2] every test and assertion traces to a SPEC or a step's change, in its check's words" "$_ap" "$_a2tr"
# The not-mine word as the definitions have it, naming the one kind that must
# change — the change no SPEC asks for, taken out (audit B: a
# not-mine re-points by kind, never names a stage; ADR-069 §3).
_nw="$(jq -r '.answers[] | select(test("not"))' "$REPO_ROOT/config/records/finding.json")"
assert_contains "[A2] ...a test for a change no SPEC asks for is not yours: not mine, by kind" "$_ap" \
    "What you own is the tests the SPECs ask for: a finding that asks for a test of a change no SPEC asks for, answer $_nw with fix: change"

print_test_section "A3: the check refuses an untagged assertion nothing asks for"
EXTRA='assert_contains "lists the design plugin" "$(cat config/shape-change-paths.txt)" "plugins/agent/design/plugin.sh"'
VERDICT=unasked; _run
cp "$A/test-author-output.json" "$TEST_TEMP_DIR/../zz-a3-output.json" 2>/dev/null; cp "$TEST_TEMP_DIR/unasked-prompt" "$TEST_TEMP_DIR/../zz-a3-prompt.txt" 2>/dev/null
assert_contains "[A3] the check is shown the untagged line" "$(_keys)" "tests/a-test.sh line 3"
assert_contains "[A3] its finding that no SPEC asks for it stands, quoting the line" "$FINDINGS" "validator:unasked|tests/a-test.sh | assert_contains"
assert_eq "[A3] ...and the try does not pass" "no" "$([[ "$OUTCOME" == pass ]] && echo yes || echo no)"

print_test_section "A4: an untagged assertion the check says holds"
VERDICT=holds; _run
assert_eq "[A4] it is no finding: the try passes" "pass|" "$OUTCOME|$FINDINGS"

print_test_section "A5: a tagged assertion is not shown as untagged"
VERDICT=holds; EXTRA=""; _run
assert_eq "[A5] with only tagged assertions, the try passes" "pass" "$OUTCOME"
if grep -qF "tests/a-test.sh line 2" <<< "$(_keys)"; then
    assert_fail "[A5] ...and the tagged line was not shown as untagged" "it was"
else
    assert_pass "[A5] ...and the tagged line was not shown as untagged"
fi

print_test_section "A6/A7: every line shown, each record judged once"
_many() {
    local i
    for i in $(seq 1 20); do printf 'assert_eq "case %s" x x\n' "$i"; done >> "$R/tests/a-test.sh"
    for i in $(seq 1 15); do printf 'assert_eq "other %s" x x\n' "$i"; done > "$R/tests/b-test.sh"
}
VERDICT=holds; EXTRA=""; AUTHOR_HOOK=_many; _run
assert_eq "[A6] all 35 untagged lines are shown" "35" "$(_keys | sort -u | grep -c .)"
assert_eq "[A6] ...from both files, one of them holding no SPEC's tag" "15" "$(_keys | sort -u | grep -c '^tests/b-test.sh line')"
assert_eq "[A6] ...and the try passes" "pass" "$OUTCOME"
_again
assert_eq "[A7] the next try with the same lines makes no call, and still passes" "0|pass" "$(_calls)|$OUTCOME"
AUTHOR_HOOK=""

print_test_section "A8: a test record left unanswered"
VERDICT=""; EXTRA='assert_eq "unanswered" x x'; _run
assert_eq "[A8] asked again, then the try does not pass" "2|no" "$(_calls)|$([[ "$OUTCOME" == pass ]] && echo yes || echo no)"

print_test_section "A9/A10/AG1: the steps, helpers and setup guards"
STEPS=$'\n\nDSSTEP: proposed — rename the claim reader\ntype: step\nareas: scripts/lib/claim.sh\nserves: DSEMPT-1\nwork: the change — serves DSEMPT-1'
VERDICT=holds; EXTRA='assert_eq "reads the renamed claim reader" x x'; _run
_up="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/unasked-prompt" 2>/dev/null)"
assert_contains "[A9] the check is shown the design's steps" "$_up" "rename the claim reader"
assert_contains "[A10] a helper's line a tagged assertion calls traces to its SPEC" "$_up" \
    "A line in a helper that a tagged assertion calls traces to that assertion's SPEC."
assert_contains "[AG1] the check is told a setup guard belongs to the test it guards" "$_up" \
    "a line that only checks a tagged test's own setup happened is part of that test"
STEPS=""

print_test_section "A11: an old assertion that only lost its stale tag"
_seed11() { printf 'assert_eq "[DSOLDS-9] old check" x x\n' > tests/old-test.sh; }
_strip11() { printf 'assert_eq "old check" x x\n' > "$R/tests/old-test.sh"; }
SEED_HOOK=_seed11; AUTHOR_HOOK=_strip11; VERDICT=holds; EXTRA=""; _run
assert_eq "[A11] it is not shown" "0" "$(_keys | grep -c 'old-test.sh')"
SEED_HOOK=""; AUTHOR_HOOK=""

print_test_section "A12/A13: what is a check line, and odd file names"
_odd() { printf 'assert_eq "odd" x x\n' > "$R/tests/a=b-test.sh"; }
AUTHOR_HOOK=_odd; VERDICT=holds
EXTRA=$'expect="x"\nif $assert_ok; then :; fi'; _run
assert_eq "[A12] an expect= variable or \$assert_ok is not shown" "0" "$(_keys | grep -c 'a-test.sh')"
assert_contains "[A13] a file named with = is read" "$(_keys)" "tests/a=b-test.sh line 1"
AUTHOR_HOOK=""

print_test_section "A14: an unasked line's finding stands"
VERDICT=unasked; EXTRA='assert_eq "pins it" x x'; _run
_again
assert_eq "[A14] the next try, nothing changed: no call, the finding still open" "0|yes" \
    "$(_calls)|$(grep -q 'validator:unasked' <<< "$FINDINGS" && echo yes || echo no)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
