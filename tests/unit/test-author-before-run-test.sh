#!/usr/bin/env bash
# tests/unit/test-author-before-run-test.sh — test-author's model writes tests
# and runs nothing; test-author's own script then runs the test files that call
# created or changed on the code from before this change (#2445, ADR-068 §4).
#
# Why: #2442 had the model run its own tests — a model deciding for itself
# whether its tests fail, which nothing checked. A script runs them instead, and
# only what it finds sends test-author round again. The model is also shown, by
# script, which tests are already written, so a round with nothing to do ends at
# once (#1754 run 41249802310: test-author spent 10–15 minutes a round re-reading
# tests that were already right).
#
# B1 [change] the model is told to run nothing, and that its new and changed
#             test files are run afterwards on the code from before this change
# B2 [change] a [code] requirement's test that passes on that code is a finding
#             that ends the try unusable (#2460: the engine runs it again)
#             that goes back to the model, naming the requirement and the file;
#             still so when the rounds run out: outcome fail, the finding listed
# B3 [guard]  a test that fails there, as it must, is no finding: outcome pass
# B4 [change] a test file whose results name no test of its SPEC is a finding
#             that says only that: "<file> gave no result for it … no test's id
#             holds [<id>]" — never a guess at why (#2554, ADR-069, ADR-078 §5)
# B5 [change] only the files the call created or changed are run: a test file
#             it left as it was is not
# B6 [change] the prompt lists, found by script, each test file and the
#             requirements whose tag it already holds; a file holding none of
#             them is no requirement's test, and is not listed (#2508)
# B7 [change] the prompt says that when every requirement already has its test
#             and no finding is open, it confirms them and finishes
# B8 [change] a test path that leaves the repository (absolute, or with ..) is
#             never copied or run, nor listed in the prompt (review on #2446)
# B10 [change] the list names each requirement that needs a test and has none
#             found yet: "Not written yet: <ids>" (#2506; #1805 run 42556446368:
#             design added DSFSTG-3, the list showed it missing only by leaving it
#             out, and test-author's notes said all 16 were done)
# B9 [guard]  a changed [no-code] test that passes on the old code is no
#             finding: it need not fail there (review on #2446)
# B11 [change] a [done] requirement gets a test too (#2517, ADR-069): it is in the
#             prompt with its tag, its test must pass on the code before the
#             change and after (ADR-069 §4); a design whose every requirement is done still
#             calls the model; a [done] test that passes on the old code is no
#             finding, and one that fails there is (the old code is said to do it)
# B12 [change] #1764 run 43772987273: a file that runs to the end with failures
#             and tags its assertion [DSEMPT-1/2] gets the plain finding, whatever
#             its exit code, and no "stopped before" (#2554, ADR-069)
# B13 [change] text shaped like a tag that names more than one SPEC is a finding
#             naming the file, the line and the rule (#2554, ADR-069)
# B14 [change] two tags side by side in one label are a finding naming the line
#             (ADR-069); tags in two arguments of one line are not
# B16 [change] a test file the call created (not in git yet) is checked whole
# B17 [guard]  a line the default branch already has is other work's: two tags
#             or an odd tag there is no finding (ADR-069)
# B18 [guard]  test code that only mentions a tag is no finding: a grep for
#             '\[DSEMPT-1\]', a [[ … == DSEMPT-1 ]] test, the expected text of an
#             assertion naming another tag, another issue's [#9/DSEMPT-1]
# B19 [change] a committed line on the branch (test-author's try 2) is checked,
#             whatever the user's diff settings (mnemonicPrefix, an external
#             diff) — review on #2554
# B20 [change] at most 10 tag findings, then "and N more"
# B21 [change] (#2677) its findings are records: a file with an open finding is
#             run again; a cut-off try closes none; a passing try closes the
#             ones it fixed
# B22 [change] (#2677) a records file it cannot write ends the try broken
# B15 [change] the prompt says each tag names one SPEC, one per line, and an
#             assertion proving two SPECs is written twice (ADR-069)
# B23 [change] a test file runs on the old code with every test-folder file the
#             branch added, though this try left them as they were (#1602 run
#             51497239104: a helper the test sources was missing, the file died)
# B24 [change] a finding that a test fails on the old code says what it printed
# B25 [change] a secret-like line the branch added to a test file is test-author's
#             finding (file, line, rule, never the value); secret-scan:allow: none
# B26 [change] a .env file the branch added to the test folders is a finding
# B27 [change] a helper the branch renamed, unchanged, is beside the test too
# B28 [guard]  a secret-like line main already has, the file edited elsewhere: none
# B29 [change] a test-folder file git calls binary (a NUL byte) is read as text
# B30 [guard]  a test file the branch only took lines out of: main's lines, none
# B31 [change] a test file in UTF-16 is read as build's scan reads it
# B32 [change] a byte that is not UTF-8 on the line hides nothing, in any locale
# B33 [guard]  a test file the try wrote and has not committed is read
# B34 [change] a secret-like line committed earlier and taken out: no finding
# B35 [change] git's diff prefix settings hide no file from the scan
# B36 [change] a scan that could not read the branch's diff: broken, saying why
# B37 [change] a test file the scan cannot read: the try is broken, saying why
# B38 [change] a diff that fails partway puts none of the diff in the reason
# B39 [change] an empty .env file committed to the test folders is a finding
# B40 [change] a test file whose name git quotes is read under its real name
# B42 [change] a test file the try wrote in a folder under the test folders is read
# B43 [change] a secret scan whose code did not load is no pass: the try is broken
# B44 [change] with no merge base it scans from the run's start commit, as build does
# B45 [change] a symlink the try added is read as git stores it, its target's name
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/repo-tests-fixture.sh
source "$REPO_ROOT/tests/lib/repo-tests-fixture.sh"
print_test_header "test-author's tests are run by script, on the old code (#2445)"
setup_test_env "test-author-before-run"

