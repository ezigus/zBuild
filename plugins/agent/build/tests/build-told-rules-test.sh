#!/usr/bin/env bash
# plugins/agent/build/tests/build-told-rules-test.sh — what build is told
# matches what its checks refuse, on any repository (ADR-069 §5).
#
# TB1 [file rule] the prompt holds one file rule, the one the step trace
#     enforces: only files a design step's areas hold, none in the test folders
# TB2 [paths] the prompt says what the checks refuse — env files, a secret in
#     a file's content, .git/, outside the repository, the repository's private
#     paths — on a repository whose own rules file says none of it, as the
#     model receives it: through the redaction, which hides those names
# TB3 [step SPECs] each step's record, drawn once under Records, names the
#     SPECs it serves; each is drawn in full, a done one saying so (ADR-067 §2)
# TB4 [wrong step] a wrong step goes to design: build's prompt says so, and the
#     step judge does not take "the step is wrong" as not needed
# TB5 [test wrong] a try that changes nothing, with a red acceptance test whose
#     finding it answered not-mine, fix: test, is not refused for that test;
#     a closed finding's answer, a fix: design-part, or another test is refused
# TB6 [same rules] build is given the rules its step judge judges an answer by,
#     word for word the judge's; neither prompt states one of those rules
#     anywhere else (ADR-067 §7)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
# shellcheck source=../../../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../../../tests/lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
# shellcheck source=../../../../tests/lib/judged-section.sh
source "$REPO_ROOT/tests/lib/judged-section.sh"
print_test_header "build is told every rule its checks refuse it by"
setup_test_env "plugin-build-told-rules"

export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$ZBUILD_EVENTS_DIR/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$ZBUILD_EVENTS_DIR"
export ZBUILD_RUN_ID="build-told-$$" ZBUILD_STAGE_TRY=1 ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
ZBUILD_ISSUE="$(zb_test_issue)"; export ZBUILD_ISSUE
# shellcheck source=../plugin.sh
source "$REPO_ROOT/plugins/agent/build/plugin.sh"
export ZBUILD_CURRENT_STAGE=build
# shellcheck source=../../../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
set +e
# The model, at its binary: build's call (its prompt names its reply file) has
# its first prompt kept and writes MOCK_REPLY there; the step judge's call has
# its prompt kept, and each answer holds.
export MOCK_REPLY="" ZB_T="$TEST_TEMP_DIR"
mkdir -p "$TEST_TEMP_DIR/bin"
export ZB_RR="$REPO_ROOT"
mock_binary claude 'p="$(cat)"
rf="$(grep -m1 -oE "/[^ ]*/build-reply\.txt" <<< "$p")"
if [[ -n "$rf" ]]; then
    [[ -e "$ZB_T/prompt" ]] || printf "%s" "$p" > "$ZB_T/prompt"
    printf "%s\n" "$MOCK_REPLY" > "$rf"; r=$'"'"'done\nLOOP_COMPLETE'"'"'
else
    printf "%s" "$p" > "$ZB_T/jp"; r=""
    source "$ZB_RR/tests/lib/stage-fixtures.sh"; r="$(zb_test_marked_holds "$p" change)"
fi
jq -n --arg r "$r" "{result: \$r, usage: {input_tokens: 5, output_tokens: 5}}"'
export PATH="$TEST_TEMP_DIR/bin:$PATH"

# A repository with its own rules file, which says nothing of secrets or paths.
R="$TEST_TEMP_DIR/repo"; mkdir -p "$R/.zbuild" "$R/core" "$R/tests"
printf '## Rules\n- Keep each change small.\n' > "$R/.zbuild/rules.md"
printf 'vault/**\n' > "$R/.zbuild/private-paths"
printf 'name() { :; }\n' > "$R/core/name.sh"
printf '#!/usr/bin/env bash\n# [#%s/DSPRNT-1] the tool prints its name\nexit 1\n' "$ZBUILD_ISSUE" > "$R/tests/name-test.sh"
( cd "$R" && git init -q && git config user.email t@zbuild && git config user.name t && git add -A && git commit -q -m seed ) >/dev/null 2>&1
ZBUILD_RUN_START_COMMIT="$(git -C "$R" rev-parse HEAD)"; export ZBUILD_REPO_ROOT="$R" ZBUILD_RUN_START_COMMIT

