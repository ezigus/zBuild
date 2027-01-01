#!/usr/bin/env bash
# tests/unit/test-author-told-rules-test.sh — what test-author is told matches
# what its checks refuse (ADR-069 §4).
#
# AR1 [done] the writer is told a [done] SPEC's test passes on the code from
#     before the change, as the before-run check refuses one that fails there
# AR2 [doc] the check is shown a [doc] SPEC and told a doc has no test: a
#     finding that a [doc] SPEC is untestable is refused; one that it is no doc
#     (it asks for behaviour a test can check) goes to design
# AR3 [moved] a tag the default branch already holds in a file is kept when the
#     branch moves its line within the file; a stale tag on a new line still
#     goes, and so does one moved into another file
# AR4 [real-tree] (ADR-012 §3) the writer is told a test never runs a lint over
#     the real checkout, and its own check refuses a test file of its that does,
#     naming the line: the try fails, as the suite's lint would fail it later
# AR5 [secret] (#2875) the writer is told the secret rule its check refuses by
# AR6 [same-rules] the writer is given the rules its check judges a test by,
#     word for word the check's, the trace rule among them; neither prompt
#     states one of those rules anywhere else (ADR-067 §7)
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
# shellcheck source=../lib/judged-section.sh
source "$REPO_ROOT/tests/lib/judged-section.sh"
print_test_header "test-author is told every rule its checks refuse it by"
setup_test_env "test-author-told-rules"
# shellcheck source=../../plugins/agent/test-author/plugin.sh
source "$REPO_ROOT/plugins/agent/test-author/plugin.sh"
export ZBUILD_CURRENT_STAGE=test-author ZBUILD_RUN_ID="told-rules-$$" ZBUILD_STAGE_TRY=1
ZBUILD_ISSUE="$(zb_test_issue)"; export ZBUILD_ISSUE
T1="$(acceptance_spec_tag DSEMPT-1)"; T2="$(acceptance_spec_tag DSKEEP-1)"

# The model, at its binary. The writing call (its prompt keeps the first) writes
# tests/a-test.sh: the code SPEC's test fails, the done SPEC's passes. The check
# (its prompts kept, in order) says each test record holds, and adds the lines
# in $ZB_T/check-extra.
export ZB_T="$TEST_TEMP_DIR" ZB_RR="$REPO_ROOT" T1 T2
mkdir -p "$TEST_TEMP_DIR/bin"
mock_binary claude 'p="$(cat)"; r="LOOP_COMPLETE"
source "$ZB_RR/tests/lib/test-helpers-repos.sh" >/dev/null 2>&1
if [[ "$p" == *"Your job: judge each test record"* ]]; then
    n=$(( $(cat "$ZB_T/checks" 2>/dev/null || echo 0) + 1 )); printf "%s" "$n" > "$ZB_T/checks"
    printf "%s" "$p" > "$ZB_T/check-prompt-$n"
    r="$(zb_test_check_ok "$p")"; [[ -s "$ZB_T/check-extra" ]] && r+=$'"'"'\n\n'"'"'"$(cat "$ZB_T/check-extra")"