# shellcheck source=../../plugins/agent/test-author/plugin.sh
source "$REPO_ROOT/plugins/agent/test-author/plugin.sh"
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=test-author
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="${ZBUILD_RUN_ID:-before-run}" ZBUILD_STAGE_TRY="${ZBUILD_STAGE_TRY:-1}"
T1="$(acceptance_spec_tag DSEMPT-1)"; T2="$(acceptance_spec_tag DSDOCS-1)"

# A test file body: passes — prints ✓ for its tag; fails — prints ✗ and exits 1;
# untested — holds the tag (#2508: the tag is what makes it the requirement's
# test) but gives a result line only for another test (ADR-078 §5).
_body() {
    case "$1" in
        passes) printf '#!/usr/bin/env bash\nprintf "  ✓ %%s it holds\\n" "%s"\n' "$2" ;;
        fails)  printf '#!/usr/bin/env bash\nprintf "  ✗ %%s it holds\\n" "%s"\nexit 1\n' "$2" ;;
        untested) printf '#!/usr/bin/env bash\n# %s\nprintf "passed\\ttests/a-test.sh\\tanother test\\n"\n' "$2" ;;
        # #1764 run 43772987273: the SPEC's tag sits in a comment, the assertion
        # is tagged for two SPECs, and the file runs to the end (exit = failures),
        # reporting its own result line (ADR-078 §5).
        mistag) printf '#!/usr/bin/env bash\n# Then — %s an empty input returns rc 1\nprintf "failed\\ttests/a-test.sh\\t[DSEMPT-1/2] it holds\\n"\nexit 12\n' "$2" ;;
        twotags) printf '#!/usr/bin/env bash\nprintf "  ✗ %%s it holds\\n" "%s [DSDOCS-1]"\nexit 1\n' "$2" ;;
        # B23: passes only with the helper the branch added earlier.
        sources) printf '#!/usr/bin/env bash\nsource tests/helper.sh && helper_ok && { printf "  ✓ %%s it holds\\n" "%s"; exit 0; }\nprintf "  ✗ %%s it holds\\n" "%s"\nexit 1\n' "$2" "$2" ;;
        failsays) printf '#!/usr/bin/env bash\nprintf "  ✗ %%s it holds — expected: 1, got: 2\\n" "%s"\nexit 1\n' "$2" ;;
        # B25: a fake token, its name and value put together here so no
        # matchable pattern sits in this file (build-secret-scan-test.sh).
        secret|secretok) local _k="WF_TOK" _v="fakeval"; _k+="EN"; _v+="ue0001xyz"
            printf '#!/usr/bin/env bash\n%s="%s"%s\nprintf "  ✓ %%s it holds\\n" "%s"\n' "$_k" "$_v" \
                "$([[ "$1" == secretok ]] && printf '  # secret-scan:allow')" "$2" ;;
    esac
}
# The author's model: round n writes tests/a-test.sh as ${WRITE[n-1]} (the last
# repeats); "same" leaves it as it is.
WRITE=(fails)
route_to_model_loop() {
    local n; n=$(( $(cat "$TEST_TEMP_DIR/author-calls" 2>/dev/null || echo 0) + 1 ))
    printf '%s' "$n" > "$TEST_TEMP_DIR/author-calls"
    cp "$2" "$TEST_TEMP_DIR/author-prompt-$n"
    local w="${WRITE[$((n - 1))]:-${WRITE[${#WRITE[@]}-1]}}"
    # "cut": the call is cut off (#2677: such a try closes none of its records).
    [[ "$w" == cut ]] && { _ROUTE_LOOP_TERMINATED_REASON=timeout; _ROUTE_LOOP_LAST_RESPONSE=""; return 1; }
    [[ "$w" == same ]] || _body "$w" "$T1" > "$R/tests/a-test.sh"
    _ROUTE_LOOP_TERMINATED_REASON="done_sentinel"
    _ROUTE_LOOP_LAST_RESPONSE="LOOP_COMPLETE"
    return 0
}
# The correspondence check always agrees: only the script's findings matter here.
route_to_model() { zb_test_check_ok "$2"; }