DESIGN=$'DSPRNT: proposed — the tool prints its name\ntype: spec\ntag: code\nrequirements: RQPRNT-1\nparts: When: the tool runs\nparts: Then: it prints its name\n\nDSEXIT: proposed — the tool exits 0\ntype: spec\ntag: done\nrequirements: RQPRNT-1\nevidence: core/name.sh | name() { :; }\nparts: When: the tool runs\nparts: Then: it exits 0\n\nDSSTEP: proposed — print the name in name()\ntype: step\nareas: core/name.sh\nserves: DSPRNT-1 DSEXIT-1\nwork: the change — serves DSPRNT-1 DSEXIT-1'
STEP_NOT_NEEDED=$'BUSTEP: done — not needed: name() already prints the name\nstep: DSSTEP-1'
# <dir> — a run's artifacts folder: design's records, and test-author's finding
# about its red test (the test TT, the finding TF), as each stage's own writer makes them.
_art() {
    AD="$TEST_TEMP_DIR/$1/artifacts"; mkdir -p "$AD"
    zb_test_design "$AD" "$DESIGN" > /dev/null || echo "fixture: design refused" >&2
    TT=""; zb_rec_new_v TT "$AD/test-author-output.json" test-author test TANAME "the name test" '{"type":"test-file","file":"tests/name-test.sh","requirements":[]}' > /dev/null
    TF=""; zb_rec_new_v TF "$AD/test-author-output.json" test-author finding TAFAIL "tests/name-test.sh fails on the new code" "$(jq -cn --arg a "$TT" '{about: $a, fix: "change"}')" > /dev/null
    ZBUILD_ARTIFACT_DIR="$AD" zb_test_dispatch build "${AD%/*}" design   # its inputs and blocks, as the engine hands them on
}
# <message> <text> <words> — the words are not in the text.
_absent() { if [[ "$2" == *"$3"* ]]; then assert_fail "$1" "found: $3"; else assert_pass "$1"; fi; }
_try() { MOCK_REPLY="$1"$'\n\n'"$TT: holds — the name test"$'\n\nDSPRNT-1: holds — it is asked\n\nDSEXIT-1: holds — it is asked'; _build_stage_run_inner "" "$AD/design-output.json" "$AD/diff.patch" "$AD/build-output.json" "$AD" >/dev/null 2>&1; }

_art one
_try "$STEP_NOT_NEEDED"
P="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/prompt")"

# ── TB1 ──────────────────────────────────────────────────────────────────────
print_test_section "TB1: one file rule, the step trace's"
assert_contains "[TB1] build may change only files a design step's areas hold" "$P" "You change only files a step's areas hold"
_absent "[TB1] ...and is never told it may change any file outside the test folders" "$P" "You may change any file outside the test folders"
assert_contains "[TB1] ...and none in the test folders" "$P" "and none in the test folders (tests/*"

# ── TB2 ──────────────────────────────────────────────────────────────────────
print_test_section "TB2: what the checks refuse, whatever the rules file says"
# Redaction hides these names (ADR-004): build is told in words it keeps.
assert_contains "[TB2] an env file by its name" "$P" "An environment file (named dot-env, dot-env.*, *dot-env;"
assert_contains "[TB2] ...the ones that are not" "$P" "not dot-env.example, dot-env.sample, dot-env.template, dot-env.dist, dot-env.*.example)"
assert_contains "[TB2] a secret in a file's content" "$P" "a secret, credential, token or private key in any file you change, is refused"
assert_contains "[TB2] .git/ and outside the repository" "$P" "a path outside the repository or inside its git folder"
assert_contains "[TB2] the repository's own private paths, from its list" "$P" "or on the repository's private list (each such path is shown to you as <private>)"