elif [[ "$p" == *"carry no requirement'"'"'s tag"* || "$p" == *"judge every part of it against its test"* ]]; then
    r="$(zb_test_check_ok "$p")"
else
    [[ -e "$ZB_T/author-prompt" ]] || printf "%s" "$p" > "$ZB_T/author-prompt"
    zb_test_author_holds "$p"
    printf "#!/usr/bin/env bash\nprintf \"  ✗ %%s it holds\\\\n  ✓ %%s it holds\\\\n\" \"%s\" \"%s\"\nexit 1\n" "$T1" "$T2" > "$PWD/tests/a-test.sh"
    [[ -s "$ZB_T/lint-line" ]] && cat "$ZB_T/lint-line" >> "$PWD/tests/a-test.sh"
fi
jq -n --arg r "$r" "{result: \$r, usage: {input_tokens: 5, output_tokens: 5}}"'
export PATH="$TEST_TEMP_DIR/bin:$PATH"

DESIGN=$'DSEMPT: proposed — an empty input returns rc 1\ntype: spec\ntag: code\nrequirements: RQEMPT-1\nparts: When: the tool runs with no input\nparts: Then: it returns rc 1\n\nDSKEEP: proposed — a full input still returns rc 0\ntype: spec\ntag: done\nrequirements: RQEMPT-1\nevidence: README | seed\nparts: When: the tool runs with input\nparts: Then: it returns rc 0\n\nDSDOCS: proposed — the README says an empty input returns rc 1\ntype: spec\ntag: doc\nrequirements: RQEMPT-1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
# _run — a fresh run: main holds tests/c-test.sh with another piece of work's
# tag; the branch moves that line and adds one with a stale tag of this issue.
_run() {
    local d="$TEST_TEMP_DIR/run-$1"; R="$d/repo"; A="$d/state/artifacts"
    mkdir -p "$A" "$R/tests"
    ( cd "$R" && git init -q -b main . && git config user.email t@e.st && git config user.name t
      printf 'seed\n' > README
      printf '# setup\nassert_eq "[DSOTHR-3] the old check" 1 1\n# end\nassert_eq "[DSOTHR-4] a check moved here from another file" 1 1\n' > tests/c-test.sh
      git add -A && git commit -q -m seed ) >/dev/null 2>&1
    zb_fixture_repo_tests "$R"
    ( cd "$R" && { git add -A; git commit -q -m tests; git checkout -q -b work; }
      printf '# setup\n# end\nassert_eq "[DSOTHR-3] the old check" 1 1\nassert_eq "[DSGONE-1] a check of an earlier design" 1 1\n' > tests/c-test.sh
      printf 'assert_eq "[DSOTHR-4] a check moved here from another file" 1 1\n' > tests/d-test.sh
      : > tests/a-test.sh; git add -A && git commit -q -m moved ) >/dev/null 2>&1
    printf '{"schema_version":1}' > "$d/state/pipeline-state.json"
    zb_test_design "$A" "$DESIGN" > /dev/null || echo "fixture: design refused" >&2
    export ZBUILD_REPO_ROOT="$R" ZBUILD_EVENTS_JSONL="$d/events.jsonl"
    zb_test_dispatch test-author "$d/state" design   # its inputs and blocks, as the engine hands them on
    test_author_run test-author "$d/state/pipeline-state.json" >/dev/null 2>&1
}
_open() { jq -r --arg c "$1" '[.records[]? | select(.state == "open" and .fields.check == $c) | "\(.fields.about)|\(.fields.fix)"] | join(" ")' "$A/test-author-output.json" 2>/dev/null; }

_run one
AP="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/author-prompt" 2>/dev/null)"
CP="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/check-prompt-1" 2>/dev/null)"