_run() {
    rm -rf "$TEST_TEMP_DIR/run" "$TEST_TEMP_DIR"/author-*
    local d="$TEST_TEMP_DIR/run"; R="$d/repo"; A="$d/state/artifacts"
    mkdir -p "$A" "$R/tests"
    # The issue's own test files are its branch's (ADR-069 §3): main has
    # none, the branch adds them.
    ( cd "$R" && git init -q -b main . && git config user.email t@e.st && git config user.name t \
        && : > README && git add -A && git commit -q -m seed ) >/dev/null 2>&1
    zb_fixture_repo_tests "$R"   # its test commands (ADR-078 §5), on main
    [[ -z "${RENAMED:-}" ]] || { printf 'helper_ok() { return 0; }\n' > "$R/tests/old-helper.sh"
        ( cd "$R" && git add -A && git commit -q -m helper ) >/dev/null 2>&1; }
    [[ -z "${MAINSECRET:-}${MAINDEL:-}" ]] || { { _body secret "$T2"; printf '# old\n'; } > "$R/tests/c-test.sh"
        ( cd "$R" && git add -A && git commit -q -m old ) >/dev/null 2>&1; }
    git -C "$R" checkout -q -b work
    [[ -z "${RENAMED:-}" ]] || git -C "$R" mv tests/old-helper.sh tests/helper.sh
    [[ -z "${MAINSECRET:-}" ]] || printf '# edited\n' >> "$R/tests/c-test.sh"
    [[ -z "${MAINDEL:-}" ]] || _body secret "$T2" > "$R/tests/c-test.sh"
    [[ -z "${NULFILE:-}" ]] || { local _k="WF_TOK" _v="fakeval"; _k+="EN"; _v+="ue0001xyz"
        printf 'x\0y\n%s="%s"\n' "$_k" "$_v" > "$R/tests/nul.dat"; }
    [[ -z "${WIDEFILE:-}" ]] || { local _k="WF_TOK" _v="fakeval"; _k+="EN"; _v+="ue0001xyz"
        printf '%s="%s"\n' "$_k" "$_v" | iconv -f UTF-8 -t UTF-16LE > "$R/tests/wide.dat"; }
    [[ -z "${LATINFILE:-}" ]] || { local _k="WF_TOK" _v="fakeval"; _k+="EN"; _v+="ue0001xyz"
        printf 'x\n%s=%s \273\n' "$_k" "$_v" > "$R/tests/latin.dat"; }
    [[ -z "${ENVFILE:-}" ]] || { mkdir -p "$R/tests/fixtures"; printf 'A=1\n' > "$R/tests/fixtures/.env"; }
    _body passes "$T2" > "$R/tests/b-test.sh"
    [[ -z "${HELPER:-}" ]] || printf 'helper_ok() { return 0; }\n' > "$R/tests/helper.sh"
    [[ -z "${REMOVED:-}${NOMAIN:-}" ]] || _body secret "$T2" > "$R/tests/p-test.sh"
    [[ -z "${LOCKP:-}" ]] || { _body secret "$T2" > "$R/tests/0-test.sh"; printf 'x\n' > "$R/tests/z-test.sh"; }
    [[ -z "${EMPTYENV:-}" ]] || { mkdir -p "$R/tests/fixtures"; : > "$R/tests/fixtures/.env"; }
    [[ -z "${QUOTED:-}" ]] || { printf 'A=1\n' > "$R/tests/a\"b.env"; _body secret "$T2" > "$R/tests/q\"x-test.sh"; }
    [[ -z "${PREFIX:-}" ]] || { _body secret "$T2" > "$R/tests/p-test.sh"; : > "$R/tests/q-test.sh"; }
    ( cd "$R" && : > tests/a-test.sh && git add -A && git commit -q -m tests ) >/dev/null 2>&1
    [[ -z "${UNTRACKED:-}" ]] || _body secret "$T2" > "$R/tests/new-test.sh"
    [[ -z "${LINKED:-}" ]] || { local _k="WF_TOK" _v="fakeval"; _k+="EN"; _v+="ue0001xyz"; ln -s "$_k=$_v" "$R/tests/l-test.sh"; }
    [[ -z "${DEEP:-}" ]] || { mkdir -p "$R/tests/unit"; _body secret "$T2" > "$R/tests/unit/deep-test.sh"; }
    [[ -z "${LOCKP:-}" ]] || { printf 'y\n' >> "$R/tests/z-test.sh"; chmod 000 "$R/tests/z-test.sh"; }
    [[ -z "${LOCKED:-}" ]] || { _body secret "$T2" > "$R/tests/locked-test.sh"; chmod 000 "$R/tests/locked-test.sh"; }
    [[ -z "${REMOVED:-}" ]] || printf '# fixed\n' > "$R/tests/p-test.sh"
    [[ -z "${NOMAIN:-}" ]] || { export ZBUILD_RUN_START_COMMIT; ZBUILD_RUN_START_COMMIT="$(git -C "$R" rev-parse main)"; git -C "$R" branch -q -D main; }
    [[ -z "${PREFIX:-}" ]] || { git -C "$R" config diff.srcPrefix src/; git -C "$R" config diff.dstPrefix dst/
        _body secret "$T2" > "$R/tests/q-test.sh"; }
    [[ -z "${DIFFFAIL:-}" ]] || { local _t; _t="$(git -C "$R" rev-parse 'main^{tree}')"
        chmod 000 "$R/.git/objects/${_t:0:2}/${_t:2}"; }
    printf '{"schema_version":1}' > "$d/state/pipeline-state.json"
    # Design's records (#2678), by design's own reply path; DESIGN_REPLY replaces the default.
    zb_test_design "$A" "${DESIGN_REPLY:-$'DSEMPT: proposed — an empty input returns rc 1\ntype: spec\ntag: code\nrequirements: RQEMPT-1\nparts: When: the tool runs with no input\nparts: Then: it returns rc 1\n\nDSDOCS: proposed — the docs say so\ntype: spec\ntag: no-code\nrequirements: RQEMPT-1\nparts: When: the docs are read\nparts: Then: they say so\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'}" > /dev/null
    _try
}
# _try — one try of test-author on the run _run set up (#2677: a run of tries).
_try() {
    local d="$TEST_TEMP_DIR/run"
    export ZBUILD_REPO_ROOT="$R" ZBUILD_EVENTS_JSONL="$d/events.jsonl"
    test_author_run test-author "$d/state/pipeline-state.json" >/dev/null 2>&1
    RC=$?
    OUTCOME="$(jq -r '.outcome // "MISSING"' "$A/test-author-output.json" 2>/dev/null || echo MISSING)"
    # #2677: test-author's findings are its own records, open ones naming what is still wrong.
    FINDINGS="$(jq -r '.records[]? | select(.state == "open") | .text' "$A/test-author-output.json" 2>/dev/null || true)"
    CALLS="$(cat "$TEST_TEMP_DIR/author-calls" 2>/dev/null || echo 0)"
}