# ── TB3 ──────────────────────────────────────────────────────────────────────
print_test_section "TB3: each step lists the SPECs it serves"
# Its own run, with the engine's blocks as a dispatch writes them.
( _art tb3; export ZB_T="$TEST_TEMP_DIR/tb3" ZBUILD_ARTIFACT_DIR="$AD"; mkdir -p "$ZB_T"; _try "$STEP_NOT_NEEDED" )
P3="$(cat "$TEST_TEMP_DIR/tb3/prompt")"; PW3="$(awk '/^## Records$/{on=1;next} /^## /{on=0} on' <<< "$P3")"
assert_contains "[TB3] the step lists the SPECs it serves, by id, in its record under Records" "$(grep -F -- "- DSSTEP-1 " <<< "$PW3")" "serves: [1] DSPRNT-1"
assert_eq "[TB3] ...a SPEC's words once in the prompt, under Records" "1|1" "$(grep -c 'the tool prints its name' <<< "$P3")|$(grep -c 'the tool prints its name' <<< "$PW3")"
assert_contains "[TB3] ...and a done one in full, with its parts, saying it is done" "$PW3" "- DSEXIT-1 (answer this): the tool exits 0; type: spec; tag: done"

# ── TB4 ──────────────────────────────────────────────────────────────────────
print_test_section "TB4: a wrong step goes to design"
assert_contains "[TB4] build's prompt sends a wrong step to design" "$P" "When a step is wrong, or cannot be done as written, say so as a finding about it"

# ── TB5 ──────────────────────────────────────────────────────────────────────
print_test_section "TB5: a red test answered not-mine, fix: test"
_kind() { jq -r '.data.build_kind // "" ' "$AD/build-output.json" 2>/dev/null; }
assert_eq "[TB5] control: a try that changes nothing, its test red and unanswered, is refused" "inert_build|unusable" "$(_kind)|$(jq -r .outcome "$AD/build-output.json")"
_art two
# The answer need not name the file: the finding it answers is about the test.
_try "$STEP_NOT_NEEDED"$'\n\n'"$TF: not-mine — the test is wrong: it exits 1 whatever the code does"$'\nfix: test'
assert_eq "[TB5] the answer is kept, not-mine, for the test" "not-mine|test" \
    "$(jq -r --arg i "$TF" '[.answers[]? | select(.id == $i)][-1] | "\(.state)|\(.fix)"' "$AD/build-output.json" 2>/dev/null)"
assert_eq "[TB5] the try is not refused for that test: it changed nothing, and is used" "empty_diff|pass" "$(_kind)|$(jq -r .outcome "$AD/build-output.json")"
_absent "[TB5] ...no finding says it still fails" \
    "$(jq -r '.records[]? | select(.state == "open") | .text' "$AD/build-output.json" 2>/dev/null)" "still fails"