# ── AR6 ──────────────────────────────────────────────────────────────────────
print_test_section "AR6: the writer and its check are given the same rules"
_js_w="$(zb_test_judged_section "$TEST_TEMP_DIR/author-prompt")"
_js_c="$(zb_test_judged_section "$TEST_TEMP_DIR/check-prompt-1")"
assert_eq "[AR6] the writer is given the rules its check judges a test by" "yes" "$([[ -n "${_js_w// }" ]] && echo yes || echo no)"
assert_eq "[AR6] ...word for word the check's" "$_js_c" "$_js_w"
_js_tr=""; zb_trace_rule_v _js_tr "a SPEC or a step's change" "a design part"
assert_contains "[AR6] ...the check's trace rule among them" "$_js_w" "$_js_tr"
# The rules' own words, one or more for each rule: an assertion that must fail,
# the false case and boundaries, an empty set, what a test traces to, one
# narrower than its SPEC, its sections, the sandbox its cleanup puts back.
_JS_W=("must not pass" "something ran" "is false" "boundar" "finds nothing" trace narrower "# Given" sandbox)
assert_eq "[AR6] the writer is told none of those rules anywhere else" "" "$(zb_test_judged_words_outside "$TEST_TEMP_DIR/author-prompt" "${_JS_W[@]}")"
assert_eq "[AR6] ...nor does its check judge by one it states anywhere else" "" "$(zb_test_judged_words_outside "$TEST_TEMP_DIR/check-prompt-1" "${_JS_W[@]}")"

# ── AR1 ──────────────────────────────────────────────────────────────────────
print_test_section "AR1: a [done] SPEC's test passes on the old code"
assert_contains "[AR1] setup: the done SPEC is shown, its record under Records" "$AP" "- DSKEEP-1 (answer this): a full input still returns rc 0; type: spec; tag: done"
assert_contains "[AR1] the writer is told its test must pass on the code from before the change" "$AP" \
    "the code from before this change already does this: its test must pass on that code, and after this change"
if [[ "$AP" == *"already does this: its test must pass after this change; it need not fail before"* ]]; then
    assert_fail "[AR1] ...never that it need not fail before" "the old words are there"
else assert_pass "[AR1] ...never that it need not fail before"; fi

# ── AR3 ──────────────────────────────────────────────────────────────────────
print_test_section "AR3: a moved line keeps its tag"
C="$(cat "$R/tests/c-test.sh")"
assert_contains "[AR3] the tag the default branch holds in the file stays on the moved line" "$C" 'assert_eq "[DSOTHR-3] the old check" 1 1'
if [[ "$C" == *"[DSGONE-1]"* ]]; then assert_fail "[AR3] control: a stale tag on a line the branch added still goes" "$C"
else assert_pass "[AR3] control: a stale tag on a line the branch added still goes"; fi
if [[ "$(cat "$R/tests/d-test.sh")" == *"[DSOTHR-4]"* ]]; then assert_fail "[AR3] ...as does a tag on a line moved into another file: the default branch holds it in no such file" "$(cat "$R/tests/d-test.sh")"
else assert_pass "[AR3] ...as does a tag on a line moved into another file: the default branch holds it in no such file"; fi

# ── AR2 ──────────────────────────────────────────────────────────────────────
print_test_section "AR2: a [doc] SPEC has no test; the check judges whether it is a doc"
assert_contains "[AR2] setup: the check judged" "$CP" "Your job: judge each test record"
assert_contains "[AR2] the check names the doc SPEC: its words and tag are its record's, under Records" "$CP" "DSDOCS-1"
assert_contains "[AR2] ...and told a doc has no test, and to judge whether it is one" "$CP" \
    "A SPEC tagged [doc] is a change to a doc: it has no test, and no finding asks for one. Judge whether it is a doc"
# The check calls the doc SPEC untestable: refused, asked again, never kept.
printf 'TACHCK: open — DSDOCS-1 cannot be proven by a test: it is prose — ACCEPTED IF: it names a behaviour\ncheck: untestable\nabout: DSDOCS-1\n' > "$TEST_TEMP_DIR/check-extra"
: > "$TEST_TEMP_DIR/checks"
_run two
assert_eq "[AR2] a finding that a doc SPEC is untestable is not kept" "" "$(_open validator:untestable)"
assert_contains "[AR2] ...the check is asked again, told why" "$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/check-prompt-2" 2>/dev/null)" \
    "DSDOCS-1 is a doc: it has no test"