# ── B1 / B6 / B7 ─────────────────────────────────────────────────────────────
WRITE=(fails); _run
_AP="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/author-prompt-1" 2>/dev/null)"
assert_contains "[B1] the model runs nothing else (#2506); its new and changed test files are run afterwards on the old code" "$_AP" \
    "Run nothing else: run only a test file of yours that you are told fails"
assert_contains "[B1] ...its new and changed test files are run afterwards on the old code" "$_AP" \
    "When you finish, the test files you create or change are run on the code from before this change"
assert_eq "[B1] it is no longer told to run its test files itself" "0" \
    "$(grep -c 'Run the test files you write' <<< "$_AP" || true)"
assert_contains "[B6] the prompt lists what is already written" "$_AP" "Already written (found by script"
assert_contains "[B6] ...each test file with the requirements whose tag it holds" "$_AP" "tests/b-test.sh: DSDOCS-1"
assert_eq "[B6] ...and not a file that holds none of them" "0" "$(grep -c 'tests/a-test.sh:' <<< "$_AP" || true)"
assert_contains "[B10] the list names the requirement with no test yet" "$_AP" "Not written yet: DSEMPT-1"
_nwy="$(grep -o 'Not written yet: [^.]*' "$TEST_TEMP_DIR/author-prompt-1" 2>/dev/null || true)"
assert_eq "[B10] ...and only it: DSDOCS-1's test is written" "Not written yet: DSEMPT-1" "$_nwy"
assert_contains "[B7] with every test written and nothing open, it confirms and finishes" "$_AP" \
    "confirm they test what their requirement demands and end with LOOP_COMPLETE"

# ── B3 ───────────────────────────────────────────────────────────────────────
assert_eq "[B3] a test that fails on the old code, as it must, is no finding" "pass" "$OUTCOME"
assert_eq "[B3] ...and the model is called once" "1" "$CALLS"

# ── B2 ───────────────────────────────────────────────────────────────────────
# #2460: the engine owns every retry — the finding ends the try `unusable`, and
# the engine's next try is told it under Previous work.
WRITE=(passes fails); _run
assert_eq "[B2] a [code] test that passes on the old code ends the try after one call" "1" "$CALLS"
assert_eq "[B2] ...unusable, for the engine to run test-author again" "unusable" "$OUTCOME"
assert_contains "[B2] ...the result names the requirement" "$FINDINGS" "DSEMPT-1"
assert_contains "[B2] ...the file, and that it passes on the code from before this change" "$FINDINGS" \
    "tests/a-test.sh passes on the code from before this change"