# Only that test, only while that answer is current, and only fix: test.
_stillred() { jq -r '[.records[]? | select(.state == "open") | .text | select(contains("still fails"))] | join(" ")' "$AD/build-output.json" 2>/dev/null; }
zb_rec_move "$AD/test-author-output.json" test-author "$TF" closed '{"text": "the test is fixed"}' > /dev/null
_old="$TF"; TF=""; zb_rec_new_v TF "$AD/test-author-output.json" test-author finding TAFAIL "tests/name-test.sh fails on the new code again" "$(jq -cn --arg a "$TT" '{about: $a, fix: "change"}')" > /dev/null
zb_test_index_dir "$AD"
_try "$STEP_NOT_NEEDED"
assert_eq "[TB5] an answer to a finding since closed hands nothing on: the test red again is refused" "inert_build|unusable" "$(_kind)|$(jq -r .outcome "$AD/build-output.json")"
_art twofindings
_tf1="$TF"; TF=""; zb_rec_new_v TF "$AD/test-author-output.json" test-author finding TAFAIL "tests/name-test.sh fails a second check" "$(jq -cn --arg a "$TT" '{about: $a, fix: "change"}')" > /dev/null
zb_test_index_dir "$AD"
_try "$STEP_NOT_NEEDED"$'\n\n'"$_tf1: not-mine — the test is wrong: it exits 1 whatever the code does"$'\nfix: test\n\n'"$TF: fixed — the name is printed"$'\nquote: core/name.sh | name() { :; }'
assert_eq "[TB5] a test with another finding still build's is refused" "inert_build|unusable" "$(_kind)|$(jq -r .outcome "$AD/build-output.json")"
_art three
_try "$STEP_NOT_NEEDED"$'\n\n'"$TF: not-mine — the design must settle it: tests/name-test.sh pins the old name"$'\nfix: design-part'
assert_eq "[TB5] a not-mine answer for the design, naming the test, is refused" "inert_build|unusable" "$(_kind)|$(jq -r .outcome "$AD/build-output.json")"
# A second red test, no finding about it answered: it is still build's.
printf '#!/usr/bin/env bash\n# [#%s/DSPRNT-1] the tool prints its name, again\nexit 1\n' "$ZBUILD_ISSUE" > "$R/tests/again-test.sh"
git -C "$R" add -A >/dev/null 2>&1; git -C "$R" commit -q -m again >/dev/null 2>&1
ZBUILD_RUN_START_COMMIT="$(git -C "$R" rev-parse HEAD)"
_art four
_try "$STEP_NOT_NEEDED"$'\n\n'"$TF: not-mine — the test is wrong: tests/name-test.sh and tests/again-test.sh exit 1 whatever the code does"$'\nfix: test'
assert_eq "[TB5] the answer hands on its own test alone: another red test is refused" "inert_build|unusable" "$(_kind)|$(jq -r .outcome "$AD/build-output.json")"
assert_contains "[TB5] ...named as the one that still fails" "$(_stillred)" "tests/again-test.sh still fails"

# The step judge ran on the try that was not refused.
print_test_section "TB4: the step judge"
J="$(tr -s "[:space:]" " " < "$TEST_TEMP_DIR/jp" 2>/dev/null)"
assert_contains "[TB4] setup: the step judge ran" "$J" "Your job: for each answer to a step of the plan"
_absent "[TB4] the judge is not asked whether the step is wrong" "$J" "or is the step wrong"
assert_contains "[TB4] ...not needed means only that the code already does the step" "$J" "Not needed means only that the code already does what the step says: a reason that the step is wrong does not hold"

# ── TB6 ──────────────────────────────────────────────────────────────────────
print_test_section "TB6: build is given its step judge's rules"
_tb6="$(zb_test_judged_section "$TEST_TEMP_DIR/prompt")"
if [[ -n "${_tb6// }" ]]; then assert_pass "[TB6] build's prompt holds the rules its step judge judges an answer by"
else assert_fail "[TB6] build's prompt holds the rules its step judge judges an answer by" "no such section"; fi
assert_eq "[TB6] ...word for word the judge's" "$(zb_test_judged_section "$TEST_TEMP_DIR/jp")" "$_tb6"
assert_contains "[TB6] ...a wrong step not being not needed among them" "$_tb6" "a reason that the step is wrong does not hold"
# The rules' own words: a line that does something else, what not needed means,
# a reason that only says the tests pass, the step as it is now, a SPEC it breaks.
_TB6_W=("does something else" "Not needed means only" "tests pass" "as it is now" "breaks one of those SPECs" "does not do what the step says")
assert_eq "[TB6] neither prompt states one of those rules anywhere else" "|" \
    "$(zb_test_judged_words_outside "$TEST_TEMP_DIR/prompt" "${_TB6_W[@]}")|$(zb_test_judged_words_outside "$TEST_TEMP_DIR/jp" "${_TB6_W[@]}")"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