# The check finds the doc SPEC asks for behaviour a test can check: design's.
printf 'TACHCK: open — DSDOCS-1 is not a doc: the tool'"'"'s rc on an empty input is behaviour a test can check — ACCEPTED IF: it is a code SPEC, or says only what the README says\ncheck: not-doc\nabout: DSDOCS-1\n' > "$TEST_TEMP_DIR/check-extra"
: > "$TEST_TEMP_DIR/checks"
_run three
assert_eq "[AR2] a doc SPEC that asks for behaviour is a finding for design" "DSDOCS-1|design-part" "$(_open validator:not-doc)"
assert_eq "[AR2] ...the try ends, its round going to design" "fail" "$(jq -r .outcome "$A/test-author-output.json" 2>/dev/null)"
assert_contains "[AR2] ...saying so" "$(jq -r .reason "$A/test-author-output.json" 2>/dev/null)" "DSDOCS-1 is tagged [doc] but asks for behaviour a test can check"
assert_eq "[AR2] ...and the round ends" "true" "$(jq -r .data.ends_round "$A/test-author-output.json" 2>/dev/null)"
# A code SPEC no test can prove still ends the round, saying only so.
printf 'TACHCK: open — DSEMPT-1 cannot be proven by a test: it is prose — ACCEPTED IF: it names a behaviour\ncheck: untestable\nabout: DSEMPT-1\n' > "$TEST_TEMP_DIR/check-extra"
: > "$TEST_TEMP_DIR/checks"
_run untestable
assert_eq "[AR2] control: a code SPEC no test can prove ends the round, its reason that alone" \
    "fail|DSEMPT-1 cannot be proven by any test — the SPEC must be rewritten" \
    "$(jq -r '"\(.outcome)|\(.reason)"' "$A/test-author-output.json" 2>/dev/null)"
# Nor a finding about a [doc] SPEC's test of any other kind.
printf 'TACHCK: open — DSDOCS-1 has no assertion — ACCEPTED IF: a test checks the README\ncheck: corresponds\nabout: DSDOCS-1\nquote: tests/a-test.sh | exit 1\n' > "$TEST_TEMP_DIR/check-extra"
: > "$TEST_TEMP_DIR/checks"
_run four
assert_eq "[AR2] a finding asking for a doc SPEC's test is not kept" "" "$(_open validator:corresponds)"
assert_contains "[AR2] ...the check is told it has none" "$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/check-prompt-2" 2>/dev/null)" \
    "DSDOCS-1 is a doc: it has no test"
# A check's finding is its own claim: one about a SPEC no test can prove and one
# that a SPEC is no doc are never taken for the same finding raised again.
_claim() { jq -nc "${ZB_REC_RULES_ARGS[@]}" --arg c "$1" "$ZB_REC_JQ"'{kind: "finding", fields: {type: "own-check", check: $c, about: "DSDOCS-1", fix: "design-part"}} | f_claim'; }
if [[ "$(_claim validator:untestable)" == "$(_claim validator:not-doc)" ]]; then
    assert_fail "[AR2] an untestable and a not-doc finding about one SPEC are two claims" "$(_claim validator:not-doc)"
else assert_pass "[AR2] an untestable and a not-doc finding about one SPEC are two claims"; fi

# ── AR4 ──────────────────────────────────────────────────────────────────────
print_test_section "AR4: a test never runs a lint over the real checkout"
assert_contains "[AR4] the writer is told a test never runs a lint over the real checkout" "$AP" \
    "A test never reads the real checkout, and never runs a lint over it: it runs a lint only on fixtures of its own; npm run lint runs each lint over the tree."
assert_contains "[#2875/AR5] the writer is told the secret rule its check refuses by" "$AP" \
    "No file you add or change in the test folders holds a secret-like value or is an environment file: a test makes a fake secret at run time from pieces, or its line carries the comment secret-scan:allow; a test makes the file it needs at run time, in its own temporary folder."
printf 'bash "$REPO_ROOT/scripts/lib/lint-adr-enforced-by.sh"\n' > "$TEST_TEMP_DIR/lint-line"
: > "$TEST_TEMP_DIR/check-extra"; : > "$TEST_TEMP_DIR/checks"
_run realtree
assert_eq "[AR4] a test file of its that lints the real checkout: the try fails" "unusable" "$(jq -r .outcome "$A/test-author-output.json" 2>/dev/null)"
assert_contains "[AR4] ...its finding names the line" \
    "$(jq -r '[.records[]? | select(.kind == "finding" and .state == "open") | .text] | join(" ")' "$A/test-author-output.json" 2>/dev/null)" \
    "tests/a-test.sh line 4 runs a lint over the real checkout"
: > "$TEST_TEMP_DIR/lint-line"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