# ── B21 / B22 ────────────────────────────────────────────────────────────────
# B21 (#2677): test-author's findings are records, closed only when the check
# that found one ran again and did not find it. A file with an open finding is
# run again though the try left it as it was; a cut-off try closes none; a
# passing try closes the ones it fixed.
_rstate() { jq -r --arg t "$1" '[.records[]? | select(.text | contains($t))][0].state // "none"' "$A/test-author-output.json" 2>/dev/null; }
_P="tests/a-test.sh passes on the code from before this change"
WRITE=(passes same same cut fails); export ZBUILD_STAGE_TRY=1; _run
assert_eq "[B21] a test that passes on the old code is an open record" "open" "$(_rstate "$_P")"
export ZBUILD_STAGE_TRY=2; _try
assert_eq "[B21] a try that left the file as it was runs it again: the record stays open" "open|unusable" "$(_rstate "$_P")|$OUTCOME"
# The code from before the change cannot be found (no merge base): the file is
# still one of the contract's test files, but nothing ran it this try.
_main="$(git -C "$R" rev-parse main)"; git -C "$R" branch -q -D main
export ZBUILD_STAGE_TRY=3; _try
assert_eq "[B21] a file still listed but not run this try keeps its record open" "open" "$(_rstate "$_P")"
git -C "$R" branch -q main "$_main"
export ZBUILD_STAGE_TRY=4; _try
assert_eq "[B21] a cut-off try closes none of its records" "open" "$(_rstate "$_P")"
export ZBUILD_STAGE_TRY=5; _try
assert_eq "[B21] a passing try that fixed it closes it" "closed|pass" "$(_rstate "$_P")|$OUTCOME"
# B22 (#2677): a records file test-author cannot write ends the try broken,
# said in the records library's words.
# #2754: a sound verdict, then a records part the library cannot use.
mv "$A/test-author-output.json" "$A/records.was"
stage_result_write "$A/test-author-output.json" pass "an earlier try" > /dev/null
jq -c '. + {by: "test-author", next: {}, records: "not a list", answers: []}' "$A/test-author-output.json" > "$A/b22.tmp" && mv "$A/b22.tmp" "$A/test-author-output.json"
export ZBUILD_STAGE_TRY=6; _try
assert_eq "[B22] a records file that cannot be written ends the try broken" "broken" "$OUTCOME"
assert_contains "[B22] ...saying why, in the records library's words" "$(jq -r '.reason' "$A/test-author-output.json")" "test-author-output.json"
unset ZBUILD_STAGE_TRY

# ── B4 ───────────────────────────────────────────────────────────────────────
WRITE=(untested fails); _run
assert_contains "[B4] a file whose results name no test of its SPEC is a finding (in the result, #2460)" \
    "$FINDINGS" "DSEMPT-1: tests/a-test.sh gave no result for it on the code from before this change — no test's id holds $T1"
assert_eq "[B4] ...that guesses no cause: no \"stopped before\"" "0" "$(grep -c 'stopped before' <<< "$FINDINGS" || true)"

# ── B5 ───────────────────────────────────────────────────────────────────────
# b-test.sh passes on the old code, but it is [no-code] and the call did not
# touch it; a-test.sh is unchanged by the call (seeded empty, "same").
WRITE=(same); _run
assert_eq "[B5] files the call left as they were are not run: no finding" "pass" "$OUTCOME"

# ── B9 ───────────────────────────────────────────────────────────────────────
# The call changes b-test.sh, a [no-code] requirement's test that passes on the
# old code, as it may; a-test.sh fails there, as it must.
route_to_model_loop() {
    local n; n=$(( $(cat "$TEST_TEMP_DIR/author-calls" 2>/dev/null || echo 0) + 1 ))
    printf '%s' "$n" > "$TEST_TEMP_DIR/author-calls"
    _body fails "$T1" > "$R/tests/a-test.sh"
    { _body passes "$T2"; printf '# changed\n'; } > "$R/tests/b-test.sh"
    _ROUTE_LOOP_TERMINATED_REASON="done_sentinel"; _ROUTE_LOOP_LAST_RESPONSE="LOOP_COMPLETE"; return 0
}
_run
assert_eq "[B9] a changed [no-code] test passing on the old code is no finding" "pass" "$OUTCOME"

# ── B8 ───────────────────────────────────────────────────────────────────────
OUTSIDE="$TEST_TEMP_DIR/outside-test.sh"
printf '#!/usr/bin/env bash\ntouch "%s.ran"\n' "$OUTSIDE" > "$OUTSIDE"
_d8="$TEST_TEMP_DIR/b8"; mkdir -p "$_d8/repo"
( cd "$_d8/repo" && git init -q -b main . && git config user.email t@e.st && git config user.name t \
    && : > seed && git add -A && git commit -q -m seed ) >/dev/null 2>&1
cp "$OUTSIDE" "$_d8/outside-test.sh"
zb_test_design "$_d8" $'DSEMPT: proposed — x\ntype: spec\ntag: code\nrequirements: RQEMPT-1\nparts: When: it runs\nparts: Then: x' > /dev/null
(
    acceptance_list_testfiles() { printf '../outside-test.sh\n'; }
    acceptance_list_testfiles_for_spec() { printf '../outside-test.sh\n'; }
    _ta_before_run "$_d8/design-output.json" "$_d8/repo" ""
) >/dev/null 2>&1
assert_file_not_exists "[B8] a test path outside the repository is never run" "$OUTSIDE.ran"
_wl="$( acceptance_list_testfiles() { printf '../outside-test.sh\ntests/a-test.sh\n'; }
        acceptance_list_spec_ids() { :; }
        _ta_written_list "$_d8/design-output.json" "$_d8/repo" )"
if grep -qF 'outside-test.sh' <<< "$_wl"; then
    assert_fail "[B8] ...nor listed in the prompt" "$_wl"
else
    assert_pass "[B8] ...nor listed in the prompt"
fi

# ── B11 ──────────────────────────────────────────────────────────────────────
print_test_section "B11: a [done] requirement gets a test that must pass at the end"
# DSEMPT-1 is [done]: the model writes tests/a-test.sh for it (WRITE), tagged T1.
# The author's model as at the top (a section above replaced it).
route_to_model_loop() {
    local n; n=$(( $(cat "$TEST_TEMP_DIR/author-calls" 2>/dev/null || echo 0) + 1 ))
    printf '%s' "$n" > "$TEST_TEMP_DIR/author-calls"
    cp "$2" "$TEST_TEMP_DIR/author-prompt-$n"
    local w="${WRITE[$((n - 1))]:-${WRITE[${#WRITE[@]}-1]}}"
    [[ "$w" == same ]] || _body "$w" "$T1" > "$R/tests/a-test.sh"
    _ROUTE_LOOP_TERMINATED_REASON="done_sentinel"
    _ROUTE_LOOP_LAST_RESPONSE="LOOP_COMPLETE"
    return 0
}
DESIGN_REPLY=$'DSEMPT: proposed — an empty input returns rc 1\ntype: spec\ntag: done\nrequirements: RQEMPT-1\nevidence: tests/b-test.sh | rc=1\nparts: When: the tool runs with no input\nparts: Then: it returns rc 1\n\nDSWIRE: proposed — none\ntype: wiring\nfiles: none'
WRITE=(passes); _run
_AP="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/author-prompt-1" 2>/dev/null)"
assert_eq "[B11] a design whose every requirement is done still calls the model" "1" "$CALLS"
assert_contains "[B11] the [done] requirement is in the prompt" "$_AP" "DSEMPT-1 [done] an empty input returns rc 1"
assert_contains "[B11] ...with its tag" "$_AP" "tag: $T1"
assert_contains "[B11] ...and what its test must do: pass on the code from before the change, and after" "$_AP" \
    "its test must pass on that code, and after this change"
assert_eq "[B11] a [done] test that passes on the old code is no finding" "pass" "$OUTCOME"
WRITE=(fails); _run
assert_contains "[B11] a [done] test that fails on the old code is a finding" "$FINDINGS" \
    "DSEMPT-1: tests/a-test.sh fails on the code from before this change, which the design says already does this"
WRITE=(failsays); _run
assert_contains "[B24] ...and says what the failing test printed" "$FINDINGS" "expected: 1, got: 2"
WRITE=(sources); HELPER=1 _run
assert_eq "[B23] a test that sources a helper the branch added earlier runs with it on the old code: no finding" \
    "pass|" "$OUTCOME|$FINDINGS"
WRITE=(secret); _run
assert_contains "[B25] a secret-like value test-author added is its finding: file, line, rule" "$FINDINGS" \
    "tests/a-test.sh line 2 holds a secret-like value (credential_assignment)"
assert_contains "[B25] ...saying how a deliberate fake is marked" "$FINDINGS" "secret-scan:allow"
assert_eq "[B25] ...never the value" "0" "$(grep -c 'fakevalue0001xyz' <<< "$FINDINGS" || true)"
assert_eq "[B25] ...and the try is unusable, for the next try to fix" "unusable" "$OUTCOME"
WRITE=(secretok); _run
assert_eq "[B25] the same line marked secret-scan:allow is no finding" "pass|" "$OUTCOME|$FINDINGS"
WRITE=(passes); ENVFILE=1 _run
assert_contains "[B26] a .env file the branch added to the test folders is test-author's finding" "$FINDINGS" \
    "tests/fixtures/.env is a .env secrets file"
WRITE=(passes); NULFILE=1 _run
assert_contains "[B29] a file with a NUL byte is read as text: its secret-like line is a finding" "$FINDINGS" \
    "tests/nul.dat line 2 holds a secret-like value (credential_assignment)"
WRITE=(passes); UNTRACKED=1 _run
assert_contains "[B33] a test file the try has not committed is read: its secret-like line is a finding" "$FINDINGS" \
    "tests/new-test.sh line 2 holds a secret-like value (credential_assignment)"
WRITE=(passes); REMOVED=1 _run
assert_eq "[B34] a secret-like line committed earlier and taken out by this try is no finding" "pass|" "$OUTCOME|$FINDINGS"
WRITE=(passes); PREFIX=1 _run
assert_contains "[B35] git's diff prefix settings hide no committed file from the scan" "$FINDINGS" \
    "tests/p-test.sh line 2 holds a secret-like value (credential_assignment)"
assert_contains "[B35] ... and no file the try has not committed" "$FINDINGS" \
    "tests/q-test.sh line 2 holds a secret-like value (credential_assignment)"
WRITE=(passes); DIFFFAIL=1 _run
assert_eq "[B36] a scan that could not read the branch's diff is no pass: the try is broken" "broken" "$OUTCOME"
assert_contains "[B36] ... and says why" "$(jq -r '.reason // ""' "$A/test-author-output.json" 2>/dev/null)" "secret scan"
WRITE=(passes); LOCKED=1 _run
assert_eq "[B37] a test file the scan cannot read is no pass: the try is broken" "broken" "$OUTCOME"
assert_contains "[B37] ... and says why" "$(jq -r '.reason // ""' "$A/test-author-output.json" 2>/dev/null)" \
    "secret scan could not read the branch's change: error: open(\"tests/locked-test.sh\")"
WRITE=(passes); LOCKP=1 _run
_r38="$(jq -r '.reason // ""' "$A/test-author-output.json" 2>/dev/null)"
assert_eq "[B38] a diff that fails partway is no pass" "broken" "$OUTCOME"
case "$_r38" in *fakevalue*) _v38=holds ;; "") _v38=empty ;; *) _v38=none ;; esac
assert_eq "[B38] ... and puts none of the diff in the reason" "none" "$_v38"
WRITE=(passes); EMPTYENV=1 _run
assert_contains "[B39] an empty .env file committed to the test folders is a finding" "$FINDINGS" \
    "tests/fixtures/.env is a .env secrets file"
WRITE=(passes); QUOTED=1 _run
assert_contains "[B40] a .env file whose name git quotes is read under its real name" "$FINDINGS" \
    'tests/a"b.env is a .env secrets file'
assert_contains "[B40] ... and a test file's secret-like line too" "$FINDINGS" \
    'tests/q"x-test.sh line 2 holds a secret-like value (credential_assignment)'
WRITE=(passes); NOMAIN=1 _run
assert_contains "[B44] with no merge base it scans from the run's start commit" "$FINDINGS" "tests/p-test.sh line 2 holds a secret-like value"; unset ZBUILD_RUN_START_COMMIT
WRITE=(passes); LINKED=1 _run
assert_contains "[B45] a symlink is read as git stores it" "$FINDINGS" "tests/l-test.sh line 1 holds a secret-like value (credential_assignment)"
_o43="$(unset -f zbuild_secret_scan_diff; WRITE=(passes); _run; printf '%s' "$OUTCOME")"
assert_eq "[B43] a secret scan whose code did not load is no pass: the try is broken" "broken" "$_o43"
WRITE=(passes); DEEP=1 _run
assert_contains "[B42] a test file in a folder under the test folders is read" "$FINDINGS" \
    "tests/unit/deep-test.sh line 2 holds a secret-like value (credential_assignment)"
WRITE=(passes); WIDEFILE=1 _run
assert_contains "[B31] a UTF-16 file is read as build's scan read it: its secret-like line is a finding" "$FINDINGS" \
    "tests/wide.dat line 1 holds a secret-like value (credential_assignment)"
WRITE=(passes); LATINFILE=1 LC_ALL=C.UTF-8 _run
assert_contains "[B32] a byte that is not UTF-8 on the line hides nothing, whatever the locale" "$FINDINGS" \
    "tests/latin.dat line 2 holds a secret-like value (credential_assignment)"
WRITE=(passes); MAINDEL=1 _run
assert_eq "[B30] a file the branch only took a line out of keeps main's lines main's: no finding" "pass|" "$OUTCOME|$FINDINGS"
WRITE=(passes); MAINSECRET=1 _run
assert_eq "[B28] a secret-like line main already has is other work's: no finding" "pass|" "$OUTCOME|$FINDINGS"
WRITE=(sources); RENAMED=1 _run
assert_eq "[B27] a helper the branch renamed, unchanged, is beside the test on the old code: no finding" \
    "pass|" "$OUTCOME|$FINDINGS"
unset DESIGN_REPLY

# ── B12 / B13 / B14 / B15 ────────────────────────────────────────────────────
print_test_section "B12-B15: a tag names one SPEC, and the before-run says only what it saw"
WRITE=(mistag); _run
assert_contains "[B12] a file that runs to the end, its assertion tagged [DSEMPT-1/2]: the plain finding" "$FINDINGS" \
    "DSEMPT-1: tests/a-test.sh gave no result for it on the code from before this change — no test's id holds $T1"
assert_eq "[B12] ...whatever its exit code: no \"stopped before\"" "0" "$(grep -c 'stopped before' <<< "$FINDINGS" || true)"
assert_eq "[B12] ...and no exit code read into it" "0" "$(grep -c '(exit ' <<< "$FINDINGS" || true)"
assert_contains "[B13] text shaped like a tag naming two SPECs is a finding: file, line, rule" "$FINDINGS" \
    "tests/a-test.sh line 3: [DSEMPT-1/2] is not a tag — a tag names one SPEC: [<id>]. An assertion that proves two SPECs is written twice, one line per SPEC, each with its own tag"
assert_eq "[B13] ...and the try is unusable, for the next try to fix" "unusable" "$OUTCOME"
WRITE=(twotags); _run
assert_contains "[B14] two tags on one line are a finding naming the line" "$FINDINGS" \
    "tests/a-test.sh line 2 holds two tags ($T1, [DSDOCS-1]) — one tag per line: write the assertion once for each SPEC"
WRITE=(fails); _run
assert_eq "[B14] a file with one good tag a line has no tag finding" "pass" "$OUTCOME"
_AP="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/author-prompt-1" 2>/dev/null)"
assert_contains "[B15] the prompt: each tag names one SPEC, one per line" "$_AP" \
    "Each tag names one SPEC, exactly as shown — e.g. $T1 — and a line holds one tag."
assert_contains "[B15] ...an assertion proving two SPECs is written twice" "$_AP" \
    "An assertion that proves two SPECs is written twice, one line per SPEC, each with its own tag."
assert_eq "[B15] ...and it no longer says a test may stop before its assertion runs" "0" \
    "$(grep -c 'stops before its assertion runs' <<< "$_AP" || true)"

# ── B16 / B17 / B18 / B19 / B20 ──────────────────────────────────────────────
_d16="$TEST_TEMP_DIR/b16"; R16="$_d16/repo"; mkdir -p "$R16/tests"
printf 'assert_eq "%s %s" x x\nassert_eq "[DSEMPT-1/2] old" x x\n' "$T1" "$T2" > "$R16/tests/old-test.sh"
( cd "$R16" && git init -q -b main . && git config user.email t@e.st && git config user.name t \
    && git add -A && git commit -q -m seed && git checkout -q -b work ) >/dev/null 2>&1
printf 'assert_eq "[DSDOCS-1, DSEMPT-1] new" x x\n' > "$R16/tests/new-test.sh"
zb_test_design "$_d16" $'DSEMPT: proposed — x\ntype: spec\ntag: code\nrequirements: RQEMPT-1\nparts: When: it runs\nparts: Then: x\n\nDSDOCS: proposed — y\ntype: spec\ntag: code\nrequirements: RQEMPT-1\nparts: When: it runs\nparts: Then: y' > /dev/null
_shape() { _ta_tag_shape "$_d16/design-output.json" "$R16"; _tf="$(printf '%s\n' ${_TA_TAG_FINDINGS[@]+"${_TA_TAG_FINDINGS[@]}"})"; }
_shape
assert_contains "[B16] a new test file, not in git yet, is checked whole" "$_tf" \
    "tests/new-test.sh line 1: [DSDOCS-1, DSEMPT-1] is not a tag"
assert_eq "[B17] lines the default branch already has give no finding" "0" "$(grep -c 'old-test.sh' <<< "$_tf" || true)"

rm -f "$R16/tests/new-test.sh"
cat > "$R16/tests/ok-test.sh" <<'SH'
n=$(grep -c '\[DSEMPT-1\]' <<< "$out")
if [[ "$id" == DSEMPT-1 ]]; then :; fi
assert_contains "[DSDOCS-1] msg" "$out" "[DSEMPT-1] appeared"
assert_eq "[#9/DSEMPT-1] another issue's tag" x x
printf '{"covers":["DSEMPT-1","DSDOCS-1"]}' > "$f"
v="${_brf[DSEMPT-1]}"; assert_eq "[DSDOCS-1] arr" "$v" x
assert_contains "[DSEMPT-1] output names its tag" "$out" "[DSEMPT-1]"
SH
_shape
assert_eq "[B18] test code that only mentions a tag gives no finding" "" "$_tf"

rm -f "$R16/tests/ok-test.sh"
printf 'assert_eq "[DSEMPT-1/2] committed" x x\n' > "$R16/tests/c-test.sh"
( cd "$R16" && git add -A && git commit -q -m try1 \
    && git config diff.mnemonicPrefix true && git config diff.external false ) >/dev/null 2>&1
_shape
assert_contains "[B19] a committed branch line is checked, whatever the diff settings" "$_tf" \
    "tests/c-test.sh line 1: [DSEMPT-1/2] is not a tag"
( cd "$R16" && git config --unset diff.mnemonicPrefix; git config --unset diff.external ) >/dev/null 2>&1

# C3 (review on #2554): only the lines the branch added, at their own numbers.
rm -f "$R16/tests/c-test.sh"; ( cd "$R16" && git add -A && git commit -q -m clean ) >/dev/null 2>&1
printf 'assert_eq "x" x x\nassert_eq "y" x x\nassert_eq "[DSDOCS-1/1] added" x x\n' >> "$R16/tests/old-test.sh"
_shape
assert_eq "[B17] a changed default-branch file: one finding, on the line the branch added" \
    "tests/old-test.sh line 5: [DSDOCS-1/1] is not a tag" "${_tf%% — *}"
( cd "$R16" && git checkout -q -- tests/old-test.sh ) >/dev/null 2>&1

for _i in $(seq 1 15); do printf 'assert_eq "[DSEMPT-1/%s] x" x x\n' "$_i"; done > "$R16/tests/many-test.sh"
_shape
assert_eq "[B20] at most 10 tag findings…" "11" "${#_TA_TAG_FINDINGS[@]}"
assert_contains "[B20] …then one saying how many more" "$_tf" "and 5 more lines like these"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
